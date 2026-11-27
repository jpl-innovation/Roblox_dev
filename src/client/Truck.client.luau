--!strict
-- Truck (client): draws every delivery truck and its attached carts locally, from TruckPath at
-- workspace:GetServerTimeNow(); nothing moves over the network per frame. Reads only what
-- Truck.server replicates (ReplicatedStorage.TruckRoutes and .Trucks, see its header) and
-- never sends anything: ramming is decided on the server.
--
-- Art via Assets (block fallbacks otherwise): TruckPickup / TruckBox / TruckRoadTrain (the
-- tier's Model attribute), CrateCart (HitchGlow_On shown while attached, Hitch, CratePad),
-- CartCrate (Tint parts take the rarity colour). Bodies collide with your own car locally.
-- Also: a chevron trail on the road over the truck's next Config.Truck.TrailSeconds, the truck's
-- root tagged "TrackedTarget" for Markers.client, and on the first easy truck this session a
-- "RAM HERE" arrow over the last cart's hitch.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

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

local holder = Instance.new("Folder")
holder.Name = "NightThiefTruckView"
holder.Parent = workspace

type Piece = { Model: Instance, Parts: { BasePart }, Offsets: { CFrame } }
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

-- Parts and their offsets from the build origin (everything is built at CFrame.identity).
local function Capture(model: Instance): Piece
	local parts, offsets = {}, {}
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.Anchored = true
			part.CanTouch = false
			table.insert(parts, part)
			table.insert(offsets, part.CFrame)
		end
	end
	return { Model = model, Parts = parts, Offsets = offsets }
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

local function BuildCart(): (Piece, CFrame, BasePart?)
	local art = Assets.Place("CrateCart", CFrame.identity, holder)
	if art then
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

local parts: { BasePart } = {}
local cframes: { CFrame } = {}
local function Add(piece: Piece, base: CFrame)
	for i, part in piece.Parts do
		table.insert(parts, part)
		table.insert(cframes, base * piece.Offsets[i])
	end
end

local function Update(view: View, now: number)
	local path = view.Path
	local elapsed = (now - view.Start) * view.Scale
	local distance = TruckPath.DistanceAt(path, elapsed)
	Add(view.Truck, Pose(path, distance, view.Geometry.TruckLength))
	local last: CartView? = nil
	for _, cart in view.Carts do
		if cart.Attached then
			local base = Pose(path, TruckPath.CartDistance(distance, cart.Slot, view.Geometry), T.CartLength)
			Add(cart.Body, base)
			for _, crate in cart.Crates do
				Add(crate, base)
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
	local modelName = folder:GetAttribute("Model")
	local truckPiece, root = BuildTruck(if type(modelName) == "string" then modelName else "TruckPickup", length)
	root:SetAttribute("Label", "Delivery truck")
	root:SetAttribute("Color", T.MarkerColor)
	CollectionService:AddTag(root, "TrackedTarget")
	local view: View = {
		Folder = folder,
		Path = path,
		Start = start,
		Scale = if type(scale) == "number" then scale else 1,
		Geometry = { TruckLength = length, CartLength = T.CartLength, CartGap = T.CartGap },
		Truck = truckPiece,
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
		local body, padTop, hitch = BuildCart()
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
