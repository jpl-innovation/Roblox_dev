--!strict
-- Cars: one drivable car per player for Tow & Strip. Free roaming on flat ground and hill
-- roads up to about 15 degrees. Cars.client spins and steers the wheels of every nearby car.
--
-- Visuals: every visible part except the wheels is welded to one invisible "Body" part,
-- which hangs on the chassis by a Weld named "BodyWeld" (C0 = identity on the server).
-- Cars.client animates that C0 locally (lean, pitch, bob) plus wheels and lamps, so the
-- physics never sees it. Hinged art parts (doors, steering wheel, needles) hang on the body
-- by a Weld named "JointWeld" at their pivot, for Cars.client to turn. Lamps: HeadlightL/R (block car: "Headlamp") get client SpotLights;
-- hidden "<Lamp>_On" twins (ShowTransparency attribute) are shown by Cars.client.
--
-- Driving works like Night Run: the car is one unanchored welded assembly that hovers at a
-- ride height found by a downward raycast. This module integrates speed and heading from
-- the VehicleSeat input and writes them into a LinearVelocity and an AlignOrientation; the
-- driver owns the assembly's physics while seated and simulates those targets.
--
-- Public API (server only; require(script.Parent.Cars)):
--   Cars.Spawn(player: Player, at: CFrame, stats: Stats?, color: Color3?): Car
--       Builds the player's car with its bottom centre on the ground point at.Position, nose
--       along at.LookVector (flattened), replacing any car they had. stats and color default
--       to the last ones given for this player, then to Config.Cars and the art's own colours
--       (block car: Palette.Purple). Seats the player in the driver seat if alive and within
--       SEAT_RANGE studs of at. The first Spawn also sets the respawn point.
--   Cars.Despawn(player: Player)                 removes the car, cancels a pending respawn
--   Cars.Of(player: Player): Car?                nil while there is no car (or it is respawning)
--   Cars.SetStats(player: Player, stats: Stats)  live; later respawns keep it
--   Cars.SetSpawn(player: Player, at: CFrame)    where respawns go
--   Cars.SetParts(player: Player, slots: { [string]: Part })  bolted parts shown on the car
--       (slot -> part, as Garages.GetSlots); live; later respawns keep it. Each part shows its
--       tier (SLOT_<Rarity>_*) of the Part<Slot> asset with its Snap on the car's marker of
--       that slot; Tyres go on the four axles and hide the stock wheel. Visual only.
--   Cars.CarAdded:Connect(fn(car: Car))          the car is in workspace.NightThiefCars
--   Cars.CarRemoving:Connect(fn(car: Car))       called just before the model is destroyed
--       (handlers run before the destroy unless they yield)
--   Cars.Bumped:Connect(fn(attacker: Player, victim: Player, closingSpeed: number))
--       two chassis touched with closing speed >= Config.Cars.BumpMinSpeed (studs/s), once
--       per pair per Config.Cars.BumpCooldown. Attacker is the car moving faster toward the
--       other. Speeds are the lower of the peak replicated velocity and the server-observed
--       position change over BUMP_WINDOW, so a client cannot fake a ram.
--   Cars.Fell:Connect(fn(player: Player, lastGroundPosition: Vector3))
--       the car fell off the hill: no ground under it for Config.CarHill.FallSeconds, under
--       water for SinkSeconds (lastGroundPosition is then the last dry ground), or below
--       Config.CarHill.KillY. Fired with the car still there (CarRemoving follows), then the car
--       respawns at once at the spawn point with its driver moved there and seated.
--   Cars.SetHeld(player: Player, held: boolean)
--       held: the chassis is anchored, the drive loop writes nothing and Bumped ignores the car,
--       so another script may move it with Model:PivotTo (cable car). Released: unanchored at
--       zero speed, heading taken from where it was left. A respawn clears it.
--   Cars.SetBoost(player: Player, kind: string, value: number?)   a timed shop effect (Roadside),
--       kept over respawns until cleared (nil): "Speed" multiplies the forward top speed, "Climb"
--       scales Config.CarHill.ClimbLoss and "Tow" its TowClimbLoss term
--   Cars.SetColor(player: Player, color: Color3)   repaints every Paint part now and on respawns
--
-- Hills (Config.CarHill): uphill top speed falls with the grade, more with a towed wreck (the
-- model's number attribute "TowMass", set by Loot) and less with a stronger Engine; a weak
-- car with a heavy wreck stalls on the steepest roads. Downhill is a little faster, and with no
-- throttle on a steep downhill the car auto-brakes. Ground whose part (or any ancestor) has
-- attribute Effect = "Gravel" cannot be climbed and slides the car down its fall line.
-- The model's Vector3 attribute "Home" is the spawn point (Cars.client's home arrow).
--
-- Stats: { TopSpeed: number (studs/s), Acceleration: number (studs/s^2), TurnSpeed: number (rad/s) }
-- Car fields (read-only outside this module):
--   Owner: Player, Model: Model, Root: BasePart (invisible chassis collider, assembly root,
--   nose = LookVector), Seat: VehicleSeat ("DriverSeat"), Speed: number (signed studs/s,
--   updated every frame), RackAttachment: Attachment (on Root, top centre of the roof, for
--   cargo), HitchAttachment: Attachment (on Root, rear centre, for a tow rope).
--
-- Getting in: the seats are inside the collider, so nobody can walk into them. A "Get in"
-- prompt on the chassis puts the owner in the driver seat and anyone else in a free
-- passenger seat. Only the owner drives (anyone else in the driver seat is put out); a dead
-- driver is unseated. SetStats does nothing before the first Spawn or SetSpawn.
-- Lost cars: a car is lost when its model is gone or it falls below
-- workspace.FallenPartsDestroyHeight + 50; it comes back at the spawn point after
-- Config.Cars.RespawnSeconds. The owner dying keeps the car; leaving the game removes it.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
require(script.Parent.AssetLoader) -- waits for the uploaded models
local Assets = require(Shared:WaitForChild("Assets"))
local Parts = require(Shared:WaitForChild("Parts"))

local C = Config.Cars
local H = Config.CarHill
local palette = Config.Palette

-- Tunables not yet in Config.Cars.
local SEAT_RANGE = 30 -- studs from the spawn point within which Spawn seats the player
local ENTER_DISTANCE = 10 -- "Get in" prompt range
local ENTER_SLACK = 4 -- extra studs the server allows for lag
local CHASSIS_SIZE = Vector3.new(6.8, 2.6, 13) -- invisible collider
local FORCE_PER_MASS = 1000 -- LinearVelocity MaxForce per unit of car mass
local HEIGHT_GAIN = 4 -- ride-height correction, (studs/s) per stud of error
local MAX_LIFT_SPEED = 20 -- studs/s cap on that correction
local MAX_FALL_SPEED = 120 -- studs/s when there is no ground under the car
local RAY_LENGTH = 30 -- studs below the chassis centre that still count as ground
local MIN_GROUND_UP = 0.8 -- ground steeper than this (normal.Y) does not tilt the car
local TILT_RATE = 8 -- how fast the car leans onto a new slope (per second)
local BUMP_WINDOW = 0.3 -- seconds of position history for speeds
local TOUCH_MARGIN = 1.5 -- studs between two chassis that still counts as touching
local STUCK_MIN_SPEED = 30 -- studs/s; above this a blocked car loses its speed
local STUCK_FRACTION = 0.3

local RIDE_HEIGHT = C.RideGap + CHASSIS_SIZE.Y / 2 -- ground to chassis centre
local NO_BOOSTS: { [string]: number } = {}

export type Stats = { TopSpeed: number, Acceleration: number, TurnSpeed: number }
export type Car = {
	Owner: Player,
	Model: Model,
	Root: BasePart,
	Seat: VehicleSeat,
	Speed: number,
	RackAttachment: Attachment,
	HitchAttachment: Attachment,
}
type State = {
	car: Car,
	yaw: number,
	up: Vector3,
	fall: number,
	air: number, -- seconds with no ground under the car
	lastGround: Vector3, -- last ground point under the centre
	wet: number, -- seconds with the car's centre under water (a riverbed is ground, but not road)
	lastDry: Vector3, -- last ground point while the car was not under water
	held: boolean,
	linear: LinearVelocity,
	align: AlignOrientation,
	samples: { { t: number, p: Vector3, v: Vector3 } },
	observed: Vector3, -- server-observed velocity over BUMP_WINDOW
}
type Profile = { spawn: CFrame, stats: Stats, color: Color3?, slots: { [string]: Parts.Part }?, respawnAt: number?, state: State?, boosts: { [string]: number }? }

-- ponytail: no Disconnect; add one when a listener needs to stop listening.
local function NewSignal()
	local handlers: { (...any) -> () } = {}
	return {
		Connect = function(_, handler: (...any) -> ())
			table.insert(handlers, handler)
		end,
		Fire = function(_, ...: any)
			for _, handler in handlers do
				task.spawn(handler, ...)
			end
		end,
	}
end

local Cars = {
	CarAdded = NewSignal(),
	CarRemoving = NewSignal(),
	Bumped = NewSignal(),
	Fell = NewSignal(),
}

local folder = workspace:FindFirstChild("NightThiefCars") or Instance.new("Folder")
folder.Name = "NightThiefCars"
folder.Parent = workspace

local profiles: { [Player]: Profile } = {}
local lastBump: { [string]: number } = {}
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.RespectCanCollide = true
rayParams.IgnoreWater = true -- the ground ray finds the riverbed; Submerged decides a car is in the river

-- Is the water surface above the car's centre? (A ford's shallow water stays below it.)
local waterParams = RaycastParams.new()
waterParams.FilterType = Enum.RaycastFilterType.Include
waterParams.FilterDescendantsInstances = { workspace.Terrain }
waterParams.IgnoreWater = false
local function Submerged(position: Vector3): boolean
	local reach = Config.CarHill.WaterCheckHeight
	local hit = workspace:Raycast(position + Vector3.new(0, reach, 0), Vector3.new(0, -reach, 0), waterParams)
	return hit ~= nil and hit.Material == Enum.Material.Water
end

local function MakePart(props): Part
	local part = Instance.new("Part")
	part.Anchored = false
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	for key, value in props do
		(part :: any)[key] = value
	end
	return part
end

local function Weld(to: BasePart, part: BasePart)
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = to
	weld.Part1 = part
	weld.Parent = part
end

-- Small parts that move with the car flicker in the shadow map; only bigger ones cast shadows.
local function TrimShadow(part: BasePart)
	if part.Size.Magnitude < C.ShadowMinSize then
		part.CastShadow = false
	end
end

-- A Weld at the axle that Cars.client turns locally, so spinning costs no network traffic.
local function WheelWeld(chassis: BasePart, part: BasePart)
	part.CastShadow = false
	local weld = Instance.new("Weld")
	weld.Name = "WheelWeld"
	weld.Part0 = chassis
	weld.Part1 = part
	weld.C0 = chassis.CFrame:ToObjectSpace(part:GetPivot())
	weld.C1 = part.PivotOffset
	weld.Parent = part
end

-- The same for a hinged art part on the body (doors, steering wheel, needles): Cars.client turns it.
local function JointWeld(body: BasePart, part: BasePart)
	local weld = Instance.new("Weld")
	weld.Name = "JointWeld"
	weld.Part0 = body
	weld.Part1 = part
	weld.C0 = body.CFrame:ToObjectSpace(part:GetPivot())
	weld.C1 = part.PivotOffset
	weld.Parent = part
end

local function Unseat(seat: BasePart)
	local weld = seat:FindFirstChild("SeatWeld")
	if weld then
		weld:Destroy()
	end
end

-- Teleports a humanoid into a seat, out of any other seat and bumping whoever sat there.
local function SitIn(seat: any, humanoid: Humanoid) -- a Seat or the VehicleSeat
	if seat.Occupant == humanoid then
		return
	end
	local current = humanoid.SeatPart
	if current then
		Unseat(current)
	end
	if seat.Occupant then
		Unseat(seat)
	end
	(humanoid.Parent :: Model):PivotTo(seat.CFrame + Vector3.new(0, 3, 0))
	seat:Sit(humanoid)
end

-- Seat input is written by the client: guard NaN and clamp to [-1, 1].
local function SafeAxis(value: number): number
	if value ~= value then
		return 0
	end
	return math.clamp(value, -1, 1)
end

-- Top speed share on a grade (sine of the slope, > 0 uphill along the way the car goes) for an
-- Engine multiplier and a tow load (TowMass / TowMassHeavy). 0 or less: the car stalls.
-- climb and tow scale the two losses (shop tyres, Cars.SetBoost); 1 when not given.
local function ClimbFactor(grade: number, engine: number, towLoad: number, climb: number?, tow: number?): number
	if grade > 0 then
		return 1 - grade * (H.ClimbLoss * (climb or 1) + H.TowClimbLoss * towLoad * (tow or 1)) / engine
	end
	return 1 - grade * H.DownhillBoost
end
do -- the plan's promises for the Config.CarHill numbers (a warning, so tuning never breaks loading)
	local function check(ok: boolean, promise: string)
		if not ok then
			warn("Config.CarHill no longer gives: " .. promise)
		end
	end
	local function sin(degrees: number): number
		return math.sin(math.rad(degrees))
	end
	check(ClimbFactor(sin(15), 1, 0) > 0.5, "weak car climbs 15 degrees alone")
	check(ClimbFactor(sin(15), 1, 1) <= 0, "weak car with a heavy wreck stalls at 15 degrees")
	check(ClimbFactor(sin(7), 1, 1) > 0.3, "weak car with a heavy wreck takes the gentle way round")
	check(ClimbFactor(sin(15), 2, 1) > 0.3, "strong car with a heavy wreck climbs 15 degrees")
	check(ClimbFactor(-sin(15), 1, 0) > 1, "downhill is a little faster")
end

-- Effect = "Gravel" on the ground part or any of its ancestors.
local function IsGravel(instance: Instance): boolean
	local node: Instance? = instance
	while node and node ~= workspace do
		if node:GetAttribute("Effect") == "Gravel" then
			return true
		end
		node = node.Parent
	end
	return false
end

---------------------------------------------------------------------------
-- Building (nose = -Z in local space; base is the ground point under the centre)
---------------------------------------------------------------------------
local function BuildBlockCar(chassis: BasePart, body: BasePart, model: Model, base: CFrame, color: Color3)
	local function visual(name: string, size: Vector3, offset: Vector3, partColor: Color3, material: Enum.Material?): Part
		local part = MakePart({
			Name = name,
			Size = size,
			CFrame = base * CFrame.new(offset),
			Color = partColor,
			Material = material or Enum.Material.SmoothPlastic,
			CanCollide = false,
			CanTouch = false,
			CanQuery = false,
			Massless = true,
			Parent = model,
		})
		TrimShadow(part)
		return part
	end
	local metal, neon = Enum.Material.Metal, Enum.Material.Neon
	local shell = visual("Shell", Vector3.new(7.2, 1.8, 13.6), Vector3.new(0, 2, 0), color, metal)
	shell:SetAttribute("Paint", true) -- Cars.SetColor repaints it
	Weld(body, shell)
	local cabin = visual("Cabin", Vector3.new(6.2, 2.2, 6.6), Vector3.new(0, 4, 1), palette.Dark, Enum.Material.Glass)
	cabin.Transparency = 0.4
	Weld(body, cabin)
	local roof = visual("Roof", Vector3.new(6.4, 0.3, 5.6), Vector3.new(0, 5.25, 1.2), color, metal)
	roof:SetAttribute("Paint", true)
	Weld(body, roof)
	Weld(body, visual("FrontBumper", Vector3.new(7.4, 0.9, 0.8), Vector3.new(0, 1.5, -7), palette.Dark, metal))
	Weld(body, visual("RearBumper", Vector3.new(7.4, 0.9, 0.8), Vector3.new(0, 1.5, 7), palette.Dark, metal))
	for _, side in { -1, 1 } do
		Weld(body, visual("Headlamp", Vector3.new(1.4, 0.6, 0.2), Vector3.new(side * 2.5, 2.3, -6.85), palette.White, neon))
		Weld(body, visual("TailLight", Vector3.new(1.6, 0.5, 0.2), Vector3.new(side * 2.6, 2.4, 6.85), palette.Red, Enum.Material.Glass))
		-- Lit twin in front of the tail light, hidden until Cars.client shows it.
		local brake = visual(if side < 0 then "BrakeLightL_On" else "BrakeLightR_On", Vector3.new(1.6, 0.5, 0.1), Vector3.new(side * 2.6, 2.4, 7), palette.Red, neon)
		brake.Transparency = 1
		brake:SetAttribute("ShowTransparency", 0)
		Weld(body, brake)
		for _, wz in { -4.4, 4.4 } do
			-- Cylinder axis is local X, which is already the axle direction.
			local r = C.WheelRadius
			local wheel = visual("Wheel", Vector3.new(1.4, r * 2, r * 2), Vector3.new(side * 3.5, r, wz), palette.Dark)
			wheel.Shape = Enum.PartType.Cylinder
			if wz < 0 then
				wheel:SetAttribute("SteerMax", 1) -- front pair steers (Cars.client)
			end
			WheelWeld(chassis, wheel)
		end
	end
end

local function Build(player: Player, base: CFrame, color: Color3?): (Model, Part, VehicleSeat)
	local model = Instance.new("Model")
	model.Name = "Car_" .. player.UserId
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	model:SetAttribute("OwnerUserId", player.UserId)

	local chassis = MakePart({
		Name = "Chassis",
		Size = CHASSIS_SIZE,
		CFrame = base * CFrame.new(0, RIDE_HEIGHT, 0),
		Transparency = 1,
		CastShadow = false,
		CustomPhysicalProperties = PhysicalProperties.new(5, 0, 0, 100, 100),
		Parent = model,
	})
	model.PrimaryPart = chassis

	-- Everything visible but the wheels hangs on this; Cars.client animates BodyWeld.C0.
	local body = MakePart({
		Name = "Body",
		Size = Vector3.one,
		CFrame = chassis.CFrame,
		Transparency = 1,
		CanCollide = false,
		CanTouch = false,
		CanQuery = false,
		CastShadow = false,
		Massless = true,
		Parent = model,
	})
	local bodyWeld = Instance.new("Weld")
	bodyWeld.Name = "BodyWeld"
	bodyWeld.Part0 = chassis
	bodyWeld.Part1 = body
	bodyWeld.Parent = body

	-- A PlayerCar asset replaces the block body: visual only, welded to the body.
	local art = Assets.Place("PlayerCar", base, model)
	if art then
		for _, part in art:GetDescendants() do
			if part:IsA("BasePart") then
				part.Anchored = false -- assets arrive anchored; an anchored weld would pin the car
				part.CanCollide = false
				part.CanTouch = false
				part.CanQuery = false
				part.Massless = true
				if color and part:GetAttribute("Paint") then
					part.Color = color
				end
				TrimShadow(part)
				local follows = part:GetAttribute("Follows")
				if string.match(part.Name, "^Wheel") or (type(follows) == "string" and string.match(follows, "^Wheel")) then
					WheelWeld(chassis, part)
				elseif part:GetAttribute("JointKind") then
					JointWeld(body, part)
				else
					Weld(body, part)
				end
			end
		end
	else
		BuildBlockCar(chassis, body, model, base, color or palette.Purple)
	end

	-- Seat 1 drives; then front right, then the back pair.
	local driverSeat: VehicleSeat
	for i, offset in { Vector3.new(-1.5, 1.5, 0), Vector3.new(1.5, 1.5, 0), Vector3.new(-1.5, 1.5, 3), Vector3.new(1.5, 1.5, 3) } do
		local seat: BasePart
		if i == 1 then
			driverSeat = Instance.new("VehicleSeat")
			driverSeat.Name = "DriverSeat"
			driverSeat.HeadsUpDisplay = false
			seat = driverSeat
		else
			seat = Instance.new("Seat")
			seat.Name = "PassengerSeat"
		end
		seat.Size = Vector3.new(2, 1, 2)
		seat.CFrame = base * CFrame.new(offset)
		seat.Transparency = 1
		seat.CanCollide = false
		seat.Massless = true
		seat.Anchored = false
		seat.Parent = model
		Weld(chassis, seat)
	end
	return model, chassis, driverSeat
end

-- Shows the bolted parts on a built car, replacing what was shown: each slot's tier of
-- Part<Slot>, its Snap marker on the car marker of the same name, welded to the body (Tyres:
-- to each wheel, so they spin and steer). Block car (no markers) or a missing asset: skipped.
local function BoltParts(model: Model, slots: { [string]: Parts.Part }, color: Color3?)
	for _, child in model:GetChildren() do
		if string.match(child.Name, "^Bolted_") then
			child:Destroy()
		end
	end
	local art = model:FindFirstChild("PlayerCar")
	local body = model:FindFirstChild("Body")
	if not (art and body and body:IsA("BasePart")) then
		return
	end
	for _, slot in Config.Slots do
		local part = slots[slot]
		local corners: { string } = if slot == "Tyres" then { "FL", "FR", "RL", "RR" } else { "" }
		for _, corner in corners do
			local wheel = if corner ~= "" then art:FindFirstChild("Wheel" .. corner, true) else nil
			local marker = art:FindFirstChild(slot .. corner, true)
			local clone = if part and marker then Assets.Get("Part" .. slot) else nil
			local snap = clone and clone:FindFirstChild("Snap", true)
			local bolted = false
			if part and clone and clone:IsA("Model") and snap and snap:IsA("BasePart") and marker and marker:IsA("BasePart") then
				local target = marker.CFrame
				if corner == "FL" or corner == "RL" then
					target *= CFrame.Angles(0, math.pi, 0) -- hub faces out on the left
				end
				clone:PivotTo(target * snap.CFrame:ToObjectSpace(clone:GetPivot()))
				local carrier: BasePart = if wheel and wheel:IsA("BasePart") then wheel else body
				local group = Instance.new("Model")
				group.Name = "Bolted_" .. slot .. corner
				local prefix = "^" .. slot .. "_" .. part.Rarity .. "_"
				for _, p in clone:GetDescendants() do
					if p:IsA("BasePart") and string.match(p.Name, prefix) then
						if not string.match(p.Name, "_On$") then -- lit lenses stay hidden for Cars.client
							local shown = p:GetAttribute("ShowTransparency")
							p.Transparency = if type(shown) == "number" then shown else 0
						end
						if color and p:GetAttribute("Paint") then
							p.Color = color
						end
						p.Anchored = false
						p.CanCollide = false
						p.CanTouch = false
						p.CanQuery = false
						p.Massless = true
						TrimShadow(p)
						local weld = Instance.new("Weld")
						weld.Name = "BoltWeld"
						weld.Part0 = carrier
						weld.Part1 = p
						weld.C0 = carrier.CFrame:ToObjectSpace(p.CFrame)
						weld.Parent = p
						p.Parent = group
						bolted = true
					end
				end
				group.Parent = model
			end
			if clone then
				clone:Destroy() -- the other tiers, Snap and the collider
			end
			-- A bolted tyre replaces the stock wheel and hub (the wheel still carries it).
			if corner ~= "" then
				for _, stock in { wheel, art:FindFirstChild("Hub" .. corner, true) } do
					if stock and stock:IsA("BasePart") then
						local shown = stock:GetAttribute("ShowTransparency")
						stock.Transparency = if bolted then 1 elseif type(shown) == "number" then shown else 0
					end
				end
			end
		end
	end
	-- Cars.client collects the lamps again (a bolted headlight's lit lens) when this changes.
	local version = model:GetAttribute("BoltVersion")
	model:SetAttribute("BoltVersion", (if type(version) == "number" then version else 0) + 1)
end

---------------------------------------------------------------------------
-- Spawning and removal
---------------------------------------------------------------------------
local function Remove(player: Player)
	local profile = profiles[player]
	local state = profile and profile.state
	if profile and state then
		profile.state = nil
		Cars.CarRemoving:Fire(state.car)
		state.car.Model:Destroy()
	end
end

function Cars.Despawn(player: Player)
	Remove(player)
	local profile = profiles[player]
	if profile then
		profile.respawnAt = nil
	end
end

function Cars.Of(player: Player): Car?
	local profile = profiles[player]
	local state = profile and profile.state
	return state and state.car
end

function Cars.SetStats(player: Player, stats: Stats)
	local profile = profiles[player]
	if profile then
		profile.stats = table.clone(stats)
	end
end

function Cars.SetParts(player: Player, slots: { [string]: Parts.Part })
	local profile = profiles[player]
	if profile then
		profile.slots = table.clone(slots)
		local state = profile.state
		if state then
			BoltParts(state.car.Model, slots, profile.color)
		end
	end
end

function Cars.SetBoost(player: Player, kind: string, value: number?)
	local profile = profiles[player]
	if profile then
		local boosts = profile.boosts or {}
		boosts[kind] = value
		profile.boosts = boosts
	end
end

function Cars.SetColor(player: Player, color: Color3)
	local profile = profiles[player]
	if not profile then
		return
	end
	profile.color = color
	local state = profile.state
	if state then
		for _, part in state.car.Model:GetDescendants() do
			if part:IsA("BasePart") and part:GetAttribute("Paint") then
				part.Color = color
			end
		end
	end
end

function Cars.SetSpawn(player: Player, at: CFrame)
	local profile = profiles[player]
	if profile then
		profile.spawn = at
		if profile.state then
			profile.state.car.Model:SetAttribute("Home", at.Position)
		end
	else
		profiles[player] = { spawn = at, stats = { TopSpeed = C.TopSpeed, Acceleration = C.Acceleration, TurnSpeed = C.TurnSpeed } }
	end
end

function Cars.Spawn(player: Player, at: CFrame, stats: Stats?, color: Color3?): Car
	assert(player.Parent == Players, "Cars.Spawn: player has left")
	Remove(player)
	if not profiles[player] then
		Cars.SetSpawn(player, at)
	end
	local profile = profiles[player]
	profile.respawnAt = nil
	if stats then
		profile.stats = table.clone(stats)
	end
	profile.color = color or profile.color

	local look = at.LookVector
	local yaw = if math.abs(look.X) + math.abs(look.Z) > 1e-3 then math.atan2(-look.X, -look.Z) else 0
	local base = CFrame.new(at.Position) * CFrame.Angles(0, yaw, 0)
	local model, chassis, seat = Build(player, base, profile.color)
	model:SetAttribute("Home", profile.spawn.Position)
	if profile.slots then
		BoltParts(model, profile.slots, profile.color)
	end

	local drive = Instance.new("Attachment")
	drive.Name = "DriveAttachment"
	drive.Parent = chassis

	-- Rack on the art's RackMount marker, else on the roof part, else on top of the whole car.
	local box, size = model:GetBoundingBox()
	local mount = model:FindFirstChild("RackMount", true)
	local roof = model:FindFirstChild("Roof", true)
	local top = if mount and mount:IsA("BasePart")
		then mount.Position
		elseif roof and roof:IsA("BasePart")
		then (roof.CFrame * CFrame.new(0, roof.Size.Y / 2, 0)).Position
		else (box * CFrame.new(0, size.Y / 2, 0)).Position
	local rack = Instance.new("Attachment")
	rack.Name = "RackAttachment"
	rack.Position = chassis.CFrame:PointToObjectSpace(top)
	rack.Parent = chassis
	local rear = chassis.CFrame:PointToObjectSpace((box * CFrame.new(0, 0, size.Z / 2)).Position)
	local hitch = Instance.new("Attachment")
	hitch.Name = "HitchAttachment"
	local towHitch = model:FindFirstChild("TowHitch", true)
	hitch.Position = if towHitch and towHitch:IsA("BasePart")
		then chassis.CFrame:PointToObjectSpace(towHitch.Position)
		else Vector3.new(0, 0, math.max(rear.Z, CHASSIS_SIZE.Z / 2))
	hitch.Parent = chassis

	local linear = Instance.new("LinearVelocity")
	linear.Attachment0 = drive
	linear.RelativeTo = Enum.ActuatorRelativeTo.World
	linear.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
	linear.MaxForce = (chassis:GetMass() + 100) * FORCE_PER_MASS -- headroom for gravity and riders
	linear.VectorVelocity = Vector3.zero
	linear.Parent = chassis

	local align = Instance.new("AlignOrientation")
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.Attachment0 = drive
	align.RigidityEnabled = false -- smooths heading updates that arrive at network rate
	align.MaxTorque = math.huge
	align.Responsiveness = 25
	align.CFrame = CFrame.Angles(0, yaw, 0)
	align.Parent = chassis

	model.Parent = folder
	pcall(chassis.SetNetworkOwner, chassis, nil)

	local car: Car = {
		Owner = player,
		Model = model,
		Root = chassis,
		Seat = seat,
		Speed = 0,
		RackAttachment = rack,
		HitchAttachment = hitch,
	}
	profile.state = {
		car = car,
		yaw = yaw,
		up = Vector3.yAxis,
		fall = 0,
		air = 0,
		lastGround = at.Position,
		wet = 0,
		lastDry = at.Position,
		held = false,
		linear = linear,
		align = align,
		samples = {},
		observed = Vector3.zero,
	}

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "GetIn" -- Tidy.client hides it for whoever is already seated in this car
	prompt.ActionText = "Get in"
	prompt.ObjectText = player.DisplayName .. "'s car"
	prompt.RequiresLineOfSight = false
	prompt.MaxActivationDistance = ENTER_DISTANCE
	prompt.Parent = chassis
	prompt.Triggered:Connect(function(who: Player)
		local whoCharacter = who.Character
		local whoHumanoid = whoCharacter and whoCharacter:FindFirstChildOfClass("Humanoid")
		local whoRoot = whoHumanoid and whoHumanoid.RootPart
		if not (whoHumanoid and whoRoot and whoHumanoid.Health > 0) then
			return
		end
		if (whoRoot.Position - chassis.Position).Magnitude > ENTER_DISTANCE + CHASSIS_SIZE.Z / 2 + ENTER_SLACK then
			return
		end
		if who == player then
			SitIn(seat, whoHumanoid)
			return
		end
		for _, child in model:GetChildren() do
			if child:IsA("Seat") and child.Name == "PassengerSeat" and not child.Occupant then
				SitIn(child, whoHumanoid)
				return
			end
		end
	end)

	-- Only the owner drives, and owns the physics while seated; the server otherwise.
	seat:GetPropertyChangedSignal("Occupant"):Connect(function()
		local occupant = seat.Occupant
		local driver = occupant and Players:GetPlayerFromCharacter(occupant.Parent)
		if occupant and driver ~= player then
			Unseat(seat)
			return
		end
		pcall(chassis.SetNetworkOwner, chassis, driver)
	end)

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local rootPart = humanoid and humanoid.RootPart
	if humanoid and humanoid.Health > 0 and rootPart and (rootPart.Position - at.Position).Magnitude <= SEAT_RANGE then
		SitIn(seat, humanoid)
	end

	Cars.CarAdded:Fire(car)
	return car
end

function Cars.SetHeld(player: Player, held: boolean)
	local profile = profiles[player]
	local state = profile and profile.state
	if not state or state.held == held then
		return
	end
	state.held = held
	local car = state.car
	local root = car.Root
	car.Speed = 0
	state.linear.VectorVelocity = Vector3.zero
	if held then
		root.Anchored = true
		return
	end
	-- Pick up from wherever the holder left it: heading, tilt, ground; no stale speed history
	-- (the move would look like a ram).
	root.Anchored = false
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	local look = root.CFrame.LookVector
	state.yaw = if math.abs(look.X) + math.abs(look.Z) > 1e-3 then math.atan2(-look.X, -look.Z) else state.yaw
	state.up = if root.CFrame.UpVector.Y >= MIN_GROUND_UP then root.CFrame.UpVector else Vector3.yAxis
	state.align.CFrame = root.CFrame.Rotation
	state.fall = 0
	state.air = 0
	state.lastGround = root.Position
	state.wet = 0
	state.lastDry = root.Position
	state.samples = {}
	state.observed = Vector3.zero
	-- SetNetworkOwner fails on an anchored part, so hand the physics back now.
	local occupant = car.Seat.Occupant
	local driver = occupant and Players:GetPlayerFromCharacter(occupant.Parent)
	pcall(root.SetNetworkOwner, root, if driver == player then driver else nil)
end

---------------------------------------------------------------------------
-- Per frame
---------------------------------------------------------------------------
local function Step(state: State, stats: Stats, boosts: { [string]: number }, now: number, dt: number)
	local car = state.car
	local root, seat = car.Root, car.Seat
	local position = root.Position

	-- Server-observed velocity over the last BUMP_WINDOW (keeps one sample older than it).
	local samples = state.samples
	table.insert(samples, { t = now, p = position, v = root.AssemblyLinearVelocity })
	while samples[2] and samples[2].t <= now - BUMP_WINDOW do
		table.remove(samples, 1)
	end
	local oldest = samples[1]
	local window = now - oldest.t
	state.observed = if window > 0 then (position - oldest.p) / window else Vector3.zero

	-- Input: only the living owner in the driver seat counts.
	local occupant = seat.Occupant
	if occupant and occupant.Health <= 0 then
		Unseat(seat) -- the Occupant handler hands physics back to the server
		occupant = nil
	end
	local character = car.Owner.Character
	local throttle, steer = 0, 0
	if occupant and character and occupant.Parent == character and occupant.Health > 0 then
		throttle = seat.ThrottleFloat
		if throttle == 0 then
			throttle = seat.Throttle
		end
		steer = seat.SteerFloat
		if steer == 0 then
			steer = seat.Steer
		end
	end
	throttle = SafeAxis(throttle)
	steer = SafeAxis(steer)

	-- The ground under the centre: its grade along the nose (raw normal, so steep gravel counts).
	local down = Vector3.new(0, -RAY_LENGTH, 0)
	local hit = workspace:Raycast(position, down, rayParams)
	local flatLook = CFrame.Angles(0, state.yaw, 0).LookVector
	local noseGrade = 0 -- > 0 nose uphill
	local gravel = false
	if hit and hit.Normal.Y > 0.1 then
		local n = hit.Normal
		noseGrade = (flatLook - n * flatLook:Dot(n)).Unit.Y
		gravel = IsGravel(hit.Instance)
	end

	-- Speed: accelerate toward the throttle target, slow down faster than speeding up. The
	-- target shrinks uphill (gravel: nothing) and grows downhill.
	local target = throttle * stats.TopSpeed
	if throttle < 0 then
		target *= C.ReverseFraction
	else
		target *= boosts.Speed or 1
	end
	local grade = noseGrade * math.sign(target) -- > 0 going uphill
	local towMass = car.Model:GetAttribute("TowMass")
	local towLoad = if type(towMass) == "number" and towMass > 0 then towMass / H.TowMassHeavy else 0
	if gravel and grade > 0 then
		target = 0
	else
		target *= math.max(0, ClimbFactor(grade, stats.TopSpeed / C.TopSpeed, towLoad, boosts.Climb, boosts.Tow))
	end
	local speed = car.Speed
	local speedingUp = math.abs(target) > math.abs(speed) and target * speed >= 0
	local rate = (if speedingUp then stats.Acceleration else stats.Acceleration * C.BrakeMultiplier) * dt
	if throttle == 0 and not gravel and noseGrade * math.sign(speed) < -math.sin(math.rad(H.AutoBrakeDegrees)) then
		rate = math.max(rate, H.AutoBrakeDecel * dt) -- let go on a steep downhill: auto-brake
	end
	if speed < target then
		speed = math.min(speed + rate, target)
	else
		speed = math.max(speed - rate, target)
	end
	if gravel and noseGrade * speed > 0 then
		speed = 0 -- no cresting gravel on momentum either
	end
	-- Blocked by a wall or another car: lose the speed instead of shooting off when free.
	local direction = if speed >= 0 then 1 else -1
	local observedSpeed = Vector3.new(state.observed.X, 0, state.observed.Z).Magnitude
	if window >= BUMP_WINDOW and math.abs(speed) > STUCK_MIN_SPEED and observedSpeed < math.abs(speed) * STUCK_FRACTION then
		speed = direction * observedSpeed
	end
	car.Speed = speed

	-- Heading: steering needs some speed, and reversing steers the other way.
	local turnFactor = math.clamp(math.abs(speed) / C.FullTurnSpeed, 0, 1)
	state.yaw = (state.yaw - steer * stats.TurnSpeed * turnFactor * direction * dt) % (2 * math.pi)

	-- Ride height from the ground under the centre, lifted by however far the ground under the
	-- leading end rises above the centre's slope (so ramps and kerbs lift the car before its
	-- nose hits them, and a steady slope does not; more than StepLimit is a wall or barrier and
	-- is left to the collider); lean from the centre. The correction gets stronger with speed
	-- so the nose does not dig into a slope. Free fall over nothing.
	local leading = CFrame.Angles(0, state.yaw, 0).LookVector * direction * CHASSIS_SIZE.Z / 2
	local front = workspace:Raycast(position + leading, down, rayParams)
	local groundY = if hit then hit.Position.Y elseif front then front.Position.Y else 0
	if hit and front then
		local n = if hit.Normal.Y > 0.1 then hit.Normal else Vector3.yAxis
		local d = front.Position - hit.Position
		local excess = d.Y + (n.X * d.X + n.Z * d.Z) / n.Y -- height above the centre's plane
		if excess <= H.StepLimit then
			groundY += math.max(0, excess)
		end
	end
	local vertical = 0
	local up = Vector3.yAxis
	if hit or front then
		state.fall = 0
		state.air = 0
		local gain = math.clamp(math.abs(speed) * H.LiftGainPerSpeed, HEIGHT_GAIN, H.LiftGainMax)
		local cap = MAX_LIFT_SPEED + math.abs(speed) * H.LiftPerSpeed
		vertical = math.clamp((groundY + RIDE_HEIGHT - position.Y) * gain, -cap, cap)
	end
	if hit then
		state.lastGround = hit.Position
		if hit.Normal.Y >= MIN_GROUND_UP then
			up = hit.Normal
		end
	elseif not front then
		state.air += dt
		state.fall = math.min(state.fall + workspace.Gravity * dt, MAX_FALL_SPEED)
		vertical = -state.fall
	end
	state.up = state.up:Lerp(up, math.min(1, dt * TILT_RATE)).Unit
	local look = CFrame.Angles(0, state.yaw, 0).LookVector
	local forward = (look - state.up * look:Dot(state.up)).Unit -- along the slope
	-- Gravel: slide down the fall line (the slope's downhill vector, length = its grade).
	local slide = if hit and gravel then (hit.Normal * hit.Normal.Y - Vector3.yAxis) * H.GravelSlide else Vector3.zero
	state.linear.VectorVelocity = forward * speed + Vector3.new(0, vertical, 0) + slide
	state.align.CFrame = CFrame.lookAt(Vector3.zero, forward, state.up)
end

-- The car's speed toward a direction: the lower of the peak replicated velocity and the
-- observed position change, both over BUMP_WINDOW (the owner's client has usually already
-- resolved the crash by the time the server sees the cars touch).
local function Approach(state: State, toward: Vector3): number
	local peak = 0
	for _, sample in state.samples do
		peak = math.max(peak, sample.v:Dot(toward))
	end
	return math.max(0, math.min(peak, state.observed:Dot(toward)))
end

-- Do two chassis touch? Separating-axis test on their footprints (gentle tilts ignored).
local function Touching(a: BasePart, b: BasePart): boolean
	local d = b.Position - a.Position
	if math.abs(d.Y) > (a.Size.Y + b.Size.Y) / 2 + TOUCH_MARGIN then
		return false
	end
	local ar, al, br, bl = a.CFrame.RightVector, a.CFrame.LookVector, b.CFrame.RightVector, b.CFrame.LookVector
	for _, axis in { ar, al, br, bl } do
		local ra = a.Size.X / 2 * math.abs(ar:Dot(axis)) + a.Size.Z / 2 * math.abs(al:Dot(axis))
		local rb = b.Size.X / 2 * math.abs(br:Dot(axis)) + b.Size.Z / 2 * math.abs(bl:Dot(axis))
		if math.abs(d:Dot(axis)) > ra + rb + TOUCH_MARGIN then
			return false
		end
	end
	return true
end

local function CheckBump(a: State, b: State, now: number)
	local ra, rb = a.car.Root, b.car.Root
	if not Touching(ra, rb) then
		return
	end
	local offset = rb.Position - ra.Position
	offset = Vector3.new(offset.X, 0, offset.Z)
	if offset.Magnitude < 1e-3 then
		return
	end
	local dir = offset.Unit
	local speedA, speedB = Approach(a, dir), Approach(b, -dir)
	local closing = speedA + speedB
	if closing < C.BumpMinSpeed then
		return
	end
	local idA, idB = a.car.Owner.UserId, b.car.Owner.UserId
	local key = math.min(idA, idB) .. ":" .. math.max(idA, idB)
	if now - (lastBump[key] or -math.huge) < C.BumpCooldown then
		return
	end
	lastBump[key] = now
	if speedA >= speedB then
		Cars.Bumped:Fire(a.car.Owner, b.car.Owner, closing)
	else
		Cars.Bumped:Fire(b.car.Owner, a.car.Owner, closing)
	end
end

RunService.Heartbeat:Connect(function(dt)
	local now = os.clock()
	local exclude: { Instance } = { folder }
	local loot = workspace:FindFirstChild("NightThiefLoot") -- towed wrecks, crates, loose boxes
	if loot then
		table.insert(exclude, loot)
	end
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(exclude, player.Character)
		end
	end
	rayParams.FilterDescendantsInstances = exclude

	local live: { State } = {}
	local floor = workspace.FallenPartsDestroyHeight + 50
	for player, profile in profiles do
		local state = profile.state
		if state then
			local car = state.car
			if not car.Model.Parent or not car.Root.Parent or car.Root.Position.Y < floor then
				Remove(player) -- lost: comes back at the spawn point
				profile.respawnAt = now + C.RespawnSeconds
			elseif state.held then
				continue -- another script moves it; no driving, falling or ramming
			else
				Step(state, profile.stats, profile.boosts or NO_BOOSTS, now, dt)
				if Submerged(car.Root.Position) then
					state.wet += dt
				else
					state.wet = 0
					state.lastDry = state.lastGround
				end
				if state.air >= H.FallSeconds or state.wet >= H.SinkSeconds or car.Root.Position.Y < H.KillY then
					-- Fell off the hill: Loot drops the cargo first, then home with the driver.
					local occupant = car.Seat.Occupant
					local character = car.Owner.Character
					local driving = occupant ~= nil and occupant.Parent == character
					Cars.Fell:Fire(player, if state.wet > 0 then state.lastDry else state.lastGround)
					Remove(player)
					if driving and character then
						character:PivotTo(profile.spawn + Vector3.new(0, 4, 0))
					end
					Cars.Spawn(player, profile.spawn)
				else
					table.insert(live, state)
				end
			end
		elseif profile.respawnAt and now >= profile.respawnAt then
			Cars.Spawn(player, profile.spawn)
		end
	end

	for i = 1, #live - 1 do
		for j = i + 1, #live do
			CheckBump(live[i], live[j], now)
		end
	end
end)

Players.PlayerRemoving:Connect(function(player)
	Cars.Despawn(player)
	profiles[player] = nil
end)

return Cars
