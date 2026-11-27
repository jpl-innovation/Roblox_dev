--!strict
-- Loot: everything found around town in Tow & Strip. Every pickup is decided here by a
-- 0.1 s loop that measures distances from each car's Root (never client Touched events).
--
--   Part crates   at Spawns.CrateSpot: drive within PICKUP_RANGE with rack room to load the part.
--   Roof rack     cargo rides on the car (RoofRack art on RackMount, else Car.RackAttachment). Capacity RACK_BASE + 1 per 0.1 of
--                 the bolted BodyKit multiplier over 1.0, at most RACK_MAX.
--   Ramming       Cars.Bumped: the victim's top cargo (2 above RAM_BIG_SPEED) pops out to the
--                 side as loose pickups; anyone may grab them after LOOSE_GRACE; gone after
--                 LOOSE_LIFETIME. Above SNAP_SPEED a victim's tow rope snaps. Fairness
--                 (Config.LootHill): nothing happens on a garage Apron (else within ApronRadius
--                 of a CarSpawn), to a player in the first NewPlayerShield seconds of their first ever
--                 session (PlayerData FirstPlayed), or past RamLossMax parts lost per RamLossWindow.
--   Spilled       LootEvents.SpawnLoose (Truck): a loose crate flies from a point; only the
--                 rammer may take it for reservedSeconds, then anyone.
--   Falling off   Cars.Fell: the rack cargo drops where the car last touched ground.
--   Unloading     a car within UNLOAD_RANGE of its owner's garage "CarSpawn" sends all cargo
--                 home with Garages.GiveParts (shelf first, the rest sold).
--   Scrap heaps   at Spawns.HeapSpot: drive through faster than HEAP_MIN_SPEED for Scraps.
--   Balloon drop  a junk balloon every BalloonMin-Max seconds drifts over the hill and cuts
--                 loose a crate (2 parts, Rare or better) over a random Spawns.DropZone. It can
--                 be caught as it comes down; if not, it rolls downhill (server physics) until
--                 it stops against something. Tagged "TrackedTarget" while falling or rolling.
--   Wrecks        at Spawns.WreckSpot: the driver hooks a tow rope, tows it home, then strips
--                 it at the garage in three goes and it is crushed for Scraps. The car's Model
--                 carries attribute TowMass (Config.LootHill.TowMassPerTier by wreck rarity)
--                 while towing.
--   Winches       NightThiefWorld.Hill.Winches.WinchN (Foot, Top, P1..PN): "Winch up" at the
--                 Foot unhooks the towed wreck and pulls it slowly to Top, where only its owner
--                 may hook it for WinchGrace seconds; then it is a free wreck.
--   Heights       spot markers with Height = "Summit" | "Valley" roll rarer | commoner crates
--                 and wrecks (Config.LootHill.HeightWeights).
--   Scrapyard     at the "ScrapyardCounter" part: the driver sells all rack cargo for Cash.
--                 LootEvents.SellCargo (Roadside's Nuts N Bolts) sells one slot's cargo the same way.
-- Leaving or losing the car drops its cargo as loose pickups and releases its tow.
--
-- Art (via Assets; each falls back to the block version when missing):
-- PartCrate (Paint band = rarity), RoofRack on the car's RackMount with CargoBoxes on Cargo1-4
-- and each box's StackTop, ScrapHeap1/2 Bit parts burst and rebuild, JunkBalloon (parts named
-- Glow flicker; the crate leaves from DropPoint), BalloonCrate (RollRadius attribute = its ball
-- collider, Lid opens on take), TowWreck1-3 on the wreck's Body collider (pieces fly off in
-- Strip order), TowHook on the car's TowHitch, WinchPost at each Foot, WinchPulley at each Top
-- (cable from its CablePoint). Crates and wrecks carry a rarity Beam. All of it is moved here
-- on the server; Loot.client draws nothing of it.
--
-- Remote contract (server -> client only; the client never sends anything):
--   ReplicatedStorage.LootEvents (RemoteEvent)
--     { Type = "Drop", Position = Vector3 }   a balloon drop is on its way to Position (ground);
--                                             also sent to players who join while one is out
--     { Type = "DropTaken" }                  the drop was taken or replaced
--   Player attributes (display only):
--     RackCargo: string      rarity indices of the rack cargo, bottom first, e.g. "3,1,2"
--     RackCapacity: number?  nil while the player has no car
--     TowTier: number?       rarity index of the wreck being towed, nil when not towing
--   ProximityPrompts tagged "LootPrompt" may carry DriverOnly = true, TowOnly = true (shown only
--   while towing) or OwnerUserId = number; Loot.client hides them locally for everyone else.
--   The server checks every trigger itself.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Parts = require(Shared:WaitForChild("Parts"))
local Assets = require(Shared:WaitForChild("Assets"))
local Cars = require(script.Parent.Cars) -- requires AssetLoader first
local Garages = require(script.Parent.Garages)
local PlayerData = require(script.Parent.PlayerData)
local LootEvents = require(script.Parent.LootEvents)

-- Tunables (studs, seconds, studs/s)
local TICK = 0.1
local MAX_PLAUSIBLE_SPEED = 250 -- studs/s; faster than this between ticks counts as a teleport
local TELEPORT_PENALTY = 3 -- seconds without pickups after a suspected teleport
local MARKER_WAIT = 30 -- seconds to wait for Main's markers before skipping a feature
local HEIGHT_LIMIT = 10 -- vertical gap above which nothing is "near"
local PROMPT_SLACK = 4 -- extra range the server allows over a prompt's range (lag)
local ACTION_COOLDOWN = 1 -- seconds between one player's hook or sell presses

local PICKUP_RANGE = 7 -- crates and loose cargo
local CRATE_RESPAWN_MIN, CRATE_RESPAWN_MAX = 20, 40
local RACK_BASE, RACK_MAX = 3, 8
local RACK_BOX = Vector3.new(1.5, 1.1, 1.5)
local LOOSE_BOX = Vector3.new(2, 2, 2)
local RAM_BIG_SPEED = 45 -- closing speed that knocks 2 parts off instead of 1
local LOOSE_GRACE = 1
local LOOSE_LIFETIME = 60
local UNLOAD_RANGE = 14

local HEAP_RANGE = 7
local HEAP_MIN_SPEED = 15
local HEAP_SCRAPS_MIN, HEAP_SCRAPS_MAX = 6, 12
local HEAP_REBUILD = 45
local HEAP_BITS = 7

local DROP_PARTS = 2
local DROP_LOWEST_RARITY = 3 -- Rare

local HOOK_RANGE = 22 -- car Root to wreck Root, centre to centre (about 12 studs bumper gap)
local ROPE_LENGTH = 10
local ROPE_SLACK = 10 -- rope released when the ends are this far past its length
local SNAP_SPEED = 35 -- closing speed of a ram that snaps the victim's tow rope
local DELIVER_RANGE = 20
local WRECK_RESPAWN = 60
local WRECK_ABANDON = 90
local WRECK_SETTLE = 3 -- seconds a dropped wreck rolls before it is anchored again
local WRECK_DENSITY = 0.3 -- light enough to tow
local WRECK_FRICTION = 0.05
local WRECK_ROOT_HEIGHT = 1.2 -- ground to wreck body centre
-- From the garage CarSpawn, in its space (-Z = toward the street, +X = open ground side;
-- the bay wall is about +8): on the apron in front of the bay, clear of the car's way out.
local WRECK_PARK_OFFSET = Vector3.new(9, 0, -14)
local STRIP_RANGE = 10
local STRIP_HOLD = 1.5
local CRUSH_SCRAPS_PER_TIER = 3

local SELL_RANGE = 15
local PROMPT_TAG = "LootPrompt"

local STRIPS = {
	{ Action = "Strip wheels", Slots = { "Tyres", "Suspension" }, Section = "Wheels", Offset = Vector3.new(3.8, 0, 2), Key = Enum.KeyCode.R, Pad = Enum.KeyCode.ButtonX },
	{ Action = "Strip engine bay", Slots = { "Engine", "Turbo", "FuelTank" }, Section = "EngineBay", Offset = Vector3.new(0, 1.5, -5.5), Key = Enum.KeyCode.F, Pad = Enum.KeyCode.ButtonY },
	{ Action = "Strip interior", Slots = { "Armour", "Headlights", "BodyKit" }, Section = "Interior", Offset = Vector3.new(0, 2.5, 1.5), Key = Enum.KeyCode.G, Pad = Enum.KeyCode.ButtonL1 },
}

type CarPart = Parts.Part
type Car = Cars.Car
type Garage = Garages.Garage
-- reservedFor may take it alone until reservedUntil (truck spills), then anyone.
type Loose = { part: CarPart, box: BasePart, readyAt: number, goneAt: number, reservedFor: Player?, reservedUntil: number }
type Crate = { base: CFrame, height: string?, part: CarPart?, pieces: { Instance }, readyAt: number }
type Heap = { center: Vector3, bits: { BasePart }, homes: { CFrame }, shows: { number }, broken: boolean, readyAt: number }
type Spot = { base: CFrame, height: string?, wreck: Wreck?, readyAt: number }
type Wreck = {
	model: Model,
	root: BasePart,
	front: Attachment,
	tier: number,
	spot: Spot,
	state: string, -- "Spot" | "Towed" | "Loose" | "Winched" | "Delivered"
	tower: Player?,
	owner: Player?, -- set on delivery
	rope: RopeConstraint?,
	hitch: Attachment?, -- the rope's car end, on the car's Root
	hook: Model?, -- TowHook art on the car while towing
	carModel: Model?, -- the towing car's Model (carries TowMass)
	prompt: ProximityPrompt?,
	beam: Beam?,
	looseSince: number,
	reservedFor: Player?, -- after a winch: only this player may hook it until reservedUntil
	reservedUntil: number,
	sections: { [string]: { BasePart } },
}
-- body: the crate's ball collider once cut loose; beam: Terrain attachments of its rarity beam.
type Drop = { crate: Model?, body: BasePart?, beam: { Attachment }, parts: { CarPart }, position: Vector3 }
type Winch = { folder: Instance, foot: BasePart, top: BasePart, cable: Vector3, busy: Wreck? }

local palette = Config.Palette
local ART = Config.LootArt
local HILL = Config.LootHill
local topRarity = Config.TopTruckRarity -- never Weight-0 rarities
local rng = Random.new()

local lootFolder = Instance.new("Folder")
lootFolder.Name = "NightThiefLoot"
lootFolder.Parent = workspace

local events = Instance.new("RemoteEvent")
events.Name = "LootEvents"
events.Parent = ReplicatedStorage

local groundParams = RaycastParams.new()
groundParams.FilterType = Enum.RaycastFilterType.Exclude
groundParams.RespectCanCollide = true
groundParams.FilterDescendantsInstances = { workspace:WaitForChild("NightThiefCars"), lootFolder }

local liveCars: { [Player]: Car } = {}
local lastSeen: { [Player]: { position: Vector3, time: number } } = {}
local suspectUntil: { [Player]: number } = {}
local cargo: { [Player]: { CarPart } } = {}
local rackBoxes: { [Player]: { Instance } } = {}
local loose: { Loose } = {}
local crates: { Crate } = {}
local heaps: { Heap } = {}
local spots: { Spot } = {}
local towing: { [Player]: Wreck } = {}
local parked: { [Garage]: Wreck } = {}
local drop: Drop? = nil
local lastAction: { [Player]: number } = {}
local toastAt: { [Player]: { [string]: number } } = {}
local ramLosses: { [Player]: { number } } = {} -- times of parts lost to rams
local pendingSpill: { [Player]: { list: { CarPart }, from: CFrame } } = {} -- cargo of a lost car, waiting for Cars.Fell

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
-- Anchored, non-colliding, unqueryable: cars' ride-height raycasts never see loot.
-- (Wreck bodies turn CanCollide back on, which makes them queryable again.)
local function Block(name: string, size: Vector3, cframe: CFrame, color: Color3, material: Enum.Material?): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = material or Enum.Material.SmoothPlastic
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	return part
end

local function Weld(root: BasePart, part: BasePart)
	part.Anchored = false
	part.Massless = true
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = root
	weld.Part1 = part
	weld.Parent = part
end

local function Tween(instance: Instance, seconds: number, goal: { [string]: any }, style: Enum.EasingStyle?)
	TweenService:Create(instance, TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out), goal):Play()
end

-- Ground point at a marker part (Main puts its Position on the surface), facing its flattened LookVector.
local function Base(marker: BasePart): CFrame
	local position = marker.Position
	local look = marker.CFrame.LookVector * Vector3.new(1, 0, 1)
	if look.Magnitude < 1e-3 then
		return CFrame.new(position)
	end
	return CFrame.lookAt(position, position + look)
end

local function Ground(at: Vector3): Vector3
	local hit = workspace:Raycast(at + Vector3.new(0, 8, 0), Vector3.new(0, -40, 0), groundParams)
	return if hit then hit.Position else at
end

local function Within(a: Vector3, b: Vector3, range: number): boolean
	local d = a - b
	return math.abs(d.Y) <= HEIGHT_LIMIT and d.X * d.X + d.Z * d.Z <= range * range
end

-- Rarity by Config.Rarities Weight between lo and hi, times the spot height's
-- Config.LootHill.HeightWeights (none or an unknown height: the plain weights).
local function RollRarity(lo: number, hi: number, height: string?): number
	local scale: { number } = if height then HILL.HeightWeights[height] or {} else {}
	local function weight(i: number): number
		return Config.Rarities[i].Weight * (scale[i] or 1)
	end
	local total = 0
	for i = lo, hi do
		total += weight(i)
	end
	local pick = rng:NextNumber() * total
	for i = lo, hi do
		pick -= weight(i)
		if pick < 0 then
			return i
		end
	end
	return hi
end

local function NewLoot(lowest: number, height: string?): CarPart
	return PlayerData.NewPart(Config.Slots[rng:NextInteger(1, #Config.Slots)], RollRarity(lowest, topRarity, height))
end

local function HeightOf(marker: BasePart): string?
	local height = marker:GetAttribute("Height")
	return if type(height) == "string" then height else nil
end

-- A tall glowing Beam straight up from host (cheap: no part, no physics, no shadow).
local function RarityBeam(host: BasePart | Terrain, color: Color3, at: Vector3): (Beam, Attachment, Attachment)
	local bottom = Instance.new("Attachment")
	bottom.Name = "BeamBottom"
	bottom.Position = at
	bottom.Parent = host
	local top = Instance.new("Attachment")
	top.Name = "BeamTop"
	top.Position = at + Vector3.new(0, HILL.BeamHeight, 0)
	top.Parent = host
	local beam = Instance.new("Beam")
	beam.Attachment0 = bottom
	beam.Attachment1 = top
	beam.Color = ColorSequence.new(color)
	beam.Transparency = NumberSequence.new(HILL.BeamTransparency, 1)
	beam.LightEmission = 1
	beam.LightInfluence = 0
	beam.Width0 = HILL.BeamWidth
	beam.Width1 = HILL.BeamWidth
	beam.FaceCamera = true
	beam.Segments = 1
	beam.Parent = bottom
	return beam, bottom, top
end

local function Describe(part: CarPart): string
	return Config.Rarities[part.Rarity].Name .. " " .. part.Slot
end

local function Toast(player: Player, text: string, cooldown: number?)
	if cooldown then
		local times = toastAt[player] or {}
		toastAt[player] = times
		local now = os.clock()
		if now - (times[text] or -math.huge) < cooldown then
			return
		end
		times[text] = now
	end
	Garages.Notify(player, text)
end

local function OnCooldown(player: Player): boolean
	local now = os.clock()
	if now - (lastAction[player] or -math.huge) < ACTION_COOLDOWN then
		return true
	end
	lastAction[player] = now
	return false
end

-- The player's car, only while they sit alive in its driver seat.
local function DrivenBy(player: Player): Car?
	local car = Cars.Of(player)
	local occupant = car and car.Seat.Occupant
	if car and occupant and occupant.Parent == player.Character and occupant.Health > 0 then
		return car
	end
	return nil
end

local function HomeOf(player: Player): BasePart?
	local garage = Garages.Of(player)
	local marker = garage and garage.Folder:FindFirstChild("CarSpawn")
	return if marker and marker:IsA("BasePart") then marker else nil
end

-- On any garage's Apron part (NightThiefWorld.Garage<N>.Apron, as a box), or without one,
-- within ApronRadius of that garage's CarSpawn. Looked up each time: rams are rare.
local function OnApron(position: Vector3): boolean
	local world = workspace:FindFirstChild("NightThiefWorld")
	if not world then
		return false
	end
	for _, folder in world:GetChildren() do
		if not string.match(folder.Name, "^Garage%d+$") then
			continue
		end
		local apron = folder:FindFirstChild("Apron")
		if apron and apron:IsA("BasePart") then
			local p = apron.CFrame:PointToObjectSpace(position)
			if math.abs(p.X) <= apron.Size.X / 2 and math.abs(p.Z) <= apron.Size.Z / 2 and math.abs(p.Y) <= HEIGHT_LIMIT then
				return true
			end
		else
			local spawn = folder:FindFirstChild("CarSpawn")
			if spawn and spawn:IsA("BasePart") and Within(position, spawn.Position, HILL.ApronRadius) then
				return true
			end
		end
	end
	return false
end

local function Prompt(parent: Instance, action: string, object: string, range: number, key: Enum.KeyCode, pad: Enum.KeyCode): ProximityPrompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = action
	prompt.ObjectText = object
	prompt.MaxActivationDistance = range
	prompt.RequiresLineOfSight = false
	-- Not E, and always shown, so the car's own "Get in" prompt never hides it.
	prompt.Exclusivity = Enum.ProximityPromptExclusivity.AlwaysShow
	prompt.KeyboardKeyCode = key
	prompt.GamepadKeyCode = pad
	CollectionService:AddTag(prompt, PROMPT_TAG) -- before parenting: Main's prompt tidy checks the tag
	prompt.Parent = parent
	return prompt
end

-- A few bits that fly out and fade: the strip effect.
local function Burst(at: Vector3, color: Color3)
	for i = 1, 6 do
		local bit = Block("Bit", Vector3.one * 0.6, CFrame.new(at), if i % 2 == 0 then color else palette.Dark)
		bit.Parent = lootFolder
		local out = CFrame.Angles(0, i / 6 * 2 * math.pi, 0).LookVector
		Tween(bit, 0.5, { CFrame = CFrame.new(at + out * 5 + Vector3.new(0, 3, 0)), Transparency = 1 })
		task.delay(0.6, bit.Destroy, bit)
	end
end

---------------------------------------------------------------------------
-- Artist models (visual only; markers are invisible Parts named as in PARTS.md)
---------------------------------------------------------------------------
-- Places an art model that never collides, touches or blocks a raycast (Finish leaves its
-- Collider boxes solid). With weldTo, every part is welded to it, unanchored and massless.
local function Art(name: string, at: CFrame, parent: Instance, weldTo: BasePart?): Model?
	local model = Assets.Place(name, at, parent)
	if model then
		for _, part in model:GetDescendants() do
			if part:IsA("BasePart") then
				part.CanCollide = false
				part.CanTouch = false
				part.CanQuery = false
				part.CastShadow = false
				if weldTo then
					Weld(weldTo, part)
				end
			end
		end
	end
	return model
end

local function Marker(model: Instance?, name: string): BasePart?
	local marker = model and model:FindFirstChild(name, true)
	return if marker and marker:IsA("BasePart") then marker else nil
end

local function Paint(model: Instance, color: Color3)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part:GetAttribute("Paint") then
			part.Color = color
		end
	end
end

-- Moves a jointed part of an anchored art model, and the parts that follow it, `by` degrees
-- (hinge) or studs (slide). Finish puts each one's pivot on the joint (Root's orientation)
-- and writes JointKind / JointAxis in that space, so a step is a turn about its own pivot.
local function Nudge(model: Model, host: string, by: number)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and (part.Name == host or part:GetAttribute("Follows") == host) then
			local axis = part:GetAttribute("JointAxis")
			if typeof(axis) == "Vector3" then
				local step = if part:GetAttribute("JointKind") == "slide" then CFrame.new(axis * by) else CFrame.fromAxisAngle(axis, math.rad(by))
				part:PivotTo(part:GetPivot() * step)
			end
		end
	end
end

-- Swings a joint from rest to its JointMax over `seconds` (back to rest with close).
local function Swing(model: Model, host: string, seconds: number, close: boolean?)
	local part = model:FindFirstChild(host, true)
	local travel = part and part:GetAttribute("JointMax")
	if type(travel) ~= "number" then
		return
	end
	local total = if close then -travel else travel
	task.spawn(function()
		local start, done = os.clock(), 0
		while model.Parent do
			local share = math.min((os.clock() - start) / seconds, 1)
			Nudge(model, host, total * share - done)
			done = total * share
			if share >= 1 then
				break
			end
			RunService.Heartbeat:Wait()
		end
	end)
end

-- Taken loot: an art crate swings its Lid open first; blocks just go after the same pause.
local function OpenAndRemove(item: Instance)
	if item:IsA("Model") then
		Swing(item, "Lid", ART.LidSeconds)
	end
	task.delay(ART.LidSeconds + 0.2, item.Destroy, item)
end

-- A stripped wreck piece comes off and flies away, spinning and fading.
local function FlyOff(part: BasePart, from: Vector3)
	part.Anchored = true
	for _, weld in part:GetChildren() do
		if weld:IsA("WeldConstraint") then
			weld:Destroy()
		end
	end
	local out = (part.Position - from) * Vector3.new(1, 0, 1)
	out = if out.Magnitude > 0.1 then out.Unit else Vector3.xAxis
	local spin = CFrame.Angles(rng:NextNumber(-2, 2), rng:NextNumber(-2, 2), rng:NextNumber(-2, 2))
	local goal = (part.CFrame + out * rng:NextNumber(5, 8) + Vector3.new(0, rng:NextNumber(4, 6), 0)) * spin
	Tween(part, ART.PieceFlySeconds, { CFrame = goal, Transparency = 1 })
end

---------------------------------------------------------------------------
-- Roof rack
---------------------------------------------------------------------------
local function Capacity(player: Player): number
	local kit = Garages.GetSlots(player).BodyKit
	local extra = if kit then math.floor((Parts.Multiplier(kit) - 1) * 10 + 1e-6) else 0
	return math.min(RACK_BASE + extra, RACK_MAX)
end

local function Room(player: Player): number
	return Capacity(player) - #(cargo[player] or {})
end

-- Redraws the boxes on the roof (2 x 2 per layer) and the HUD attributes. The RoofRack art
-- goes on the car art's RackMount once; CargoBoxes sit on its Cargo1-4, each higher layer
-- on the StackTop of the box below. Without those, block boxes sit on the roof.
local function DrawRack(player: Player)
	local old: { Instance } = rackBoxes[player] or {}
	for _, box in old do
		box:Destroy()
	end
	local boxes: { Instance } = {}
	rackBoxes[player] = boxes
	local list: { CarPart } = cargo[player] or {}
	local car = Cars.Of(player)
	if car then
		local mount = Marker(car.Model, "RackMount")
		local rack: Model? = nil
		local existing = car.Model:FindFirstChild("RoofRack")
		if existing and existing:IsA("Model") then
			rack = existing
		elseif mount then
			rack = Art("RoofRack", mount.CFrame, car.Model, mount)
		end
		local deck = Marker(rack, "RackTop") or mount
		local top = if deck then deck.CFrame else car.RackAttachment.WorldCFrame
		for i, part in list do
			local color = Config.Rarities[part.Rarity].Color
			local spot = if i > 4 then Marker(boxes[i - 4], "StackTop") else Marker(rack, "Cargo" .. i)
			local box: Instance? = if spot and mount then Art("CargoBox", spot.CFrame, car.Model, mount) else nil
			if box then
				Paint(box, color)
			else
				local k = i - 1
				local offset = CFrame.new((k % 2 - 0.5) * 1.7, RACK_BOX.Y / 2 + k // 4 * (RACK_BOX.Y + 0.05), ((k // 2) % 2 - 0.5) * 1.7)
				local block = Block("Cargo", RACK_BOX, top * offset, color)
				Weld(car.Root, block)
				block.Parent = car.Model
				box = block
			end
			table.insert(boxes, box :: Instance)
		end
	end
	player:SetAttribute("RackCapacity", if car then Capacity(player) else nil)
	local rarities = {}
	for i, part in list do
		rarities[i] = tostring(part.Rarity)
	end
	player:SetAttribute("RackCargo", table.concat(rarities, ","))
end

local function AddCargo(player: Player, part: CarPart): boolean
	local list = cargo[player]
	if not list or Room(player) <= 0 then
		return false
	end
	table.insert(list, part)
	DrawRack(player)
	return true
end

-- Parts pop out to both sides of `from` (spread studs, default 6, plus 1 per part) and become
-- loose pickups.
local function Scatter(list: { CarPart }, from: CFrame, spread: number?)
	local now = os.clock()
	for i, part in list do
		local side = if i % 2 == 0 then 1 else -1
		local spot = Ground(from.Position + from.RightVector * side * ((spread or 6) + i) + from.LookVector * rng:NextNumber(-3, 3))
		local box = Block("LooseCargo", LOOSE_BOX, from + Vector3.new(0, 4, 0), Config.Rarities[part.Rarity].Color)
		box.Parent = lootFolder
		Tween(box, 0.45, { CFrame = CFrame.new(spot + Vector3.new(0, LOOSE_BOX.Y / 2, 0)) * CFrame.Angles(0, rng:NextNumber(0, math.pi), 0) })
		local item: Loose = { part = part, box = box, readyAt = now + LOOSE_GRACE, goneAt = now + LOOSE_LIFETIME, reservedFor = nil, reservedUntil = 0 }
		table.insert(loose, item)
	end
end

-- A loose box thrown from where it is at velocity: follows its arc (gravity) until the arc
-- meets the ground, then sits on it.
local function Fly(box: BasePart, velocity: Vector3)
	task.spawn(function()
		local at, v = box.Position, velocity
		local gravity = Vector3.new(0, -workspace.Gravity, 0)
		local start = os.clock()
		while box.Parent and os.clock() - start < HILL.FlyMaxSeconds do
			local dt = RunService.Heartbeat:Wait()
			local step = v * dt + gravity * (dt * dt / 2)
			-- Only a falling box lands (one thrown up off a cart bed must not stop on frame one).
			local hit = if step.Y < 0 then workspace:Raycast(at, step - Vector3.new(0, LOOSE_BOX.Y / 2, 0), groundParams) else nil
			if hit then
				box.CFrame = CFrame.new(hit.Position + Vector3.new(0, LOOSE_BOX.Y / 2, 0))
				return
			end
			at += step
			v += gravity * dt
			box.CFrame = CFrame.new(at)
		end
		if box.Parent then
			box.CFrame = CFrame.new(Ground(at) + Vector3.new(0, LOOSE_BOX.Y / 2, 0))
		end
	end)
end

-- Truck spills (Truck.server): a loose part crate of `rarity`; only `rammer` may take it for
-- reservedSeconds. Values come from server code but are still checked.
LootEvents.SpawnLoose.Event:Connect(function(position: any, velocity: any, rarity: any, rammer: any, reservedSeconds: any)
	if typeof(position) ~= "Vector3" then
		return
	end
	local tier = math.clamp(math.floor(tonumber(rarity) or 1), 1, topRarity) -- never Midnight
	local part = PlayerData.NewPart(Config.Slots[rng:NextInteger(1, #Config.Slots)], tier)
	local now = os.clock()
	local box = Block("LooseCargo", LOOSE_BOX, CFrame.new(position), Config.Rarities[tier].Color)
	box.Parent = lootFolder
	local reserved = if typeof(rammer) == "Instance" and rammer:IsA("Player") then rammer else nil
	local item: Loose = {
		part = part,
		box = box,
		readyAt = now + LOOSE_GRACE,
		goneAt = now + LOOSE_LIFETIME,
		reservedFor = reserved,
		reservedUntil = now + math.max(tonumber(reservedSeconds) or 0, 0),
	}
	table.insert(loose, item)
	Fly(box, if typeof(velocity) == "Vector3" then velocity else Vector3.zero)
end)

---------------------------------------------------------------------------
-- Crates and heaps
---------------------------------------------------------------------------
local function FillCrate(crate: Crate)
	local part = NewLoot(1, crate.height)
	crate.part = part
	local color = Config.Rarities[part.Rarity].Color
	-- The beam hangs on an invisible anchored stand so it goes with the pieces.
	local stand = Block("BeamStand", Vector3.one * 0.2, crate.base, color)
	stand.Transparency = 1
	stand.Parent = lootFolder
	RarityBeam(stand, color, Vector3.zero)
	local art = Art("PartCrate", crate.base, lootFolder)
	if art then
		Paint(art, color) -- the band (Tint) shows the rarity
		crate.pieces = { art, stand }
		return
	end
	local at = crate.base * CFrame.new(0, 1.5, 0)
	local body = Block("PartCrate", Vector3.new(3, 3, 3), at, palette.Orange)
	local band = Block("Glow", Vector3.new(3.15, 0.6, 3.15), at, color, Enum.Material.Neon)
	body.Parent = lootFolder
	band.Parent = lootFolder
	crate.pieces = { body, band, stand }
end

local HEAP_COLORS = { palette.Dark, palette.Road, palette.Orange, palette.White }

local function BuildHeap(base: CFrame): Heap
	local art = Art("ScrapHeap" .. rng:NextInteger(1, 2), base * CFrame.Angles(0, rng:NextNumber(0, 2 * math.pi), 0), lootFolder)
	if art then
		local centre = Marker(art, "BurstCentre")
		local heap: Heap = { center = if centre then centre.Position else base.Position, bits = {}, homes = {}, shows = {}, broken = false, readyAt = 0 }
		for _, part in art:GetDescendants() do
			if part:IsA("BasePart") and string.match(part.Name, "^Bit%d+$") then
				table.insert(heap.bits, part)
				table.insert(heap.homes, part.CFrame)
				table.insert(heap.shows, part.Transparency)
			end
		end
		return heap
	end
	local heap: Heap = { center = base.Position, bits = {}, homes = {}, shows = {}, broken = false, readyAt = 0 }
	for i = 1, HEAP_BITS do
		local angle = i / HEAP_BITS * 2 * math.pi
		local r = if i > HEAP_BITS - 2 then 0.5 else rng:NextNumber(1, 2.4)
		local size = Vector3.new(rng:NextNumber(1, 2.4), rng:NextNumber(0.6, 1.4), rng:NextNumber(1, 2.4))
		local lift = if i > HEAP_BITS - 2 then 1.2 else 0 -- the last bits sit on top
		local home = base
			* CFrame.new(math.cos(angle) * r, size.Y / 2 + lift, math.sin(angle) * r)
			* CFrame.Angles(rng:NextNumber(-0.4, 0.4), rng:NextNumber(0, math.pi), rng:NextNumber(-0.4, 0.4))
		local bit = Block("Scrap", size, home, HEAP_COLORS[i % #HEAP_COLORS + 1], Enum.Material.Metal)
		bit.Parent = lootFolder
		table.insert(heap.bits, bit)
		table.insert(heap.homes, home)
		table.insert(heap.shows, 0)
	end
	return heap
end

local function BurstHeap(heap: Heap, player: Player, now: number)
	heap.broken = true
	heap.readyAt = now + HEAP_REBUILD
	for _, bit in heap.bits do
		local out = (bit.Position - heap.center) * Vector3.new(1, 0, 1)
		out = if out.Magnitude > 0.1 then out.Unit else Vector3.xAxis
		Tween(bit, 0.6, { CFrame = bit.CFrame + out * rng:NextNumber(6, 10) + Vector3.new(0, rng:NextNumber(3, 6), 0), Transparency = 1 })
	end
	local scraps = rng:NextInteger(HEAP_SCRAPS_MIN, HEAP_SCRAPS_MAX)
	if PlayerData.AddScraps(player, scraps) then
		Toast(player, string.format("Smashed a scrap heap! +%d Scraps", scraps))
	end
end

local function RebuildHeap(heap: Heap)
	heap.broken = false
	for i, bit in heap.bits do
		Tween(bit, 0.5, { CFrame = heap.homes[i], Transparency = heap.shows[i] }) -- the bits fly back together
	end
end

---------------------------------------------------------------------------
-- Balloon drop
---------------------------------------------------------------------------
local TRACK_TAG = "TrackedTarget" -- Truck's client draws an edge pointer to parts with this tag

local function MoveBeam(current: Drop, at: Vector3)
	local bottom, top = current.beam[1], current.beam[2]
	if bottom and top then
		bottom.WorldPosition = at
		top.WorldPosition = at + Vector3.new(0, HILL.BeamHeight, 0)
	end
end

local function ClearDrop()
	local current = drop
	if current then
		drop = nil
		local body = current.body
		if body then
			CollectionService:RemoveTag(body, TRACK_TAG)
			body.Anchored = true
		end
		for _, point in current.beam do
			point:Destroy()
		end
		local crate = current.crate
		if crate then
			-- Unweld and anchor everything so the art's Lid can swing on its own.
			for _, item in crate:GetDescendants() do
				if item:IsA("BasePart") then
					item.Anchored = true
				end
			end
			for _, item in crate:GetDescendants() do
				if item:IsA("WeldConstraint") then
					item:Destroy()
				end
			end
			OpenAndRemove(crate)
		end
		events:FireAllClients({ Type = "DropTaken" })
	end
end

-- The JunkBalloon art, else a block balloon: a patched envelope over a basket with a Neon
-- burner Glow. Anchored; Drift moves it.
local function BuildBalloon(at: CFrame): Model
	local art = Art("JunkBalloon", at, lootFolder)
	if art then
		return art
	end
	local model = Instance.new("Model")
	model.Name = "JunkBalloon"
	local basket = Block("Basket", Vector3.new(5, 3, 5), at * CFrame.new(0, 1.5, 0), palette.Orange)
	basket.Parent = model
	model.PrimaryPart = basket
	local envelope = Block("Envelope", Vector3.one * 18, at * CFrame.new(0, 17, 0), palette.Red)
	envelope.Shape = Enum.PartType.Ball
	envelope.Parent = model
	for _, piece in {
		{ name = "Patch", size = Vector3.new(5, 5, 0.6), offset = CFrame.new(3, 20, -8.4), color = palette.Yellow },
		{ name = "Patch", size = Vector3.new(4, 6, 0.6), offset = CFrame.new(-8.4, 15, 1) * CFrame.Angles(0, math.pi / 2, 0), color = palette.Blue },
		{ name = "Glow", size = Vector3.new(1.4, 1.6, 1.4), offset = CFrame.new(0, 5.5, 0), color = palette.Orange },
	} do
		local part = Block(piece.name, piece.size, at * piece.offset, piece.color, if piece.name == "Glow" then Enum.Material.Neon else nil)
		part.Parent = model
	end
	for _, corner in { Vector3.new(2.2, 0, 2.2), Vector3.new(-2.2, 0, 2.2), Vector3.new(2.2, 0, -2.2), Vector3.new(-2.2, 0, -2.2) } do
		local low, high = at * (corner + Vector3.new(0, 3, 0)), at * (corner * 2.6 + Vector3.new(0, 11, 0))
		local rope = Block("Rope", Vector3.new(0.2, 0.2, (high - low).Magnitude), CFrame.lookAt((low + high) / 2, high), palette.Dark)
		rope.Parent = model
	end
	model.Parent = lootFolder
	return model
end

-- Slow drift from `from` to `to` with a gentle bob; parts named Glow (the burner) flicker.
local function Drift(balloon: Model, from: Vector3, to: Vector3)
	local heading = (to - from).Unit
	local offset = CFrame.lookAt(from, to):ToObjectSpace(balloon:GetPivot())
	local glows: { { part: BasePart, shown: number } } = {}
	for _, part in balloon:GetDescendants() do
		if part:IsA("BasePart") and part.Name == "Glow" then
			table.insert(glows, { part = part, shown = part.Transparency })
		end
	end
	local start = os.clock()
	while balloon.Parent do
		local t = os.clock() - start
		if t >= HILL.BalloonSeconds then
			break
		end
		local at = from:Lerp(to, t / HILL.BalloonSeconds) + Vector3.new(0, math.sin(t * 2 * math.pi / HILL.BobSeconds) * HILL.BobHeight, 0)
		balloon:PivotTo(CFrame.lookAt(at, at + heading) * offset)
		local flicker = math.abs(math.sin(t * HILL.BurnerFlicker) * math.sin(t * HILL.BurnerFlicker * 0.57))
		for _, glow in glows do
			glow.part.Transparency = glow.shown + (1 - glow.shown) * 0.6 * flicker
		end
		RunService.Heartbeat:Wait()
	end
	balloon:Destroy()
end

-- The crate cut loose at `release`: a ball collider (BalloonCrate's RollRadius, else
-- HILL.RollRadius) carrying the art (or a block crate), hanging just under the release point.
-- Anchored until it lands. Returns the radius.
local function CutCrate(current: Drop, release: Vector3): number
	local best = 1
	for _, part in current.parts do
		best = math.max(best, part.Rarity)
	end
	local color = Config.Rarities[best].Color
	local model = Instance.new("Model")
	model.Name = "BalloonCrate"
	local art = Assets.Get("BalloonCrate")
	local wanted = art and art:GetAttribute("RollRadius")
	if art then
		art:Destroy()
	end
	local radius = if type(wanted) == "number" and wanted > 0 then wanted else HILL.RollRadius
	local centre = release - Vector3.new(0, radius, 0)
	local ball = Block("Collider", Vector3.one * radius * 2, CFrame.new(centre), color)
	ball.Shape = Enum.PartType.Ball
	ball.Transparency = 1
	ball.CanCollide = true
	ball.CustomPhysicalProperties = PhysicalProperties.new(HILL.RollDensity, HILL.RollFriction, HILL.RollElasticity, 1, 1)
	ball.Parent = model
	model.PrimaryPart = ball
	if not Art("BalloonCrate", CFrame.new(centre - Vector3.new(0, radius, 0)), model, ball) then
		local size = radius * 1.4
		local box = Block("Crate", Vector3.one * size, ball.CFrame, palette.Yellow)
		local band = Block("Glow", Vector3.new(size + 0.15, size * 0.25, size + 0.15), ball.CFrame, color, Enum.Material.Neon)
		for _, part in { box, band } do
			Weld(ball, part)
			part.Parent = model
		end
	end
	model.Parent = lootFolder
	current.crate = model
	current.body = ball
	ball:SetAttribute("Label", "Balloon crate")
	ball:SetAttribute("Color", color)
	CollectionService:AddTag(ball, TRACK_TAG)
	local _, bottom, top = RarityBeam(workspace.Terrain, color, centre)
	current.beam = { bottom, top }
	return radius
end

-- Rolls downhill under server physics until it has been nearly still for SettleSeconds (it
-- stopped against something) or RollMaxSeconds pass, then stays put until taken or replaced.
local function Roll(current: Drop, ball: BasePart)
	ball.Anchored = false
	pcall(ball.SetNetworkOwner, ball, nil) -- the server simulates it, not a nearby client
	local start, still = os.clock(), 0
	while drop == current do
		local dt = RunService.Heartbeat:Wait()
		if drop ~= current then
			return
		end
		if not ball:IsDescendantOf(workspace) or ball.Position.Y < workspace.FallenPartsDestroyHeight + 50 then
			ClearDrop() -- lost off the map
			return
		end
		MoveBeam(current, ball.Position)
		still = if ball.AssemblyLinearVelocity.Magnitude < HILL.SettleSpeed then still + dt else 0
		if still >= HILL.SettleSeconds or os.clock() - start >= HILL.RollMaxSeconds then
			ball.Anchored = true
			CollectionService:RemoveTag(ball, TRACK_TAG)
			return
		end
	end
end

local function RunDrop(zones: { BasePart })
	ClearDrop()
	local ground = Base(zones[rng:NextInteger(1, #zones)]).Position
	local heading = CFrame.Angles(0, rng:NextNumber(0, 2 * math.pi), 0).LookVector
	local high = ground + Vector3.new(0, HILL.BalloonHeight, 0)
	local from, to = high - heading * HILL.BalloonSpan / 2, high + heading * HILL.BalloonSpan / 2
	local parts = {}
	for _ = 1, DROP_PARTS do
		table.insert(parts, NewLoot(DROP_LOWEST_RARITY))
	end
	local current: Drop = { crate = nil, body = nil, beam = {}, parts = parts, position = ground }
	drop = current
	events:FireAllClients({ Type = "Drop", Position = ground })

	local balloon = BuildBalloon(CFrame.lookAt(from, to))
	task.spawn(Drift, balloon, from, to)
	task.wait(HILL.BalloonSeconds / 2) -- the balloon is over the zone
	if drop ~= current or not balloon.Parent then
		return
	end
	local point = Marker(balloon, "DropPoint")
	local release = if point then point.Position else balloon:GetPivot().Position
	local radius = CutCrate(current, release)
	local ball = current.body :: BasePart

	-- Falls (speeding up) to the ground; it can be caught on the way down.
	local first = ball.Position
	local landing = Ground(ground) + Vector3.new(0, radius, 0)
	local start = os.clock()
	while drop == current do
		local share = math.min((os.clock() - start) / HILL.FallSeconds, 1)
		local at = first:Lerp(landing, share * share)
		ball.CFrame = CFrame.new(at)
		MoveBeam(current, at)
		if share >= 1 then
			break
		end
		RunService.Heartbeat:Wait()
	end
	if drop == current then
		Roll(current, ball)
	end
end

---------------------------------------------------------------------------
-- Wrecks
---------------------------------------------------------------------------
local HookPrompt: (wreck: Wreck) -> ()

local function BuildWreck(spot: Spot): Wreck
	local tier = RollRarity(1, topRarity, spot.height)
	local rarity = Config.Rarities[tier]
	local base = spot.base * CFrame.Angles(0, rng:NextNumber(-0.5, 0.5), 0)
	local model = Instance.new("Model")
	model.Name = rarity.Name .. "Wreck"
	local sections: { [string]: { BasePart } } = { Wheels = {}, EngineBay = {}, Interior = {} }

	-- The body is the only collider and the assembly root; the rest is welded and massless.
	local root = Block("Body", Vector3.new(6.6, 2, 12), base * CFrame.new(0, WRECK_ROOT_HEIGHT, 0), rarity.Color)
	root.CanCollide = true
	root.CastShadow = true
	root.CustomPhysicalProperties = PhysicalProperties.new(WRECK_DENSITY, WRECK_FRICTION, 0, 1, 1)
	root.Parent = model
	model.PrimaryPart = root
	local function piece(name: string, size: Vector3, offset: CFrame, color: Color3, section: string): Part
		local part = Block(name, size, base * offset, color)
		part.CastShadow = true
		Weld(root, part)
		part.Parent = model
		table.insert(sections[section], part)
		return part
	end
	-- TowWreck art rides on the Body (which turns invisible); its Strip pieces fill the
	-- sections in Strip order: 1 wheels | 2 Hood, 3 EngineBay | 4 SeatFront, 5 SeatBack.
	-- PARTS.md gives these models no tier parts: the rarity shows on the tag.
	local art = Art("TowWreck" .. rng:NextInteger(1, 3), base, model, root)
	if art then
		root.Transparency = 1
		for _, part in art:GetDescendants() do
			if part:IsA("BasePart") then
				part.CastShadow = part.Transparency < 1 -- wrecks keep their shadows, like the block pieces
				local order = part:GetAttribute("Strip")
				if type(order) == "number" then
					table.insert(sections[if order <= 1 then "Wheels" elseif order <= 3 then "EngineBay" else "Interior"], part)
				end
			end
		end
		for _, list in sections do
			table.sort(list, function(a, b)
				return (a:GetAttribute("Strip") :: number) < (b:GetAttribute("Strip") :: number)
			end)
		end
	else
		piece("Cabin", Vector3.new(5.6, 1.6, 5), CFrame.new(0.3, 2.9, 1.2) * CFrame.Angles(0.12, 0, 0.1), palette.Dark, "Interior")
		piece("Hood", Vector3.new(6, 0.4, 3.6), CFrame.new(0, 2.6, -4.2) * CFrame.Angles(0.35, 0, 0), rarity.Color, "EngineBay")
		for _, at in { Vector3.new(-3.5, 1, -4), Vector3.new(-3.5, 1, 4), Vector3.new(3.5, 1, 4) } do -- one wheel missing
			piece("Wheel", Vector3.new(1, 2, 2), CFrame.new(at), palette.Dark, "Wheels").Shape = Enum.PartType.Cylinder
		end
	end

	local front = Instance.new("Attachment")
	front.Name = "TowPoint"
	local towPoint = Marker(art, "TowPoint")
	front.Position = if towPoint then root.CFrame:PointToObjectSpace(towPoint.Position) else Vector3.new(0, -0.3, -6)
	front.Parent = root

	local tag = Instance.new("BillboardGui")
	tag.Size = UDim2.fromOffset(170, 34)
	tag.StudsOffset = Vector3.new(0, if art then art:GetExtentsSize().Y + 1 - WRECK_ROOT_HEIGHT else 4.5, 0)
	tag.MaxDistance = 120
	tag.Parent = root
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Config.Ui.Font
	label.TextScaled = true
	label.TextColor3 = rarity.Color
	label.TextStrokeTransparency = 0
	label.Text = rarity.Name .. " wreck"
	label.Parent = tag
	local beam = RarityBeam(root, rarity.Color, Vector3.zero)

	model.Parent = lootFolder
	local wreck: Wreck = {
		model = model,
		root = root,
		front = front,
		tier = tier,
		spot = spot,
		state = "Spot",
		tower = nil,
		owner = nil,
		rope = nil,
		hitch = nil,
		hook = nil,
		carModel = nil,
		prompt = nil,
		beam = beam,
		looseSince = 0,
		reservedFor = nil,
		reservedUntil = 0,
		sections = sections,
	}
	HookPrompt(wreck)
	return wreck
end

-- Takes the rope, its car end and the TowHook off.
local function Unhook(wreck: Wreck)
	if wreck.rope then
		wreck.rope:Destroy()
		wreck.rope = nil
	end
	if wreck.hitch then
		wreck.hitch:Destroy()
		wreck.hitch = nil
	end
	if wreck.hook then
		wreck.hook:Destroy()
		wreck.hook = nil
	end
	if wreck.carModel then
		wreck.carModel:SetAttribute("TowMass", nil)
		wreck.carModel = nil
	end
end

-- Unhooks and forgets the tower (the wreck's state is the caller's to set).
local function EndTow(wreck: Wreck)
	local tower = wreck.tower
	Unhook(wreck)
	wreck.tower = nil
	if tower then
		towing[tower] = nil
		tower:SetAttribute("TowTier", nil)
	end
end

local function Release(wreck: Wreck)
	EndTow(wreck)
	wreck.reservedFor = nil
	local since = os.clock()
	wreck.state = "Loose"
	wreck.looseSince = since
	pcall(wreck.root.SetNetworkOwner, wreck.root, nil)
	HookPrompt(wreck)
	task.delay(WRECK_SETTLE, function()
		if wreck.state == "Loose" and wreck.looseSince == since then
			wreck.root.Anchored = true
		end
	end)
end

local function Hook(player: Player, wreck: Wreck)
	if OnCooldown(player) then
		return
	end
	local car = DrivenBy(player)
	if not car or towing[player] or (wreck.state ~= "Spot" and wreck.state ~= "Loose") then
		return
	end
	if not Within(car.Root.Position, wreck.root.Position, HOOK_RANGE + PROMPT_SLACK) then
		return
	end
	local owner = wreck.reservedFor
	if owner and owner ~= player and owner.Parent and os.clock() < wreck.reservedUntil then
		Toast(player, string.format("This wreck is waiting for %s for a few more seconds.", owner.DisplayName), 3)
		return
	end
	wreck.reservedFor = nil
	if wreck.prompt then
		wreck.prompt:Destroy()
		wreck.prompt = nil
	end
	wreck.root.Anchored = false
	pcall(wreck.root.SetNetworkOwner, wreck.root, player) -- same physics owner as the car
	-- The rope's car end: the eye (RopePoint) of a TowHook on the car art's TowHitch, else the
	-- marker itself, else the car's HitchAttachment. It lives on the Root so the client-side
	-- body lean never moves it; the hook is welded to the marker and leans with the body.
	local marker = Marker(car.Model, "TowHitch")
	local hook = if marker then Art("TowHook", marker.CFrame * CFrame.Angles(0, math.pi, 0), car.Model, marker) else nil
	local eye = Marker(hook, "RopePoint") or marker
	local hitch = Instance.new("Attachment")
	hitch.Name = "TowRope"
	hitch.Parent = car.Root
	hitch.WorldPosition = if eye then eye.Position else car.HitchAttachment.WorldPosition
	wreck.hitch = hitch
	wreck.hook = hook
	local rope = Instance.new("RopeConstraint")
	rope.Attachment0 = hitch
	rope.Attachment1 = wreck.front
	rope.Length = math.max(ROPE_LENGTH, (hitch.WorldPosition - wreck.front.WorldPosition).Magnitude)
	rope.Visible = true
	rope.Thickness = 0.25
	rope.Color = BrickColor.new(palette.Yellow)
	rope.Parent = wreck.root
	wreck.rope = rope
	wreck.tower = player
	wreck.state = "Towed"
	wreck.carModel = car.Model
	-- Tier-scaled, not the body's real mass (every wreck body weighs the same): Cars' climb
	-- formula treats Config.CarHill.TowMassHeavy and up as heavy.
	car.Model:SetAttribute("TowMass", HILL.TowMassPerTier[wreck.tier] or HILL.TowMassPerTier[#HILL.TowMassPerTier])
	towing[player] = wreck
	player:SetAttribute("TowTier", wreck.tier)
	Toast(player, "Hooked! Tow it home to strip it.")
end

HookPrompt = function(wreck: Wreck)
	if wreck.prompt then
		return
	end
	local prompt = Prompt(wreck.root, "Hook tow rope", Config.Rarities[wreck.tier].Name .. " wreck", HOOK_RANGE, Enum.KeyCode.F, Enum.KeyCode.ButtonY)
	prompt:SetAttribute("DriverOnly", true)
	prompt.Triggered:Connect(function(player)
		Hook(player, wreck)
	end)
	wreck.prompt = prompt
end

local function Crush(wreck: Wreck, player: Player)
	for _, item in wreck.model:GetDescendants() do
		if item:IsA("WeldConstraint") then
			item:Destroy()
		elseif item:IsA("BasePart") then
			item.Anchored = true
		end
	end
	for _, item in wreck.model:GetDescendants() do
		if item:IsA("BasePart") then
			Tween(item, 0.6, { Size = item.Size * 0.05, CFrame = item.CFrame - Vector3.new(0, 1, 0) }, Enum.EasingStyle.Back)
		end
	end
	task.delay(0.7, wreck.model.Destroy, wreck.model)
	local scraps = wreck.tier * CRUSH_SCRAPS_PER_TIER
	if PlayerData.AddScraps(player, scraps) then
		Toast(player, string.format("Wreck stripped bare and crushed. +%d Scraps", scraps))
	end
end

local function Deliver(wreck: Wreck, player: Player, garage: Garage, home: BasePart)
	EndTow(wreck)
	if wreck.beam then
		wreck.beam:Destroy() -- home: no need to show it any more
		wreck.beam = nil
	end
	pcall(wreck.root.SetNetworkOwner, wreck.root, nil)
	wreck.root.Anchored = true
	wreck.root.CanCollide = false -- never blocks the garage
	wreck.model:PivotTo(Base(home) * CFrame.new(WRECK_PARK_OFFSET) * CFrame.new(0, WRECK_ROOT_HEIGHT, 0))
	wreck.model.Parent = garage.Folder
	wreck.state = "Delivered"
	wreck.owner = player
	parked[garage] = wreck
	local spot = wreck.spot
	spot.wreck = nil
	spot.readyAt = os.clock() + WRECK_RESPAWN

	local rarity = Config.Rarities[wreck.tier]
	local left = #STRIPS
	for _, strip in STRIPS do
		local point = Instance.new("Attachment")
		point.Position = strip.Offset
		point.Parent = wreck.root
		local prompt = Prompt(point, strip.Action, rarity.Name .. " wreck", STRIP_RANGE, strip.Key, strip.Pad)
		prompt.HoldDuration = STRIP_HOLD
		prompt:SetAttribute("OwnerUserId", player.UserId)
		prompt.Triggered:Connect(function(presser)
			local character = presser.Character
			local hrp = character and character:FindFirstChild("HumanoidRootPart")
			if presser ~= player or parked[garage] ~= wreck or not point.Parent or not (hrp and hrp:IsA("BasePart")) then
				return
			end
			local at = point.WorldPosition
			if (hrp.Position - at).Magnitude > STRIP_RANGE + PROMPT_SLACK then
				return
			end
			if Garages.ShelfCapacity(player) - #Garages.GetShelf(player) < 2 then
				Toast(player, "Make room on your shelf first (2 spaces).", 3)
				return
			end
			point:Destroy() -- takes the prompt with it, so it cannot pay twice
			local list = {}
			for _ = 1, rng:NextInteger(1, 2) do
				local partRarity = rng:NextInteger(math.max(1, wreck.tier - 1), math.min(wreck.tier, topRarity))
				table.insert(list, PlayerData.NewPart(strip.Slots[rng:NextInteger(1, #strip.Slots)], partRarity))
			end
			Garages.GiveParts(player, list)
			for i, part in wreck.sections[strip.Section] do -- already in Strip order
				task.delay((i - 1) * ART.StripGap, FlyOff, part, wreck.root.Position)
			end
			Burst(at, rarity.Color)
			left -= 1
			if left == 0 then
				parked[garage] = nil
				-- after the last pieces have flown
				task.delay(#wreck.sections[strip.Section] * ART.StripGap + ART.PieceFlySeconds, Crush, wreck, player)
			end
		end)
	end
	Toast(player, string.format("%s wreck delivered! Strip it for parts.", rarity.Name))
end

-- A wreck dropped away from its spot for too long goes back there.
local function ResetWreck(wreck: Wreck)
	wreck.root.Anchored = true
	wreck.model:PivotTo(wreck.spot.base * CFrame.new(0, WRECK_ROOT_HEIGHT, 0))
	wreck.state = "Spot"
	wreck.reservedFor = nil
end

---------------------------------------------------------------------------
-- Winches: Hill.Winches.WinchN pull a towed wreck from Foot along P1..PN to Top
---------------------------------------------------------------------------
local function StartWinch(player: Player, winch: Winch)
	if OnCooldown(player) then
		return
	end
	local car = DrivenBy(player)
	local wreck = towing[player]
	if not car or not wreck or wreck.state ~= "Towed" then
		return
	end
	local foot = winch.foot.Position
	if not Within(car.Root.Position, foot, HILL.WinchRange + PROMPT_SLACK) then
		return
	end
	if winch.busy then
		Toast(player, "The winch is busy. Wait for it to come free.", 3)
		return
	end
	if not Within(wreck.root.Position, foot, HILL.WinchRange + ROPE_LENGTH + PROMPT_SLACK) then
		Toast(player, "Bring the wreck closer to the winch.", 3)
		return
	end
	winch.busy = wreck
	EndTow(wreck)
	wreck.state = "Winched"
	pcall(wreck.root.SetNetworkOwner, wreck.root, nil)
	wreck.root.Anchored = true

	-- The cable: from the pulley at the top to the wreck's tow point.
	local anchor = Instance.new("Attachment")
	anchor.Name = "WinchCable"
	anchor.Position = winch.cable
	anchor.Parent = workspace.Terrain
	local cable = Instance.new("Beam")
	cable.Attachment0 = anchor
	cable.Attachment1 = wreck.front
	cable.Color = ColorSequence.new(palette.Dark)
	cable.Width0 = HILL.CableWidth
	cable.Width1 = HILL.CableWidth
	cable.FaceCamera = true
	cable.Segments = 1
	cable.Parent = anchor
	Toast(player, "Winching your wreck up the hill. Meet it at the top!")

	-- From where the wreck stands, along Foot, P1..PN, Top at WinchSpeed, facing uphill.
	local points = { wreck.root.Position - Vector3.new(0, WRECK_ROOT_HEIGHT, 0) }
	local steps: { BasePart } = {}
	for _, child in winch.folder:GetChildren() do
		if child:IsA("BasePart") and string.match(child.Name, "^P%d+$") then
			table.insert(steps, child)
		end
	end
	table.sort(steps, function(a, b)
		return (tonumber(string.sub(a.Name, 2)) :: number) < (tonumber(string.sub(b.Name, 2)) :: number)
	end)
	table.insert(points, winch.foot.Position)
	for _, step in steps do
		table.insert(points, step.Position)
	end
	table.insert(points, winch.top.Position)
	task.spawn(function()
		local lift = Vector3.new(0, WRECK_ROOT_HEIGHT, 0)
		for i = 1, #points - 1 do
			local a, b = points[i], points[i + 1]
			local length = (b - a).Magnitude
			if length > 1e-3 then
				local facing = CFrame.lookAt(a, b).Rotation
				local start = os.clock()
				while wreck.model.Parent and (wreck.state :: string) == "Winched" do
					local share = math.min((os.clock() - start) * HILL.WinchSpeed / length, 1)
					local at = a:Lerp(b, share)
					wreck.model:PivotTo(CFrame.new(at + lift) * facing)
					if share >= 1 then
						break
					end
					RunService.Heartbeat:Wait()
				end
			end
		end
		anchor:Destroy()
		winch.busy = nil
		if not wreck.model.Parent or (wreck.state :: string) ~= "Winched" then
			return
		end
		-- At the top: a free wreck, but only its owner may hook it for WinchGrace seconds.
		local now = os.clock()
		wreck.state = "Loose"
		wreck.looseSince = now
		wreck.reservedFor = player
		wreck.reservedUntil = now + HILL.WinchGrace
		HookPrompt(wreck)
		if player.Parent then
			Toast(player, string.format("Your wreck is at the top! Hook it within %d seconds.", math.floor(HILL.WinchGrace)))
		end
	end)
end

---------------------------------------------------------------------------
-- Scrapyard
---------------------------------------------------------------------------
-- Sells the rack cargo (only parts of slot, at bonus x the price, when slot is given).
local function Sell(player: Player, at: Vector3, range: number, slot: string?, bonus: number?)
	if OnCooldown(player) then
		return
	end
	local car = DrivenBy(player)
	if not car or not Within(car.Root.Position, at, range + PROMPT_SLACK) then
		return
	end
	local list = cargo[player]
	if not list or #list == 0 then
		Toast(player, "Your roof rack is empty.")
		return
	end
	local sold: { CarPart }, kept: { CarPart } = {}, {}
	for _, part in list do
		table.insert(if slot == nil or part.Slot == slot then sold else kept, part)
	end
	if #sold == 0 then
		Toast(player, string.format("Nothing on your rack they want. They only buy %s parts right now.", tostring(slot)))
		return
	end
	local total = 0
	for _, part in sold do
		total += Config.Rarities[part.Rarity].Price * Config.SellFraction * Parts.Multiplier(part) * (bonus or 1)
	end
	total = math.floor(total)
	if PlayerData.Earn(player, total) > 0 or total == 0 then
		cargo[player] = kept
		DrawRack(player)
		Toast(player, string.format("Sold %d part%s for $%d.", #sold, if #sold == 1 then "" else "s", total))
	end
end
LootEvents.SellCargo.Event:Connect(Sell)

---------------------------------------------------------------------------
-- Cars coming and going, rams
---------------------------------------------------------------------------
local function CarAdded(car: Car)
	local player = car.Owner
	liveCars[player] = car
	cargo[player] = cargo[player] or {}
	DrawRack(player)
end

-- Must not yield: runs just before the car model is destroyed.
local function CarGone(car: Car)
	local player = car.Owner
	if liveCars[player] == car then
		liveCars[player] = nil
	end
	local list = cargo[player]
	cargo[player] = nil
	rackBoxes[player] = nil -- the boxes go with the model
	if list and #list > 0 then
		-- Spilled where the car is, unless Cars.Fell names a better place in a moment (a car
		-- lost off the hill is far below by now). Either signal order works.
		local spill = { list = list, from = car.Root.CFrame }
		pendingSpill[player] = spill
		task.delay(HILL.FellWait, function()
			if pendingSpill[player] == spill then
				pendingSpill[player] = nil
				Scatter(list, spill.from)
			end
		end)
	end
	local wreck = towing[player]
	if wreck then
		Release(wreck)
	end
	player:SetAttribute("RackCapacity", nil)
	player:SetAttribute("RackCargo", nil)
end

Cars.CarAdded:Connect(CarAdded)
Cars.CarRemoving:Connect(CarGone)

-- Cars.Fell (fn(player, lastGroundPosition)): the car went off the hill; its loose rack cargo
-- drops close together where it last touched ground. Cars may not have the signal yet.
local fell = (Cars :: any).Fell
if fell then
	fell:Connect(function(player: Player, lastGroundPosition: Vector3)
		if typeof(lastGroundPosition) ~= "Vector3" then
			return
		end
		local list: { CarPart } = {}
		local spill = pendingSpill[player]
		if spill then
			pendingSpill[player] = nil
			list = spill.list
		end
		local rack = cargo[player]
		if rack and #rack > 0 then -- the car is still there (put back on the road by Cars)
			for _, part in rack do
				table.insert(list, part)
			end
			cargo[player] = {}
			DrawRack(player)
		end
		if #list > 0 then
			Scatter(list, CFrame.new(lastGroundPosition), HILL.FellSpread)
			Toast(player, "Your car went over the edge! Your cargo fell off up there.")
		end
	end)
end
for _, player in Players:GetPlayers() do
	local car = Cars.Of(player)
	if car then
		CarAdded(car)
	end
end

Cars.Bumped:Connect(function(attacker: Player, victim: Player, closingSpeed: number)
	local car = Cars.Of(victim)
	-- Only a car someone is driving can lose cargo: a parked car (owner on foot or away on
	-- a Night Run) is not fair game.
	if not car or not car.Seat.Occupant or victim:GetAttribute("InNightRun") then
		return
	end
	-- Fairness: no rams on a garage apron, none on brand-new players (first session).
	local attackerCar = Cars.Of(attacker)
	if OnApron(car.Root.Position) or (attackerCar and OnApron(attackerCar.Root.Position)) then
		return
	end
	local now = os.clock()
	local victimProfile = PlayerData.Get(victim)
	if victimProfile and os.time() - victimProfile.FirstPlayed < HILL.NewPlayerShield then -- first ever session, not a rejoin
		Toast(attacker, victim.DisplayName .. " just arrived: their car can't be rammed loose yet.", 10)
		return
	end
	local list = cargo[victim]
	if list and #list > 0 then
		-- At most RamLossMax parts lost to rams per RamLossWindow.
		local losses: { number } = {}
		local previous: { number } = ramLosses[victim] or {}
		for _, at in previous do
			if now - at < HILL.RamLossWindow then
				table.insert(losses, at)
			end
		end
		ramLosses[victim] = losses
		local n = math.min(#list, if closingSpeed >= RAM_BIG_SPEED then 2 else 1, HILL.RamLossMax - #losses)
		if n <= 0 then
			Toast(attacker, victim.DisplayName .. " has lost enough cargo for now.", 10)
		else
			local dropped = {}
			for _ = 1, n do
				table.insert(dropped, table.remove(list) :: CarPart)
				table.insert(losses, now)
			end
			DrawRack(victim)
			Scatter(dropped, car.Root.CFrame)
			Toast(victim, string.format("Rammed! %d part%s fell off your rack.", n, if n == 1 then "" else "s"))
			Toast(attacker, string.format("Nice ram! You knocked %d part%s loose.", n, if n == 1 then "" else "s"))
		end
	end
	local wreck = towing[victim]
	if wreck and closingSpeed >= SNAP_SPEED then
		Release(wreck)
		Toast(victim, "Your tow rope snapped! The wreck is up for grabs.")
		Toast(attacker, "You snapped " .. victim.DisplayName .. "'s tow rope!")
	end
end)

Garages.OwnerChanged:Connect(function(garage: Garage)
	local wreck = parked[garage]
	if wreck and wreck.owner ~= garage.Owner then
		parked[garage] = nil
		wreck.model:Destroy()
	end
end)

Garages.SlotsChanged:Connect(function(garage: Garage)
	local owner = garage.Owner
	if owner and liveCars[owner] then
		owner:SetAttribute("RackCapacity", Capacity(owner))
	end
end)

Players.PlayerAdded:Connect(function(player)
	local current = drop
	if current then
		events:FireClient(player, { Type = "Drop", Position = current.position })
	end
end)

Players.PlayerRemoving:Connect(function(player)
	lastSeen[player] = nil
	suspectUntil[player] = nil
	local car = Cars.Of(player)
	if car then
		CarGone(car) -- drop cargo even if Cars removes the model after us
	end
	cargo[player] = nil
	lastAction[player] = nil
	toastAt[player] = nil
	ramLosses[player] = nil
end)

---------------------------------------------------------------------------
-- Setup: each feature waits for its own markers, so one missing kind skips only itself
---------------------------------------------------------------------------
local function Markers(name: string): { BasePart }
	local list = {}
	local world = workspace:WaitForChild("NightThiefWorld", MARKER_WAIT)
	local town = world and world:WaitForChild("Town", MARKER_WAIT)
	local spawnFolder = town and town:WaitForChild("Spawns", MARKER_WAIT)
	if spawnFolder and spawnFolder:WaitForChild(name, MARKER_WAIT) then
		for _, child in spawnFolder:GetChildren() do
			if child.Name == name and child:IsA("BasePart") then
				table.insert(list, child)
			end
		end
	end
	if #list == 0 then
		warn("Loot: no " .. name .. " markers in NightThiefWorld.Town.Spawns; that feature is off")
	end
	return list
end

task.spawn(function()
	for _, marker in Markers("CrateSpot") do
		local crate: Crate = { base = Base(marker), height = HeightOf(marker), part = nil, pieces = {}, readyAt = 0 }
		FillCrate(crate)
		table.insert(crates, crate)
	end
end)

task.spawn(function()
	for _, marker in Markers("HeapSpot") do
		table.insert(heaps, BuildHeap(Base(marker)))
	end
end)

task.spawn(function()
	for _, marker in Markers("WreckSpot") do
		table.insert(spots, { base = Base(marker), height = HeightOf(marker), wreck = nil, readyAt = 0 }) -- filled by the loop
	end
end)

task.spawn(function()
	local zones = Markers("DropZone")
	if #zones == 0 then
		return
	end
	while true do
		task.wait(rng:NextNumber(HILL.BalloonMin, HILL.BalloonMax))
		task.spawn(RunDrop, zones) -- launch to launch, however long the crate rolls
	end
end)

-- Winches: a WinchPost beside each Foot (with the "Winch up" prompt on the Foot) and a
-- WinchPulley beside each Top, where the cable starts.
local function WinchArt(name: string, at: CFrame, color: Color3): Vector3
	local art = Art(name, at, lootFolder)
	if art then
		local point = Marker(art, "CablePoint")
		if point then
			return point.Position
		end
		local box, size = art:GetBoundingBox()
		return box.Position + Vector3.new(0, size.Y / 2, 0)
	end
	local post = Block(name, Vector3.new(1.2, 7, 1.2), at * CFrame.new(0, 3.5, 0), palette.Dark)
	post.Parent = lootFolder
	local wheel = Block(name .. "Drum", Vector3.new(1.6, 2.4, 2.4), at * CFrame.new(0, 6, 0), color)
	wheel.Shape = Enum.PartType.Cylinder
	wheel.Parent = lootFolder
	return wheel.Position
end

task.spawn(function()
	local world = workspace:WaitForChild("NightThiefWorld", MARKER_WAIT)
	local hill = world and world:WaitForChild("Hill", MARKER_WAIT)
	local folder = hill and hill:WaitForChild("Winches", MARKER_WAIT)
	if not folder then
		warn("Loot: no NightThiefWorld.Hill.Winches; winches are off")
		return
	end
	-- Each WinchN as it appears (the builder may still be filling the folder); its path is read
	-- when the winch starts, so late P markers still count.
	local function Setup(item: Instance)
		if not string.match(item.Name, "^Winch%d+$") then
			return
		end
		local foot, top = item:WaitForChild("Foot", MARKER_WAIT), item:WaitForChild("Top", MARKER_WAIT)
		if not (foot and foot:IsA("BasePart") and top and top:IsA("BasePart")) then
			warn("Loot: " .. item.Name .. " has no Foot and Top parts; that winch is off")
			return
		end
		local side = CFrame.new(HILL.WinchSide, 0, 0)
		WinchArt("WinchPost", Base(foot) * side, palette.Yellow)
		local winch: Winch = { folder = item, foot = foot, top = top, cable = WinchArt("WinchPulley", Base(top) * side, palette.Yellow), busy = nil }
		local prompt = Prompt(foot, "Winch up", "Winch", HILL.WinchRange, Enum.KeyCode.G, Enum.KeyCode.ButtonX)
		prompt:SetAttribute("DriverOnly", true)
		prompt:SetAttribute("TowOnly", true)
		prompt.Triggered:Connect(function(player)
			StartWinch(player, winch)
		end)
	end
	folder.ChildAdded:Connect(Setup)
	for _, item in folder:GetChildren() do
		task.spawn(Setup, item)
	end
end)

task.spawn(function()
	local world = workspace:WaitForChild("NightThiefWorld", MARKER_WAIT)
	local counter: Instance? = nil
	local deadline = os.clock() + MARKER_WAIT
	while world and not counter and os.clock() < deadline do
		counter = world:FindFirstChild("ScrapyardCounter", true)
		if not counter then
			task.wait(1)
		end
	end
	if not (counter and counter:IsA("BasePart")) then
		warn("Loot: no ScrapyardCounter part in NightThiefWorld; selling cargo is off")
		return
	end
	local prompt = Prompt(counter, "Sell cargo", "Scrapyard", SELL_RANGE, Enum.KeyCode.F, Enum.KeyCode.ButtonY)
	prompt:SetAttribute("DriverOnly", true)
	prompt.Triggered:Connect(function(player)
		Sell(player, counter.Position, SELL_RANGE)
	end)
end)

---------------------------------------------------------------------------
-- The loop: every pickup, delivery and respawn
---------------------------------------------------------------------------
local RACK_FULL = "Roof rack full! Drive home or to the scrapyard."

local function Step(now: number)
	-- Respawns
	for _, crate in crates do
		if not crate.part and now >= crate.readyAt then
			FillCrate(crate)
		end
	end
	for _, heap in heaps do
		if heap.broken and now >= heap.readyAt then
			RebuildHeap(heap)
		end
	end
	for _, spot in spots do
		local wreck = spot.wreck
		if not wreck then
			if now >= spot.readyAt then
				spot.wreck = BuildWreck(spot)
			end
		elseif not wreck.root:IsDescendantOf(workspace) then
			-- Fell off the map (the engine destroyed it): free the tow and the spot.
			EndTow(wreck) -- the hook rides on the tower's car
			wreck.model:Destroy()
			spot.wreck = nil
			spot.readyAt = now
		elseif wreck.state == "Loose" and now - wreck.looseSince > WRECK_ABANDON then
			ResetWreck(wreck)
		end
	end

	-- Teleport guard: car positions come from the driver's client. A car that moved faster
	-- than any car can drive collects nothing for TELEPORT_PENALTY seconds.
	local pickers: { [Player]: Car } = {}
	for player, car in liveCars do
		local position = car.Root.Position
		local last = lastSeen[player]
		if last and (position - last.position).Magnitude > MAX_PLAUSIBLE_SPEED * math.max(now - last.time, TICK) then
			suspectUntil[player] = now + TELEPORT_PENALTY
		end
		lastSeen[player] = { position = position, time = now }
		if now >= (suspectUntil[player] or 0) then
			pickers[player] = car
		end
	end

	-- Loose cargo: expire, or the first car close by with room takes it
	for i = #loose, 1, -1 do
		local item = loose[i]
		if now >= item.goneAt then
			item.box:Destroy()
			table.remove(loose, i)
		elseif now >= item.readyAt then
			local only = if now < item.reservedUntil then item.reservedFor else nil
			for player, car in pickers do
				if (not only or player == only) and Within(car.Root.Position, item.box.Position, PICKUP_RANGE) and AddCargo(player, item.part) then
					item.box:Destroy()
					table.remove(loose, i)
					break
				end
			end
		end
	end

	local current = drop
	for player, car in pickers do
		local position = car.Root.Position

		for _, crate in crates do
			local part = crate.part
			if part and Within(position, crate.base.Position, PICKUP_RANGE) then
				if AddCargo(player, part) then
					crate.part = nil
					for _, piece in crate.pieces do
						OpenAndRemove(piece)
					end
					crate.readyAt = now + rng:NextNumber(CRATE_RESPAWN_MIN, CRATE_RESPAWN_MAX)
					Toast(player, Describe(part) .. " on your roof rack!")
				else
					Toast(player, RACK_FULL, 4)
				end
			end
		end

		if math.abs(car.Speed) > HEAP_MIN_SPEED then
			for _, heap in heaps do
				if not heap.broken and Within(position, heap.center, HEAP_RANGE) then
					BurstHeap(heap, player, now)
				end
			end
		end

		local body = current and current.body
		if current and body and drop == current and Within(position, body.Position, HILL.CatchRange) then
			if Room(player) >= 1 then
				local extra = {}
				for _, part in current.parts do
					if not AddCargo(player, part) then
						table.insert(extra, part)
					end
				end
				if #extra > 0 then
					Scatter(extra, car.Root.CFrame)
				end
				ClearDrop()
				Toast(player, "You caught the balloon crate!")
			else
				Toast(player, RACK_FULL, 4)
			end
		end

		local home = HomeOf(player)
		if not home then
			continue
		end
		local list = cargo[player]
		if list and #list > 0 and Within(position, home.Position, UNLOAD_RANGE) then
			-- Unload only what the shelf can hold: nothing is ever sold without the player choosing.
			local room = Garages.ShelfCapacity(player) - #Garages.GetShelf(player)
			if room > 0 then
				local unload: { CarPart } = {}
				for _ = 1, math.min(room, #list) do
					table.insert(unload, list[1])
					table.remove(list, 1)
				end
				DrawRack(player)
				Garages.GiveParts(player, unload)
			end
			if #list > 0 then
				Toast(player, "Shelf full: bolt, sell or Rebuild parts, then park again to unload.", 6)
			end
		end

		local wreck = towing[player]
		local rope = wreck and wreck.rope
		local hitch = wreck and wreck.hitch
		if wreck and rope and hitch then
			local gap = (hitch.WorldPosition - wreck.front.WorldPosition).Magnitude
			rope.Length = math.max(ROPE_LENGTH, math.min(rope.Length, gap)) -- reel in to ROPE_LENGTH
			if gap > rope.Length + ROPE_SLACK then
				Release(wreck)
				Toast(player, "The tow rope slipped off!")
			elseif Within(wreck.root.Position, home.Position, DELIVER_RANGE) and Within(position, home.Position, DELIVER_RANGE + ROPE_LENGTH + 10) then
				local garage = Garages.Of(player)
				if garage and parked[garage] then
					Toast(player, "Strip the wreck at your garage first!", 5)
				elseif garage then
					Deliver(wreck, player, garage, home)
				end
			end
		end
	end
end

task.spawn(function()
	while true do
		task.wait(TICK)
		local ok, err = pcall(function()
			Step(os.clock())
			return nil
		end)
		if not ok then
			warn("Loot: " .. tostring(err)) -- keep the loop alive
		end
	end
end)
