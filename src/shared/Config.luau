-- Tunable numbers for the Loot & Run prototype. Change values here, not in scripts.
local Config = {}

Config.RoadLength = 400 -- studs

Config.StartCash = 150
Config.WalkSpeed = 16
Config.CarrySpeed = 10 -- walk speed while carrying a part
Config.BoltTime = 3 -- seconds holding the prompt to bolt a part on
Config.SellFraction = 0.5 -- cash back when a part is not an upgrade

Config.Slots = {
	"Engine", "Turbo", "Tyres", "Suspension",
	"Armour", "FuelTank", "Headlights", "BodyKit",
}

-- Weight controls how often a rarity appears on the truck.
Config.Rarities = {
	{ Name = "Common", Color = Color3.fromRGB(160, 160, 160), Price = 50, Level = 1, Income = 1, Weight = 55 },
	{ Name = "Uncommon", Color = Color3.fromRGB(80, 200, 90), Price = 150, Level = 2, Income = 3, Weight = 25 },
	{ Name = "Rare", Color = Color3.fromRGB(70, 130, 255), Price = 500, Level = 4, Income = 8, Weight = 12 },
	{ Name = "Epic", Color = Color3.fromRGB(170, 80, 255), Price = 2000, Level = 7, Income = 25, Weight = 6 },
	{ Name = "Legendary", Color = Color3.fromRGB(255, 200, 40), Price = 10000, Level = 12, Income = 90, Weight = 2 },
	-- Never on the truck (Weight 0): only from road chests. Price is its sell value base.
	{ Name = "Midnight", Color = Color3.fromRGB(40, 30, 90), Price = 40000, Level = 20, Income = 250, Weight = 0 },
}

-- Random part stats (plan: "Random part stats"). Every part has a Roll from 0 to 1, its
-- position inside its rarity's multiplier range, made on the server when the part is created
-- and fixed for life. Multiplier = Min + Roll * (Max - Min). Income = rarity Income * multiplier.
Config.RollRanges = {
	{ Min = 1.00, Max = 1.10 },
	{ Min = 1.08, Max = 1.20 },
	{ Min = 1.18, Max = 1.35 },
	{ Min = 1.32, Max = 1.55 },
	{ Min = 1.50, Max = 1.80 },
	{ Min = 1.75, Max = 2.00 },
}
-- Grade letters by Roll: the first row whose From the roll reaches, checked from the top.
Config.Grades = {
	{ Letter = "S", From = 0.95 },
	{ Letter = "A", From = 0.75 },
	{ Letter = "B", From = 0.40 },
	{ Letter = "C", From = 0 },
}
Config.OldPartRoll = 0.5 -- parts saved before rolls existed get the middle of their range
-- What each slot's multiplier changes in Night Run (Loot & Run: every slot adds income).
Config.SlotStats = {
	Engine = "Top speed", Turbo = "Acceleration", Tyres = "Grip", Suspension = "Handling",
	Armour = "Car health", FuelTank = "Fuel range", Headlights = "Light range", BodyKit = "Roof rack",
}
Config.TopTruckRarity = 5 -- Rebuild (3 into 1) goes up to this rarity, never into Midnight

---------------------------------------------------------------------------
-- Signing cars, the Lot, the Pit and Garage Decades (replaces the old "rebirth" idea)
---------------------------------------------------------------------------
-- A car with all 8 slots filled can be signed: it moves to the Lot beside the garage, keeps
-- earning, and a bare chassis takes its place on the lift. Signed cars and Pit parts can never
-- be stolen. Moving to the next decade needs SignedCars (lifetime) plus Cash; nothing is reset.
Config.Decades = {
	{ Name = "'50s Barn", LotSpaces = 1, PitSlots = 2, SignedCars = 0, Cash = 0 },
	{ Name = "'60s Gas Stop", LotSpaces = 2, PitSlots = 3, SignedCars = 1, Cash = 5000 },
	{ Name = "'70s Backyard Shop", LotSpaces = 4, PitSlots = 4, SignedCars = 2, Cash = 25000 },
	{ Name = "'80s Neon Body Shop", LotSpaces = 6, PitSlots = 5, SignedCars = 4, Cash = 100000 },
	{ Name = "'90s Street Tuner", LotSpaces = 9, PitSlots = 6, SignedCars = 6, Cash = 400000 },
	{ Name = "'00s Glass Showroom", LotSpaces = 12, PitSlots = 7, SignedCars = 9, Cash = 1500000 },
}
Config.Lot = {
	CrushScrapsPerRarity = { 2, 5, 12, 30, 80, 200 }, -- Scraps per part when a signed car is crushed
	PitOverflowMax = 30, -- a summit reward never sells a road part: a full Pit may hold up to this many
	SignHoldTime = 2,
	SignBonusFraction = 0.5, -- signing pays this share of the car's parts' worth (Price x multiplier), once -- seconds holding the prompt to sign the car on the lift
	NameLength = 20, -- most characters in a signed car's name
}

-- Road parts: found only at Night Run landmarks, opened from a road chest per player and kept
-- only if the crew reaches the summit. They go onto a car or into the Pit, never the shelf.
Config.RoadChest = {
	Odds = { { Rarity = 4, Weight = 70 }, { Rarity = 5, Weight = 29 }, { Rarity = 6, Weight = 1 } }, -- shown on the chest
	LandmarksPerRun = { 1, 2 },
	Landmarks = { "Mountain Fort", "Crashed Cargo Plane", "Old Observatory", "Flooded Mine" },
}

---------------------------------------------------------------------------
-- Look and feel (see "Look and feel" in the plan)
---------------------------------------------------------------------------
-- Loot & Run uses only these colours, all on SmoothPlastic. Rarity colours above
-- are the same greens/blues/purples/golds, so a colour means one thing everywhere.
Config.Palette = {
	Red = Color3.fromRGB(255, 70, 70),
	Orange = Color3.fromRGB(255, 150, 40),
	Yellow = Color3.fromRGB(255, 200, 40),
	Green = Color3.fromRGB(80, 200, 90),
	Blue = Color3.fromRGB(70, 130, 255),
	Purple = Color3.fromRGB(170, 80, 255),
	White = Color3.fromRGB(245, 245, 250),
	Dark = Color3.fromRGB(60, 65, 80), -- tyres, lift, road: the one dark neutral
	Floor = Color3.fromRGB(215, 220, 230), -- light grey garage floors
	Ground = Color3.fromRGB(190, 230, 190), -- pastel green ground under everything
	Road = Color3.fromRGB(120, 125, 140),
	Pink = Color3.fromRGB(255, 110, 190),
	Cyan = Color3.fromRGB(60, 210, 230),
}

-- Wall colour of garages 1-8, in order, so players can find theirs.
Config.GarageColors = { "Red", "Blue", "Green", "Yellow", "Purple", "Orange", "Pink", "Cyan" }

---------------------------------------------------------------------------
-- Loot & Run: bolting, garage shelf, scraps, Chrome, shop, saving
---------------------------------------------------------------------------
-- Seconds a part takes to bolt on once it is on the lift, by rarity index.
-- Only one part bolts at a time. Config.BoltTime is the prompt hold that starts it.
Config.BoltTimes = { 10, 20, 30, 45, 60, 75 }

Config.Garage = {
	ShelfSlots = 8, -- two boards of 4; the roof rack unloads only into free shelf spaces
}

Config.Scraps = {
	PerPart = 5, -- scraps for one common part at the workbench
	PartsPerFuse = 3, -- same-rarity, same-slot shelf parts rebuilt into one of the next rarity ("Rebuild")
}

Config.Chrome = {
	NightFrom = 5, -- Night Run pays Chrome from this night on
	PerNight = 3,
	Win = 15,
	FullPayRunsPerDay = 3, -- later runs that day pay half Chrome
}

-- Everything here is bought with Chrome. Robux ids stay 0 until the passes and
-- products exist in the Creator Hub; 0 means "not for sale for Robux".
Config.Shop = {
	Perks = {
		{ Id = "DoubleMoney", Name = "2x Money", Chrome = 150, PassId = 0, Text = "Doubles Cash from sales, signing and Night Run" },
		{ Id = "BiggerShelf", Name = "Bigger Shelf", Chrome = 300, PassId = 0, Text = "4 extra shelf slots" },
		{ Id = "FastHands", Name = "Fast Hands", Chrome = 400, PassId = 0, Text = "Bolt parts on twice as fast" },
	},
	BiggerShelfSlots = 4,
	ChromePacks = {}, -- { ProductId = 0, Chrome = 0 } once products exist
}

Config.Data = {
	StoreName = "NightThief_v1",
	AutoSaveSeconds = 120,
}

-- Real models, skies and sounds are looked up by name in ReplicatedStorage.<Folder>.
-- When one is missing the block-built version is used.
Config.Assets = {
	Folder = "Assets",
	StandInReportSeconds = 45, -- after startup the server prints every asked-for model that never loaded
}

-- Studio-only screenshot tour (src/client/PhotoTour.client.luau): press Key, the camera holds
-- each stop for HoldSeconds. Eye and Target are in the subject's space (-Z = its front):
-- Home = your parked car facing out of the garage, Truck = the delivery truck, NightRun = the zone.
Config.PhotoTour = {
	Key = Enum.KeyCode.P,
	HoldSeconds = 4,
	SettleSeconds = 1.5, -- the "Photo:" line prints this long into each stop
	TruckWaitSeconds = 30, -- the truck stop waits this long for a truck between runs
	Stops = {
		{ Name = "garage", From = "Home", Eye = Vector3.new(9, 8, -30), Target = Vector3.new(0, 4, 8) },
		{ Name = "street", From = "Home", Eye = Vector3.new(45, 32, -85), Target = Vector3.new(0, 2, -20) },
		{ Name = "truck", From = "Truck", Eye = Vector3.new(18, 10, -24), Target = Vector3.new(0, 3, 8) },
		{ Name = "nightrun", From = "NightRun", Eye = Vector3.new(0, 25, 60), Target = Vector3.new(0, 2, 0) },
	},
}

---------------------------------------------------------------------------
-- Loot & Run "Tow & Strip": every player drives their own car around the town
---------------------------------------------------------------------------
Config.Cars = {
	TopSpeed = 70, -- studs/s before part multipliers (Engine)
	Acceleration = 35, -- studs/s^2 before Turbo
	TurnSpeed = 2.2, -- radians/s at full steer
	ReverseFraction = 0.35,
	BrakeMultiplier = 2.5,
	FullTurnSpeed = 12, -- studs/s at which steering reaches full TurnSpeed
	RideGap = 0.4, -- studs between the ground and the chassis bottom
	WheelRadius = 1.3,
	MaxSteerDegrees = 30, -- front wheel visual steer
	BumpMinSpeed = 18, -- studs/s closing speed for a ram to count
	BumpCooldown = 1.5, -- seconds before the same pair can bump again
	RespawnSeconds = 3, -- after a car is lost (fell off the map, owner left the seat for long)

	-- Visual only (Cars.client moves the welded body, never the physics chassis)
	BodyRollMax = 4, -- degrees the body leans into a turn (negative: rolls outward like a real car)
	BodyRollAccel = 60, -- studs/s^2 of sideways acceleration for the full lean
	BodyPitchMax = 2, -- degrees the nose lifts/dips when speeding up/braking
	BodyPitchAccel = 40, -- studs/s^2 of acceleration for the full pitch
	BodyLeanRate = 6, -- how fast lean and pitch follow (per second)
	BodyBobMax = 0.3, -- studs the body may bounce over bumps
	BodyBobSpring = 180, -- bounce stiffness
	BodyBobDamping = 10, -- bounce damping (lower = more wobble)
	BrakeLightDecel = 8, -- studs/s^2 of slowing that lights the brake lights
	BrakeLightHold = 0.25, -- seconds they stay lit after slowing stops (no flicker)
	IndicatorSteer = 0.6, -- |SteerFloat| above this blinks the indicators
	IndicatorMinSpeed = 5, -- studs/s
	IndicatorBlink = 0.4, -- seconds on, then off
	ShadowMinSize = 4, -- studs (part diagonal); smaller car parts cast no shadow
}

---------------------------------------------------------------------------
-- Night Run prototype (same place for now; the plan moves it to its own place)
---------------------------------------------------------------------------
Config.NightRun = {
	MinCarLevel = 0, -- plan says 10; 0 while prototyping so it can be tested at once
	MaxCrew = 4,
	LobbySeconds = 20, -- crew lobby countdown before the run starts by itself
	BoardRange = 150, -- studs from the car; members this close get a seat when night starts
	PingCooldown = 2, -- seconds between one player's pings
	Pings = { "Fuel!", "Repair!", "Get in!" }, -- crew pings, sent by index
	Nights = 10,
	NightSeconds = 150, -- night 1; each later night is NightSecondsStep longer
	NightSecondsStep = 6,
	MorningSeconds = 90, -- after night 1; each later morning is MorningSecondsStep shorter
	MorningSecondsStep = 3,
	MinSpeedKmh = 20, -- danger meter fills below this at night (Ramp rows can raise it)
	DangerFillSeconds = 8, -- seconds of slow driving until caught
	DangerDrainSeconds = 4, -- seconds of fast driving to empty a full meter
	MetresPerStud = 0.28, -- Roblox scale; 1 stud/s is about 1 km/h
	TopSpeedKmh = 110,
	Acceleration = 30, -- studs/s^2
	TurnSpeed = 1.6, -- radians/s at full steer
	RoadWidth = 44,
	RoadSegmentLength = 200, -- studs; segments are recycled ahead of the car
	ZoneOrigin = Vector3.new(0, 0, 20000), -- far from the Loot & Run map
	CashPerNight = 150, -- paid for each night survived
	WinBonus = 2000,
	CaughtKeepFraction = 0.5, -- share of run cash kept when caught

	-- Car stats with every slot empty. TopSpeedKmh, Acceleration and TurnSpeed above are
	-- base stats too. A bolted part multiplies its stat by Parts.Multiplier(part).
	FuelCapacity = 100,
	Health = 100,
	HeadlightRange = 40, -- studs; Roblox caps SpotLight range at 60
	SpikeFlatChance = 0.8, -- chance a spike strip flattens a tyre; Tyres divide it
	ObstacleSpeedLoss = 0.5, -- share of speed lost hitting an obstacle; Suspension divides it
	BodyKitShare = 0.3, -- BodyKit gives this share of the health bonus Armour would

	-- Fuel and repairs
	FuelPerKm = 10,
	CoastDecel = 6, -- studs/s^2 the car slows at when the tank is empty
	LowFuel = 0.2, -- HUD warns below this share of the tank
	StartJerryCans = 1,
	StartRepairKits = 1,
	JerryCanFuel = 35,
	RefuelSeconds = 2,
	RepairSeconds = 4,
	RepairHealth = 40, -- health a repair kit gives back, besides fixing one failure
	ActionRange = 20, -- studs from the car to refuel or repair

	-- Damage and failures
	HitDamage = 20,
	FailingEngineSpeed = 0.6, -- top speed share with a failing engine
	CrawlKmh = 12, -- top speed at zero health, until repaired
	FlatTyrePull = 0.35, -- steering pull of a flat tyre

	-- Morning loot stops
	HornSeconds = 15, -- horn warning this long before the night starts
	ContainersPerStop = 7,
	LootHoldSeconds = 0.6,
	LootCashPerNight = 40, -- a cash box holds this times the night number
	-- Loot weights of the containers that are not the stop's guaranteed fuel.
	StopTypes = {
		{ Name = "GasStation", Loot = { Fuel = 3, Kit = 1, Cash = 2, Scraps = 1 } },
		{ Name = "Junkyard", Loot = { Fuel = 1, Kit = 3, Cash = 1, Scraps = 3 } },
		{ Name = "Town", Loot = { Fuel = 1, Kit = 2, Cash = 3, Scraps = 2 } },
	},

	-- Difficulty by night. Obstacles and Spikes are per 200-stud road segment;
	-- WreckShare is the share of obstacles that are wrecks (the rest are roadblocks);
	-- StopFuelCans is the least fuel the next morning's stop holds (more if the next
	-- night needs it). MinSpeedKmh and Fog (client atmosphere density) are optional.
	Ramp = {
		{ Obstacles = 1, WreckShare = 0.2, Spikes = 0, FailuresPerMinute = 0, StopFuelCans = 3 },
		{ Obstacles = 1, WreckShare = 0.3, Spikes = 0, FailuresPerMinute = 0, StopFuelCans = 3 },
		{ Obstacles = 2, WreckShare = 0.6, Spikes = 0, FailuresPerMinute = 0.5, StopFuelCans = 2 },
		{ Obstacles = 2, WreckShare = 0.7, Spikes = 0, FailuresPerMinute = 0.6, StopFuelCans = 2 },
		{ Obstacles = 2, WreckShare = 0.6, Spikes = 1, FailuresPerMinute = 0.7, StopFuelCans = 1 },
		{ Obstacles = 2, WreckShare = 0.6, Spikes = 1, FailuresPerMinute = 0.8, StopFuelCans = 1 },
		{ Obstacles = 2, WreckShare = 0.6, Spikes = 1, FailuresPerMinute = 0.8, StopFuelCans = 1, MinSpeedKmh = 30, Fog = 0.6 },
		{ Obstacles = 2, WreckShare = 0.6, Spikes = 1, FailuresPerMinute = 0.9, StopFuelCans = 1, MinSpeedKmh = 30, Fog = 0.65 },
		{ Obstacles = 3, WreckShare = 0.6, Spikes = 2, FailuresPerMinute = 1.0, StopFuelCans = 1, MinSpeedKmh = 30, Fog = 0.65 },
		{ Obstacles = 3, WreckShare = 0.7, Spikes = 2, FailuresPerMinute = 1.2, StopFuelCans = 1, MinSpeedKmh = 30, Fog = 0.7 },
	},
}

-- Lighting profiles. Lighting.Technology cannot be set from a script; it is set
-- in default.project.json (Future, so headlights cast shadows). Everything else
-- here is applied at runtime.
-- Look.Apply blends to a look over Config.Looks.BlendSeconds. Atmosphere keys are optional;
-- AtmosphereHaze/Offset/Decay default to 2, 0 and AtmosphereColor (flat night fog).
-- SunRays keys are optional too (day looks only). AtmosphereGlare defaults to 0, and the two
-- Environment*Scale keys to 1 and 0.4.
Config.Looks = {
	BlendSeconds = 0.6,
	-- Bright toy town in daylight.
	LootAndRun = {
		ClockTime = 15.5, -- afternoon: a lower, warmer sun and longer shadows
		Brightness = 3,
		Ambient = Color3.fromRGB(135, 130, 120), -- warm-neutral
		OutdoorAmbient = Color3.fromRGB(150, 145, 135),
		SunColor = Color3.fromRGB(255, 205, 150), -- warm sunlight (Lighting.ColorShift_Top)
		ShadowSoftness = 0.15,
		Saturation = 0.15, -- a little richer, toy-like
		Contrast = 0.08,
		TintColor = Color3.fromRGB(255, 248, 236), -- a touch of afternoon warmth
		BloomIntensity = 0.3,
		BloomSize = 24,
		BloomThreshold = 2, -- only Neon glows
		SunRaysIntensity = 0.04, -- optional; no key = no SunRays (Night Run)
		SunRaysSpread = 0.6,
		AtmosphereDensity = 0.25, -- low: the far hills fade softly into a light blue haze
		AtmosphereColor = Color3.fromRGB(196, 218, 245), -- light sky blue
		AtmosphereDecay = Color3.fromRGB(160, 190, 230),
		AtmosphereHaze = 1.5,
		AtmosphereGlare = 0.1, -- a faint glow round the sun
		AtmosphereOffset = 0.25, -- keep the near street crisp
		-- Sky reflections on paint and glass (Lighting.Environment*Scale).
		EnvironmentSpecularScale = 1,
		EnvironmentDiffuseScale = 0.4,
	},
	-- "Comedy night": dark blue, but you can still read shapes.
	NightRun = {
		ClockTime = 0,
		Brightness = 0.3,
		Ambient = Color3.fromRGB(34, 38, 62),
		OutdoorAmbient = Color3.fromRGB(40, 46, 75),
		Saturation = -0.05,
		Contrast = 0.05,
		TintColor = Color3.fromRGB(210, 220, 255), -- cool tint
		BloomIntensity = 0.6,
		BloomSize = 32,
		BloomThreshold = 1,
		AtmosphereDensity = 0.35,
		AtmosphereColor = Color3.fromRGB(52, 62, 88), -- blue-grey fog
		EnvironmentSpecularScale = 0.4, -- dimmer sky reflections at night
		EnvironmentDiffuseScale = 0.15,
		-- Sunrise: tween ClockTime to SunriseClockTime and the tint to SunriseTint.
		SunriseClockTime = 6.5,
		SunriseTint = Color3.fromRGB(255, 190, 130),
		SunriseTime = 8, -- seconds the sunrise tween takes
	},
}

-- Headlights: two SpotLights per car. Night Run cars always cast shadows; Loot & Run cars
-- (Cars.client) light up only when Lighting.ClockTime is before OnBefore or after OnAfter
-- (or the Night Run look is on), and only your own car's lights cast shadows.
Config.Headlight = {
	Range = 60,
	Angle = 70,
	Brightness = 3,
	Color = Color3.fromRGB(255, 240, 210), -- warm white
	OnBefore = 6.5,
	OnAfter = 17.5,
}

-- UI: big rounded buttons, thick white text with a black outline.
Config.Ui = {
	Font = Enum.Font.FredokaOne,
	TextColor = Color3.fromRGB(255, 255, 255),
	StrokeColor = Color3.fromRGB(0, 0, 0),
	StrokeThickness = 3,
	CornerRadius = 16, -- pixels
	PanelColor = Color3.fromRGB(40, 45, 60),
	NotifySeconds = 3,
	-- Toy-garage style (src/client/Ui.luau: colours and builders). Pixels unless noted.
	TitleFont = Enum.Font.LuckiestGuy, -- big headings only
	Outline = 3, -- ink outline on every panel and button
	Lip = 5, -- darker base showing under a chunky button's face
	HoverScale = 1.05,
	PressScale = 0.95,
	HoverTilt = 1.5, -- degrees, mode cards only
	TweenSeconds = 0.12,
	PopScale = 1.18, -- HUD number bump when a value changes
	PopSeconds = 0.35,
	DeltaSeconds = 1.1, -- the floating "+120" fades over this
	DeltaDrop = 26, -- and drifts this far down (the HUD is at the top edge)
	DeltaGraceSeconds = 4, -- no floating deltas while the save is still loading in
	-- Top-left buttons and the stat pills (Ui.HudLayout).
	ButtonMin = Vector2.new(96, 44), -- 44 px: smallest touch target
	ButtonMax = Vector2.new(150, 56),
	StatMinWidth = 130,
	StatNarrowMinWidth = 120, -- beside the buttons on a portrait phone
	StatMaxWidth = 200,
	StatGap = 8,
	StatHeightMin = 40,
	StatHeightMax = 64,
	-- Mode menu, authored at a fixed canvas and fitted with one UIScale (Ui.MenuLayout).
	Menu = {
		Landscape = Vector2.new(1280, 720), -- two cards side by side
		Portrait = Vector2.new(640, 1220), -- two cards stacked
		MaxScale = 1.25,
		BlurSize = 16,
		DimEdge = 0.2, -- backdrop transparency at the top and bottom edges
		DimMiddle = 0.45, -- and across the middle (it also has to hide the HUD behind)
		BlurSeconds = 0.25,
		Saturation = -0.15, -- world behind the menu, slightly greyed
		Brightness = -0.04,
		TurnSpeed = 0.35, -- radians per second, the car turntables
		CameraFov = 30,
		CameraPitch = 16, -- degrees above the car
		CameraDistance = 0.75, -- times the distance that fits the car's whole bounding sphere
		TitleBob = 6,
		BobSeconds = 1.4,
	},
}

-- PlayerCar dashboard and door (Cars.client, visual only).
Config.CarArt = {
	SpeedoFullSpeed = 140, -- studs/s at which the speedo needle reaches its end
	DoorOpenSeconds = 1.2, -- the driver door swings open and shut when someone gets in or out
}

-- Night Run art (NightRun.server / NightRun.client). Landmarks with a loaded model are picked
-- before Config.RoadChest.Landmarks (those stay block-built).
Config.NightRunArt = {
	Landmarks = {
		{ Name = "Teapot Diner", Model = "LandmarkTeapot" },
		{ Name = "Lookout Tower", Model = "LandmarkTower" },
	},
	LidOpenSeconds = 0.6, -- the road chest lid swings open the first time someone opens it
	PuddlesPerSegment = 1,
	PuddleSpeedLoss = 0.15, -- share of speed lost splashing through a puddle (no damage)
	TumbleweedsPerSegment = 1, -- roll across the road, visual only (no collision)
	TumbleweedSpeed = 10, -- studs/s
	TumbleweedMargin = 20, -- studs beyond each road edge where a tumbleweed starts and ends
	BanditShowAt = 0.1, -- danger meter level at which the bandit buggy shows behind the car
	BanditFarStuds = 180, -- buggy distance behind the car as the meter starts
	BanditNearStuds = 35, -- and when it is full (it never reaches the car)
	-- The stand-in Crashed Cargo Plane: Raea's CargoPlane posed as a crash, until CargoPlaneCrashed exists.
	CrashCentre = Vector3.new(50, -2, 0), -- plane base centre: x from the road edge, sunk 2 studs
	CrashYaw = 145, -- degrees; nose along the road, angled toward it
	CrashPitch = -18, -- nose down into the ground
	CrashRoll = 14, -- right wing raised, left tip near the ground
}

-- Loot & Run art motion (Loot.server, visual only). Joint travel is not here: it comes from
-- each model's JointMax attribute (the PARTS.md numbers).
Config.LootArt = {
	LidSeconds = 0.5, -- PartCrate / ChuteCrate lid swings open before the crate goes
	StripGap = 0.15, -- seconds between pieces popping off a wreck in one strip
	PieceFlySeconds = 0.7, -- a stripped piece flies off and fades
}

-- Garage art: Main places GarageDecade<N> in each garage Folder as ModelName and Lot swaps it per
-- decade. The Lot's Crusher model closes its Top over CrusherCloseTime (Quad In, a slam), stays
-- shut CrusherShutTime, then opens over CrusherOpenTime (Quad Out). Seconds.
Config.GarageArt = {
	ModelName = "GarageModel",
	CrusherCloseTime = 0.45,
	CrusherShutTime = 0.35,
	CrusherOpenTime = 0.9,
	-- Warm work light hanging under each garage roof, shining down onto the workshop.
	LightHeight = 11,
	LightColor = Color3.fromRGB(255, 190, 120),
	LightBrightness = 2,
	LightRange = 26,
	LightAngle = 110,
	-- Round 4 stations: Main places StationShelf/Bench/Lift/ScrapChute/Pit (named as the asset) and
	-- DecadeSign<N> / GarageDress<N> (as SignName / DressName, Lot swaps them per decade) on the
	-- decade model's Root; Lot puts LotBay(Locked) models in BayFolder. All visual, nothing collides.
	SignName = "DecadeSignModel",
	DressName = "GarageDressModel",
	BayFolder = "LotBays",
	-- Decade-model parts hidden while the named Folder child exists (the station draws them instead).
	Covers = {
		StationShelf = { "Shelf" },
		StationBench = { "BenchBase", "BenchTop" },
		StationLift = { "Lift", "LiftPosts" },
		StationPit = { "PitStands" },
		LotBays = { "LotLines" },
	},
	-- Root-space nudge for StationScrapChute: at the artist's spot it covers the nose of Main's bolt
	-- display (block lift and toy car at the workshop centre). 6 toward the street clears the display,
	-- the pit, the bench and GarageSpawn (Root-space (3, 0, -17)).
	ChuteShift = Vector3.new(0, 0, -6),
	-- Root-space moves of named parts in one art model (Garages.PlaceArt). GarageDress1's lantern
	-- hung at Root (-8, 9, -14), right in front of Lot's decade board (Root (-8, 9, -3.7)) as seen
	-- from the street: now just in front of the board and above it, its cord up into the roof.
	ArtMoves = {
		GarageDress1 = { Parts = { "LanternCord", "LanternFrame", "Glow", "Glow_On" }, Shift = Vector3.new(0, 2.3, 9) },
	} :: { [string]: { Parts: { string }, Shift: Vector3 } },
	LiftRiseTime = 2.5, -- seconds, Platform and arms 0..5 up (PARTS.md)
	LiftSwingTime = 0.8, -- seconds, arms swing 0..60 in under the car
	GrateTime = 0.7, -- StationPit grates flip up while the Pit holds parts
	ChuteFlapTime = 0.5, -- a shelf sale: the chute's Flap opens...
	ChuteNeedleTime = 1, -- ...its Needle swings up to the sale's size...
	ChuteHoldTime = 1.2, -- ...stays, then both go back
	ChuteFullSale = 5000, -- Cash for a full needle (log scale, so small sales still move it)
	TagScale = 0.4, -- TagSwing hung on each shelf part (3.9 studs tall as delivered)
	-- Station accents built in code (Scraps, Shelf, Lot, Garages.Light). One glow per station.
	Accents = {
		SparkSeconds = 1.2, -- bench sparks run this long after a Build or Rebuild (both are instant)
		SparkRate = 40, -- per second, capped for phones (about 15 alive at once)
		SparkColor = Color3.fromRGB(255, 170, 60),
		SellSignSize = Vector3.new(4, 1.4, 0.2), -- dark plate over the chute's DropIn, "SELL" on both faces
		SellSignRise = 2.4, -- studs from DropIn up to the plate's centre (clear of the open Flap)
		SellSignTurn = 45, -- degrees from facing the street toward the bay: the front reads from the
		-- street and the drive-in, the back from the shelf
		SellOnColor = Color3.fromRGB(255, 205, 70), -- text while the shelf has something to sell
		SellOffColor = Color3.fromRGB(95, 85, 60), -- text otherwise
		SignPlateColor = Color3.fromRGB(30, 30, 38),
		CoinSeconds = 0.3, -- coin emitter on the chute's SellSpot is enabled this long per sale
		CoinRate = 50,
		PosterSize = Vector3.new(7, 4, 0.2), -- next-decade poster on the bay's back wall, facing the drive-in
		PosterGap = 0.5, -- studs between the board and the poster when there is no CarSpawn marker
		PitLightRange = 8, -- PointLight in StationPit's Glow_On, lit with it
		PitLightBrightness = 1,
		PitLightColor = Color3.fromRGB(255, 220, 150),
	},
}

-- Tags and prompts: only the nearest prompt shows, within PromptDistance and in sight.
-- Prompts tagged "LootPrompt" (hook, strip, sell) are used from the driver's seat and keep
-- their own longer range. Billboards without their own MaxDistance get TagDistance.
Config.Tidy = {
	PromptDistance = 6,
	TagDistance = 90,
}

-- Cable car on the hill (HillRides.server): carries one car at a time between the Low and
-- High docks (HillLayout's Hill.CableCar markers). Free. Seconds, studs, studs/s.
Config.CableCar = {
	RideSeconds = 15, -- dock to dock with a car aboard
	CallSeconds = 6, -- the empty cabin coming over to fetch a car from the other dock
	LoadSeconds = 1, -- the car rolls onto (and off) the cabin floor
	GateSeconds = 0.6, -- cabin gates (and the dock's barrier arm) swing shut / open
	SwayDegrees = 3, -- the cabin swings about its Grip as it speeds up and slows down (0 at the docks)
	BullWheelTurnSeconds = 4, -- the stations' bull wheels turn this steadily while the cabin moves
	DockRadius = 22, -- flat distance from a dock marker within which a stopped car can board
	-- (Raea's stations put the barrier arm 14.6 behind the dock: a car stopped there is ~20 out)
	StopSpeed = 4, -- |speed| below this counts as stopped
	MarkerWaitSeconds = 60, -- for the hill's markers; without them there is no cable car
	HangerHeight = 14, -- block cabin: floor to cable (Raea's cabin uses its Grip marker)
	TowerSpacing = 80, -- along the cable between towers
	-- Raea's CableTower is scaled uniformly up to this, its CableTop on the cable; below its feet a
	-- braced trestle (two legs, a brace every TowerBraceStep) reaches the ground.
	TowerMaxScale = 1.4,
	TowerBraceStep = 14,
	TowerLegShare = 11.5 / 15, -- its legs stand this share of the CableTop height either side
	TowerLegThickness = 1.6 / 15, -- and are this thick (same share)
	TowerArmOffset = 12, -- block tower: post this far beside the cable, clear of the cabin
	CableWidth = 0.5,
}

-- Hillside driving (server/Cars.luau, Cars.client). Grade = sine of the slope along the way the
-- car is going (15 degrees = 0.26). Uphill top speed share = 1 - grade * (ClimbLoss + TowClimbLoss
-- * TowMass / TowMassHeavy) / Engine multiplier, never below 0 (a stall): Engine x1 with a
-- TowMassHeavy wreck stalls from about 14 degrees and still climbs a 10-degree way round.
Config.CarHill = {
	ClimbLoss = 1.2,
	TowClimbLoss = 3.0,
	TowMassHeavy = 50, -- the car's "TowMass" attribute (set by Loot) that counts as a heavy wreck
	DownhillBoost = 0.6, -- downhill top speed share gained per unit of grade
	AutoBrakeDegrees = 8, -- downhill steeper than this with no throttle: auto-brake
	AutoBrakeDecel = 140, -- studs/s^2 (letting go elsewhere slows at Acceleration * BrakeMultiplier)
	GravelSlide = 120, -- studs/s down the fall line per unit of grade on Effect = "Gravel" ground
	LiftGainPerSpeed = 0.15, -- ride-height correction gain per studs/s of speed (at least 4)
	LiftGainMax = 20,
	LiftPerSpeed = 0.45, -- lift speed cap grows by this per studs/s of speed (base 20)
	StepLimit = 3, -- studs; ground ahead higher than this above the ground below is a wall, not a ramp
	FallSeconds = 3, -- no ground under the car this long: it fell off the hill
	KillY = -100, -- below this the car fell off the hill (must sit below the lowest valley floor)
	SinkSeconds = 1.5, -- this long with the water surface above the car's centre counts as falling in
	WaterCheckHeight = 6, -- studs above the centre searched for that water surface
	HomeArrowMinDistance = 60, -- studs from the garage CarSpawn before the home arrow shows
}

---------------------------------------------------------------------------
-- Delivery truck (Truck.server / Truck.client / TruckPath). Free loot: never sold for Robux or Chrome.
---------------------------------------------------------------------------
Config.Truck = {
	Interval = 90, -- seconds between trucks leaving the summit depot...
	IntervalJitter = 10, -- ...plus or minus up to this
	FirstDelay = 20, -- seconds after the server starts until the first truck
	MarkerWait = 60, -- seconds to wait for Hill.Routes before using the built-in test route
	HintRange = 120, -- studs: driving this close to the truck shows HintText (Loot.client)
	HintText = "Ram a cart's side to knock a crate off. Hit the hitch between carts to set one loose!",
	-- Speed along the route (TruckPath.Tuning). Cars top out at Config.Cars.TopSpeed (70).
	Speed = 40, -- studs/s on the level
	SlowSpeed = 20, -- on Slow points (hairpins, the bridge, the tunnel climb)
	MinSpeed = 24, -- climbs never go below this (Slow points may)
	MaxSpeed = 58, -- downhill straights never go above this
	GradeFactor = 1.5, -- speed share lost per unit of uphill grade (gained downhill)
	Accel = 14, -- studs/s^2 the truck speeds up and brakes between speeds
	EasySpeedScale = 0.7, -- the first truck a new player sees runs at this share of every speed
	-- Shape (studs). TruckLength comes from the tier; carts are CartLength long, CartGap apart.
	CartLength = 9,
	CartWidth = 6,
	CartHeight = 3, -- body height; the crate pad is on top
	CartGap = 3, -- coupler length between carts (the hitch sits in it)
	-- Ramming (all on the server, from car positions against TruckPath)
	RamMinSpeed = 18, -- studs/s the car closes on the cart
	RamMargin = 1.5, -- studs of slack between car and cart boxes that still count as contact
	RamCooldown = 1, -- seconds before the same player can hit the same cart again
	HitchRadius = 4.5, -- studs from the hitch point to the car box for an unhook (over half the cart width,
	-- so a square side hit on the coupler counts even though the car stops flush with the carts)
	EasyHitchRadius = 6.5, -- the easy truck's last cart
	RammerReserve = 1, -- seconds only the rammer can pick up a crate it knocked off
	TipSideSpeed = 12, -- crates tip off sideways (away from the rammer, to the slow side lane)
	TipUpSpeed = 16,
	TipForwardShare = 0.3, -- of the cart's speed the crate keeps
	MaxSpeedCheck = 250, -- studs/s; faster observed movement is a teleport, not a ram
	-- The server sees a driver's car about half a ping late, so the carts are tested where they
	-- were then: rewind = half the player's ping + RamRewindExtra, at most RamRewindMax seconds.
	RamRewindExtra = 0.05,
	RamRewindMax = 0.35,
	-- Unhooked carts: server physics until they settle or leave
	SettleSeconds = 20, -- of rolling (floating does not count); then its crates drop and it goes
	StoppedSpeed = 1.5, -- studs/s; slower than this for StoppedSeconds counts as stopped
	StoppedSeconds = 3,
	MaxLooseSeconds = 150, -- hard cap on a loose cart, floating included
	SpillBump = 28, -- studs/s of velocity change in one frame that spills a crate
	SpillCooldown = 0.6,
	CartDensity = 0.45, -- below water's 1, so carts float in Terrain water
	CartFriction = 0.08, -- low, so a cart rolls away down a slope
	CartElasticity = 0.45, -- bounces off walls
	RiverDrift = 14, -- studs/s along Hill.River while floating
	RiverEndRadius = 25, -- studs from the last river point: the cart has reached the valley
	GapPullRadius = 14, -- studs from a Hill.CartFallGap part that pull a cart off the bridge
	GapPull = 25, -- studs/s^2 of that pull
	LeaveMapStuds = 3000, -- this far from the depot is off the map
	-- Tiers by server garage value (sum of every garage's Income). Crates per cart, crate rarities
	-- MinRarity..MaxRarity by Config.Rarities Weight (never above Config.TopTruckRarity).
	Tiers = {
		{ From = 0, Model = "TruckPickup", Length = 14, Carts = 3, Crates = 1, MinRarity = 1, MaxRarity = 3 },
		{ From = 40, Model = "TruckBox", Length = 18, Carts = 4, Crates = 1, MinRarity = 1, MaxRarity = 4 },
		{ From = 150, Model = "TruckBox", Length = 18, Carts = 5, Crates = 2, MinRarity = 2, MaxRarity = 4 },
		{ From = 500, Model = "TruckRoadTrain", Length = 22, Carts = 6, Crates = 2, MinRarity = 2, MaxRarity = 5 },
	},
	-- Client only
	TrailSeconds = 10, -- the chevron trail shows the truck's next 10 seconds
	TrailChevrons = 16,
	TrailColor = Color3.fromRGB(255, 150, 40),
	MarkerColor = Color3.fromRGB(255, 150, 40),
	LodDistance = 220, -- studs from the camera past which a truck swaps to its _LOD model...
	LodHysteresis = 30, -- ...and back inside LodDistance minus this
	TickSeconds = 0.25, -- how often the client checks LOD and lamps
	BeaconBlink = 0.5, -- seconds on, seconds off for the truck's roof beacon
	-- Summit depot gate (the hill's DepotGate model, if placed): its door rolls up before a truck
	-- leaves and down once the last cart is this far out (server side)
	DoorSeconds = 3,
	DoorClearStuds = 8,
	GateWait = 60, -- seconds to wait for the DepotGate model before going without it
}

-- Loot & Run on the hillside (Loot.server): the junk balloon drop, winches, height-weighted
-- loot, rarity beams and the ramming fairness rules. Studs, seconds, studs/s.
Config.LootHill = {
	-- Junk balloon: every BalloonMin-BalloonMax seconds it drifts BalloonSpan studs over
	-- BalloonSeconds, BalloonHeight above a random DropZone, and cuts the crate loose halfway.
	BalloonMin = 150,
	BalloonMax = 210,
	BalloonHeight = 140,
	BalloonSpan = 600,
	BalloonSeconds = 48,
	BobHeight = 2,
	BobSeconds = 6,
	BurnerFlicker = 9, -- radians/s of the burner Glow flicker
	FallSeconds = 5, -- the crate falls (speeding up) this long to the ground
	CatchRange = 11, -- car Root to crate centre (ball collider + half a car)
	-- The crate's ball collider (BalloonCrate's RollRadius attribute wins) and how it rolls.
	RollRadius = 2.5,
	RollDensity = 0.6,
	RollFriction = 0.7,
	RollElasticity = 0.15,
	SettleSpeed = 1.5, -- slower than this for SettleSeconds = stopped against something
	SettleSeconds = 1.5,
	RollMaxSeconds = 40,
	-- Winches (Hill.Winches.WinchN)
	WinchRange = 30, -- car and towed wreck within this of the Foot
	WinchSpeed = 6, -- the wreck's pull speed along the path
	WinchGrace = 45, -- seconds at the Top when only its owner can hook it
	WinchSide = 13, -- WinchPost / WinchPulley this far right of the Foot / Top (road edge)
	CableWidth = 0.25,
	-- Car Model attribute TowMass while towing, by wreck rarity (Common..Legendary). Cars treats
	-- Config.CarHill.TowMassHeavy (50) and up as heavy, so only Epic/Legendary stall weak cars.
	TowMassPerTier = { 10, 18, 28, 40, 50 },
	-- Rarity weight multipliers by spot Height (index = rarity; missing heights and indices: 1).
	HeightWeights = {
		Summit = { 0.25, 0.7, 1.6, 2.5, 3 }, -- about 19/24/27/21/8 %
		Valley = { 1.6, 1.1, 0.5, 0.25, 0.1 }, -- about 71/22/5/1/0.2 %
	},
	-- Rarity beam above crates, wrecks and the balloon crate
	BeamHeight = 70,
	BeamWidth = 0.8,
	BeamTransparency = 0.25, -- at the bottom; fades to clear at the top
	-- Spilled and fallen cargo
	FlyMaxSeconds = 4, -- a spilled box's arc ends on the ground by then
	FellWait = 0.3, -- seconds a lost car's cargo waits for Cars.Fell before spilling where the car is
	FellSpread = 2, -- studs sideways fallen cargo lands from the last ground point (stays on the road)
	-- Fairness
	NewPlayerShield = 300, -- seconds after joining the server when a car cannot be rammed loose
	RamLossMax = 3, -- parts a player can lose to rams ...
	RamLossWindow = 600, -- ... per this many seconds
	ApronRadius = 24, -- no ramming within this of a garage CarSpawn when it has no Apron part
}

-- Roadside shops in the valley (Roadside.server): one drive-up job each, used from the driver's
-- seat within Range of the shop's Town.Shops marker. Paid in Cash. Studs, seconds.
Config.Roadside = {
	Range = 22, -- the shop's front marker sits 16 from the road centreline
	LabelHeight = 14, -- floating label this far above the front marker
	-- Nuts N Bolts (Shop4): buys rack cargo of one slot at Bonus x the Scrapyard price; the slot
	-- changes every WantedSeconds, the same on every server (Config.Slots in order).
	Bolts = { Shop = "Shop4", Name = "Nuts N Bolts", Bonus = 2, WantedSeconds = 300 },
	-- Pie Hill (Shop2): top speed +SpeedPercent for Seconds; no stacking, the next pie Cooldown
	-- seconds after it wears off (Hubcap Hut too).
	Pie = { Shop = "Shop2", Name = "Pie Hill", Price = 60, SpeedPercent = 20, Seconds = 30, Cooldown = 60 },
	-- Hubcap Hut (Shop1): grippy tyres for Seconds. Uphill speed loss (Config.CarHill.ClimbLoss)
	-- times ClimbScale; a towed wreck's extra loss times TowScale (1: winches stay needed).
	Tyres = { Shop = "Shop1", Name = "Hubcap Hut", Price = 80, ClimbScale = 0.5, TowScale = 1, Seconds = 180, Cooldown = 30 },
	-- Paint Pot (Shop3): each press paints the car the next colour (saved).
	Paint = {
		Shop = "Shop3",
		Name = "Paint Pot",
		Price = 40,
		Colors = { -- Snow first: no garage colour is white, so the first coat always shows
			{ Name = "Snow", Color = Color3.fromRGB(245, 245, 250) },
			{ Name = "Cherry", Color = Color3.fromRGB(255, 70, 70) },
			{ Name = "Tangerine", Color = Color3.fromRGB(255, 150, 40) },
			{ Name = "Sunshine", Color = Color3.fromRGB(255, 210, 40) },
			{ Name = "Lime", Color = Color3.fromRGB(120, 220, 70) },
			{ Name = "Sky", Color = Color3.fromRGB(70, 160, 255) },
			{ Name = "Grape", Color = Color3.fromRGB(170, 80, 255) },
			{ Name = "Bubblegum", Color = Color3.fromRGB(255, 110, 190) },
			{ Name = "Mint", Color = Color3.fromRGB(60, 220, 190) },
		},
	},
}

-- The valley map (server/HillMap.luau builds it; shared/HillLayout.luau has the grid, the
-- ground shape, the garage spots and the marker contract). Studs.
Config.Hill = {
	-- "Hill", or "TestTrack": the old flat street and town for tuning driving, ramming and
	-- towing. TestTrack is only ever built in Studio; live servers always build the valley.
	Map = "Hill",
	BarrierHeight = 3.5, -- every raised road edge; solid
	BarrierThickness = 2,
	CarveHeight = 44, -- air cleared above every road (and a cut road's cutting); tests/hillcheck.py
	-- fails a road cut deeper than this into the natural ground
	TunnelHeight = 18, -- inside the tunnel (rock stays above); the block fallback's portal
	-- With Raea's RoadTunnel tile (48 wide, 24.8 tall over the road): the bore is cut inside its
	-- frame and wider than its opening, so the terrain never shows in the arch; a rock collar
	-- stands proud of the face round the frame (hole a little bigger than the frame) with a few
	-- boulders on top, and the tile's lamps are lit (TunnelLight on the middle one of each tile).
	TunnelBore = { Width = 44, Height = 23 },
	TunnelCollar = { Width = 84, Height = 46, Depth = 6, HoleWidth = 52, HoleHeight = 27 },
	TunnelLight = { Brightness = 1.2, Range = 26, Color = Color3.fromRGB(255, 214, 150) },
	SupportGap = 3, -- the ground under a road sits this far below its surface (1.2 more on a slope,
	-- for the eased tiles), so Terrain never pokes through; supports reach down to y = 0
	PadCarve = 80, -- air cleared above every flat pad (garages, buildings, docks, lookouts)
	GrassClear = 4, -- no Grass this close to any road, pad, garage, building or the Scrapyard
	VergeMaterial = Enum.Material.Ground, -- what Grass there becomes (grass blades poke through floors)
	-- Past that, a ragged strip of short grass (no blades) between the verge and the Grass: each
	-- Step-long piece of a clearing's edge reaches Min..Max further out (fixed noise).
	VergeEdge = { Material = Enum.Material.LeafyGrass, Min = 2, Max = 12, Step = 16 },
	PadMaterial = Enum.Material.Pavement, -- the ground under garages and the Scrapyard
	-- Where a garage, building or Scrapyard pad is cut into higher ground, the bank steps back
	-- Step up per Step / Grade out (terraces a voxel apart; the terrain smooths them to a slope).
	PadBatter = { Step = 4, Grade = 1 },
	Kicker = { Height = 4, Length = 18, Width = 14 }, -- the jump in the south field (about 12 degrees)
	GravelWidth = 24, -- the slide-down-only chute (Effect = "Gravel") between two EastClimb legs
	-- Terrain colours from Raea's round 4 (PARTS.md "Terrain colours"; Ground is her gravel/dirt,
	-- Sand the river floor). Grass blades: scripts cannot turn Terrain.Decoration off; untick it in Studio (Terrain properties) for phones.
	TerrainColors = {
		{ Material = Enum.Material.Grass, Color = Color3.fromRGB(98, 178, 84) },
		-- Warm sandstone, not Raea's grey: the grey read cold blue in shade against the toy palette.
		{ Material = Enum.Material.Rock, Color = Color3.fromRGB(184, 140, 100) },
		-- Light gravel verge (was a dead brown dirt next to every road and pad).
		{ Material = Enum.Material.Ground, Color = Color3.fromRGB(204, 190, 156) },
		{ Material = Enum.Material.LeafyGrass, Color = Color3.fromRGB(128, 184, 84) },
		{ Material = Enum.Material.Sand, Color = Color3.fromRGB(240, 220, 160) },
		{ Material = Enum.Material.Pavement, Color = Color3.fromRGB(168, 164, 156) },
	},
	WaterColor = Color3.fromRGB(64, 160, 210), -- Raea's river
	MastBlinkSeconds = 0.8, -- the radio mast's top lamp: on this long, off this long
	WaterTransparency = 0.3,
	WaterReflectance = 0,
	WaterWaveSize = 0.05,
	WaterWaveSpeed = 4,
}

return Config
