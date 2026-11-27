--!strict
-- Truck: the delivery truck that winds down the hill every Config.Truck.Interval seconds,
-- towing a tier's worth of crate carts. Free loot for anyone: nothing here is sold.
--
-- The truck and its attached carts are not physical on the server: they follow TruckPath at
-- workspace:GetServerTimeNow(), and every client draws them locally from the same maths
-- (Truck.client). Ramming is decided here, every Heartbeat, from each driven car's Root against
-- the cart boxes TruckPath gives; the client never sends anything.
--   Ram a cart body    one crate tips off sideways (away from the rammer, toward the slow side
--                      lane) as LootEvents.SpawnLoose, the rammer alone may take it for
--                      Config.Truck.RammerReserve seconds.
--   Ram the hitch      (the coupler in front of each cart) the cart unhooks: it becomes a server
--                      physics body at the truck's velocity, rolls away downhill, spills a crate on
--                      every hard bump, floats down Hill.River if it lands in the water, and after
--                      SettleSeconds of rolling (or stopping, or reaching the river's end) drops its
--                      last crates and goes back to the depot. One unhook per player per truck.
-- Carts are tested where the driver saw them (rewound by half their ping, capped).
-- Closing speed is the lower of the car's replicated and server-observed speed toward the cart,
-- minus the cart's own speed away from the car (a truck driving into a parked car is no ram).
--
-- Routes: Hill.Routes.Route1..4 (HillLayout contract). If they are missing after
-- Config.Truck.MarkerWait seconds, a built-in test loop round the flat town's ring road is used.
-- Hill.Depot.DepotGate (the hill's model, optional): its door rolls up before each truck appears
-- and down once the train is out (Config.Truck.DoorSeconds, DoorClearStuds).
-- Tier: the sum of every owned garage's Income picks a row of Config.Truck.Tiers.
-- The first truck while a new player (no bolted parts, no Lot cars, no truck seen this session)
-- is in the server is easy: it runs at EasySpeedScale and its last cart's hitch is bigger.
--
-- Replication (server -> client; read-only for clients):
--   ReplicatedStorage.TruckRoutes   StringValue per route name, TruckPath.Encode of its points
--   ReplicatedStorage.Trucks        Folder per truck "Truck<id>", attributes Route (string),
--                                   Start (server time), Scale, Tier, Model, Length, Easy, Carts;
--                                   children "Cart<slot>" with Slot, Attached, Crates ("3,1",
--                                   rarities still on the cart)
--   workspace.NightThiefLoot.LooseCarts (or workspace.NightThiefLooseCarts)  unhooked carts
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local TruckPath = require(Shared:WaitForChild("TruckPath"))
local Assets = require(Shared:WaitForChild("Assets"))
local Cars = require(script.Parent.Cars) -- requires AssetLoader first
local Garages = require(script.Parent.Garages)
local LootEvents = require(script.Parent.LootEvents)

local T = Config.Truck
local rng = Random.new()

local HISTORY_SECONDS = 0.3 -- car position history for observed speed
local NEAR = 30 -- studs; carts further than this from a car are not tested
local WHEEL_HEIGHT = 1 -- road to cart body bottom
local BOX_HEIGHT = T.CartHeight + WHEEL_HEIGHT
local HITCH = Vector3.new(0, 1.2, -(T.CartLength / 2 + T.CartGap / 2)) -- in cart base space
local WATER_CHECK = 0.25 -- seconds between Terrain water reads per loose cart
local DRIFT_RATE = 2 -- how fast a floating cart takes up the river drift (per second)

type Tier = typeof(T.Tiers[1])
type Route = { Name: string, Path: TruckPath.Path, Wire: string }
type Cart = { Slot: number, Folder: Folder, Crates: { number }, Attached: boolean, LastHit: { [number]: number } }
type Truck = {
	Folder: Folder,
	Route: Route,
	Start: number,
	Scale: number,
	Tier: Tier,
	Easy: boolean,
	Geometry: TruckPath.Geometry,
	Carts: { Cart },
	Unhooked: { [number]: boolean },
}
type Loose = {
	Model: Model,
	Root: BasePart,
	CrateArt: { Instance },
	Crates: { number },
	Rammer: Player,
	Born: number,
	Rolling: number,
	Still: number,
	LastVel: Vector3,
	NextSpill: number,
	NextWaterCheck: number,
	Floating: boolean,
}
type Sample = { t: number, p: Vector3, v: Vector3 }

local function Tuning(): TruckPath.Tuning
	return {
		Speed = T.Speed,
		SlowSpeed = T.SlowSpeed,
		MinSpeed = T.MinSpeed,
		MaxSpeed = T.MaxSpeed,
		GradeFactor = T.GradeFactor,
		Accel = T.Accel,
	}
end

---------------------------------------------------------------------------
-- Map: routes, river, gaps
---------------------------------------------------------------------------
local function Numbered(folder: Instance, prefix: string): { BasePart }
	local list: { { n: number, part: BasePart } } = {}
	for _, child in folder:GetChildren() do
		local n = tonumber((string.match(child.Name, "^" .. prefix .. "(%d+)$")))
		if n and child:IsA("BasePart") then
			table.insert(list, { n = n, part = child })
		end
	end
	table.sort(list, function(a, b)
		return a.n < b.n
	end)
	local parts = {}
	for i, entry in list do
		parts[i] = entry.part
	end
	return parts
end

-- Clients build their path from the same wire text, so the server does too (identical rounding).
local function NewRoute(name: string, points: { Vector3 }, slow: { boolean }): Route
	local wire = TruckPath.Encode(points, slow)
	local decoded, decodedSlow = TruckPath.Decode(wire)
	return { Name = name, Path = TruckPath.New(decoded, decodedSlow, Tuning()), Wire = wire }
end

-- Waits (until the deadline) for path to exist under workspace.
local function WaitPath(names: { string }, deadline: number): Instance?
	local node: Instance = workspace
	for _, name in names do
		local child = node:WaitForChild(name, math.max(0.1, deadline - os.clock()))
		if not child then
			return nil
		end
		node = child
	end
	return node
end

local deadline = os.clock() + T.MarkerWait
local hill = WaitPath({ "NightThiefWorld", "Hill" }, deadline)
local routesFolder = hill and WaitPath({ "NightThiefWorld", "Hill", "Routes" }, deadline)
if routesFolder then
	-- HillMap may still be adding points: wait until the count stops changing for a second.
	local count = -1
	while os.clock() < deadline + T.MarkerWait and #routesFolder:GetDescendants() ~= count do
		count = #routesFolder:GetDescendants()
		task.wait(1)
	end
end

local routes: { Route } = {}
if routesFolder then
	for index, name in { "Route1", "Route2", "Route3", "Route4" } do
		local folder = routesFolder:FindFirstChild(name)
		local parts: { BasePart } = if folder then Numbered(folder, "P") else {}
		if #parts >= 2 then
			local points, slow = {}, {}
			for i, part in parts do
				points[i] = part.Position
				slow[i] = part:GetAttribute("Slow") == true or part:GetAttribute("Bridge") == true
			end
			table.insert(routes, NewRoute(name, points, slow))
		elseif folder then
			warn(string.format("[NightThief] Truck: %s has fewer than 2 points, skipped (route %d)", name, index))
		end
	end
end

if #routes == 0 then
	-- Built-in test route: clockwise round the flat town's ring road (Main: x = +-270,
	-- z = 215 .. 755, road top 0.2), slow round each corner.
	warn("[NightThief] Truck: no Hill.Routes, using the built-in test route")
	local corners = {
		Vector3.new(-270, 0.2, 755),
		Vector3.new(270, 0.2, 755),
		Vector3.new(270, 0.2, 215),
		Vector3.new(-270, 0.2, 215),
		Vector3.new(-270, 0.2, 700),
	}
	local points, slow = {}, {}
	for c = 1, #corners - 1 do
		local a, b = corners[c], corners[c + 1]
		local steps = math.floor((b - a).Magnitude / 8)
		for s = 0, steps - 1 do
			local p = a:Lerp(b, s / steps)
			table.insert(points, p)
			table.insert(slow, (p - a).Magnitude < 24 or (p - b).Magnitude < 24)
		end
	end
	table.insert(points, corners[#corners])
	table.insert(slow, false)
	table.insert(routes, NewRoute("TestLoop", points, slow))
end

local river: { Vector3 } = {}
local gaps: { BasePart } = {}
if hill then
	local riverFolder = hill:FindFirstChild("River")
	if riverFolder then
		for i, part in Numbered(riverFolder, "R") do
			river[i] = part.Position
		end
	end
	local gapNode = hill:FindFirstChild("CartFallGap")
	if gapNode then
		if gapNode:IsA("BasePart") then
			table.insert(gaps, gapNode)
		end
		for _, part in gapNode:GetDescendants() do
			if part:IsA("BasePart") then
				table.insert(gaps, part)
			end
		end
	end
end
local depot = routes[1].Path.Points[1]

-- Publish the routes before any truck.
local routesValue = Instance.new("Folder")
routesValue.Name = "TruckRoutes"
for _, route in routes do
	local value = Instance.new("StringValue")
	value.Name = route.Name
	value.Value = route.Wire
	value.Parent = routesValue
end
routesValue.Parent = ReplicatedStorage

local trucksFolder = Instance.new("Folder")
trucksFolder.Name = "Trucks"
trucksFolder.Parent = ReplicatedStorage

local lootFolder = workspace:WaitForChild("NightThiefLoot", 10)
local looseFolder = Instance.new("Folder")
looseFolder.Name = if lootFolder then "LooseCarts" else "NightThiefLooseCarts"
looseFolder.Parent = lootFolder or workspace

---------------------------------------------------------------------------
-- Poses (the same maths as Truck.client)
---------------------------------------------------------------------------
local function Pose(path: TruckPath.Path, distance: number, length: number): CFrame
	local centre, look = TruckPath.Frame(path, distance, length)
	return CFrame.lookAt(centre, centre + look)
end

-- Base CFrame (road surface, front -Z) and speed of a cart at server time now.
local function CartPose(truck: Truck, cart: Cart, now: number): (CFrame, number)
	local path = truck.Route.Path
	local elapsed = (now - truck.Start) * truck.Scale
	local distance = TruckPath.CartDistance(TruckPath.DistanceAt(path, elapsed), cart.Slot, truck.Geometry)
	return Pose(path, distance, T.CartLength), TruckPath.SpeedAt(path, elapsed) * truck.Scale
end

---------------------------------------------------------------------------
-- Crates and loose carts
---------------------------------------------------------------------------
local function Join(list: { number }): string
	local out = {}
	for i, n in list do
		out[i] = tostring(n)
	end
	return table.concat(out, ",")
end

local function RollRarity(lo: number, hi: number): number
	hi = math.min(hi, Config.TopTruckRarity) -- never Midnight
	local total = 0
	for i = lo, hi do
		total += Config.Rarities[i].Weight
	end
	local pick = rng:NextNumber() * total
	for i = lo, hi do
		pick -= Config.Rarities[i].Weight
		if pick <= 0 and Config.Rarities[i].Weight > 0 then
			return i
		end
	end
	return lo
end

local function Rammer(player: Player): Player?
	return if player.Parent then player else nil
end

local function Fire(position: Vector3, velocity: Vector3, rarity: number, player: Player)
	LootEvents.SpawnLoose:Fire(position, velocity, rarity, Rammer(player), T.RammerReserve)
end

local function CrateOffsets(count: number): { number }
	return if count <= 1 then { 0 } else { -T.CartLength / 4, T.CartLength / 4 }
end

local function Paint(model: Instance, color: Color3)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part.Name == "Tint" then
			part.Color = color
		end
	end
end

-- Shows a hidden art part (lamp twin, damage) at its ShowTransparency, or hides it.
local function Show(part: BasePart, on: boolean)
	part.Transparency = if on then tonumber(part:GetAttribute("ShowTransparency")) or 0 else 1
end

-- CrateCart's PaintSchemes "r,g,b;...": one scheme per slot (Truck.client picks the same).
local function PaintCart(model: Instance, slot: number)
	local text = model:GetAttribute("PaintSchemes")
	if type(text) ~= "string" then
		return
	end
	local schemes = string.split(text, ";")
	local r, g, b = string.match(schemes[(slot - 1) % #schemes + 1], "(%d+),%s*(%d+),%s*(%d+)")
	if not (r and g and b) then
		return
	end
	local color = Color3.fromRGB(tonumber(r) :: number, tonumber(g) :: number, tonumber(b) :: number)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part:GetAttribute("Paint") then
			part.Color = color
		end
	end
end

local function WeldAll(model: Instance, root: BasePart)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part ~= root then
			part.Anchored = false
			part.CanCollide = false
			part.CanTouch = false
			part.CanQuery = false
			part.Massless = true
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = root
			weld.Part1 = part
			weld.Parent = part
		end
	end
end

local function Block(name: string, size: Vector3, cframe: CFrame, color: Color3, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

-- An unhooked cart: one box collider (the assembly root) with the art welded on. Its crates
-- show CartCrate's Cracks and Splinters (they have just been through a crash).
local function MakeLoose(base: CFrame, velocity: Vector3, crates: { number }, player: Player, slot: number)
	local model = Instance.new("Model")
	model.Name = "LooseCart"
	local root = Block("Root", Vector3.new(T.CartWidth, BOX_HEIGHT, T.CartLength), base * CFrame.new(0, BOX_HEIGHT / 2 + 0.2, 0), Config.Palette.Orange, model)
	root.CustomPhysicalProperties = PhysicalProperties.new(T.CartDensity, T.CartFriction, T.CartElasticity, 100, 100) -- heavy weights: these win over the road's
	root.CanTouch = false
	local padTop = base * CFrame.new(0, BOX_HEIGHT, 0)
	local art = Assets.Place("CrateCart", base, model)
	if art then
		root.Transparency = 1
		PaintCart(art, slot)
		local pad = art:FindFirstChild("CratePad", true)
		if pad and pad:IsA("BasePart") then
			padTop = pad.CFrame * CFrame.new(0, pad.Size.Y / 2, 0)
		end
	else
		for _, side in { -1, 1 } do
			for _, z in { -T.CartLength / 3, T.CartLength / 3 } do
				local wheel = Block("Wheel", Vector3.new(0.8, 2, 2), base * CFrame.new(side * T.CartWidth / 2, 1, z), Config.Palette.Dark, model)
				wheel.Shape = Enum.PartType.Cylinder
			end
		end
	end
	local crateArt = {}
	for i, rarity in crates do
		local at = padTop * CFrame.new(0, 0, CrateOffsets(#crates)[i])
		local color = Config.Rarities[rarity].Color
		local crate: Instance? = Assets.Place("CartCrate", at, model)
		if crate then
			Paint(crate, color)
			for _, part in crate:GetDescendants() do
				if part:IsA("BasePart") and (part.Name == "Cracks" or part.Name == "Splinters") then
					Show(part, true)
				end
			end
		else
			crate = Block("Crate", Vector3.new(3, 3, 3), at * CFrame.new(0, 1.5, 0), color, model)
		end
		table.insert(crateArt, crate :: Instance)
	end
	WeldAll(model, root)
	model.PrimaryPart = root
	model.Parent = looseFolder
	pcall(function()
		root:SetNetworkOwner(nil)
	end)
	root.AssemblyLinearVelocity = velocity
	local now = os.clock()
	return {
		Model = model,
		Root = root,
		CrateArt = crateArt,
		Crates = crates,
		Rammer = player,
		Born = now,
		Rolling = 0,
		Still = 0,
		LastVel = velocity,
		NextSpill = now + T.SpillCooldown,
		NextWaterCheck = now,
		Floating = false,
	} :: Loose
end

local function Spill(loose: Loose, velocity: Vector3)
	local rarity = table.remove(loose.Crates)
	local art = table.remove(loose.CrateArt)
	if art then
		art:Destroy()
	end
	if rarity then
		local side = Vector3.new(rng:NextNumber(-1, 1), 0, rng:NextNumber(-1, 1)) * 6
		Fire(loose.Root.Position + Vector3.new(0, BOX_HEIGHT, 0), velocity * 0.5 + Vector3.new(0, 15, 0) + side, rarity, loose.Rammer)
	end
end

local function InWater(position: Vector3): boolean
	local region = Region3.new(position - Vector3.new(2, 3, 2), position + Vector3.new(2, 1, 2)):ExpandToGrid(4)
	local ok, materials = pcall(function()
		return (workspace.Terrain:ReadVoxels(region, 4))
	end)
	if not ok then
		return false
	end
	-- ReadVoxels' array also carries a Size field (a Vector3), so walk it by index only.
	local grid = materials :: any
	for x = 1, #grid do
		for y = 1, #grid[x] do
			for z = 1, #grid[x][y] do
				if grid[x][y][z] == Enum.Material.Water then
					return true
				end
			end
		end
	end
	return false
end

local function Flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local loose: { Loose } = {}

local function StepLoose(dt: number)
	local now = os.clock()
	local floor = workspace.FallenPartsDestroyHeight + 50
	for i = #loose, 1, -1 do
		local cart = loose[i]
		local root = cart.Root
		if not (root.Parent and cart.Model.Parent) then
			table.remove(loose, i)
			continue
		end
		local position = root.Position
		local velocity = root.AssemblyLinearVelocity
		if now >= cart.NextWaterCheck then
			cart.NextWaterCheck = now + WATER_CHECK
			cart.Floating = InWater(position)
		end
		local atRiverEnd = false
		if cart.Floating and #river >= 2 then
			-- drift toward the next river point downstream of the nearest one
			local nearest, best = 1, math.huge
			for r, point in river do
				local d = (Flat(point - position)).Magnitude
				if d < best then
					nearest, best = r, d
				end
			end
			atRiverEnd = (Flat(river[#river] - position)).Magnitude < T.RiverEndRadius
			local toward = Flat(river[math.min(#river, nearest + 1)] - position)
			if toward.Magnitude > 1e-3 then
				local target = toward.Unit * T.RiverDrift
				local blend = math.min(1, DRIFT_RATE * dt)
				local flat = Flat(velocity):Lerp(target, blend)
				root.AssemblyLinearVelocity = Vector3.new(flat.X, velocity.Y, flat.Z)
			end
		elseif not cart.Floating then
			cart.Rolling += dt
			for _, gap in gaps do
				local offset = gap.Position - position
				local flat = Flat(offset)
				if flat.Magnitude < T.GapPullRadius and math.abs(offset.Y) < 8 and flat.Magnitude > 1e-3 then
					root.AssemblyLinearVelocity = velocity + flat.Unit * T.GapPull * dt
					break
				end
			end
		end
		if (velocity - cart.LastVel).Magnitude > T.SpillBump and now >= cart.NextSpill and #cart.Crates > 0 then
			cart.NextSpill = now + T.SpillCooldown
			Spill(cart, cart.LastVel)
		end
		cart.LastVel = velocity
		cart.Still = if velocity.Magnitude < T.StoppedSpeed and not cart.Floating then cart.Still + dt else 0

		local settled = cart.Rolling >= T.SettleSeconds or cart.Still >= T.StoppedSeconds or atRiverEnd
		local timedOut = now - cart.Born >= T.MaxLooseSeconds
		local offMap = position.Y < floor or (Flat(position - depot)).Magnitude > T.LeaveMapStuds
		if offMap or settled or timedOut then
			if not offMap then
				while #cart.Crates > 0 do -- its last crates stay where it stopped
					Spill(cart, Vector3.zero)
				end
			end
			cart.Model:Destroy() -- back to the depot
			table.remove(loose, i)
		end
	end
end

---------------------------------------------------------------------------
-- Trucks
---------------------------------------------------------------------------
local trucks: { Truck } = {}
local seenTruck: { [Player]: boolean } = {}
local nextId = 0

-- Summit depot gate: the hill's static DepotGate model (Hill.Depot.DepotGate), if placed. Its
-- RollerDoor rolls up (JointAxis * JointMax, in its Root space) before a truck leaves and back
-- down once that truck's last cart is out; LampRed_On shows while shut, LampGreen_On while open.
type Door = { Part: BasePart, Shut: CFrame, Open: CFrame, Red: { BasePart }, Green: { BasePart } }
local door: Door? = nil
local doorFor: Truck? = nil -- the truck the open door waits on

local function SetDoor(open: boolean)
	local found = door
	if not found then
		return
	end
	local goal = if open then found.Open else found.Shut
	-- ponytail: one anchored part tweened on the server (choppy at network rate); move it to the client if it shows
	TweenService:Create(found.Part, TweenInfo.new(T.DoorSeconds, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), { CFrame = goal }):Play()
	for _, lamp in found.Red do
		Show(lamp, not open)
	end
	for _, lamp in found.Green do
		Show(lamp, open)
	end
end

local function FindDoor()
	local depotFolder = hill and hill:FindFirstChild("Depot")
	local gate = depotFolder and depotFolder:WaitForChild("DepotGate", T.GateWait)
	local roller = gate and gate:FindFirstChild("RollerDoor", true)
	if not (gate and roller and roller:IsA("BasePart")) then
		return
	end
	local axis, travel = roller:GetAttribute("JointAxis"), roller:GetAttribute("JointMax")
	if typeof(axis) ~= "Vector3" or type(travel) ~= "number" then
		return
	end
	local found: Door = { Part = roller, Shut = roller.CFrame, Open = roller.CFrame + roller:GetPivot():VectorToWorldSpace(axis) * travel, Red = {}, Green = {} }
	for _, part in gate:GetDescendants() do
		if part:IsA("BasePart") and part.Name == "LampRed_On" then
			table.insert(found.Red, part)
		elseif part:IsA("BasePart") and part.Name == "LampGreen_On" then
			table.insert(found.Green, part)
		end
	end
	door = found
	SetDoor(false)
end

local function GarageValue(): number
	local total = 0
	for _, garage in Garages.List do
		if garage.Owner then
			total += garage.Income
		end
	end
	return total
end

local function TierFor(value: number): Tier
	local tier = T.Tiers[1]
	for _, row in T.Tiers do
		if value >= row.From then
			tier = row
		end
	end
	return tier
end

local function IsNew(player: Player): boolean
	if seenTruck[player] then
		return false
	end
	local garage = Garages.Of(player)
	return garage ~= nil and garage.Level == 0 and #Garages.GetLot(player) == 0
end

local function SpawnTruck(): boolean -- returns so pcall has an error slot that type-checks
	local route = routes[rng:NextInteger(1, #routes)]
	local tier = TierFor(GarageValue())
	local easy = false
	for _, player in Players:GetPlayers() do
		easy = easy or IsNew(player)
		seenTruck[player] = true
	end
	nextId += 1
	local folder = Instance.new("Folder")
	folder.Name = "Truck" .. nextId
	local truck: Truck = {
		Folder = folder,
		Route = route,
		Start = workspace:GetServerTimeNow(),
		Scale = if easy then T.EasySpeedScale else 1,
		Tier = tier,
		Easy = easy,
		Geometry = { TruckLength = tier.Length, CartLength = T.CartLength, CartGap = T.CartGap },
		Carts = {},
		Unhooked = {},
	}
	folder:SetAttribute("Route", route.Name)
	folder:SetAttribute("Start", truck.Start)
	folder:SetAttribute("Scale", truck.Scale)
	folder:SetAttribute("Tier", table.find(T.Tiers, tier))
	folder:SetAttribute("Model", tier.Model)
	folder:SetAttribute("Length", tier.Length)
	folder:SetAttribute("Easy", easy)
	folder:SetAttribute("Carts", tier.Carts)
	for slot = 1, tier.Carts do
		local crates = {}
		for c = 1, tier.Crates do
			crates[c] = RollRarity(tier.MinRarity, tier.MaxRarity)
		end
		local cartFolder = Instance.new("Folder")
		cartFolder.Name = "Cart" .. slot
		cartFolder:SetAttribute("Slot", slot)
		cartFolder:SetAttribute("Attached", true)
		cartFolder:SetAttribute("Crates", Join(crates))
		cartFolder.Parent = folder
		table.insert(truck.Carts, { Slot = slot, Folder = cartFolder, Crates = crates, Attached = true, LastHit = {} })
	end
	folder.Parent = trucksFolder
	table.insert(trucks, truck)
	doorFor = truck
	return true
end

local function Tip(cart: Cart, base: CFrame, speed: number, player: Player, push: Vector3)
	local rarity = table.remove(cart.Crates)
	if not rarity then
		return
	end
	cart.Folder:SetAttribute("Crates", Join(cart.Crates))
	local right = Flat(base.RightVector)
	right = if right.Magnitude > 1e-3 then right.Unit else Vector3.xAxis
	local side = if right:Dot(push) >= 0 then right else -right -- away from the rammer
	local velocity = side * T.TipSideSpeed + Vector3.new(0, T.TipUpSpeed, 0) + base.LookVector * speed * T.TipForwardShare
	Fire((base * CFrame.new(0, BOX_HEIGHT + 1.5, 0)).Position, velocity, rarity, player)
end

local function Unhook(truck: Truck, cart: Cart, base: CFrame, speed: number, player: Player)
	truck.Unhooked[player.UserId] = true
	cart.Attached = false
	cart.Folder:SetAttribute("Attached", false)
	local crates = cart.Crates
	cart.Crates = {}
	table.insert(loose, MakeLoose(base, base.LookVector * speed, crates, player, cart.Slot))
end

---------------------------------------------------------------------------
-- Ram detection
---------------------------------------------------------------------------
local history: { [Player]: { Sample } } = {}

-- Speed toward dir: the lower of the peak replicated velocity and the observed movement.
local function Approach(samples: { Sample }, dir: Vector3): number
	local first, last = samples[1], samples[#samples]
	local span = last.t - first.t
	if span < 0.05 then
		return 0
	end
	local observed = (last.p - first.p) / span
	local peak = 0
	for _, sample in samples do
		peak = math.max(peak, sample.v:Dot(dir))
	end
	return math.max(0, math.min(peak, observed:Dot(dir)))
end

-- Footprint overlap of two boxes (separating axes on X/Z; heights compared directly).
local function Overlap(a: CFrame, sizeA: Vector3, b: CFrame, sizeB: Vector3, margin: number): boolean
	local d = b.Position - a.Position
	if math.abs(d.Y) > (sizeA.Y + sizeB.Y) / 2 + margin then
		return false
	end
	local ar, al, br, bl = a.RightVector, a.LookVector, b.RightVector, b.LookVector
	for _, axis in { ar, al, br, bl } do
		local ra = sizeA.X / 2 * math.abs(ar:Dot(axis)) + sizeA.Z / 2 * math.abs(al:Dot(axis))
		local rb = sizeB.X / 2 * math.abs(br:Dot(axis)) + sizeB.Z / 2 * math.abs(bl:Dot(axis))
		if math.abs(d:Dot(axis)) > ra + rb + margin then
			return false
		end
	end
	return true
end

local function PointToBox(point: Vector3, box: CFrame, size: Vector3): number
	local p = box:PointToObjectSpace(point)
	local half = size / 2
	local clamped = Vector3.new(math.clamp(p.X, -half.X, half.X), math.clamp(p.Y, -half.Y, half.Y), math.clamp(p.Z, -half.Z, half.Z))
	return (p - clamped).Magnitude
end

local cartSize = Vector3.new(T.CartWidth, BOX_HEIGHT, T.CartLength)

local function CheckRams(now: number, clock: number)
	for _, player in Players:GetPlayers() do
		local car = Cars.Of(player)
		local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		local driving = car and humanoid and car.Seat.Occupant == humanoid
		local samples = history[player]
		if not (car and driving) then
			history[player] = nil
			continue
		end
		local root = car.Root
		samples = samples or {}
		history[player] = samples
		table.insert(samples, { t = clock, p = root.Position, v = root.AssemblyLinearVelocity })
		while #samples > 2 and clock - samples[1].t > HISTORY_SECONDS do
			table.remove(samples, 1)
		end
		local first = samples[1]
		if clock > first.t and (root.Position - first.p).Magnitude / (clock - first.t) > T.MaxSpeedCheck then
			history[player] = nil -- teleported: no rams until the history is clean again
			continue
		end
		-- where this driver saw the carts when their car got to where the server sees it now
		local seen = now - math.clamp(player:GetNetworkPing() / 2 + T.RamRewindExtra, 0, T.RamRewindMax)
		for _, truck in trucks do
			local lastSlot = 0
			for _, cart in truck.Carts do
				if cart.Attached then
					lastSlot = cart.Slot
				end
			end
			for _, cart in truck.Carts do
				if not cart.Attached or clock - (cart.LastHit[player.UserId] or -math.huge) < T.RamCooldown then
					continue
				end
				local base, speed = CartPose(truck, cart, seen)
				local box = base * CFrame.new(0, BOX_HEIGHT / 2, 0)
				if (box.Position - root.Position).Magnitude > NEAR then
					continue
				end
				local hitchPoint = base * HITCH
				local radius = if truck.Easy and cart.Slot == lastSlot then T.EasyHitchRadius else T.HitchRadius
				local hitch = not truck.Unhooked[player.UserId] and PointToBox(hitchPoint, root.CFrame, root.Size) <= radius
				if not (hitch or Overlap(root.CFrame, root.Size, box, cartSize, T.RamMargin)) then
					continue
				end
				local push = Flat((if hitch then hitchPoint else box.Position) - root.Position)
				if push.Magnitude < 1e-3 then
					continue
				end
				push = push.Unit
				-- a cart driving away subtracts; one driving into a parked car adds nothing
				local closing = Approach(samples, push) - math.max(0, (base.LookVector * speed):Dot(push))
				if closing < T.RamMinSpeed then
					continue
				end
				cart.LastHit[player.UserId] = clock
				local nowBase = CartPose(truck, cart, now) -- loot leaves from where everyone sees the cart now
				if hitch then
					Unhook(truck, cart, nowBase, speed, player)
				else
					Tip(cart, nowBase, speed, player, push)
				end
			end
		end
	end
end

---------------------------------------------------------------------------
-- Loops
---------------------------------------------------------------------------
RunService.Heartbeat:Connect(function(dt)
	local now = workspace:GetServerTimeNow()
	local clock = os.clock()
	CheckRams(now, clock)
	StepLoose(dt)
	for i = #trucks, 1, -1 do
		local truck = trucks[i]
		local path = truck.Route.Path
		local distance = TruckPath.DistanceAt(path, (now - truck.Start) * truck.Scale)
		local lastCart = TruckPath.CartDistance(distance, #truck.Carts, truck.Geometry)
		if truck == doorFor and lastCart - T.CartLength / 2 > T.DoorClearStuds then
			doorFor = nil
			SetDoor(false) -- the whole train is out of the depot
		end
		if lastCart > path.Length + T.CartLength then
			truck.Folder:Destroy() -- the whole train has driven into the valley depot
			table.remove(trucks, i)
		end
	end
end)

Players.PlayerRemoving:Connect(function(player)
	history[player] = nil
	seenTruck[player] = nil
end)

task.spawn(FindDoor)
task.spawn(function()
	task.wait(T.FirstDelay)
	while true do
		if door then
			SetDoor(true)
			task.wait(T.DoorSeconds) -- the truck appears in the open doorway
		end
		local ok, err = pcall(SpawnTruck)
		if not ok then
			warn("[NightThief] Truck failed to spawn: " .. tostring(err))
			SetDoor(false)
		end
		task.wait(T.Interval + rng:NextNumber(-T.IntervalJitter, T.IntervalJitter))
	end
end)
