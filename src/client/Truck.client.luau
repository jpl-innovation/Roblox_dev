--!strict
-- Truck (client): draws every delivery truck and its attached carts locally, from TruckPath at
-- workspace:GetServerTimeNow(); nothing moves over the network per frame. Reads only what
-- Truck.server replicates (ReplicatedStorage.TruckRoutes and .Trucks, see its header) and
-- never sends anything: ramming is decided on the server.
--
-- Art via Assets (block fallbacks otherwise): TruckPickup / TruckBox / TruckRoadTrain (the
-- tier's Model attribute; "<Model>_LOD" past Config.Truck.LodDistance from the camera), CrateCart
-- (HitchGlow_On shown while attached, Hitch, CratePad, PaintSchemes picked by slot as on the
-- server), CartCrate (Tint parts take the rarity colour). Bodies collide with your own car locally.
-- Art trucks sit with their TowBar marker on the first cart's hitch point and their axles on the
-- path; Wheel* parts (and hubs that follow them) spin by distance over radius, front wheels steer
-- (SteerAxis). Lamps (every TickSeconds): Headlight*_On and cart TailLamp_On at night (the
-- Config.Headlight hours), BrakeLight*_On while the truck slows, Beacon_On blinking.
-- Also: a chevron trail on the road over the truck's next Config.Truck.TrailSeconds, the truck's
-- root tagged "TrackedTarget" for Markers.client, and on the first easy truck this session a
-- "RAM HERE" arrow over the last cart's hitch.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Lighting = game:GetService("Lighting")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local TruckPath = require(Shared:WaitForChild("TruckPath"))
local Assets = require(Shared:WaitForChild("Assets"))

if not game:IsLoaded() then
	game.Loaded:Wait()
end

local T = Config.Truck
local palette = Config.Palette
local player = Players.LocalPlayer
local routesFolder = ReplicatedStorage:WaitForChild("TruckRoutes")
local trucksFolder = ReplicatedStorage:WaitForChild("Trucks")

local WHEEL_HEIGHT = 1 -- matches Truck.server
local BOX_HEIGHT = T.CartHeight + WHEEL_HEIGHT
local HITCH = Vector3.new(0, 1.2, -(T.CartLength / 2 + T.CartGap / 2))
local HIDDEN = CFrame.new(0, -5000, 0) -- chevrons past the end of the route
local UP = Vector3.new(0, 0.25, 0) -- chevrons sit just above the road
local TAU = 2 * math.pi
local BRAKE_LOOK = 0.5 -- seconds back the brake lights compare the truck's speed with

local holder = Instance.new("Folder")
holder.Name = "NightThiefTruckView"
holder.Parent = workspace

type Wheel = { Pivot: CFrame, Local: CFrame, Axis: Vector3, SteerAxis: Vector3, SteerMax: number, Radius: number }
type Lamp = { Part: BasePart, Shown: number, Kind: string }
type Piece = {
	Model: Instance,
	Parts: { BasePart },
	Offsets: { CFrame },
	Wheels: { [number]: Wheel }, -- by index in Parts
	Lamps: { Lamp },
	Tow: number?, -- TowBar marker's Z (behind the Root, which is the rear axle)
	Base: number, -- wheelbase: the front axle is this far ahead of the Root
}
type CartView = {
	Folder: Instance,
	Slot: number,
	Attached: boolean,
	Body: Piece,
	Crates: { Piece },
	PadTop: CFrame, -- in cart base space
	Hitch: BasePart?,
}
type View = {
	Folder: Instance,
	Path: TruckPath.Path,
	Start: number,
	Scale: number,
	Geometry: TruckPath.Geometry,
	Truck: Piece,
	ModelName: string,
	LodName: string?, -- nil without _LOD art
	UsingLod: boolean,
	NextTick: number,
	LastPos: Vector3,
	Carts: { CartView },
	Chevrons: { BasePart },
	Arrow: BillboardGui?,
	Connections: { RBXScriptConnection },
}

local paths: { [string]: TruckPath.Path } = {}
local function PathOf(name: string): TruckPath.Path?
	if not paths[name] then
		local value = routesFolder:WaitForChild(name, 10)
		if value and value:IsA("StringValue") then
			local points, slow = TruckPath.Decode(value.Value)
			if #points >= 2 then
				paths[name] = TruckPath.New(points, slow, {
					Speed = T.Speed,
					SlowSpeed = T.SlowSpeed,
					MinSpeed = T.MinSpeed,
					MaxSpeed = T.MaxSpeed,
					GradeFactor = T.GradeFactor,
					Accel = T.Accel,
				})
			end
		end
	end
	return paths[name]
end

local function Block(name: string, size: Vector3, cframe: CFrame, color: Color3, parent: Instance, solid: boolean?): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Anchored = true
	part.CanCollide = solid == true
	part.CanTouch = false
	part.CanQuery = false
	part.Parent = parent
	return part
end

-- Parts and their offsets from the build origin (everything is built at CFrame.identity, so
-- the art's Root space is world space here). Marker helpers stay put (only Root and Collider move).
local function Capture(model: Instance): Piece
	local piece: Piece = { Model = model, Parts = {}, Offsets = {}, Wheels = {}, Lamps = {}, Tow = nil, Base = 0 }
	for _, part in model:GetDescendants() do
		if not part:IsA("BasePart") then
			continue
		end
		if part:GetAttribute("NightThiefHelper") and part.Name ~= "Root" and part.Name ~= "Collider" then
			if part.Name == "TowBar" then
				piece.Tow = part.Position.Z
			end
			continue
		end
		part.Anchored = true
		part.CanTouch = false
		table.insert(piece.Parts, part)
		table.insert(piece.Offsets, part.CFrame)
		local host = part:GetAttribute("Follows")
		local axis = part:GetAttribute("JointAxis")
		if typeof(axis) == "Vector3" and string.match(if type(host) == "string" then host else part.Name, "^Wheel") then
			local pivot = CFrame.new(part:GetPivot().Position)
			local steerAxis = part:GetAttribute("SteerAxis")
			local steerMax = part:GetAttribute("SteerMax")
			piece.Wheels[#piece.Parts] = {
				Pivot = pivot,
				Local = pivot:Inverse() * part.CFrame,
				Axis = axis,
				SteerAxis = if typeof(steerAxis) == "Vector3" then steerAxis else Vector3.yAxis,
				SteerMax = if type(steerMax) == "number" then math.rad(steerMax) else 0,
				Radius = math.max(pivot.Y, 0.2), -- the art stands on y = 0
			}
			piece.Base = math.max(piece.Base, -pivot.Z)
		end
		local kind = string.match(part.Name, "^(.-)[LR]?_On$")
		if kind == "Headlight" or kind == "BrakeLight" or kind == "Beacon" or kind == "TailLamp" then
			local shown = part:GetAttribute("ShowTransparency")
			table.insert(piece.Lamps, { Part = part, Shown = if type(shown) == "number" then shown else 0, Kind = kind :: string })
		end
	end
	return piece
end

-- PaintSchemes "r,g,b;r,g,b;..." (a Model attribute): one scheme per slot, the same on the server.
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

local function Wheels(model: Instance, width: number, zs: { number })
	for _, side in { -1, 1 } do
		for _, z in zs do
			local wheel = Block("Wheel", Vector3.new(0.8, 2, 2), CFrame.new(side * width / 2, 1, z), palette.Dark, model)
			wheel.Shape = Enum.PartType.Cylinder
		end
	end
end

local function BuildTruck(modelName: string, length: number): (Piece, BasePart)
	local art = Assets.Place(modelName, CFrame.identity, holder)
	if art then
		local root = art.PrimaryPart or art:FindFirstChildWhichIsA("BasePart", true)
		return Capture(art), root :: BasePart
	end
	local model = Instance.new("Model")
	model.Name = "Truck"
	local cabLength = 5
	local cab = Block("Cab", Vector3.new(7, 5, cabLength), CFrame.new(0, 1 + 2.5, -length / 2 + cabLength / 2), palette.Orange, model, true)
	Block("Windscreen", Vector3.new(6, 2, 0.2), CFrame.new(0, 4.5, -length / 2 - 0.05), palette.Cyan, model)
	local bedLength = length - cabLength - 0.5
	local bedHeight = if string.find(modelName, "Pickup") then 2 else 6
	Block("Bed", Vector3.new(7, bedHeight, bedLength), CFrame.new(0, 1 + bedHeight / 2, length / 2 - bedLength / 2), palette.White, model, true)
	Wheels(model, 7, { -length / 2 + 2, length / 2 - 2.5, if length > 16 then length / 2 - 5 else length / 2 - 2.5 })
	model.Parent = holder
	return Capture(model), cab
end

local function BuildCart(slot: number): (Piece, CFrame, BasePart?)
	local art = Assets.Place("CrateCart", CFrame.identity, holder)
	if art then
		PaintCart(art, slot)
		local padTop = CFrame.new(0, BOX_HEIGHT, 0)
		local pad = art:FindFirstChild("CratePad", true)
		if pad and pad:IsA("BasePart") then
			padTop = pad.CFrame * CFrame.new(0, pad.Size.Y / 2, 0)
		end
		local glow = art:FindFirstChild("HitchGlow_On", true)
		if glow and glow:IsA("BasePart") then
			local shown = glow:GetAttribute("ShowTransparency")
			glow.Transparency = if type(shown) == "number" then shown else 0
		end
		local hitch = art:FindFirstChild("Hitch", true)
		local hitchPart = (if glow and glow:IsA("BasePart") then glow else nil) or (if hitch and hitch:IsA("BasePart") then hitch else nil)
		return Capture(art), padTop, hitchPart
	end
	local model = Instance.new("Model")
	model.Name = "Cart"
	Block("Body", Vector3.new(T.CartWidth, T.CartHeight, T.CartLength), CFrame.new(0, WHEEL_HEIGHT + T.CartHeight / 2, 0), palette.Blue, model, true)
	Block("Bar", Vector3.new(0.5, 0.5, T.CartGap), CFrame.new(0, HITCH.Y, -T.CartLength / 2 - T.CartGap / 2), palette.Dark, model)
	local glow = Block("HitchGlow", Vector3.new(1.6, 1.6, 1.6), CFrame.new(HITCH), palette.Yellow, model)
	glow.Shape = Enum.PartType.Ball
	glow.Material = Enum.Material.Neon
	Wheels(model, T.CartWidth, { -T.CartLength / 3, T.CartLength / 3 })
	model.Parent = holder
	return Capture(model), CFrame.new(0, BOX_HEIGHT, 0), glow
end

local function BuildCrates(cart: CartView, text: string)
	for _, crate in cart.Crates do
		crate.Model:Destroy()
	end
	cart.Crates = {}
	local rarities = {}
	for n in string.gmatch(text, "%d+") do
		table.insert(rarities, tonumber(n) :: number)
	end
	for i, rarity in rarities do
		local z = if #rarities <= 1 then 0 elseif i == 1 then -T.CartLength / 4 else T.CartLength / 4
		local at = cart.PadTop * CFrame.new(0, 0, z)
		local info = Config.Rarities[rarity] or Config.Rarities[1]
		local crate = Assets.Place("CartCrate", at, holder)
		if crate then
			for _, part in crate:GetDescendants() do
				if part:IsA("BasePart") and part.Name == "Tint" then
					part.Color = info.Color
				end
			end
			table.insert(cart.Crates, Capture(crate))
		else
			local model = Instance.new("Model")
			model.Name = "Crate"
			Block("Box", Vector3.new(3, 3, 3), at * CFrame.new(0, 1.5, 0), info.Color, model)
			Block("Band", Vector3.new(3.1, 0.5, 3.1), at * CFrame.new(0, 2.2, 0), palette.White, model)
			model.Parent = holder
			table.insert(cart.Crates, Capture(model))
		end
	end
end

-- A chevron is a ">" of two flat bars pointing forward (-Z), in its own space.
local CHEVRON_TIP = Vector3.new(0, 0, -1.2)
local CHEVRON_BARS = {
	CFrame.lookAt((CHEVRON_TIP + Vector3.new(-1.5, 0, 0.6)) / 2, Vector3.new(-1.5, 0, 0.6)),
	CFrame.lookAt((CHEVRON_TIP + Vector3.new(1.5, 0, 0.6)) / 2, Vector3.new(1.5, 0, 0.6)),
}
local CHEVRON_BAR = Vector3.new(0.5, 0.12, (Vector3.new(1.5, 0, 0.6) - CHEVRON_TIP).Magnitude)

local function Chevrons(): { BasePart }
	local list: { BasePart } = {}
	for _ = 1, T.TrailChevrons do
		for _, offset in CHEVRON_BARS do
			local bar = Block("Chevron", CHEVRON_BAR, offset, T.TrailColor, holder)
			bar.Material = Enum.Material.Neon
			bar.Transparency = 0.25
			bar.CastShadow = false
			table.insert(list, bar)
		end
	end
	return list
end

local arrowShown = false -- the "RAM HERE" arrow goes on the first easy truck this session only

local function MakeArrow(): BillboardGui
	local gui = Instance.new("BillboardGui")
	gui.Name = "RamHere"
	gui.Size = UDim2.fromOffset(140, 70)
	gui.StudsOffsetWorldSpace = Vector3.new(0, 5, 0)
	gui.AlwaysOnTop = true
	gui.MaxDistance = 250
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, 0, 0.55, 0)
	label.BackgroundTransparency = 1
	label.Font = Config.Ui.Font
	label.TextScaled = true
	label.Text = "RAM HERE"
	label.TextColor3 = Config.Ui.TextColor
	label.TextStrokeColor3 = Config.Ui.StrokeColor
	label.TextStrokeTransparency = 0
	label.Parent = gui
	local point = Instance.new("TextLabel")
	point.Size = UDim2.new(0.4, 0, 0.5, 0)
	point.Position = UDim2.new(0.3, 0, 0.5, 0)
	point.BackgroundTransparency = 1
	point.Font = Config.Ui.Font
	point.TextScaled = true
	point.Text = ">"
	point.Rotation = 90 -- points down at the hitch
	point.TextColor3 = palette.Yellow
	point.TextStrokeColor3 = Config.Ui.StrokeColor
	point.TextStrokeTransparency = 0
	point.Parent = gui
	gui.Parent = player:WaitForChild("PlayerGui")
	return gui
end

local views: { [Instance]: View } = {}

local function DropCart(cart: CartView)
	cart.Attached = false
	cart.Body.Model:Destroy()
	for _, crate in cart.Crates do
		crate.Model:Destroy()
	end
	cart.Crates = {}
end

local function Pose(path: TruckPath.Path, distance: number, length: number): CFrame
	local centre, look = TruckPath.Frame(path, distance, length)
	return CFrame.lookAt(centre, centre + look)
end

-- The truck's Root CFrame, the distance its wheels have rolled and the front wheels' steer.
-- Art: TowBar on the first cart's hitch point (TruckLength / 2 + CartGap / 2 behind the truck's
-- path distance, as TruckPath.CartDistance spaces the carts), axles on the path. Blocks: centred.
local function TruckPose(view: View, distance: number): (CFrame, number, number)
	local piece, path = view.Truck, view.Path
	local tow = piece.Tow
	if not tow or piece.Base <= 0 then
		return Pose(path, distance, view.Geometry.TruckLength), distance, 0
	end
	local rear = distance - view.Geometry.TruckLength / 2 - T.CartGap / 2 + tow
	local centre, look = TruckPath.Frame(path, rear + piece.Base / 2, piece.Base)
	local _, ahead = TruckPath.At(path, rear + piece.Base)
	-- the path turns about twice as far over the wheelbase as the chord does
	local steer = 2 * math.atan2(look:Cross(ahead).Y, look:Dot(ahead))
	return CFrame.lookAt(centre, centre + look) * CFrame.new(0, 0, piece.Base / 2), rear, steer
end

local parts: { BasePart } = {}
local cframes: { CFrame } = {}
local function Add(piece: Piece, base: CFrame, rolled: number, steer: number)
	for i, part in piece.Parts do
		table.insert(parts, part)
		local wheel = piece.Wheels[i]
		if wheel then
			local turn = CFrame.fromAxisAngle(wheel.Axis, (rolled / wheel.Radius) % TAU)
			if wheel.SteerMax > 0 then
				turn = CFrame.fromAxisAngle(wheel.SteerAxis, math.clamp(steer, -wheel.SteerMax, wheel.SteerMax)) * turn
			end
			table.insert(cframes, base * wheel.Pivot * turn * wheel.Local)
		else
			table.insert(cframes, base * piece.Offsets[i])
		end
	end
end

local function SetLamp(lamp: Lamp, on: boolean)
	lamp.Part.Transparency = if on then lamp.Shown else 1
end

local function Tag(root: BasePart)
	root:SetAttribute("Label", "Delivery truck")
	root:SetAttribute("Color", T.MarkerColor)
	CollectionService:AddTag(root, "TrackedTarget")
end

local function SwapTruck(view: View, lod: boolean)
	local piece, root = BuildTruck(if lod then view.LodName or view.ModelName else view.ModelName, view.Geometry.TruckLength)
	Tag(root)
	view.Truck.Model:Destroy()
	view.Truck = piece
	view.UsingLod = lod
end

-- A few times a second: LOD swap (with hysteresis) and lamps.
local function Tick(view: View, elapsed: number)
	local camera = workspace.CurrentCamera
	if view.LodName and camera then
		local far = (camera.CFrame.Position - view.LastPos).Magnitude
		local want = far > T.LodDistance - (if view.UsingLod then T.LodHysteresis else 0)
		if want ~= view.UsingLod then
			SwapTruck(view, want)
		end
	end
	local clock = Lighting.ClockTime
	local night = clock < Config.Headlight.OnBefore or clock > Config.Headlight.OnAfter
	local braking = TruckPath.SpeedAt(view.Path, elapsed) < TruckPath.SpeedAt(view.Path, elapsed - BRAKE_LOOK) - 0.5
	local blink = os.clock() % (2 * T.BeaconBlink) < T.BeaconBlink
	for _, lamp in view.Truck.Lamps do
		SetLamp(lamp, if lamp.Kind == "Headlight" then night elseif lamp.Kind == "BrakeLight" then braking else blink)
	end
	for _, cart in view.Carts do
		if cart.Attached then
			for _, lamp in cart.Body.Lamps do
				SetLamp(lamp, night)
			end
		end
	end
end

local function Update(view: View, now: number)
	local path = view.Path
	local elapsed = (now - view.Start) * view.Scale
	local distance = TruckPath.DistanceAt(path, elapsed)
	if now >= view.NextTick then
		view.NextTick = now + T.TickSeconds
		Tick(view, elapsed) -- before posing, so a swapped-in model is placed this same frame
	end
	local base, rolled, steer = TruckPose(view, distance)
	view.LastPos = base.Position
	Add(view.Truck, base, rolled, steer)
	local last: CartView? = nil
	for _, cart in view.Carts do
		if cart.Attached then
			local cartDistance = TruckPath.CartDistance(distance, cart.Slot, view.Geometry)
			local cartBase = Pose(path, cartDistance, T.CartLength)
			Add(cart.Body, cartBase, cartDistance, 0)
			for _, crate in cart.Crates do
				Add(crate, cartBase, 0, 0)
			end
			last = cart
		end
	end
	if view.Arrow then
		local hitch = last and last.Hitch
		view.Arrow.Enabled = hitch ~= nil
		if hitch then
			view.Arrow.Adornee = hitch
		end
	end
	local step = T.TrailSeconds / #view.Chevrons * 2
	for i = 1, #view.Chevrons, 2 do
		local ahead = TruckPath.DistanceAt(path, elapsed + step * (i + 1) / 2 * view.Scale) -- real seconds ahead
		local cf = HIDDEN
		if ahead < path.Length then
			local position, look = TruckPath.At(path, ahead)
			local flat = Vector3.new(look.X, 0, look.Z)
			if flat.Magnitude > 1e-3 then
				cf = CFrame.lookAt(position + UP, position + UP + flat)
			end
		end
		for k = 0, 1 do
			table.insert(parts, view.Chevrons[i + k])
			table.insert(cframes, cf * CHEVRON_BARS[k + 1])
		end
	end
end

local function Remove(folder: Instance)
	local view = views[folder]
	if not view then
		return
	end
	views[folder] = nil
	for _, connection in view.Connections do
		connection:Disconnect()
	end
	view.Truck.Model:Destroy()
	for _, cart in view.Carts do
		if cart.Attached then
			DropCart(cart)
		end
	end
	for _, bar in view.Chevrons do
		bar:Destroy()
	end
	if view.Arrow then
		view.Arrow:Destroy()
	end
end

local function Show(folder: Instance)
	if views[folder] or not folder:IsA("Folder") then
		return
	end
	local routeName = folder:GetAttribute("Route")
	local start = folder:GetAttribute("Start")
	local length = folder:GetAttribute("Length")
	if type(routeName) ~= "string" or type(start) ~= "number" or type(length) ~= "number" then
		return
	end
	local path = PathOf(routeName)
	local carts = folder:GetAttribute("Carts")
	local waitUntil = os.clock() + 5
	while type(carts) == "number" and #folder:GetChildren() < carts and os.clock() < waitUntil do
		task.wait(0.1) -- the cart folders may replicate a moment after the truck's
	end
	if not path or folder.Parent ~= trucksFolder or views[folder] then
		return
	end
	local scale = folder:GetAttribute("Scale")
	local modelAttr = folder:GetAttribute("Model")
	local modelName = if type(modelAttr) == "string" then modelAttr else "TruckPickup"
	local truckPiece, root = BuildTruck(modelName, length)
	Tag(root)
	local view: View = {
		Folder = folder,
		Path = path,
		Start = start,
		Scale = if type(scale) == "number" then scale else 1,
		Geometry = { TruckLength = length, CartLength = T.CartLength, CartGap = T.CartGap },
		Truck = truckPiece,
		ModelName = modelName,
		LodName = if Assets.Has(modelName) and Assets.Has(modelName .. "_LOD") then modelName .. "_LOD" else nil,
		UsingLod = false,
		NextTick = workspace:GetServerTimeNow() + T.TickSeconds, -- LastPos is real by then
		LastPos = root.Position,
		Carts = {},
		Chevrons = Chevrons(),
		Arrow = nil,
		Connections = {},
	}
	for _, cartFolder in folder:GetChildren() do
		local slot = cartFolder:GetAttribute("Slot")
		if type(slot) ~= "number" then
			continue
		end
		local body, padTop, hitch = BuildCart(slot)
		local cart: CartView = { Folder = cartFolder, Slot = slot, Attached = true, Body = body, Crates = {}, PadTop = padTop, Hitch = hitch }
		table.insert(view.Carts, cart)
		if cartFolder:GetAttribute("Attached") == false then
			DropCart(cart)
		else
			BuildCrates(cart, tostring(cartFolder:GetAttribute("Crates") or ""))
		end
		table.insert(view.Connections, cartFolder:GetAttributeChangedSignal("Attached"):Connect(function()
			if cart.Attached and cartFolder:GetAttribute("Attached") == false then
				DropCart(cart) -- the server's physics cart takes over from here
			end
		end))
		table.insert(view.Connections, cartFolder:GetAttributeChangedSignal("Crates"):Connect(function()
			if cart.Attached then
				BuildCrates(cart, tostring(cartFolder:GetAttribute("Crates") or ""))
			end
		end))
	end
	table.sort(view.Carts, function(a, b)
		return a.Slot < b.Slot
	end)
	if folder:GetAttribute("Easy") == true and not arrowShown then
		arrowShown = true
		view.Arrow = MakeArrow()
	end
	views[folder] = view
	-- place it now so nothing shows at the build origin for a frame
	table.clear(parts)
	table.clear(cframes)
	Update(view, workspace:GetServerTimeNow())
	workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
end

trucksFolder.ChildAdded:Connect(function(folder)
	task.defer(Show, folder) -- its carts and attributes arrive with it
end)
trucksFolder.ChildRemoved:Connect(Remove)
for _, folder in trucksFolder:GetChildren() do
	task.spawn(Show, folder)
end

RunService.Heartbeat:Connect(function()
	if next(views) == nil then
		return
	end
	local now = workspace:GetServerTimeNow()
	table.clear(parts)
	table.clear(cframes)
	for _, view in views do
		Update(view, now)
	end
	workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
end)
