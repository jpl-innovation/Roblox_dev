-- Night Run prototype: a co-op road trip in a far-away zone of the same place.
-- Everything is decided here: start checks, driving targets, fuel, damage, part failures,
-- the bandit meter, nights, morning loot stops, landmarks and road chests, payouts.
-- Clients never send numbers.
--
-- Remote contract (RemoteEvent ReplicatedStorage.NightRun). The clients must match it.
-- Client -> server: an action string, plus one number for "Join" and "Ping" only.
--   "Start"          open a crew lobby with you as leader (ModeSelect.client)
--   "Join", leaderId join the open lobby of the player with that UserId (ModeSelect.client)
--   "Go"             lobby leader: start the run now instead of waiting for the countdown
--   "Leave"          leave your lobby (the leader closes it), or leave the run
--   "CashOut"        morning only: vote to cash out; a majority of present members ends the run
--   "Refuel"         pour one jerry can into the tank over RefuelSeconds (within ActionRange of
--                    the car; with a crew of 2+ not by the driver at night)
--   "Repair"         use one repair kit over RepairSeconds: +RepairHealth and fixes one failure
--                    (same rules as Refuel)
--   "Ping", index    show Config.NightRun.Pings[index] to the whole crew (PingCooldown)
-- Server -> client: one table with a Type field.
--   { Type = "Lobbies", List: { { LeaderId: number, Leader: string, Members: { number },
--     Names: { string }, TimeLeft: number (s) } } }   to everyone whenever a lobby changes
--   { Type = "Started", Nights: number, RoadY: number }
--   { Type = "State",                         every SEND_INTERVAL to every crew member
--     Speed: number (km/h), Night: number, Nights: number, Phase: "Night" | "Morning",
--     TimeLeft: number (s), Distance: number (km), Cash: number, Danger: number (0-1),
--     MinSpeed: number (km/h), Fuel: number (0-1), Health: number (0-1),
--     Cans: number, Kits: number,
--     Failures: { string } ("Wrecked", "Engine", "FlatTyre", "Headlight"; repair order),
--     Job: "Refuel" | "Repair" | "", JobLeft: number (s),
--     Driver: number (UserId), Crew: number, Votes: number, VotesNeeded: number }
--   { Type = "Found", Text: string, Parts: { Part }? }   Part shape: src/shared/Parts.luau
--     a container or road chest was opened; Parts (chest only, to the opener) is that
--     player's road parts held this run
--   { Type = "Ping", From: string, Index: number }
--   { Type = "Error", Text: string }
--   { Type = "Ended", Result: "Caught" | "Lost" | "Win" | "CashOut" | "Left",
--     Cash: number, Chrome: number, Parts: number (road parts sent home),
--     Scraps: number (consolation for road parts lost) }   the run ended for you
--   ("Caught" = the bandits caught up, the danger meter filled.)
-- Tag "NightRunTumbleweed": Tumbleweed models the client rolls across the road (visual only,
--   no collision) from attribute RollStart (CFrame) over RollDistance (studs) along its front.
--
-- Crew: the leader's garage car is used. Cash and scrap boxes pay every member in full
-- (not split); scrap boxes pay at once. Road parts (landmark chests) are per player and
-- kept only on a "Win" (the summit); a failed end swaps them for consolation Scraps,
-- a cash-out just loses them.
--
-- Driving: the car is one unanchored welded assembly that hovers just above the road.
-- This script integrates speed and heading from the VehicleSeat input and writes them
-- into a LinearVelocity and an AlignOrientation. The seat gives the driver network
-- ownership, and the constraint properties set here replicate to that client, which
-- simulates them. The targets come only from server state, never from the lagging
-- replicated CFrame, so it works whoever owns the assembly.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Look = require(Shared:WaitForChild("Look"))
local Parts = require(Shared:WaitForChild("Parts"))
local PlayerData = require(script.Parent.PlayerData)
local Garages = require(script.Parent.Garages)
require(script.Parent.AssetLoader) -- waits for the uploaded models
local Assets = require(Shared:WaitForChild("Assets"))

-- Created first so client scripts waiting on it are never stuck.
local remote = Instance.new("RemoteEvent")
remote.Name = "NightRun"
remote.Parent = ReplicatedStorage

local NR = Config.NightRun
local NRArt = Config.NightRunArt
local palette = Config.Palette

-- Tunables not yet in Config.NightRun (listed in the report so they can move there).
local LANE_SPACING = 400 -- studs in X between simultaneous runs
local MAX_RUNS = 8
local METRES_PER_STUD = NR.MetresPerStud
local KMH_PER_STUD_PER_SECOND = 3.6 * METRES_PER_STUD
local SEGMENTS_AHEAD = 3
local SEGMENTS_BEHIND = 1
local DASH_SPACING = 40
local POST_SPACING = 50
local REVERSE_FRACTION = 0.3 -- reverse top speed as a share of top speed
local BRAKE_MULTIPLIER = 2 -- slowing down is this much quicker than Acceleration
local FULL_TURN_SPEED = 20 -- studs/s at which steering reaches full TurnSpeed
local MAX_HEADING = 1 -- radians either side of straight down the road
local RIDE_GAP = 0.4 -- studs between the road and the bottom of the car's collider
local HEIGHT_GAIN = 3 -- ride-height correction, (studs/s) per stud of error
local MAX_LIFT_SPEED = 8 -- studs/s cap on that correction
local FORCE_PER_MASS = 1000 -- LinearVelocity MaxForce per unit of car mass
local STUCK_MIN_SPEED = 45 -- studs/s; above this a blocked car loses its speed
local STUCK_FRACTION = 0.3
local START_GRACE_SECONDS = 3 -- danger meter waits this long at the start of each night
local RESIT_INTERVAL = 1
local SAMPLE_SECONDS = 0.5 -- window for the server-observed speed
local SEND_INTERVAL = 0.1
local CORRIDOR_MARGIN = 10
local END_FADE_SECONDS = 1.2 -- client fades to black before the respawn
local START_COOLDOWN = 3
local MESSAGE_COOLDOWN = 0.2
local MIN_CHARACTER_AGE = 1 -- Main moves new characters home 0.2 s after spawn
local STREAM_TIMEOUT = 5
local ROADSIDE = { "DeadTree1", "DeadTree2", "PineTree", "PineTree", "RoadSign", "BrokenLampPost", "Billboard" }
local ROADSIDE_PER_SEGMENT = 4
local ROADSIDE_MIN_OFFSET = 26 -- studs beyond the road edge; a billboard is 36 wide
local ROADSIDE_MAX_OFFSET = 60
local OBSTACLE_START_SEGMENT = 1 -- no obstacles right at the start line
local CAR_HALF_WIDTH = 3.4 -- chassis collider half size, for hazard hit tests
local CAR_HALF_LENGTH = 6.5
local HIT_MARGIN = 1.5 -- studs; a car this close to an obstacle has hit it
local PARK_SPEED = 0.5 -- studs/s; below this in the morning the crew gets out
local STOP_GAP = 6 -- studs from the road edge to the loot stop's pad
local STOP_WIDTH = 50
local STOP_LENGTH = 100
local LOOT_DISTANCE = 8 -- ProximityPrompt range
local LOOT_SLACK = 4 -- extra studs the server allows for lag
local LOOT_SCRAPS_PER_NIGHT = 2 -- a scrap box gives every member this times the night number
local LANDMARK_WIDTH = 90 -- studs from the road edge; a normal stop is STOP_WIDTH
local LANDMARK_LENGTH = 140 -- a normal stop is STOP_LENGTH
-- Crashed Cargo Plane landmark: Raea's CargoPlaneCrashed (markers as the other landmark models)
-- when it is loaded, else the flying CargoPlane posed as a crash with markers made around it.
-- Here, not in Config.NightRunArt, until the crashed model joins that list.
local CRASH_NAME = "Crashed Cargo Plane"
local CRASH_MODEL = "CargoPlaneCrashed"
local CRASH_STAND_IN = "CargoPlane"
local CRASH_CENTRE = Config.NightRunArt.CrashCentre
local CRASH_YAW = Config.NightRunArt.CrashYaw
local CRASH_PITCH = Config.NightRunArt.CrashPitch
local CRASH_ROLL = Config.NightRunArt.CrashRoll
-- Markers in the plane's flat (yaw-only) frame on the pad, clear of its 44 x 34 footprint.
local CRASH_SPOTS = {
	ChestSpot = Vector3.new(0, 0, -26), -- off the buried nose
	LootSpot1 = Vector3.new(-27, 0, -4), -- past the low wing tip
	LootSpot2 = Vector3.new(27, 0, 4), -- under the raised wing tip
	LootSpot3 = Vector3.new(-9, 0, 23), -- behind the tail
	LootSpot4 = Vector3.new(9, 0, 23),
}
local CHEST_HOLD_SECONDS = 1

-- Repair order; also the failures that can happen at random.
local FAILURE_ORDER = { "Engine", "FlatTyre", "Headlight" }

-- Look and prompt text of each container kind at a loot stop.
local CONTAINERS = {
	Fuel = { Size = Vector3.new(1.6, 2.2, 1), Color = palette.Red, Text = "Take jerry can" },
	Kit = { Size = Vector3.new(2, 1.4, 1.4), Color = palette.White, Text = "Take repair kit" },
	Cash = { Size = Vector3.new(2, 1.6, 2), Color = palette.Green, Text = "Grab cash" },
	Scraps = { Size = Vector3.new(3, 2, 3), Color = palette.Orange, Text = "Dig through scrap" },
}

-- Road chest odds as rarity -> weight, and the text shown on every chest (same table).
local chestWeights, chestOddsText = {}, {}
do
	local total = 0
	for _, row in Config.RoadChest.Odds do
		total += row.Weight
	end
	for _, row in Config.RoadChest.Odds do
		chestWeights[row.Rarity] = row.Weight
		table.insert(chestOddsText, string.format("%s %g%%", Config.Rarities[row.Rarity].Name, row.Weight / total * 100))
	end
end

local roadHalf = NR.RoadWidth / 2
local segmentLength = NR.RoadSegmentLength

local runs = {} -- player -> run (every crew member points at the same run)
local allRuns = {} -- run -> true while it is being simulated
local lobbies = {} -- leader -> { leader, members = { Player }, endsAt }
local slots = {} -- slot index -> true while a run world exists there
local starting = {} -- player -> true while a start is in progress
local spawnedAt = {} -- player -> os.clock() of the latest CharacterAdded
local lastMessage = {} -- player -> os.clock()
local lastStart = {} -- player -> os.clock()
local lastPing = {} -- player -> os.clock()

local function MakePart(props): Part
	local part = Instance.new("Part")
	part.Anchored = true
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	for key, value in props do
		(part :: any)[key] = value
	end
	return part
end

-- Props the car drives through: their Collider helpers would block it.
local function NoCollide(model: Model)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.CanCollide = false
			part.CanTouch = false
		end
	end
end

local function Send(player: Player, payload)
	if player.Parent == Players then
		pcall(remote.FireClient, remote, player, payload)
	end
end

local function Refuse(player: Player, text: string)
	Send(player, { Type = "Error", Text = text })
end

-- leaderstats values are read loosely because Main.server.luau owns them.
local function GetStat(player: Player, name: string): any
	local stats = player:FindFirstChild("leaderstats")
	local stat = stats and stats:FindFirstChild(name)
	if stat and (stat:IsA("IntValue") or stat:IsA("NumberValue")) then
		return stat
	end
	return nil
end

local function Alive(player: Player): Humanoid?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return if humanoid and humanoid.Health > 0 then humanoid else nil
end

-- The member's humanoid if alive and within BoardRange of the car.
local function Near(run, player: Player): Humanoid?
	local humanoid = Alive(player)
	local rootPart = humanoid and humanoid.RootPart
	return if rootPart and (rootPart.Position - run.root.Position).Magnitude <= NR.BoardRange then humanoid else nil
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
	if current and (current:IsA("Seat") or current:IsA("VehicleSeat")) then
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

-- Picks a key of weights (any table of key -> weight) at random by weight.
local function PickWeighted(rng: Random, weights: { [any]: number }): any
	local total = 0
	for _, weight in weights do
		total += weight
	end
	local roll = rng:NextNumber(0, total)
	local last
	for key, weight in weights do
		last = key
		roll -= weight
		if roll <= 0 then
			return key
		end
	end
	return last
end

-- Difficulty row of a night (Config.NightRun.Ramp).
local function Ramp(night: number)
	return NR.Ramp[math.clamp(night, 1, #NR.Ramp)]
end

local function NightLength(night: number): number
	return NR.NightSeconds + (night - 1) * NR.NightSecondsStep
end

local function MorningLength(night: number): number
	return NR.MorningSeconds - (night - 1) * NR.MorningSecondsStep
end

-- Stats of the leader's garage car. Every run reads these, never Config.NightRun directly.
-- Each bolted part scales its stat by its multiplier (Parts.Multiplier: rarity range and roll).
local function GetCarStats(leader: Player)
	local bolted = Garages.GetSlots(leader)
	local function bonus(slot: string): number
		local part = bolted[slot]
		return part and Parts.Multiplier(part) or 1
	end
	return {
		TopSpeedKmh = NR.TopSpeedKmh * bonus("Engine"),
		Acceleration = NR.Acceleration * bonus("Turbo"),
		TurnSpeed = NR.TurnSpeed * bonus("Tyres"),
		FlatChance = NR.SpikeFlatChance / bonus("Tyres"),
		ObstacleSpeedLoss = NR.ObstacleSpeedLoss / bonus("Suspension"),
		FuelCapacity = NR.FuelCapacity * bonus("FuelTank"),
		Health = NR.Health * bonus("Armour") * (1 + (bonus("BodyKit") - 1) * NR.BodyKitShare),
		HeadlightRange = NR.HeadlightRange * bonus("Headlights"),
	}
end

---------------------------------------------------------------------------
-- Road
---------------------------------------------------------------------------
local function BuildSegment(run, index: number)
	local folder = Instance.new("Folder")
	folder.Name = "Segment" .. index
	local x, y = run.laneX, run.roadY
	local z0 = run.startZ + index * segmentLength
	local zc = z0 + segmentLength / 2

	-- A RoadSegment asset replaces the painted road, lines, posts and reflectors; the
	-- block road and barriers stay as invisible colliders under it, the ground stays.
	local art = Assets.Place("RoadSegment", CFrame.new(x, y, zc) * CFrame.Angles(0, math.pi, 0), folder, Vector2.new(NR.RoadWidth + 4, segmentLength))
	MakePart({
		Name = "Road",
		Size = Vector3.new(NR.RoadWidth, 2, segmentLength),
		Position = Vector3.new(x, y - 1, zc),
		Material = Enum.Material.Asphalt,
		Color = palette.Dark,
		Transparency = art and 1 or 0,
		Parent = folder,
	})
	MakePart({
		Name = "Ground",
		Size = Vector3.new(LANE_SPACING - 40, 1, segmentLength),
		Position = Vector3.new(x, y - 1.5, zc),
		Material = Enum.Material.Grass,
		Color = palette.Ground,
		Parent = folder,
	})

	-- Roadside dressing: only appears once the artist's props are imported. Signs and
	-- billboards front -Z, which faces the oncoming car.
	for _ = 1, ROADSIDE_PER_SEGMENT do
		local side = run.rng:NextInteger(0, 1) * 2 - 1
		local offset = roadHalf + run.rng:NextNumber(ROADSIDE_MIN_OFFSET, ROADSIDE_MAX_OFFSET)
		local at = CFrame.new(x + side * offset, y - 1, z0 + run.rng:NextNumber(0, segmentLength))
		Assets.Place(ROADSIDE[run.rng:NextInteger(1, #ROADSIDE)], at, folder)
	end

	for _, side in { -1, 1 } do
		MakePart({
			Name = "Barrier",
			Size = Vector3.new(2, 3, segmentLength),
			Position = Vector3.new(x + side * (roadHalf + 1), y + 1.5, zc),
			Material = Enum.Material.Concrete,
			Color = palette.Road,
			Transparency = art and 1 or 0,
			Parent = folder,
		})
		if art then
			continue
		end
		MakePart({
			Name = "EdgeLine",
			Size = Vector3.new(0.6, 0.1, segmentLength),
			Position = Vector3.new(x + side * (roadHalf - 1.5), y + 0.05, zc),
			Color = palette.Yellow,
			CanCollide = false,
			Parent = folder,
		})
		-- Three lanes: dashes on the two lane lines.
		for dash = 0, segmentLength / DASH_SPACING - 1 do
			MakePart({
				Name = "Dash",
				Size = Vector3.new(0.5, 0.1, 10),
				Position = Vector3.new(x + side * NR.RoadWidth / 6, y + 0.05, z0 + (dash + 0.5) * DASH_SPACING),
				Color = palette.White,
				CanCollide = false,
				Parent = folder,
			})
		end
		for post = 0, segmentLength / POST_SPACING - 1 do
			local postZ = z0 + (post + 0.5) * POST_SPACING
			MakePart({
				Name = "Post",
				Size = Vector3.new(0.5, 4, 0.5),
				Position = Vector3.new(x + side * (roadHalf + 4), y + 2, postZ),
				Material = Enum.Material.Metal,
				Color = palette.White,
				Parent = folder,
			})
			-- Reflector faces oncoming traffic (-Z side of the post).
			MakePart({
				Name = "Reflector",
				Size = Vector3.new(0.6, 0.6, 0.2),
				Position = Vector3.new(x + side * (roadHalf + 4), y + 3.6, postZ - 0.35),
				Material = Enum.Material.Neon,
				Color = palette.Orange,
				CanCollide = false,
				CastShadow = false,
				Parent = folder,
			})
		end
	end

	-- Hazards are solid parts for the physics plus a box the server tests the car against.
	local hazards = {}
	if index >= OBSTACLE_START_SEGMENT then
		local ramp = Ramp(run.night)
		local rng = run.rng
		local count = ramp.Obstacles
		for i = 1, count do
			-- One obstacle per band along the segment, so the road is never fully blocked.
			local oz = z0 + (i - 0.5) * segmentLength / count + rng:NextNumber(-15, 15)
			local ox = x + rng:NextNumber(-(roadHalf - 6), roadHalf - 6)
			-- Wreck1-3 / Roadblock1-2 assets replace the blocks, scaled to the same footprint.
			if rng:NextNumber(0, 1) < ramp.WreckShare then
				local base = CFrame.new(ox, y, oz) * CFrame.Angles(0, rng:NextNumber(-0.6, 0.6), 0)
				table.insert(hazards, { kind = "Obstacle", cframe = base, half = Vector3.new(3.5, 0, 6.5) })
				if Assets.Place("Wreck" .. rng:NextInteger(1, 3), base, folder, Vector2.new(7, 13)) then
					continue
				end
				MakePart({
					Name = "Wreck",
					Size = Vector3.new(7, 2.6, 13),
					CFrame = base * CFrame.new(0, 1.3, 0),
					Material = Enum.Material.Metal,
					Color = palette.Road,
					Parent = folder,
				})
				MakePart({
					Name = "WreckCabin",
					Size = Vector3.new(6, 1.8, 6),
					CFrame = base * CFrame.new(0, 3.5, 1),
					Material = Enum.Material.Metal,
					Color = palette.Dark,
					Parent = folder,
				})
			else
				local base = CFrame.new(ox, y, oz)
				table.insert(hazards, { kind = "Obstacle", cframe = base, half = Vector3.new(5, 0, 1) })
				if Assets.Place("Roadblock" .. rng:NextInteger(1, 2), base, folder, Vector2.new(12, 3)) then
					continue
				end
				MakePart({
					Name = "Roadblock",
					Size = Vector3.new(10, 3, 2),
					Position = Vector3.new(ox, y + 1.5, oz),
					Material = Enum.Material.Concrete,
					Color = palette.Orange,
					Parent = folder,
				})
			end
		end
		-- Spike strips cover one half of the road, so there is always a way past.
		for _ = 1, ramp.Spikes do
			local base = CFrame.new(x + (rng:NextInteger(0, 1) * 2 - 1) * roadHalf / 2, y, z0 + rng:NextNumber(20, segmentLength - 20))
			MakePart({
				Name = "Spikes",
				Size = Vector3.new(roadHalf, 0.3, 2),
				CFrame = base * CFrame.new(0, 0.15, 0),
				Material = Enum.Material.Metal,
				Color = palette.White,
				CanCollide = false,
				Parent = folder,
			})
			table.insert(hazards, { kind = "Spikes", cframe = base, half = Vector3.new(roadHalf / 2, 0, 1) })
		end
		-- Puddles only count as a hazard when the model is there to see.
		for _ = 1, NRArt.PuddlesPerSegment do
			-- y + 0.06: just above the RoadSegment's surface collider (0.05 thick)
			local base = CFrame.new(x + rng:NextNumber(-(roadHalf - 6), roadHalf - 6), y + 0.06, z0 + rng:NextNumber(20, segmentLength - 20))
			local puddle = Assets.Place("Puddle", base * CFrame.Angles(0, rng:NextNumber(0, 2 * math.pi), 0), folder)
			if puddle then
				NoCollide(puddle)
				table.insert(hazards, { kind = "Puddle", cframe = base, half = Vector3.new(3, 0, 3) })
			end
		end
	end

	-- Tumbleweeds: placed at one road side facing across; the client rolls them (visual only).
	for _ = 1, NRArt.TumbleweedsPerSegment do
		local dir = run.rng:NextInteger(0, 1) * 2 - 1
		local start = Vector3.new(x - dir * (roadHalf + NRArt.TumbleweedMargin), y, z0 + run.rng:NextNumber(0, segmentLength))
		local weed = Assets.Place("Tumbleweed", CFrame.lookAt(start, start + Vector3.xAxis * dir), folder)
		if weed then
			NoCollide(weed)
			weed:SetAttribute("RollStart", weed:GetPivot())
			weed:SetAttribute("RollDistance", 2 * (roadHalf + NRArt.TumbleweedMargin))
			CollectionService:AddTag(weed, "NightRunTumbleweed")
		end
	end

	folder.Parent = run.folder
	run.segments[index] = folder
	run.hazards[index] = hazards
end

---------------------------------------------------------------------------
-- Car (built nose = -Z in local space, then turned to face +Z down the road)
---------------------------------------------------------------------------
-- The block-built body; visual(name, size, offset, color, material) makes a welded part.
local function BuildBlockCar(run, visual)
	local metal, neon, glass = Enum.Material.Metal, Enum.Material.Neon, Enum.Material.Glass
	visual("Body", Vector3.new(7.2, 1.8, 13.6), Vector3.new(0, 2, 0), palette.Purple, metal)
	local cabin = visual("Cabin", Vector3.new(6.2, 2.2, 6.6), Vector3.new(0, 4, 1), palette.Dark, glass)
	cabin.Transparency = 0.4
	visual("Roof", Vector3.new(6.4, 0.3, 5.6), Vector3.new(0, 5.25, 1.2), palette.Purple, metal)
	visual("Spoiler", Vector3.new(7, 0.3, 1.2), Vector3.new(0, 3.05, 6.2), palette.Dark, metal)
	local frontBumper = visual("FrontBumper", Vector3.new(7.4, 0.9, 0.8), Vector3.new(0, 1.5, -7), palette.Dark, metal)
	visual("RearBumper", Vector3.new(7.4, 0.9, 0.8), Vector3.new(0, 1.5, 7), palette.Dark, metal)
	run.lamps = {} -- [1] left, [2] right, matching run.lights
	for _, side in { -1, 1 } do
		table.insert(run.lamps, visual("Headlamp", Vector3.new(1.4, 0.6, 0.2), Vector3.new(side * 2.5, 2.3, -6.85), Config.Headlight.Color, neon))
		visual("TailLight", Vector3.new(1.6, 0.5, 0.2), Vector3.new(side * 2.6, 2.4, 6.85), palette.Red, neon)
		for _, wz in { -4.4, 4.4 } do
			-- Cylinder axis is local X, which is already the axle direction.
			local wheel = visual("Wheel", Vector3.new(1.4, 2.6, 2.6), Vector3.new(side * 3.5, 1.3, wz), palette.Dark, Enum.Material.SmoothPlastic)
			wheel.Shape = Enum.PartType.Cylinder
		end
	end
	-- The bumper's -Z face is the car's nose, so the spotlights shine forward.
	Look.AddHeadlights(frontBumper)
	run.lights = {}
	for _, name in { "HeadlightLeft", "HeadlightRight" } do
		local light = frontBumper:FindFirstChild(name):FindFirstChildOfClass("SpotLight") :: SpotLight
		light.Range = run.stats.HeadlightRange
		table.insert(run.lights, light)
	end
end

local function BuildCar(run, base: CFrame)
	local model = Instance.new("Model")
	model.Name = "GetawayCar"
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic

	-- Invisible collider and assembly root. Local y = 0 is the road surface.
	local chassis = MakePart({
		Name = "Chassis",
		Size = Vector3.new(CAR_HALF_WIDTH * 2, 2.6, CAR_HALF_LENGTH * 2),
		CFrame = base * CFrame.new(0, RIDE_GAP + 1.3, 0),
		Transparency = 1,
		CastShadow = false,
		CustomPhysicalProperties = PhysicalProperties.new(5, 0, 0, 100, 100),
		Parent = model,
	})
	model.PrimaryPart = chassis

	local function visual(name: string, size: Vector3, offset: Vector3, color: Color3, material: Enum.Material): Part
		local part = MakePart({
			Name = name,
			Size = size,
			CFrame = base * CFrame.new(offset),
			Color = color,
			Material = material,
			CanCollide = false,
			CanTouch = false,
			CanQuery = false,
			Massless = true,
			Parent = model,
		})
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = chassis
		weld.Part1 = part
		weld.Parent = part
		return part
	end

	-- The PlayerCar asset (else the round-2 GetawayCar) replaces the block body (visual only, welded to the chassis);
	-- its HeadlightL / HeadlightR parts get one SpotLight each.
	local art = Assets.Place("PlayerCar", base, model) or Assets.Place("GetawayCar", base, model)
	local lampL = art and art:FindFirstChild("HeadlightL", true)
	local lampR = art and art:FindFirstChild("HeadlightR", true)
	if art and lampL and lampL:IsA("BasePart") and lampR and lampR:IsA("BasePart") then
		for _, part in art:GetDescendants() do
			if part:IsA("BasePart") then
				part.Anchored = false -- assets arrive anchored; an anchored weld would pin the car
				part.CanCollide = false
				part.CanTouch = false
				part.CanQuery = false
				part.Massless = true
				local follows = part:GetAttribute("Follows")
				if string.match(part.Name, "^Wheel") or (type(follows) == "string" and string.match(follows, "^Wheel")) then
					-- Wheels and what rides on them: a Weld at the axle, which each client
					-- turns locally (NightRun.client) so spinning costs no network traffic.
					local weld = Instance.new("Weld")
					weld.Name = "WheelWeld"
					weld.Part0 = chassis
					weld.Part1 = part
					weld.C0 = chassis.CFrame:ToObjectSpace(part:GetPivot())
					weld.C1 = part.PivotOffset
					weld.Parent = part
				else
					local weld = Instance.new("WeldConstraint")
					weld.Part0 = chassis
					weld.Part1 = part
					weld.Parent = part
				end
			end
		end
		run.lamps = { lampL, lampR }
		run.lights = {}
		for _, lamp in run.lamps do
			-- Aim along the chassis nose, not the lamp mesh's own axes (assets may be flipped).
			local attachment = Instance.new("Attachment")
			attachment.Parent = lamp
			local nose = chassis.CFrame.LookVector
			local at = lamp.Position + nose * (lamp.Size.Magnitude / 2 + 0.3)
			attachment.WorldCFrame = CFrame.lookAt(at, at + nose)
			local light = Instance.new("SpotLight")
			light.Face = Enum.NormalId.Front
			light.Angle = Config.Headlight.Angle
			light.Brightness = Config.Headlight.Brightness
			light.Color = Config.Headlight.Color
			light.Shadows = true
			light.Range = run.stats.HeadlightRange
			light.Parent = attachment
			table.insert(run.lights, light)
		end
	else
		if art then
			warn("[NightThief] Night Run car asset needs HeadlightL and HeadlightR parts; using the block car")
			art:Destroy()
		end
		BuildBlockCar(run, visual)
	end

	-- Seat 1 drives; the other NR.MaxCrew - 1 are passenger seats (front right, then the back).
	run.seats = {}
	for i, offset in { Vector3.new(-1.5, 1.5, 0), Vector3.new(1.5, 1.5, 0), Vector3.new(-1.5, 1.5, 3), Vector3.new(1.5, 1.5, 3) } do
		if i > NR.MaxCrew then
			break
		end
		local seat: any -- Seat or VehicleSeat
		if i == 1 then
			local driverSeat = Instance.new("VehicleSeat")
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
		local seatWeld = Instance.new("WeldConstraint")
		seatWeld.Part0 = chassis
		seatWeld.Part1 = seat
		seatWeld.Parent = seat
		table.insert(run.seats, seat)
	end

	local attachment = Instance.new("Attachment")
	attachment.Name = "DriveAttachment"
	attachment.Parent = chassis

	local mass = chassis:GetMass()
	local linear = Instance.new("LinearVelocity")
	linear.Attachment0 = attachment
	linear.RelativeTo = Enum.ActuatorRelativeTo.World
	linear.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
	linear.MaxForce = (mass + 100) * FORCE_PER_MASS -- headroom for gravity and the driver
	linear.VectorVelocity = Vector3.zero
	linear.Parent = chassis

	local align = Instance.new("AlignOrientation")
	align.Mode = Enum.OrientationAlignmentMode.OneAttachment
	align.Attachment0 = attachment
	align.RigidityEnabled = false -- smooths heading updates that arrive at network rate
	align.MaxTorque = math.huge
	align.Responsiveness = 25
	align.CFrame = CFrame.Angles(0, run.yaw, 0)
	align.Parent = chassis

	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.Anchored = false
		end
	end
	model.Parent = run.folder

	run.root = chassis
	run.seat = run.seats[1] :: VehicleSeat
	run.linear = linear
	run.align = align
	run.rideY = run.roadY + RIDE_GAP + 1.3 -- chassis centre height
end

---------------------------------------------------------------------------
-- Failures and repairs
---------------------------------------------------------------------------
local function SetHeadlight(run, index: number, on: boolean)
	run.lights[index].Enabled = on
	local lamp = run.lamps[index]
	lamp.Material = on and Enum.Material.Neon or Enum.Material.SmoothPlastic
	lamp.Color = on and Config.Headlight.Color or palette.Dark
end

local function Fail(run, kind: string)
	if run.failures[kind] then
		return
	end
	if kind == "FlatTyre" then
		run.failures.FlatTyre = run.rng:NextInteger(0, 1) * 2 - 1 -- side the car pulls to
	elseif kind == "Headlight" then
		local index = run.rng:NextInteger(1, 2)
		run.failures.Headlight = index
		SetHeadlight(run, index, false)
	else
		run.failures[kind] = true
	end
end

local function FixOne(run)
	for _, kind in FAILURE_ORDER do
		local value = run.failures[kind]
		if value then
			if kind == "Headlight" then
				SetHeadlight(run, value, true)
			end
			run.failures[kind] = nil
			return
		end
	end
end

-- Refuel and Repair: the can or kit is used up at once, the effect lands when the job ends.
local function StartJob(run, player: Player, kind: string, now: number)
	local character = player.Character
	local rootPart = character and character.PrimaryPart
	if not rootPart or (rootPart.Position - run.root.Position).Magnitude > NR.ActionRange then
		Refuse(player, "Get back to the car first.")
		return
	end
	if #run.crew > 1 and player == run.driver and run.phase == "Night" then
		Refuse(player, "You drive! A passenger can do this.")
		return
	end
	if run.job then
		Refuse(player, "Busy, wait a moment.")
		return
	end
	if kind == "Refuel" then
		if run.cans < 1 then
			Refuse(player, "No jerry cans. Find some at a morning stop.")
		elseif run.fuel >= run.stats.FuelCapacity then
			Refuse(player, "The tank is full.")
		else
			run.cans -= 1
			run.job = { kind = kind, ends = now + NR.RefuelSeconds }
		end
	else
		if run.kits < 1 then
			Refuse(player, "No repair kits. Find some at a morning stop.")
		elseif run.health >= run.stats.Health and next(run.failures) == nil then
			Refuse(player, "Nothing to repair.")
		else
			run.kits -= 1
			run.job = { kind = kind, ends = now + NR.RepairSeconds }
		end
	end
end

local function FinishJob(run)
	local job = run.job
	run.job = nil
	if job.kind == "Refuel" then
		run.fuel = math.min(run.stats.FuelCapacity, run.fuel + NR.JerryCanFuel)
	else
		run.health = math.min(run.stats.Health, run.health + NR.RepairHealth)
		FixOne(run)
	end
end

---------------------------------------------------------------------------
-- Morning loot stop: block-built beside the road, destroyed when the night starts
---------------------------------------------------------------------------
local function Loot(run, kind: string): string
	if kind == "Fuel" then
		run.cans += 1
		return "+1 Jerry can"
	elseif kind == "Kit" then
		run.kits += 1
		return "+1 Repair kit"
	elseif kind == "Cash" then
		local amount = NR.LootCashPerNight * run.night
		run.cash += amount
		return "+$" .. amount
	end
	-- Scraps: paid at once to every member, so they are never lost with the run.
	local amount = LOOT_SCRAPS_PER_NIGHT * run.night
	for _, member in run.crew do
		PlayerData.AddScraps(member, amount)
	end
	return string.format("+%d Scraps each", amount)
end

local function AddContainer(run, folder: Folder, at: CFrame, kind: string)
	local look = CONTAINERS[kind]
	local part = MakePart({
		Name = kind,
		Size = look.Size,
		CFrame = at * CFrame.new(0, look.Size.Y / 2, 0),
		Color = look.Color,
		Parent = folder,
	})
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = look.Text
	prompt.HoldDuration = NR.LootHoldSeconds
	prompt.MaxActivationDistance = LOOT_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Parent = part
	prompt.Triggered:Connect(function(player)
		local character = player.Character
		local rootPart = character and character.PrimaryPart
		if
			runs[player] ~= run
			or run.ended
			or run.phase ~= "Morning"
			or not prompt.Parent
			or not rootPart
			or (rootPart.Position - part.Position).Magnitude > LOOT_DISTANCE + LOOT_SLACK
		then
			return
		end
		prompt:Destroy()
		part.Transparency = 0.6
		local text = Loot(run, kind)
		for _, member in run.crew do
			Send(member, { Type = "Found", Text = text })
		end
	end)
end

-- Road chest: free (no Robux or Chrome), so no PolicyService paid-random check is needed.
-- Every crew member may open it once for themselves; the server rolls the part.
-- Swings a model's hinged parts (the RoadChest Lid and the parts that follow it) from
-- JointMin to JointMax about their own pivot (the hinge), axis in Root space.
local function OpenLid(model: Model)
	local root = model.PrimaryPart :: BasePart
	local hinged = {}
	for _, part in model:GetDescendants() do
		local axis, min, max = part:GetAttribute("JointAxis"), part:GetAttribute("JointMin"), part:GetAttribute("JointMax")
		if part:IsA("BasePart") and part:GetAttribute("JointKind") == "hinge" and typeof(axis) == "Vector3" and type(min) == "number" and type(max) == "number" then
			table.insert(hinged, { part = part, rest = part:GetPivot(), axis = root.CFrame:VectorToWorldSpace(axis), min = min, max = max })
		end
	end
	local function Turned(h, angle: number): CFrame
		return CFrame.new(h.rest.Position) * CFrame.fromAxisAngle(h.axis, math.rad(angle)) * h.rest.Rotation
	end
	-- The right-hand rule on PARTS.md's Lid numbers (hinge at the back, axis -X) would swing
	-- the lid down into the box, so take whichever direction lifts it.
	-- ponytail: drop this once Studio shows which way the artist meant.
	local sign = 1
	for _, h in hinged do
		if h.part.Name == "Lid" then
			local up = Turned(h, h.max):PointToWorldSpace(h.part.PivotOffset:Inverse().Position)
			local down = Turned(h, -h.max):PointToWorldSpace(h.part.PivotOffset:Inverse().Position)
			sign = if up.Y >= down.Y then 1 else -1
		end
	end
	local value = Instance.new("NumberValue")
	value.Changed:Connect(function(t: number)
		for _, h in hinged do
			h.part:PivotTo(Turned(h, sign * (h.min + (h.max - h.min) * t)))
		end
	end)
	value.Parent = model
	TweenService:Create(value, TweenInfo.new(NRArt.LidOpenSeconds, Enum.EasingStyle.Quad), { Value = 1 }):Play()
end

local function AddChest(run, folder: Folder, at: CFrame)
	-- The RoadChest model replaces the block chest; prompt and label sit on its Root.
	local model = Assets.Place("RoadChest", at, folder)
	local chest: BasePart
	if model and model.PrimaryPart then
		chest = model.PrimaryPart
	else
		if model then
			model:Destroy()
			model = nil
		end
		chest = MakePart({
			Name = "RoadChest",
			Size = Vector3.new(4, 2.4, 2.6),
			CFrame = at * CFrame.new(0, 1.2, 0),
			Color = Config.Rarities[#Config.Rarities].Color,
			Material = Enum.Material.Wood,
			Parent = folder,
		})
		MakePart({
			Name = "Lid",
			Size = Vector3.new(4.2, 0.6, 2.8),
			CFrame = at * CFrame.new(0, 2.7, 0),
			Color = palette.Yellow,
			Material = Enum.Material.Metal,
			Parent = folder,
		})
	end

	local odds = Instance.new("BillboardGui")
	odds.Size = UDim2.fromScale(12, 2.4) -- studs
	odds.StudsOffset = Vector3.new(0, 4, 0)
	odds.MaxDistance = 80
	odds.Parent = chest
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Config.Ui.Font
	label.TextScaled = true
	label.TextColor3 = Config.Ui.TextColor
	label.TextStrokeTransparency = 0
	label.Text = "ROAD CHEST\n" .. table.concat(chestOddsText, " · ")
	label.Parent = odds

	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Open road chest"
	prompt.ObjectText = "One each"
	prompt.HoldDuration = CHEST_HOLD_SECONDS
	prompt.MaxActivationDistance = LOOT_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Parent = chest

	local opened = {} -- player -> true
	prompt.Triggered:Connect(function(player)
		local character = player.Character
		local rootPart = character and character.PrimaryPart
		if
			runs[player] ~= run
			or run.ended
			or run.phase ~= "Morning"
			or not rootPart
			or (rootPart.Position - chest.Position).Magnitude > LOOT_DISTANCE + LOOT_SLACK
		then
			return
		end
		if opened[player] then
			Refuse(player, "You already opened this chest. Let the crew have a go!")
			return
		end
		if model and next(opened) == nil then
			OpenLid(model) -- stays open; each member still opens it once for themselves
		end
		opened[player] = true
		local rarity = PickWeighted(run.rng, chestWeights)
		local part = PlayerData.NewPart(Config.Slots[run.rng:NextInteger(1, #Config.Slots)], rarity)
		part.Road = true
		local held = run.roadParts[player] or {}
		run.roadParts[player] = held
		table.insert(held, part)
		local name = string.format("%s %s (%s)", Config.Rarities[rarity].Name, part.Slot, Parts.Grade(part))
		Send(player, { Type = "Found", Text = "Road part: " .. name .. "! Reach the summit to keep it.", Parts = held })
		for _, member in run.crew do
			if member ~= player then
				Send(member, { Type = "Found", Text = player.DisplayName .. " found " .. name .. "!" })
			end
		end
	end)
end

-- Block-built landmark behind the stop's containers: two towers, a gate and a big name sign.
local function BuildLandmark(block, name: string, color: Color3)
	local stone = Enum.Material.Slate
	for _, z in { -30, 30 } do
		block(Vector3.new(14, 36, 14), Vector3.new(60, 18, z), color, stone)
		block(Vector3.new(16, 3, 16), Vector3.new(60, 37.5, z), palette.Dark, stone)
	end
	block(Vector3.new(10, 8, 46), Vector3.new(60, 28, 0), color, stone) -- gate top
	block(Vector3.new(2, 2, 60), Vector3.new(LANDMARK_WIDTH - 2, 1, 0), palette.Dark, stone) -- back wall

	-- Sign on two posts, facing the road (-X), where the crew stands.
	for _, z in { -14, 14 } do
		block(Vector3.new(1, 14, 1), Vector3.new(30, 7, z), palette.Dark, Enum.Material.Wood)
	end
	local sign = block(Vector3.new(1, 7, 34), Vector3.new(30, 15, 0), palette.Yellow, Enum.Material.Wood)
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Left
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 25
	gui.Parent = sign
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Config.Ui.Font
	label.TextScaled = true
	label.TextColor3 = palette.Dark
	label.Text = name
	label.Parent = gui
end

-- The flying CargoPlane as the Crashed Cargo Plane: anchored (nothing spins its props), posed
-- nose down with a wing raised, gear gone, and the landmark markers made on the pad around it
-- (facing the road like the other models'; CarPad at the usual x = 2, so it shifts nothing).
local function StageCrash(origin: CFrame, folder: Folder): Model?
	local flat = origin * CFrame.new(CRASH_CENTRE.X, 0, CRASH_CENTRE.Z) * CFrame.Angles(0, math.rad(CRASH_YAW), 0)
	local pose = flat * CFrame.new(0, CRASH_CENTRE.Y, 0) * CFrame.Angles(math.rad(CRASH_PITCH), 0, 0) * CFrame.Angles(0, 0, math.rad(CRASH_ROLL))
	local plane = Assets.Place(CRASH_STAND_IN, pose, folder)
	if plane then
		for _, part in plane:GetDescendants() do
			if part:IsA("BasePart") and string.sub(part.Name, 1, 4) == "Gear" then
				part.Transparency = 1
				part.CanCollide = false
			end
		end
		local facing = origin.Rotation * CFrame.Angles(0, math.pi / 2, 0)
		local function marker(name: string, at: Vector3)
			MakePart({
				Name = name,
				Size = Vector3.one,
				CFrame = CFrame.new(at) * facing,
				Transparency = 1,
				CanCollide = false,
				CanQuery = false,
				CanTouch = false,
				Parent = plane,
			})
		end
		for name, offset in CRASH_SPOTS do
			marker(name, flat:PointToWorldSpace(offset))
		end
		marker("CarPad", origin:PointToWorldSpace(Vector3.new(2, 0, 0)))
	end
	return plane
end

local function BuildStop(run, stopZ: number)
	local folder = Instance.new("Folder")
	folder.Name = "Stop"
	local rng = run.rng
	local landmark = run.landmarks[run.night]
	-- Origin: the pad's road-side edge at its top surface; +X points away from the road.
	local origin = CFrame.new(run.laneX + roadHalf + STOP_GAP, run.roadY - 0.5, stopZ)
	local function block(size: Vector3, offset: Vector3, color: Color3, material: Enum.Material?): Part
		return MakePart({
			Size = size,
			CFrame = origin * CFrame.new(offset),
			Color = color,
			Material = material or Enum.Material.SmoothPlastic,
			Parent = folder,
		})
	end

	local width = landmark and LANDMARK_WIDTH or STOP_WIDTH
	local length = landmark and LANDMARK_LENGTH or STOP_LENGTH
	block(Vector3.new(width, 1, length), Vector3.new(width / 2, -0.5, 0), palette.Floor, Enum.Material.Concrete)
	local stopType = NR.StopTypes[rng:NextInteger(1, #NR.StopTypes)]
	local metal = Enum.Material.Metal
	-- A landmark model faces the road (front -Z along world -X) with its CarPad where the
	-- crew gets out beside the parked car (x = 2); loot goes on LootSpot1-4, the chest on ChestSpot.
	local landmarkArt = landmark
		and landmark.model
		and (if landmark.model == CRASH_STAND_IN then StageCrash(origin, folder) else Assets.Place(landmark.model, origin * CFrame.Angles(0, math.pi / 2, 0), folder))
	local lootSpots: { CFrame } = {}
	if landmarkArt then
		local pad = landmarkArt:FindFirstChild("CarPad")
		if pad and pad:IsA("BasePart") then
			local shift = origin:PointToWorldSpace(Vector3.new(2, 0, 0)) - pad.Position
			landmarkArt:PivotTo(landmarkArt:GetPivot() + Vector3.new(shift.X, 0, shift.Z))
		end
		for i = 1, 4 do
			local spot = landmarkArt:FindFirstChild("LootSpot" .. i)
			if spot and spot:IsA("BasePart") then
				table.insert(lootSpots, spot.CFrame)
			end
		end
	end
	if landmark then
		folder.Name = "Landmark"
		local chestSpot = landmarkArt and landmarkArt:FindFirstChild("ChestSpot")
		if not landmarkArt then
			BuildLandmark(block, landmark.name, landmark.color)
		end
		AddChest(run, folder, if chestSpot and chestSpot:IsA("BasePart") then chestSpot.CFrame else origin * CFrame.new(22, 0, 0))
	elseif stopType.Name == "GasStation" then
		block(Vector3.new(20, 1, 30), Vector3.new(16, 9.5, 0), palette.White) -- canopy
		for _, px in { 7, 25 } do
			for _, pz in { -13, 13 } do
				block(Vector3.new(1, 9, 1), Vector3.new(px, 4.5, pz), palette.White)
			end
		end
		for _, pz in { -6, 6 } do
			block(Vector3.new(2, 4, 1.5), Vector3.new(16, 2, pz), palette.Red) -- pumps
		end
		block(Vector3.new(14, 10, 24), Vector3.new(40, 5, 0), palette.Red) -- shop
	elseif stopType.Name == "Junkyard" then
		block(Vector3.new(1, 6, STOP_LENGTH - 10), Vector3.new(STOP_WIDTH - 2, 3, 0), palette.Road, metal) -- fence
		block(Vector3.new(10, 4, 14), Vector3.new(36, 2, -26), palette.Orange, metal) -- scrap piles
		block(Vector3.new(8, 3, 10), Vector3.new(36, 5.5, -26), palette.Dark, metal)
		block(Vector3.new(10, 5, 14), Vector3.new(34, 2.5, 26), palette.Road, metal)
		block(Vector3.new(2, 20, 2), Vector3.new(40, 10, 0), palette.Yellow, metal) -- crane
		block(Vector3.new(2, 2, 22), Vector3.new(40, 20, -8), palette.Yellow, metal)
	else -- Town
		for i, color in { palette.Pink, palette.Blue, palette.Yellow } do
			local z = (i - 2) * 30
			block(Vector3.new(14, 10, 18), Vector3.new(38, 5, z), color)
			block(Vector3.new(16, 1.5, 20), Vector3.new(38, 10.75, z), palette.Dark) -- roof
		end
	end

	-- A run must never become impossible by bad luck: the stop always holds enough
	-- fuel to drive the whole next night flat out, on top of the tank and the cans.
	local maxKm = run.topSpeed * NightLength(run.night + 1) * METRES_PER_STUD / 1000
	local missing = maxKm * NR.FuelPerKm - run.fuel - run.cans * NR.JerryCanFuel
	local fuelCans = math.max(Ramp(run.night).StopFuelCans, math.ceil(missing / NR.JerryCanFuel))

	-- Containers stand in a 2 x 6 grid on the road side of the pad, buildings behind; at a
	-- landmark model the LootSpots come first and grid spots under the model are skipped.
	local grid = {}
	local artBox, artSize
	if landmarkArt then
		artBox, artSize = landmarkArt:GetBoundingBox()
	end
	for row = 0, 5 do
		for _, sx in { 6, 13 } do -- the crew is put down at x = 2
			local at = origin * CFrame.new(sx, 0, -40 + row * 16)
			local p = artBox and artBox:PointToObjectSpace(at.Position)
			if not p or math.abs(p.X) > artSize.X / 2 + 2 or math.abs(p.Z) > artSize.Z / 2 + 2 then
				table.insert(grid, at)
			end
		end
	end
	for i = #grid, 2, -1 do
		local j = rng:NextInteger(1, i)
		grid[i], grid[j] = grid[j], grid[i]
	end
	local spots = table.move(grid, 1, #grid, #lootSpots + 1, lootSpots)
	for i = 1, math.min(#spots, math.max(NR.ContainersPerStop, fuelCans)) do
		local kind = if i <= fuelCans then "Fuel" else PickWeighted(rng, stopType.Loot)
		AddContainer(run, folder, spots[i], kind)
	end

	folder.Parent = run.folder
	run.stop = folder
end

---------------------------------------------------------------------------
-- Run setup
---------------------------------------------------------------------------
local function BuildRun(leader: Player, slot: number)
	local origin = NR.ZoneOrigin
	local stats = GetCarStats(leader)
	local run = {
		driver = leader, -- whose input drives; passes to another member when they are gone
		crew = { leader }, -- every member; StartRun fills it
		votes = {}, -- member -> true: voted to cash out this morning
		slot = slot,
		laneX = origin.X + (slot - 1) * LANE_SPACING,
		roadY = origin.Y,
		startZ = origin.Z,
		rng = Random.new(),
		night = 1,
		phase = "Night",
		phaseEnds = 0,
		graceUntil = 0,
		danger = 0,
		cash = 0,
		speed = 0, -- studs/s along the heading, server-integrated
		yaw = math.pi, -- facing +Z, away from the Loot & Run map
		stats = stats,
		topSpeed = stats.TopSpeedKmh / KMH_PER_STUD_PER_SECOND, -- studs/s
		fuel = stats.FuelCapacity,
		health = stats.Health,
		cans = NR.StartJerryCans,
		kits = NR.StartRepairKits,
		failures = {}, -- kind -> true, or the pull side (FlatTyre) / light index (Headlight)
		job = nil, -- { kind, ends } while a refuel or repair is under way
		roadParts = {}, -- player -> { Part } from road chests, kept only on a Win
		landmarks = {}, -- morning (night number) -> { name, model?, color }
		stop = nil, -- the morning's loot stop folder
		parked = false, -- true once the crew got out at this morning's stop
		segments = {},
		hazards = {}, -- segment index -> { { kind, cframe, half, hit } }
		nextSegment = -SEGMENTS_BEHIND,
		oldestSegment = -SEGMENTS_BEHIND,
		ended = false,
	}

	-- Landmarks: LandmarksPerRun of the mornings (there is none after the last night),
	-- each with a different name. Shuffled with the run's rng. Landmarks whose model loaded
	-- (Config.NightRunArt.Landmarks) come first, then the block-built names.
	local rc = Config.RoadChest
	local mornings, blockNames = {}, table.clone(rc.Landmarks)
	local picks: { { name: string, model: string? } } = {}
	for night = 1, NR.Nights - 1 do
		table.insert(mornings, night)
	end
	run.rng:Shuffle(mornings)
	for _, entry in NRArt.Landmarks do
		if Assets.Has(entry.Model) then
			table.insert(picks, { name = entry.Name, model = entry.Model })
		end
	end
	-- The Crashed Cargo Plane joins the model landmarks once its art (or the stand-in) loaded.
	local crashModel = if Assets.Has(CRASH_MODEL) then CRASH_MODEL elseif Assets.Has(CRASH_STAND_IN) then CRASH_STAND_IN else nil
	local crashAt = table.find(blockNames, CRASH_NAME)
	if crashModel and crashAt then
		table.remove(blockNames, crashAt)
		table.insert(picks, { name = CRASH_NAME, model = crashModel })
	end
	run.rng:Shuffle(picks)
	run.rng:Shuffle(blockNames)
	for _, name in blockNames do
		table.insert(picks, { name = name })
	end
	local colors = { palette.Blue, palette.Pink, palette.Cyan, palette.Purple }
	for i = 1, math.min(run.rng:NextInteger(rc.LandmarksPerRun[1], rc.LandmarksPerRun[2]), #mornings, #picks) do
		run.landmarks[mornings[i]] = { name = picks[i].name, model = picks[i].model, color = colors[(i - 1) % #colors + 1] }
	end

	local folder = Instance.new("Folder")
	folder.Name = "NightRun" .. slot
	run.folder = folder

	for _ = -SEGMENTS_BEHIND, SEGMENTS_AHEAD do
		BuildSegment(run, run.nextSegment)
		run.nextSegment += 1
	end

	-- Wall across the road behind the oldest segment, moved as segments are removed.
	run.backWall = MakePart({
		Name = "BackWall",
		Size = Vector3.new(NR.RoadWidth + 4, 4, 2),
		Position = Vector3.new(run.laneX, run.roadY + 2, run.startZ + run.oldestSegment * segmentLength - 1),
		Material = Enum.Material.Concrete,
		Color = palette.Road,
		Parent = folder,
	})

	local spawnZ = run.startZ + 20
	run.spawnZ = spawnZ
	run.maxZ = spawnZ
	BuildCar(run, CFrame.new(run.laneX, run.roadY, spawnZ) * CFrame.Angles(0, math.pi, 0))

	folder.Parent = workspace
	return run
end

-- Night: the driver is always seated, from wherever they are (solo: teleport and sit).
-- A driver who is dead or far away hands the wheel to a member near the car.
-- Other members get a free passenger seat when near the car (or everyone, at the start);
-- the rest wait and are brought to the next morning stop.
local function PickDriver(run)
	if not Near(run, run.driver) then
		for _, member in run.crew do
			if Near(run, member) then
				run.driver = member
				return
			end
		end
	end
end

local function SeatCrew(run, everyone: boolean)
	PickDriver(run)
	local driverHumanoid = Alive(run.driver)
	if driverHumanoid then
		SitIn(run.seat, driverHumanoid)
	end
	for _, member in run.crew do
		local humanoid = if member == run.driver then nil elseif everyone then Alive(member) else Near(run, member)
		if humanoid and not table.find(run.seats, humanoid.SeatPart) then
			for i = 2, #run.seats do
				if not run.seats[i].Occupant then
					SitIn(run.seats[i], humanoid)
					break
				end
			end
		end
	end
end

-- Respawn after the client has faded to black; Main sends them home on CharacterAdded.
local function SendHome(player: Player)
	task.delay(END_FADE_SECONDS, function()
		if player.Parent == Players then
			pcall(player.LoadCharacterAsync, player)
		end
	end)
end

-- Chrome for the nights survived from Config.Chrome.NightFrom on, plus Win at the end.
local function RunChrome(run, result: string): number
	local chrome = Config.Chrome
	local survived = if result == "Win" then NR.Nights elseif run.phase == "Morning" then run.night else run.night - 1
	return chrome.PerNight * math.max(0, survived - chrome.NightFrom + 1) + (if result == "Win" then chrome.Win else 0)
end

-- Pays one member and tells their client the run is over for them. Their road parts go
-- home (Pit) only on a Win and are lost otherwise; on a failed end (keep < 1: caught, off
-- the road, giving up at night, leaving the crew) each lost part pays CrushScrapsPerRarity
-- Scraps (stand-in for the plan's blueprint piece). A cash-out loses them for nothing.
local function PayMember(run, member: Player, result: string, keep: number)
	runs[member] = nil
	member:SetAttribute("InNightRun", nil)
	local paid = PlayerData.Earn(member, math.floor(run.cash * keep))
	local chrome = PlayerData.PayRunChrome(member, RunChrome(run, result))
	local held = run.roadParts[member] or {}
	run.roadParts[member] = nil
	local kept, scraps = 0, 0
	if result == "Win" then
		kept = #held
		if kept > 0 then
			Garages.GiveParts(member, held)
		end
	elseif keep < 1 then
		for _, part in held do
			scraps += Config.Lot.CrushScrapsPerRarity[part.Rarity] or 0
		end
		if scraps > 0 and not PlayerData.AddScraps(member, scraps) then
			scraps = 0
		end
	end
	Send(member, { Type = "Ended", Result = result, Cash = paid, Chrome = chrome, Parts = kept, Scraps = scraps })
end

local function EndRun(run, result: string)
	if run.ended then
		return
	end
	run.ended = true
	allRuns[run] = nil
	run.linear.VectorVelocity = Vector3.zero

	-- Caught, off the road, or giving up at night keeps only part of the run's cash.
	local keep = 1
	if result == "Caught" or result == "Lost" or (result == "Left" and run.phase == "Night") then
		keep = NR.CaughtKeepFraction
	end
	for _, member in run.crew do
		PayMember(run, member, result, keep)
		SendHome(member)
	end

	task.delay(END_FADE_SECONDS, function()
		run.folder:Destroy()
		slots[run.slot] = nil
	end)
end

-- A member leaves: the last one ends the run; anyone else gets the caught share so far.
local function LeaveRun(run, member: Player)
	if #run.crew <= 1 then
		EndRun(run, "Left")
		return
	end
	table.remove(run.crew, table.find(run.crew, member))
	run.votes[member] = nil
	if run.driver == member then
		run.driver = run.crew[1]
		run.lastSitTry = 0 -- seat the new driver on the next frame (at night)
	end
	PayMember(run, member, "Left", NR.CaughtKeepFraction)
	SendHome(member)
end

---------------------------------------------------------------------------
-- Per-frame simulation
---------------------------------------------------------------------------
local function StartMorning(run, now: number, position: Vector3)
	run.phase = "Morning"
	run.danger = 0
	run.phaseEnds = now + MorningLength(run.night)
	run.parked = false
	-- The car brakes to a stop in the morning; the stop is built where it will halt.
	local brake = run.stats.Acceleration * BRAKE_MULTIPLIER
	BuildStop(run, position.Z + math.max(run.speed, 0) ^ 2 / (2 * brake))
end

local function StartNight(run, now: number)
	run.night += 1
	run.phase = "Night"
	run.phaseEnds = now + NightLength(run.night)
	run.graceUntil = now + START_GRACE_SECONDS
	run.lastSitTry = now
	table.clear(run.votes)
	if run.stop then
		run.stop:Destroy()
		run.stop = nil
	end
	SeatCrew(run, false)
end

-- Morning: once the car has stopped, everyone gets out beside the loot stop, including
-- members who were waiting elsewhere (respawned, or left behind at the last stop).
local function Park(run, position: Vector3)
	run.parked = true
	for _, seat in run.seats do
		Unseat(seat)
	end
	for i, member in run.crew do
		local character = member.Character
		if Alive(member) and character then
			local stand = Vector3.new(run.laneX + roadHalf + STOP_GAP + 2, run.roadY + 3, position.Z + (i - 1) * 3)
			character:PivotTo(CFrame.lookAt(stand, stand + Vector3.xAxis))
		end
	end
end

local function StepRun(run, now: number, dt: number)
	local root = run.root
	if not root.Parent then
		EndRun(run, "Left")
		return
	end
	local stats = run.stats
	local night = run.phase == "Night"

	-- Seat: only the driver's input counts. At night a driver who jumped out is put back,
	-- and a dead or far-away driver hands over to a member near the car. With nobody
	-- able to drive the car slows down and the danger meter ends the run.
	local seat = run.seat
	local driverCharacter = run.driver.Character
	local occupant = seat.Occupant
	local seated = occupant ~= nil and driverCharacter ~= nil and occupant.Parent == driverCharacter
	if not seated and night and now - run.lastSitTry >= RESIT_INTERVAL then
		run.lastSitTry = now
		PickDriver(run)
		local humanoid = Near(run, run.driver)
		if humanoid then
			SitIn(seat, humanoid)
		end
	end

	local throttle, steer = 0, 0
	if seated and night and run.fuel > 0 then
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
	if run.failures.FlatTyre then
		steer = math.clamp(steer + run.failures.FlatTyre * NR.FlatTyrePull, -1, 1)
	end

	-- Speed: accelerate toward the throttle target, slow down faster than speeding up.
	-- An empty tank coasts; a failing engine or zero health lowers the top speed.
	local top = run.topSpeed
	if run.failures.Engine then
		top *= NR.FailingEngineSpeed
	end
	if run.health <= 0 then
		top = math.min(top, NR.CrawlKmh / KMH_PER_STUD_PER_SECOND)
	end
	local target = throttle * top
	if throttle < 0 then
		target *= REVERSE_FRACTION
	end
	local speed = run.speed
	local speedingUp = math.abs(target) > math.abs(speed) and target * speed >= 0
	local rate = speedingUp and stats.Acceleration or stats.Acceleration * BRAKE_MULTIPLIER
	if night and run.fuel <= 0 then
		rate = NR.CoastDecel
	end
	rate *= dt
	if speed < target then
		speed = math.min(speed + rate, target)
	else
		speed = math.max(speed - rate, target)
	end

	-- Heading: steering needs some speed, and reversing steers the other way.
	local turnFactor = math.clamp(math.abs(speed) / FULL_TURN_SPEED, 0, 1)
	local direction = speed >= 0 and 1 or -1
	run.yaw = math.clamp(run.yaw - steer * stats.TurnSpeed * turnFactor * direction * dt, math.pi - MAX_HEADING, math.pi + MAX_HEADING)

	-- Server-observed position and speed. Velocity is client-authored, so the
	-- danger meter uses the lower of it and the position change over a short window.
	local position = root.Position
	local velocity = root.AssemblyLinearVelocity
	local velocitySpeed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
	local elapsed = now - run.sampleTime
	if elapsed >= SAMPLE_SECONDS then
		local delta = position - run.samplePosition
		run.positionSpeed = Vector3.new(delta.X, 0, delta.Z).Magnitude / elapsed
		run.samplePosition = position
		run.sampleTime = now
		-- Blocked by a wreck or a wall: lose the speed instead of shooting off when free.
		if math.abs(speed) > STUCK_MIN_SPEED and run.positionSpeed < math.abs(speed) * STUCK_FRACTION then
			speed = direction * run.positionSpeed
		end
	end

	-- Hazards near the car, each counted once. Obstacles cost health and speed,
	-- spike strips may flatten a tyre.
	-- ponytail: box test ignores the car's heading (up to 1 rad); fine at this size.
	local progressIndex = math.floor((position.Z - run.startZ) / segmentLength)
	for index = progressIndex - 1, progressIndex + 1 do
		local hazards = run.hazards[index]
		if hazards then
			for _, hazard in hazards do
				local p = hazard.cframe:PointToObjectSpace(position)
				if
					not hazard.hit
					and math.abs(p.X) < hazard.half.X + CAR_HALF_WIDTH + HIT_MARGIN
					and math.abs(p.Z) < hazard.half.Z + CAR_HALF_LENGTH + HIT_MARGIN
				then
					hazard.hit = true
					if hazard.kind == "Spikes" then
						if run.rng:NextNumber() < stats.FlatChance then
							Fail(run, "FlatTyre")
						end
					elseif hazard.kind == "Puddle" then
						speed *= 1 - NRArt.PuddleSpeedLoss
					else
						speed *= 1 - math.min(stats.ObstacleSpeedLoss, 1)
						run.health = math.max(0, run.health - NR.HitDamage)
					end
				end
			end
		end
	end
	run.speed = speed
	local kmh = math.min(velocitySpeed, run.positionSpeed) * KMH_PER_STUD_PER_SECOND

	-- Fuel burns with distance driven.
	run.fuel = math.max(0, run.fuel - math.abs(speed) * dt * METRES_PER_STUD / 1000 * NR.FuelPerKm)

	local heading = CFrame.Angles(0, run.yaw, 0)
	local forward = heading.LookVector * speed
	local lift = math.clamp((run.rideY - position.Y) * HEIGHT_GAIN, -MAX_LIFT_SPEED, MAX_LIFT_SPEED)
	run.linear.VectorVelocity = Vector3.new(forward.X, lift, forward.Z)
	run.align.CFrame = heading

	-- Corridor: off the road, under it, or past the built road ends the run.
	local roadStart = run.startZ + run.oldestSegment * segmentLength
	local roadEnd = run.startZ + run.nextSegment * segmentLength
	if
		math.abs(position.X - run.laneX) > roadHalf + CORRIDOR_MARGIN
		or position.Y < run.roadY - 10
		or position.Y > run.roadY + 30
		or position.Z < roadStart - 20
		or position.Z > roadEnd + 20
	then
		EndRun(run, "Lost")
		return
	end
	run.maxZ = math.max(run.maxZ, position.Z)

	-- Road: one new segment ahead per frame at most, drop the ones far behind.
	if run.nextSegment <= progressIndex + SEGMENTS_AHEAD then
		BuildSegment(run, run.nextSegment)
		run.nextSegment += 1
	end
	while run.oldestSegment < progressIndex - SEGMENTS_BEHIND do
		local old = run.segments[run.oldestSegment]
		if old then
			old:Destroy()
		end
		run.segments[run.oldestSegment] = nil
		run.hazards[run.oldestSegment] = nil
		run.oldestSegment += 1
		run.backWall.Position = Vector3.new(run.laneX, run.roadY + 2, run.startZ + run.oldestSegment * segmentLength - 1)
	end

	if run.job and now >= run.job.ends then
		FinishJob(run)
	end

	-- Random part failures from the ramp's night on.
	local ramp = Ramp(run.night)
	if night and run.rng:NextNumber() < ramp.FailuresPerMinute / 60 * dt then
		Fail(run, FAILURE_ORDER[run.rng:NextInteger(1, #FAILURE_ORDER)])
	end

	-- Nights and mornings.
	if now >= run.phaseEnds then
		if night then
			run.cash += NR.CashPerNight
			if run.night >= NR.Nights then
				run.cash += NR.WinBonus
				EndRun(run, "Win")
				return
			end
			StartMorning(run, now, position)
		else
			StartNight(run, now)
		end
		night = run.phase == "Night"
		ramp = Ramp(run.night)
	elseif not night and not run.parked and math.abs(run.speed) < PARK_SPEED then
		Park(run, position)
	end

	-- Cash-out vote: in the morning a majority of the members present (alive) ends the run.
	local present, votes = 0, 0
	for _, member in run.crew do
		if Alive(member) then
			present += 1
			if run.votes[member] then
				votes += 1
			end
		end
	end
	local votesNeeded = present // 2 + 1
	if not night and votes >= votesNeeded then
		EndRun(run, "CashOut")
		return
	end

	local minSpeed = ramp.MinSpeedKmh or NR.MinSpeedKmh
	if night and now >= run.graceUntil then
		if kmh < minSpeed then
			run.danger += dt / NR.DangerFillSeconds
		else
			run.danger -= dt / NR.DangerDrainSeconds
		end
		run.danger = math.clamp(run.danger, 0, 1)
		if run.danger >= 1 then
			EndRun(run, "Caught")
			return
		end
	end

	if now >= run.nextSend then
		run.nextSend = now + SEND_INTERVAL
		local failures = {}
		if run.health <= 0 then
			table.insert(failures, "Wrecked")
		end
		for _, kind in FAILURE_ORDER do
			if run.failures[kind] then
				table.insert(failures, kind)
			end
		end
		local payload = {
			Type = "State",
			Speed = math.floor(kmh + 0.5),
			Night = run.night,
			Nights = NR.Nights,
			Phase = run.phase,
			TimeLeft = math.max(0, run.phaseEnds - now),
			Distance = (run.maxZ - run.spawnZ) * METRES_PER_STUD / 1000,
			Cash = run.cash,
			Danger = run.danger,
			MinSpeed = minSpeed,
			Fuel = run.fuel / stats.FuelCapacity,
			Health = run.health / stats.Health,
			Cans = run.cans,
			Kits = run.kits,
			Failures = failures,
			Job = run.job and run.job.kind or "",
			JobLeft = run.job and math.max(0, run.job.ends - now) or 0,
			Driver = run.driver.UserId,
			Crew = #run.crew,
			Votes = votes,
			VotesNeeded = votesNeeded,
		}
		for _, member in run.crew do
			Send(member, payload)
		end
	end
end

local Launch -- defined with the lobby code below

RunService.Heartbeat:Connect(function(dt)
	local now = os.clock()
	for run in allRuns do
		StepRun(run, now, dt)
	end
	for _, lobby in lobbies do
		if now >= lobby.endsAt then
			Launch(lobby)
		end
	end
end)

---------------------------------------------------------------------------
-- Crew lobby and starting
---------------------------------------------------------------------------
local function LobbyOf(player: Player)
	for _, lobby in lobbies do
		if table.find(lobby.members, player) then
			return lobby
		end
	end
	return nil
end

-- Why a player cannot open or join a lobby right now, or nil.
local function Busy(player: Player): string?
	if runs[player] or starting[player] then
		return "You are already on a run."
	elseif LobbyOf(player) then
		return "You are already in a crew."
	elseif not Alive(player) then
		return "Wait until you have respawned."
	end
	return nil
end

-- The leader's garage car must be ready; passengers may have any Car Level.
local function CarProblem(leader: Player): string?
	local level = GetStat(leader, "CarLevel")
	if not level then
		return "Your car is not ready yet."
	elseif level.Value < NR.MinCarLevel then
		return string.format("Night Run needs Car Level %d.", NR.MinCarLevel)
	end
	return nil
end

local function FreeSlot(): number?
	for index = 1, MAX_RUNS do
		if not slots[index] then
			return index
		end
	end
	return nil
end

local function BroadcastLobbies(target: Player?)
	local now = os.clock()
	local list = {}
	for _, lobby in lobbies do
		local ids, names = {}, {}
		for _, member in lobby.members do
			table.insert(ids, member.UserId)
			table.insert(names, member.DisplayName)
		end
		table.insert(list, {
			LeaderId = lobby.leader.UserId,
			Leader = lobby.leader.DisplayName,
			Members = ids,
			Names = names,
			TimeLeft = math.max(0, lobby.endsAt - now),
		})
	end
	local payload = { Type = "Lobbies", List = list }
	if target then
		Send(target, payload)
	else
		remote:FireAllClients(payload)
	end
end

local function StartRun(members: { Player })
	local leader = members[1]
	local problem = CarProblem(leader)
	local slot = FreeSlot()
	if not problem and not slot then
		problem = "All night roads are busy. Try again soon."
	end
	if problem then
		for _, member in members do
			Refuse(member, problem)
		end
		return
	end
	assert(slot)

	-- Reserve before the first yield. Anyone who got busy or died meanwhile stays behind.
	slots[slot] = true
	local crew = {}
	for _, member in members do
		if member.Parent == Players and not runs[member] and not starting[member] and Alive(member) then
			starting[member] = true
			table.insert(crew, member)
		end
	end
	local function release()
		slots[slot] = nil
		for _, member in crew do
			starting[member] = nil
		end
	end
	if crew[1] ~= leader then
		release()
		for _, member in crew do
			Refuse(member, "The crew leader is gone. Try again.")
		end
		return
	end

	local youngest = 0
	for _, member in crew do
		youngest = math.max(youngest, spawnedAt[member] or 0)
	end
	local age = os.clock() - youngest
	if age < MIN_CHARACTER_AGE then
		task.wait(MIN_CHARACTER_AGE - age)
	end

	-- A build error must not leave the slot and the starting flags reserved forever.
	local built, run = pcall(BuildRun, leader, slot)
	if not built then
		warn("NightRun build failed: " .. tostring(run))
		release()
		for _, member in crew do
			Refuse(member, "Could not start the run.")
		end
		return
	end
	for i = 2, #crew do
		task.spawn(pcall, crew[i].RequestStreamAroundAsync, crew[i], run.seat.Position, STREAM_TIMEOUT)
	end
	pcall(leader.RequestStreamAroundAsync, leader, run.seat.Position, STREAM_TIMEOUT)

	-- PlayerRemoving clears starting[]; drop anyone gone or dead after the yields.
	local final = {}
	for _, member in crew do
		if starting[member] and member.Parent == Players and Alive(member) then
			table.insert(final, member)
		end
	end
	if #final == 0 then
		run.folder:Destroy()
		release()
		return
	end
	for _, member in crew do
		starting[member] = nil
	end
	run.crew = final
	run.driver = final[1]
	SeatCrew(run, true)

	local now = os.clock()
	run.phaseEnds = now + NightLength(1)
	run.graceUntil = now + START_GRACE_SECONDS
	run.sampleTime = now
	run.samplePosition = run.root.Position
	run.positionSpeed = 0
	run.lastSitTry = now
	run.nextSend = 0
	allRuns[run] = true
	for _, member in final do
		runs[member] = run
		member:SetAttribute("InNightRun", true) -- for other scripts; harmless if unread
		Send(member, { Type = "Started", Nights = NR.Nights, RoadY = run.roadY })
	end
end

function Launch(lobby)
	lobbies[lobby.leader] = nil
	BroadcastLobbies()
	task.spawn(StartRun, lobby.members)
end

local function OpenLobby(player: Player)
	local problem = Busy(player) or CarProblem(player)
	if not problem and not FreeSlot() then
		problem = "All night roads are busy. Try again soon."
	end
	if problem then
		Refuse(player, problem)
		return
	end
	lobbies[player] = { leader = player, members = { player }, endsAt = os.clock() + NR.LobbySeconds }
	BroadcastLobbies()
end

local function JoinLobby(player: Player, leaderId: number)
	local lobby
	for leader, candidate in lobbies do
		if leader.UserId == leaderId then
			lobby = candidate
		end
	end
	local problem = Busy(player)
	if not problem and not lobby then
		problem = "That crew has already left."
	elseif not problem and #lobby.members >= NR.MaxCrew then
		problem = "That crew is full."
	end
	if problem then
		Refuse(player, problem)
		return
	end
	table.insert(lobby.members, player)
	BroadcastLobbies()
end

local function LeaveLobby(player: Player)
	local lobby = LobbyOf(player)
	if not lobby then
		return
	end
	if lobby.leader == player then
		lobbies[player] = nil
	else
		table.remove(lobby.members, table.find(lobby.members, player))
	end
	BroadcastLobbies()
end

remote.OnServerEvent:Connect(function(player, action, arg)
	if typeof(action) ~= "string" then
		return
	end
	local now = os.clock()
	local last = lastMessage[player]
	if last and now - last < MESSAGE_COOLDOWN then
		return
	end
	lastMessage[player] = now
	local run = runs[player]

	if action == "Start" then
		local lastTry = lastStart[player]
		if lastTry and now - lastTry < START_COOLDOWN then
			Refuse(player, "Wait a moment and try again.")
			return
		end
		lastStart[player] = now
		OpenLobby(player)
	elseif action == "Join" then
		if typeof(arg) == "number" and arg == math.floor(arg) then
			JoinLobby(player, arg)
		end
	elseif action == "Go" then
		local lobby = lobbies[player]
		if lobby then
			Launch(lobby)
		end
	elseif action == "Leave" then
		if run then
			LeaveRun(run, player)
		else
			LeaveLobby(player)
		end
	elseif not run or run.ended then
		return
	elseif action == "CashOut" then
		if run.phase == "Morning" then
			run.votes[player] = true -- StepRun counts the votes
		end
	elseif action == "Refuel" or action == "Repair" then
		StartJob(run, player, action, now)
	elseif action == "Ping" then
		local lastTry = lastPing[player]
		if typeof(arg) == "number" and NR.Pings[arg] and not (lastTry and now - lastTry < NR.PingCooldown) then
			lastPing[player] = now
			for _, member in run.crew do
				Send(member, { Type = "Ping", From = player.DisplayName, Index = arg })
			end
		end
	end
end)

---------------------------------------------------------------------------
-- Players
---------------------------------------------------------------------------
local function OnPlayer(player: Player)
	player.CharacterAdded:Connect(function()
		spawnedAt[player] = os.clock()
	end)
	if player.Character then
		spawnedAt[player] = os.clock()
	end
	BroadcastLobbies(player)
end

Players.PlayerAdded:Connect(OnPlayer)
for _, player in Players:GetPlayers() do
	OnPlayer(player)
end

-- PlayerData waits one step before saving on leave, so this payout is saved.
Players.PlayerRemoving:Connect(function(player)
	local run = runs[player]
	if run then
		LeaveRun(run, player)
	end
	LeaveLobby(player)
	starting[player] = nil
	spawnedAt[player] = nil
	lastMessage[player] = nil
	lastStart[player] = nil
	lastPing[player] = nil
end)
