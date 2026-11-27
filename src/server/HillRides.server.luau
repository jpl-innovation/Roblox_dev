--!strict
-- HillRides: the hill's cable car, which carries one car at a time between the Low and High
-- docks (HillLayout: Hill.CableCar with Low, High and P1..PN, the cable path at cabin-floor
-- height). Free. Tunables in Config.CableCar.
--
-- A driver who stops on a dock gets "Ride the cable car" (a LootPrompt with DriverOnly, so it
-- shows from the driver's seat). The server checks the driver, the dock distance and the speed,
-- holds the car (Cars.SetHeld: anchored, no ramming), brings the cabin over empty if it waits at
-- the other dock, rolls the car onto the cabin floor, shuts the gates, carries it along P1..PN in
-- RideSeconds, opens the gates, rolls it off onto the far dock and lets go. A rider who leaves
-- the seat mid-ride is parked (car and player) at the nearer dock; a rider who leaves the game
-- takes the car with them (Cars removes it). Not while towing a wreck: the winches take wrecks.
--
-- Pressing the prompt while the cabin is busy (or while towing) gets a toast (Garages.Notify).
--
-- Art (src/shared/Assets), each block-built when missing, all visual only (no collisions, so
-- nothing can trap a car): CableCar (CarPad marker on the floor, Grip marker on the cable; only
-- GateFront/GateBack swing, 0..JointMax, open at the docks; the whole cabin sways about Grip
-- while it speeds up and slows down, Config.CableCar.SwayDegrees; CabinLamp*_On lit,
-- MarkerLamp*_On while moving), CableStationLow / CableStationHigh (Root = cabin-floor height at
-- the dock, on the path end facing the cable; BarrierArm lifts and StationLamp_On shows while
-- the open cabin waits there; BullWheel turns with the cable), CableTower (scaled so its CableTop
-- marker is on the cable; TowerLamp_On lit). The cable itself is Beams. CableCar_LOD is unused
-- (the cabin is server-built; there is no client view to swap).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Assets = require(Shared:WaitForChild("Assets"))
local Cars = require(script.Parent.Cars) -- requires AssetLoader first
local Garages = require(script.Parent.Garages)

type Car = Cars.Car
type Dock = { marker: BasePart, d: number, away: Vector3, holder: Attachment, prompt: ProximityPrompt? }
type Joint = { part: BasePart, max: number, axis: Vector3, slide: boolean }
type StationArt = { barrier: { Joint }, wheel: { Joint }, lamps: { BasePart } }

local CC = Config.CableCar
local palette = Config.Palette
local UP = Vector3.yAxis
local PROMPT_SLACK = 4 -- extra studs the server allows over the prompt's range (lag)
local MIN_POINT_GAP = 0.5 -- path points closer than this to the last kept one are dropped
local DOCK_RAY = 20 -- studs below a dock marker that still count as its ground

---------------------------------------------------------------------------
-- Markers
---------------------------------------------------------------------------
local function WaitFor(parent: Instance?, name: string): Instance?
	return if parent then parent:WaitForChild(name, CC.MarkerWaitSeconds) else nil
end

local markers = WaitFor(WaitFor(WaitFor(workspace, "NightThiefWorld"), "Hill"), "CableCar")
local lowMarker = WaitFor(markers, "Low")
local highMarker = WaitFor(markers, "High")
WaitFor(markers, "P1")
if not markers or not (lowMarker and lowMarker:IsA("BasePart")) or not (highMarker and highMarker:IsA("BasePart")) then
	warn("[NightThief] No Hill.CableCar markers: no cable car")
	return
end
local low, high = lowMarker :: BasePart, highMarker :: BasePart

local points: { Vector3 } = {}
do
	local i = 1
	while true do
		local p = markers:FindFirstChild("P" .. i)
		if not (p and p:IsA("BasePart")) then
			break
		end
		if #points == 0 or (p.Position - points[#points]).Magnitude > MIN_POINT_GAP then
			table.insert(points, p.Position)
		end
		i += 1
	end
end
if #points < 2 then
	warn("[NightThief] Hill.CableCar needs P1..PN (2 or more): no cable car")
	return
end

---------------------------------------------------------------------------
-- The path, by distance along it (d = 0 at P1 / Low, total at PN / High)
---------------------------------------------------------------------------
local lengths = { 0 }
for k = 2, #points do
	lengths[k] = lengths[k - 1] + (points[k] - points[k - 1]).Magnitude
end
local total = lengths[#points]

local function PointAt(d: number): Vector3
	d = math.clamp(d, 0, total)
	for k = 2, #points do
		if d <= lengths[k] then
			return points[k - 1]:Lerp(points[k], (d - lengths[k - 1]) / (lengths[k] - lengths[k - 1]))
		end
	end
	return points[#points]
end

local function Flat(v: Vector3): Vector3?
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 0.01 then f.Unit else nil
end

-- Self-check: the path starts at P1 and ends at PN.
assert((PointAt(0) - points[1]).Magnitude < 1e-3 and (PointAt(total) - points[#points]).Magnitude < 1e-3, "cable path ends")

local forward = Flat(points[#points] - points[1]) or Vector3.zAxis

-- The cabin floor point at d, upright, facing Low -> High (smoothed over a few studs).
local function PadAt(d: number): CFrame
	local p = PointAt(d)
	local dir = Flat(PointAt(d + 4) - PointAt(d - 4)) or forward
	return CFrame.lookAt(p, p + dir)
end

---------------------------------------------------------------------------
-- Building
---------------------------------------------------------------------------
-- A Model, kept streamed in, so both docks' prompts and the whole cable reach every player.
local folder = Instance.new("Model")
folder.Name = "NightThiefCableCar"
folder.ModelStreamingMode = Enum.ModelStreamingMode.Persistent

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude

local function Ground(at: Vector3, depth: number): Vector3?
	local exclude: { Instance } = { folder }
	for _, name in { "NightThiefCars", "NightThiefLoot" } do -- cars, crates, wrecks are no ground
		local skip = workspace:FindFirstChild(name)
		if skip then
			table.insert(exclude, skip)
		end
	end
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(exclude, player.Character)
		end
	end
	rayParams.FilterDescendantsInstances = exclude
	local hit = workspace:Raycast(at + UP * 3, -UP * (depth + 3), rayParams)
	return if hit then hit.Position else nil
end

local function Decor(model: Instance)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.Anchored = true
			part.CanCollide = false
			part.CanTouch = false
			part.CanQuery = false
		end
	end
end

-- Every part of model jointed as one of hosts (the part itself or one that Follows it).
local function JointsIn(model: Instance, hosts: { [string]: boolean }): { Joint }
	local list: { Joint } = {}
	for _, part in model:GetDescendants() do
		local follows = part:GetAttribute("Follows")
		local max, axis = part:GetAttribute("JointMax"), part:GetAttribute("JointAxis")
		if part:IsA("BasePart") and hosts[if type(follows) == "string" then follows else part.Name] and type(max) == "number" and typeof(axis) == "Vector3" then
			table.insert(list, { part = part, max = max, axis = axis, slide = part:GetAttribute("JointKind") == "slide" })
		end
	end
	return list
end

local function PartsNamed(model: Instance, pattern: string): { BasePart }
	local list: { BasePart } = {}
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and string.match(part.Name, pattern) then
			table.insert(list, part)
		end
	end
	return list
end

-- Shows (or hides) hidden lamp twins at their ShowTransparency.
local function Light(lamps: { BasePart }, on: boolean)
	for _, lamp in lamps do
		lamp.Transparency = if on then tonumber(lamp:GetAttribute("ShowTransparency")) or 0 else 1
	end
end

local function Turn(joints: { Joint }, by: number) -- by: share of each joint's travel
	for _, joint in joints do
		local step = if joint.slide then CFrame.new(joint.axis * joint.max * by) else CFrame.fromAxisAngle(joint.axis, math.rad(joint.max * by))
		joint.part:PivotTo(joint.part:GetPivot() * step)
	end
end

local function Block(parent: Instance, size: Vector3, cframe: CFrame, color: Color3, shape: Enum.PartType?): Part
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.Material = Enum.Material.SmoothPlastic
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	if shape then
		part.Shape = shape
	end
	part.Parent = parent
	return part
end

-- Cabin: its pad (floor centre) sits on PadAt(cabinD); gripHeight is pad to cable.
local start = PadAt(0)
local gripHeight = CC.HangerHeight
local cabin: Model
local art = Assets.Place("CableCar", start, folder)
if art then
	Decor(art)
	local pad = art:FindFirstChild("CarPad", true)
	if pad and pad:IsA("BasePart") then
		art:PivotTo(start * (CFrame.new(pad.Position) * start.Rotation):ToObjectSpace(art:GetPivot()))
	end
	local pivotName = art:GetAttribute("SwayPivot") -- "Grip": where the cabin hangs and sways
	local grip = art:FindFirstChild(if type(pivotName) == "string" then pivotName else "Grip", true)
	if grip and grip:IsA("BasePart") then
		gripHeight = start:PointToObjectSpace(grip.Position).Y
	end
	cabin = art
else
	cabin = Instance.new("Model")
	cabin.Name = "CableCar"
	local function piece(size: Vector3, offset: Vector3, color: Color3): Part
		return Block(cabin, size, start * CFrame.new(offset), color)
	end
	cabin.PrimaryPart = piece(Vector3.new(12, 1, 20), Vector3.new(0, -0.5, 0), palette.Floor)
	for _, x in { -6.3, 6.3 } do
		piece(Vector3.new(0.6, 3, 20), Vector3.new(x, 1.5, 0), palette.Red) -- side rails
		for _, z in { -9.7, 9.7 } do
			piece(Vector3.new(0.6, 8, 0.6), Vector3.new(x, 4, z), palette.White) -- corner posts
		end
	end
	piece(Vector3.new(13, 0.8, 21), Vector3.new(0, 8.4, 0), palette.Red) -- roof
	piece(Vector3.new(0.8, gripHeight - 8.8, 0.8), Vector3.new(0, (gripHeight + 8.8) / 2, 0), palette.Dark) -- hanger
	piece(Vector3.new(2, 1.2, 3), Vector3.new(0, gripHeight, 0), palette.Dark) -- grip
	cabin.Parent = folder
end
local padOffset = start:ToObjectSpace(cabin:GetPivot())
local cabinD = 0 -- where along the path the cabin is
local sway = 0 -- radians the cabin hangs off upright, about its Grip (pitch along the cable)

-- The cabin floor frame at d, swung by sway about the Grip (gripHeight above the floor).
local function PadFrame(d: number): CFrame
	local pad = PadAt(d)
	return if sway == 0 then pad else pad * CFrame.new(0, gripHeight, 0) * CFrame.Angles(sway, 0, 0) * CFrame.new(0, -gripHeight, 0)
end

-- Only the end gates swing (they fold down into ramps); the rest of the cabin sways as one.
local gateJoints = JointsIn(cabin, { GateFront = true, GateBack = true })
local markerLamps = PartsNamed(cabin, "^MarkerLamp.*_On$")
Light(PartsNamed(cabin, "^CabinLamp.*_On$"), true)

-- Stations at the two path ends, facing the cable (Low first, then High).
local stations: { StationArt } = {}
local function Station(name: string, d: number, dock: BasePart, facing: Vector3)
	local p = PointAt(d)
	local at = CFrame.lookAt(p, p + facing)
	local model = Assets.Place(name, at, folder)
	if model then
		Decor(model)
		local pad = model:FindFirstChild("CarPad", true)
		if pad and pad:IsA("BasePart") then
			local shift = dock.Position - pad.Position
			model:PivotTo(model:GetPivot() + Vector3.new(shift.X, 0, shift.Z))
		end
		table.insert(stations, {
			barrier = JointsIn(model, { BarrierArm = true }),
			wheel = JointsIn(model, { BullWheel = true }),
			lamps = PartsNamed(model, "^StationLamp.*_On$"),
		})
		return
	end
	table.insert(stations, { barrier = {}, wheel = {}, lamps = {} })
	local top = gripHeight + 3
	for _, x in { -9, 9 } do
		for _, z in { -12, 12 } do
			Block(folder, Vector3.new(1, top, 1), at * CFrame.new(x, top / 2, z), palette.White)
		end
	end
	Block(folder, Vector3.new(20, 1, 26), at * CFrame.new(0, top + 0.5, 0), palette.Red) -- roof
	-- The big wheel the cable turns round, flat, just behind the cabin's end.
	Block(folder, Vector3.new(1.5, 8, 8), at * CFrame.new(0, gripHeight, 6) * CFrame.Angles(0, 0, math.pi / 2), palette.Dark, Enum.PartType.Cylinder)
end
Station("CableStationLow", 0, low, forward)
Station("CableStationHigh", total, high, -forward)

-- Opens (or shuts) the cabin's gates together with the barrier and lamp of the station it is at.
local gatesOpen = false
local function SwingGates(open: boolean)
	if gatesOpen == open then
		return
	end
	gatesOpen = open
	local station = stations[if cabinD < total / 2 then 1 else 2]
	Light(station.lamps, open)
	local moving = table.clone(gateJoints)
	table.move(station.barrier, 1, #station.barrier, #moving + 1, moving)
	if #moving == 0 then
		return
	end
	local began, done = os.clock(), 0
	while true do
		local share = math.min((os.clock() - began) / CC.GateSeconds, 1)
		Turn(moving, (share - done) * (if open then 1 else -1))
		done = share
		if share >= 1 then
			break
		end
		RunService.Heartbeat:Wait()
	end
end

-- Towers, spread evenly, standing on the ground under the cable.
do
	local count = math.floor(total / CC.TowerSpacing)
	for k = 1, count do
		local d = k * total / (count + 1)
		local cable = PointAt(d) + UP * gripHeight
		local ground = Ground(cable, 500)
		local height = if ground then cable.Y - ground.Y else 0
		if ground and height > gripHeight then -- no tower where the ground is up at the cabin
			local dir = Flat(PointAt(d + 4) - PointAt(d - 4)) or forward
			local model = Assets.Place("CableTower", CFrame.lookAt(ground, ground + dir), folder)
			if model then
				-- Scaled uniformly, at most TowerMaxScale (stretching it to the cable made giant
				-- pillars), its top on the cable; the rest of the way down is a braced trestle.
				local top = model:FindFirstChild("CableTop", true)
				local marker = if top and top:IsA("BasePart") then top else nil
				local function TopHeight(): number -- base to the cable wheels (or the model's top)
					if marker then
						return marker.Position.Y - model:GetPivot().Y
					end
					local box, boxSize = model:GetBoundingBox()
					return box.Position.Y + boxSize.Y / 2 - model:GetPivot().Y
				end
				model:ScaleTo(model:GetScale() * math.min(height / math.max(TopHeight(), 1), CC.TowerMaxScale))
				model:PivotTo(model:GetPivot() + UP * (height - TopHeight()))
				Decor(model)
				Light(PartsNamed(model, "^TowerLamp.*_On$"), true)
				local lift = height - TopHeight()
				if lift > 0.5 then
					local base = model:GetPivot()
					local legs = PartsNamed(model, "^Legs")
					local beams = PartsNamed(model, "^Beam")
					for _, footing in PartsNamed(model, "^Footings") do -- they belong on the ground
						footing.Transparency = 1
					end
					local span, thick = TopHeight() * CC.TowerLegShare, TopHeight() * CC.TowerLegThickness
					local feet = {}
					for i, sideX in { -1, 1 } do
						local legTop = base * Vector3.new(sideX * span, 0, 0)
						local foot = Ground(legTop, lift + 50) or (legTop - UP * lift)
						local length = legTop.Y - foot.Y + 2
						Block(folder, Vector3.new(thick, length, thick), CFrame.lookAt(legTop, legTop + dir) - UP * length / 2, if legs[1] then legs[1].Color else palette.Dark)
						feet[i] = legTop
					end
					-- Cross braces down the trestle (alternating diagonals with a bar under each).
					local braceColor = if beams[1] then beams[1].Color else palette.Red
					local bay = 1
					while bay * CC.TowerBraceStep < lift - 2 do
						local y0, y1 = bay * CC.TowerBraceStep, math.min((bay + 1) * CC.TowerBraceStep, lift)
						local a, b = feet[1] - UP * y0, feet[2] - UP * y0
						Block(folder, Vector3.new(thick * 0.5, thick * 0.5, (b - a).Magnitude), CFrame.lookAt((a + b) / 2, b), braceColor)
						local c, e = if bay % 2 == 1 then a else b, (if bay % 2 == 1 then feet[2] else feet[1]) - UP * y1
						Block(folder, Vector3.new(thick * 0.4, thick * 0.4, (e - c).Magnitude), CFrame.lookAt((c + e) / 2, e), braceColor)
						bay += 1
					end
				end
			else
				-- A post beside the path (clear of the cabin) and an arm over the cable.
				local side = dir:Cross(UP)
				local off = CC.TowerArmOffset
				local foot = ground + side * off
				Block(folder, Vector3.new(1.5, height + 2.5, 1.5), CFrame.lookAt(foot, foot + dir) + UP * (height + 2.5) / 2, palette.White)
				local mid = cable + side * off / 2 + UP * 2
				Block(folder, Vector3.new(off + 1.5, 1, 1.5), CFrame.lookAt(mid, mid + dir), palette.Red)
				Block(folder, Vector3.new(1, 1, 2), CFrame.lookAt(cable + UP, cable + UP + dir), palette.Dark) -- sheave
			end
		end
	end
end

-- The cable: one anchor part holding an Attachment per path point, a Beam between each pair.
local anchor = Block(folder, Vector3.one, CFrame.new(points[1]), palette.Dark)
anchor.Name = "Cable"
anchor.Transparency = 1
do
	local last: Attachment? = nil
	for _, p in points do
		local attachment = Instance.new("Attachment")
		attachment.Parent = anchor
		attachment.WorldPosition = p + UP * gripHeight
		if last then
			local beam = Instance.new("Beam")
			beam.Attachment0 = last
			beam.Attachment1 = attachment
			beam.Width0 = CC.CableWidth
			beam.Width1 = CC.CableWidth
			beam.Color = ColorSequence.new(palette.Dark)
			beam.Transparency = NumberSequence.new(0)
			beam.FaceCamera = true
			beam.Segments = 1
			beam.LightInfluence = 1
			beam.Parent = anchor
		end
		last = attachment
	end
end

folder.Parent = workspace
SwingGates(true) -- waiting at Low, open

---------------------------------------------------------------------------
-- Riding
---------------------------------------------------------------------------
local docks: { Dock } = {}
local function AddDock(marker: BasePart, d: number, fallback: Vector3)
	local holder = Instance.new("Attachment")
	holder.Name = "Dock"
	holder.Parent = anchor
	holder.WorldPosition = marker.Position + UP * 3
	-- A car released here faces away from the cabin, so it can drive straight off.
	table.insert(docks, { marker = marker, d = d, away = Flat(marker.Position - PointAt(d)) or fallback, holder = holder })
end
AddDock(low, 0, -forward)
AddDock(high, total, forward)

local busy = false
local holding: Player? = nil -- whose car is held right now

local function SetHeld(player: Player, held: boolean)
	holding = if held then player else nil
	Cars.SetHeld(player, held)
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

local function PlaceCar(car: Car, rootAt: CFrame)
	car.Model:PivotTo(rootAt * car.Root.CFrame:ToObjectSpace(car.Model:GetPivot()))
end

local function Hover(car: Car): number
	return car.Root.Size.Y / 2 + Config.Cars.RideGap
end

local function DockSpot(dock: Dock, car: Car): CFrame
	local p = (Ground(dock.marker.Position, DOCK_RAY) or dock.marker.Position) + UP * Hover(car)
	return CFrame.lookAt(p, p + dock.away)
end

local function Nearest(car: Car): Dock
	local at = car.Root.Position
	local a, b = docks[1], docks[2]
	return if (a.marker.Position - at).Magnitude <= (b.marker.Position - at).Magnitude then a else b
end

-- Rider gone from the seat: put the car on the nearer dock, let go, stand the player beside it.
local function Park(player: Player, car: Car)
	local spot = DockSpot(Nearest(car), car)
	PlaceCar(car, spot)
	SetHeld(player, false)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if character and humanoid and humanoid.Health > 0 then
		character:PivotTo(spot * CFrame.new(car.Root.Size.X / 2 + 3, 3, 0))
	end
end

-- Moves the cabin from cabinD to toD over seconds (eased at both ends), calling onStep each frame.
-- The cabin swings back about its Grip while speeding up and forward while slowing (upright at
-- both ends); the stations' bull wheels turn with the cable.
local function Travel(toD: number, seconds: number, onStep: () -> ())
	local fromD, began = cabinD, os.clock()
	local direction = math.sign(toD - fromD)
	local lean = -math.rad(CC.SwayDegrees) * direction
	Light(markerLamps, true)
	while true do
		local dt = RunService.Heartbeat:Wait()
		local a = math.min((os.clock() - began) / seconds, 1)
		cabinD = fromD + (toD - fromD) * (1 - math.cos(math.pi * a)) / 2
		sway = if a < 1 then lean * math.sin(2 * math.pi * a) else 0
		cabin:PivotTo(PadFrame(cabinD) * padOffset)
		for _, station in stations do
			for _, wheel in station.wheel do -- a steady turn (the true cable speed would strobe)
				wheel.part:PivotTo(wheel.part:GetPivot() * CFrame.fromAxisAngle(wheel.axis, direction * 2 * math.pi * dt / CC.BullWheelTurnSeconds))
			end
		end
		onStep()
		if a >= 1 then
			break
		end
	end
	Light(markerLamps, false)
end

local function Ride(player: Player, car: Car, from: Dock, to: Dock): boolean
	local rider: Car? = car
	local turn = if to.d > from.d then CFrame.identity else CFrame.Angles(0, math.pi, 0)
	SetHeld(player, true)

	-- True while the rider still owns the car and sits in it; deals with them going otherwise.
	local function Still(): boolean
		local current = rider
		if not current then
			return false
		end
		if player.Parent == nil or Cars.Of(player) ~= current or not current.Model.Parent then
			rider = nil -- the car went with its owner (Cars removes it): nothing left to hold
			holding = nil
			return false
		end
		local occupant = current.Seat.Occupant
		if occupant and occupant.Parent == player.Character and occupant.Health > 0 then
			return true
		end
		rider = nil
		Park(player, current)
		return false
	end

	local function OnPad(): CFrame
		return PadFrame(cabinD) * CFrame.new(0, Hover(car), 0) * turn -- swings with the cabin
	end

	local function Slide(goal: () -> CFrame)
		local current = rider
		if not current then
			return
		end
		local begin, began = current.Root.CFrame, os.clock()
		while true do
			RunService.Heartbeat:Wait()
			if not Still() then
				return
			end
			local a = math.min((os.clock() - began) / CC.LoadSeconds, 1)
			PlaceCar(current, begin:Lerp(goal(), a))
			if a >= 1 then
				break
			end
		end
	end

	if cabinD ~= from.d then -- fetch the cabin; the car waits, held, on the dock
		SwingGates(false)
		Travel(from.d, CC.CallSeconds, function()
			Still()
		end)
		SwingGates(true)
	end
	Slide(OnPad)
	if not rider then
		return true -- gone before setting off: the cabin stays here, open
	end
	SwingGates(false)
	Travel(to.d, CC.RideSeconds, function()
		local current = rider
		if current and Still() then
			PlaceCar(current, OnPad())
		end
	end)
	SwingGates(true)
	Slide(function()
		return DockSpot(to, car)
	end)
	if rider and Still() then
		SetHeld(player, false)
	end
	return true -- gives pcall an error slot that type-checks
end

for _, dock in docks do
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Ride the cable car"
	prompt.ObjectText = "Cable car"
	prompt.MaxActivationDistance = CC.DockRadius
	prompt.RequiresLineOfSight = false
	prompt.Exclusivity = Enum.ProximityPromptExclusivity.AlwaysShow -- not hidden by "Get in"
	prompt.KeyboardKeyCode = Enum.KeyCode.T -- no other prompt uses T / R1
	prompt.GamepadKeyCode = Enum.KeyCode.ButtonR1
	prompt:SetAttribute("DriverOnly", true)
	CollectionService:AddTag(prompt, "LootPrompt") -- before parenting: Main's prompt tidy checks the tag
	prompt.Parent = dock.holder
	dock.prompt = prompt

	prompt.Triggered:Connect(function(player: Player)
		if busy then
			if holding ~= player then
				Garages.Notify(player, "The cable car is busy. Try again in a moment.")
			end
			return
		end
		local car = DrivenBy(player)
		if not car then
			return
		end
		if player:GetAttribute("TowTier") ~= nil then
			Garages.Notify(player, "The cable car cannot take a towed wreck. Use the winch posts.")
			return
		end
		if math.abs(car.Speed) > CC.StopSpeed then
			return
		end
		local offset = car.Root.Position - dock.marker.Position
		if Vector3.new(offset.X, 0, offset.Z).Magnitude > CC.DockRadius + PROMPT_SLACK then
			return
		end
		busy = true -- the prompts stay up so a second driver hears why they must wait
		local other = if dock == docks[1] then docks[2] else docks[1]
		task.spawn(function()
			local ok, err = pcall(Ride, player, car, dock, other)
			if not ok then
				warn("[NightThief] Cable car ride failed: " .. tostring(err))
			end
			-- Never leave a car hanging: release whatever is still held.
			local held = holding
			if held then
				local heldCar = Cars.Of(held)
				if heldCar and heldCar.Model.Parent then
					pcall(Park, held, heldCar)
				end
				holding = nil
			end
			busy = false
		end)
	end)
end
