-- HillMap: the valley Loot & Run map. Builds the block roads with their barriers, the props and
-- every marker in HillLayout's contract (Hill.*, Town.Spawns), then the Terrain.
-- Main calls Build (parts and markers, no yields) before the garages and BuildTerrain (yields
-- between fills) at the end, so markers are there at once and the ground fills in after.
--
-- Layout (studs; the valley runs along Z, the depot at the high end +Z; HillLayout has the
-- ground shape: floor ramps, the two ranges, the spur, the river):
--   Valley floor |x| <= 384, rising 8 over each ramp cell (z = -480, -288, -96, 96, 288, 480)
--     from 16 at the low end to 64 at the depot end. Ranges each side: grass foot to |x| = 448,
--     rock face to the crest at |x| = 704 (peaks and saddles 175..285), back beyond. Both ends
--     close in rock walls past |z| = 768.
--   Main road x = 32 the whole length: depot (32, 64, 736) down to the truck end (32, 16, -736).
--   East road x = 224, z 672..-544; through the spur (x 128..544, z 320..448, top 120, its sides
--     sloping back except in the notch round the portals) in the RailCutting tunnel. West (river)
--     road x = -352, z 544..-608, beside the river.
--   River x -256..-192 from the spring pond (z 416..480) down to the low end; the Quarry route
--     crosses it on the bridge at z = -608 (x -288..-160).
--   Truck routes (all from the depot to the truck end, sharing points where they share road):
--     Valley = main road; Quarry = west at z = 544, the river road, the bridge, main road;
--     Forest = main road, east at z = 224, the east road, back west at z = -544;
--     RailCutting = east at z = 672, the east road through the tunnel, back west at z = -544.
--   Side roads: EastClimb (from the east road at z = -160) and WestClimb (from the river road at
--     z = 160) cross the foot and switch back up the face (legs along Z one cell apart, climbing
--     16 a cell; Raea's RoadHairpin at the ends where it climbs turning right, flat block hairpins
--     at the others) to the lookouts: windmill east (z -176..-48), radio mast west (z 48..176).
--     Middle ledges: EastPullout beside the east ladder's block hairpin, the Shoulder with the
--     cable car's High dock on the west face. Winches on three steep legs.
--   Cable car: Low dock (-128, 44, 32) in the valley (road from the main road), High dock
--     (-544, 172, 32) on the Shoulder (road from the west ladder's block hairpin); both 4 above the
--     ground, on an invisible deck and ramp when the station models carry the look.
--   Garages on HillLayout.GARAGE_SPOTS, each on a flat pad at the ground's height (where higher
--     ground is cut back, the bank steps back: Config.Hill.PadBatter) with a driveway to its road.
--     Scrapyard on the floor by the main road (HillLayout.SCRAPYARD).
--   Gravel chute (Effect = "Gravel") from the east ladder's second leg down to its first.
-- Ground: Terrain is the natural shape (HillLayout.Natural), then flats (pads under garages,
-- buildings, the Scrapyard, docks, depot and lookouts: flat at their top; garage, building and
-- Scrapyard pads cut into higher ground get a stepped bank), then every road: under the road
-- itself the ground is SupportGap below its surface (block or tile always covers it), raised and
-- cut roads get a cell-wide embankment or cutting. No Grass within Config.Hill.GrassClear of any
-- of it (grass blades poke through floors and roads), then a ragged short-grass edge (VergeEdge).
-- Barriers: solid parts on every road edge that stands above the ground beside it (that
-- ground counts the other roads and flats); never CanQuery, so the cars' ground rays never
-- ride up on them.
-- Tiles (Raea's round 4 kit; every one falls back to the block road): Root = the centre of the
-- ENTRY cell on the entry road surface, the tile climbing toward its -Z. Slope tiles go on every
-- whole sloped cell, flat RoadStraight only on raised or cut cells; raised 90-degree corners:
-- RoadCurve90 (it only turns right, so a left turn is entered from the other end); the
-- hairpins: RoadHairpin (fixed in HAIRPIN_TILES); the bridge; the tunnel (its lamps lit, the bore
-- cut inside its frame, a rock collar round it: Config.Hill.TunnelBore, TunnelCollar).
-- A tiled cell gets no block road; its block barriers on a raised edge stay as invisible walls
-- (the tile's own are 1.5 tall), none in curve and hairpin cells. Slopes ease over their first
-- and last TILE_EASE studs, so route and winch markers follow that profile (OnSurface) and
-- through curves and hairpins the route markers follow the tile's arc (Driven).
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local HillLayout = require(Shared:WaitForChild("HillLayout"))
local Assets = require(Shared:WaitForChild("Assets"))

local HillMap = {}

local H = Config.Hill
local palette = Config.Palette
local CELL = HillLayout.CELL
local ROAD_WIDTH = HillLayout.ROAD_WIDTH
local HALF = ROAD_WIDTH / 2
local LIFT = HillLayout.ROAD_LIFT
local BARRIER = H.BarrierThickness
local BARRIER_HEIGHT = H.BarrierHeight
local PROBE = CELL / 2 + 2 -- from a road's centreline to just past its one-cell embankment
local ROAD_THICKNESS = 2
local SAMPLE = 4 -- barrier sampling step along an edge
local ROUTE_SPACING = 8
local RIVER_SPACING = 16
local SLOW_RADIUS = 32 -- route points this close to a hairpin corner are Slow
local SPOT_SIZE = Vector3.new(2, 0.2, 2)
local WRECK_SIZE = Vector3.new(10, 0.2, 18)
local DROP_SIZE = Vector3.new(40, 0.2, 40)
local WOOD = palette.Orange
local DOWNSTREAM = -Vector3.zAxis -- the river flows toward the low end

local RIVER = HillLayout.RIVER
local SPUR = HillLayout.SPUR
-- Gravel chute: its low edge on EastClimb's first leg (+X road edge), its high edge on the
-- second leg's -X edge, at z = -360 (legs at 90 and 110 there).
local GRAVEL_LOW = Vector3.new(494, 90.2, -360)
local GRAVEL_HIGH = Vector3.new(530, 110.2, -360)
local KICKER_AT = Vector3.new(200, 16, -680) -- centre of the kicker's footprint, in the south field
local LOW_DOCK = Vector3.new(-128, 44, 32)
local HIGH_DOCK = Vector3.new(-544, 172, 32)
local WINDMILL = Vector3.new(712, 256, -96)
local MAST = Vector3.new(-712, 272, 96)
local DEPOT = Vector3.new(32, 64, 736)
local TRUCK_END = Vector3.new(32, 16, -736)
local TILE_EASE = 12 -- slope tiles ease in and out over this many studs at each end
local EASE_DIP = 1.2 -- the most a 16-rise tile's eased surface falls below the straight line
local HAIRPIN_RISE = 8
-- RoadHairpin Roots (the low leg's entry cell, road height without the lift) and headings: it
-- climbs turning right, the high leg coming back out one cell to the right, HAIRPIN_RISE up.
local HAIRPIN_TILES = {
	{ At = Vector3.new(480, 96, -416), Heading = -Vector3.zAxis },
	{ At = Vector3.new(608, 200, -416), Heading = -Vector3.zAxis },
	{ At = Vector3.new(-480, 112, 416), Heading = Vector3.zAxis },
	{ At = Vector3.new(-608, 216, 416), Heading = Vector3.zAxis },
}
-- Room behind the depot gate for a road train's carts: a bore into the end wall.
local DEPOT_BORE_LENGTH = 66
local DRIVEWAY_WIDTH = 24
local DRIVEWAY_LIFT = 0.15 -- under the road it starts from; 0.25 below the Apron it ends at
local PAD_MARGIN = 4 -- a garage pad reaches this far past the garage footprint
local BUILDING_PAD = Vector2.new(44, 36) -- along the front, deep; centred 8 behind the Root
local SHOP_FRONT = 16 -- Root to a shop's front centre (Raea's FrontCentre marker)

---------------------------------------------------------------------------
-- Roads. P(x, y, z, kind): a corner of a road at ground height y; kind ("Bridge", "Tunnel",
-- "Stair" or a cable station) is the kind of the piece that starts there. Corners sit on cell
-- centres; routes that share road list exactly the same points there (built once).
---------------------------------------------------------------------------
type Point = { At: Vector3, Kind: string? }

local function P(x: number, y: number, z: number, kind: string?): Point
	return { At = Vector3.new(x, y, z), Kind = kind }
end

local ROUTES = {
	{ -- Valley: the main road
		P(32, 64, 736), P(32, 64, 672), P(32, 64, 544), P(32, 64, 512), P(32, 56, 448), P(32, 56, 320), P(32, 48, 256),
		P(32, 48, 224), P(32, 48, 128), P(32, 40, 64), P(32, 40, 32), P(32, 40, -64), P(32, 32, -128), P(32, 32, -256),
		P(32, 24, -320), P(32, 24, -448), P(32, 16, -512), P(32, 16, -544), P(32, 16, -608), P(32, 16, -736),
	},
	{ -- Quarry: the river road and the bridge
		P(32, 64, 736), P(32, 64, 672), P(32, 64, 544), P(-352, 64, 544), P(-352, 64, 512), P(-352, 56, 448), P(-352, 56, 320),
		P(-352, 48, 256), P(-352, 48, 160), P(-352, 48, 128), P(-352, 40, 64), P(-352, 40, -64), P(-352, 32, -128),
		P(-352, 32, -256), P(-352, 24, -320), P(-352, 24, -448), P(-352, 16, -512), P(-352, 16, -608),
		P(-288, 16, -608, "Bridge"), P(-160, 16, -608), P(32, 16, -608), P(32, 16, -736),
	},
	{ -- Forest: the east road through the trees
		P(32, 64, 736), P(32, 64, 672), P(32, 64, 544), P(32, 64, 512), P(32, 56, 448), P(32, 56, 320), P(32, 48, 256),
		P(32, 48, 224), P(224, 48, 224), P(224, 48, 128), P(224, 40, 64), P(224, 40, -64), P(224, 32, -128), P(224, 32, -160),
		P(224, 32, -256), P(224, 24, -320), P(224, 24, -448), P(224, 16, -512), P(224, 16, -544), P(32, 16, -544),
		P(32, 16, -608), P(32, 16, -736),
	},
	{ -- RailCutting: the east road through the spur tunnel
		P(32, 64, 736), P(32, 64, 672), P(224, 64, 672), P(224, 64, 512), P(224, 56, 448, "Tunnel"), P(224, 56, 320),
		P(224, 48, 256), P(224, 48, 224), P(224, 48, 128), P(224, 40, 64), P(224, 40, -64), P(224, 32, -128), P(224, 32, -160),
		P(224, 32, -256), P(224, 24, -320), P(224, 24, -448), P(224, 16, -512), P(224, 16, -544), P(32, 16, -544),
		P(32, 16, -608), P(32, 16, -736),
	},
}

-- Roads that are no truck route. Width and Lift default to ROAD_WIDTH and ROAD_LIFT.
local EXTRA_ROADS = {
	{ Name = "EastClimb", Points = {
		P(224, 32, -160), P(384, 32, -160), P(448, 48, -160), P(480, 48, -160), P(480, 48, -192), P(480, 96, -384),
		P(480, 104, -448), P(480, 104, -480), P(544, 104, -480), P(544, 104, -384), P(544, 152, -192), P(544, 152, -160),
		P(608, 152, -160), P(608, 152, -192), P(608, 200, -384), P(608, 208, -448), P(608, 208, -480), P(672, 208, -480),
		P(672, 208, -384), P(672, 256, -192), P(672, 256, -160),
	} },
	{ Name = "WestClimb", Points = {
		P(-352, 48, 160), P(-384, 48, 160), P(-448, 64, 160), P(-480, 64, 160), P(-480, 64, 192), P(-480, 112, 384),
		P(-480, 120, 448), P(-480, 120, 480), P(-544, 120, 480), P(-544, 120, 384), P(-544, 168, 192), P(-544, 168, 160),
		P(-608, 168, 160), P(-608, 168, 192), P(-608, 216, 384), P(-608, 224, 448), P(-608, 224, 480), P(-672, 224, 480),
		P(-672, 224, 384), P(-672, 272, 192), P(-672, 272, 160),
	} },
	-- To the station's RampFoot (4 below the dock floor, 30 behind it); the piece from there to the
	-- dock (kind = the station model) is only built when that model is missing.
	{ Name = "DockRoadLow", Points = { P(32, 40, 32), P(-68, 40, 32), P(-98, 40.05, 32, "CableStationLow"), P(-128, 44, 32) } },
	{ Name = "DockRoadHigh", Points = { P(-608, 168, 160), P(-608, 168, 32), P(-594, 168, 32), P(-574, 168.05, 32, "CableStationHigh"), P(-544, 172, 32) } },
}

-- Where one road ends on the side of another at the same height: a pad covers the overlap.
local JUNCTIONS = { Vector3.new(32, 40, 32), Vector3.new(224, 32, -160), Vector3.new(-352, 48, 160) }

-- No barrier here (the gravel chute's top; where the cable car leaves the Shoulder).
local NO_BARRIER = {
	{ X0 = 520, X1 = 540, Z0 = -373, Z1 = -347 },
	{ X0 = -520, X1 = -504, Z0 = 12, Z1 = 52 },
}

-- Winches pull a towed wreck up a steep leg: Foot, then the road to Top.
local WINCHES = {
	{ Vector3.new(480, 48, -176), Vector3.new(480, 48, -192), Vector3.new(480, 96, -384) },
	{ Vector3.new(-480, 64, 176), Vector3.new(-480, 64, 192), Vector3.new(-480, 112, 384) },
	{ Vector3.new(608, 152, -176), Vector3.new(608, 152, -192), Vector3.new(608, 200, -384) },
}

-- Cable car path at cabin-floor height, Low dock to High dock (one straight span).
local CABLE = { LOW_DOCK, HIGH_DOCK }

-- Floating carts drift from the pond down the river to the low end (water surface).
local RIVER_PATH = {
	Vector3.new(-224, 53, 448), Vector3.new(-224, 53, 320), Vector3.new(-224, 45, 256), Vector3.new(-224, 45, 128),
	Vector3.new(-224, 37, 64), Vector3.new(-224, 37, -64), Vector3.new(-224, 29, -128), Vector3.new(-224, 29, -256),
	Vector3.new(-224, 21, -320), Vector3.new(-224, 21, -448), Vector3.new(-224, 13, -512), Vector3.new(-224, 13, -760),
}

-- Flat pads (ground levelled at Top over the box). Garages, buildings and the Scrapyard get
-- theirs from their spots below.
type Flat = { X0: number, X1: number, Z0: number, Z1: number, Top: number, Material: Enum.Material? }
local FLATS: { Flat } = {
	{ X0 = -16, X1 = 80, Z0 = 696, Z1 = 768, Top = 64 }, -- depot yard
	{ X0 = -164, X1 = -84, Z0 = 4, Z1 = 60, Top = 40 }, -- Low dock
	{ X0 = -640, X1 = -512, Z0 = -48, Z1 = 64, Top = 168 }, -- Shoulder (High dock)
	{ X0 = -752, X1 = -640, Z0 = 48, Z1 = 176, Top = 272 }, -- west lookout (radio mast)
	{ X0 = 640, X1 = 752, Z0 = -176, Z1 = -48, Top = 256 }, -- east lookout (windmill)
	{ X0 = 512, X1 = 608, Z0 = -146, Z1 = -72, Top = 152 }, -- EastPullout (from the hairpin's road edge)
}

-- Loot markers (x, z); y is the ground there, Height from how far above the floor it is.
local SPOTS = {
	CrateSpot = {
		{ -300, 640 }, { -200, 700 }, { -90, 650 }, { 150, 700 }, { 330, 700 }, { 300, 530 }, { -130, 340 }, { -300, 440 },
		{ -140, 200 }, { 100, 150 }, { 120, 170 }, { 330, 200 }, { -120, -30 }, { 100, 50 }, { 300, 40 }, { -120, -180 },
		{ -290, -150 }, { 130, -200 }, { 300, -220 }, { -150, -380 }, { -300, -360 }, { 185, -380 }, { -170, -710 }, { 300, -600 },
		{ -620, -10 }, { -580, -30 }, { 530, -100 }, { 590, -95 }, { 650, -60 }, { 744, -168 }, { -660, 70 }, { -740, 160 },
		{ -315, 418 }, { -315, -160 }, { 292, -30 }, -- house yards (House1, House2, House3)
	},
	HeapSpot = {
		{ -250, 620 }, { 190, 720 }, { 350, 620 }, { -140, 400 }, { 330, 140 }, { -70, -50 }, { 100, -150 }, { 320, -110 },
		{ -130, -450 }, { -150, -560 }, { 330, -470 }, { -540, -20 }, { 560, -90 }, { 735, -135 }, { -740, 130 },
		{ -312, 350 }, { -312, -228 }, { 262, -76 }, -- house yards (House1, House2, House3)
	},
	WreckSpot = {
		{ -140, 730 }, { 130, 740 }, { -150, 150 }, { -150, -230 }, { 160, -240 }, { -300, -260 }, { 120, -470 }, { -140, -660 },
		{ -600, -30 }, { 690, -62 }, { -735, 64 },
	},
	DropZone = { { -120, 470 }, { -100, 280 }, { -100, -60 }, { -100, -300 }, { 150, 140 }, { 130, -110 }, { 100, -250 } },
}

local BUILDINGS = { -- Root (x, z), the way its front faces, Raea's model (else Main's block building)
	{ 256, 160, -Vector3.xAxis, "Shop1" }, { 0, -24, Vector3.xAxis, "Shop2" }, { 256, 576, -Vector3.xAxis, "Shop3" },
	{ 256, -400, -Vector3.xAxis, "Shop4" }, { -322, 384, -Vector3.xAxis, "House1" }, { -322, -192, -Vector3.xAxis, "House2" },
	{ 256, -40, -Vector3.xAxis, "House3" },
}

-- Forest trees along the east road, and rocks by the river road.
local TREES = {
	{ 188, 128 }, { 188, 96 }, { 188, -96 }, { 188, -128 }, { 188, -192 }, { 188, -240 }, { 188, -288 }, { 188, -440 },
	{ 188, -480 }, { 272, 112 }, { 272, 80 }, { 272, -96 }, { 272, -240 }, { 272, -288 }, { 272, -464 },
}
local QUARRY_ROCKS = { { -300, -420 }, { -285, -470 }, { -310, -530 } } -- Terrain boulders (BuildTerrain)

-- Route signs where each way leaves the main road (or the climb leaves the east road), facing
-- the traffic coming down toward them.
local ROUTE_SIGNS = {
	{ "RouteSignQuarry", Vector3.new(8, 64, 568), Vector3.zAxis },
	{ "RouteSignForest", Vector3.new(56, 48, 248), Vector3.zAxis },
	{ "RouteSignRailCutting", Vector3.new(56, 64, 696), Vector3.zAxis },
	{ "RouteSignSwitchbacks", Vector3.new(248, 32, -136), Vector3.zAxis },
}

---------------------------------------------------------------------------
-- Parts
---------------------------------------------------------------------------
local function NewPart(props, className: string?): BasePart
	local part = Instance.new(className or "Part") :: BasePart
	part.Anchored = true
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	for key, value in props do
		(part :: any)[key] = value
	end
	return part
end

local function NewFolder(name: string, parent: Instance): Folder
	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = parent
	return folder
end

local function Marker(name: string, cframe: CFrame, size: Vector3, parent: Instance): BasePart
	return NewPart({
		Name = name,
		Size = size,
		CFrame = cframe,
		Transparency = 1,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Parent = parent,
	})
end

-- A block road piece. top: the piece's top centre, -Z along the road.
local function RoadBlock(name: string, top: CFrame, size: Vector3, color: Color3, parent: Instance): BasePart
	return NewPart({ Name = name, Size = size, CFrame = top * CFrame.new(0, -size.Y / 2, 0), Color = color, Parent = parent })
end

-- Raea's model placed with its Root at root (see Assets.Place), counted for the summary print.
-- Its visual meshes never collide, so rays skip them too (only its Collider boxes are hit; a
-- tile's 1.5-tall barrier boxes are under Config.CarHill.StepLimit, so road tiles get HillMap's
-- invisible 3.5-stud walls on the same lines). nil when the model is missing.
local placedCounts: { [string]: number } = {}
-- Raea's road kit paints its skirts and tunnel portals her terrain-rock grey: they take ours.
local RAEA_ROCK = Color3.fromRGB(128, 122, 116):ToHex()
local ROCK_COLOR = Color3.fromRGB(128, 122, 116)
for _, entry in H.TerrainColors do
	if entry.Material == Enum.Material.Rock then
		ROCK_COLOR = entry.Color
	end
end
local function PlaceTile(name: string, root: CFrame, parent: Instance): Model?
	local model = Assets.Place(name, root, parent)
	if not model then
		return nil
	end
	placedCounts[name] = (placedCounts[name] or 0) + 1
	local roadKit = string.match(name, "^Road") ~= nil or name == "StairRamp"
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and not part:GetAttribute("NightThiefHelper") then
			part.CanQuery = false
			if roadKit and part.Color:ToHex() == RAEA_ROCK then -- skirts, portals: match the terrain rock
				part.Color = ROCK_COLOR
			end
		end
	end
	return model
end

-- Warns (once per model) when a placed model's marker is not where HillMap expects it.
local function Expect(model: Model, marker: string, want: Vector3)
	local part = model:FindFirstChild(marker, true)
	if not (part and part:IsA("BasePart")) or (part.Position - want).Magnitude > 0.5 then
		warn(string.format("[NightThief] HillMap: %s's %s is not at %s", model.Name, marker, tostring(want)))
	end
end

-- A solid barrier box from a to b (its bottom line), height up. hidden: an invisible wall
-- (beside a tile's own low barrier).
local function BarrierBox(name: string, a: Vector3, b: Vector3, parent: Instance, hidden: boolean?)
	local length = (b - a).Magnitude
	if length < 0.5 then
		return
	end
	local mid = (a + b) / 2
	NewPart({
		Name = name,
		Size = Vector3.new(BARRIER, BARRIER_HEIGHT + 0.5, length),
		CFrame = CFrame.lookAt(mid, b) * CFrame.new(0, (BARRIER_HEIGHT - 0.5) / 2, 0),
		Color = palette.White,
		Transparency = if hidden then 1 else 0,
		CastShadow = not hidden,
		CanQuery = false,
		Parent = parent,
	})
end

---------------------------------------------------------------------------
-- Flats: every pad the ground is levelled on (FLATS, the garages, the Scrapyard, buildings)
---------------------------------------------------------------------------
local flats: { Flat } = table.clone(FLATS)
for _, spot in HillLayout.GARAGE_SPOTS do
	local x0, x1, z0, z1 = HillLayout.GarageBox(spot)
	table.insert(flats, { X0 = x0 - PAD_MARGIN, X1 = x1 + PAD_MARGIN, Z0 = z0 - PAD_MARGIN, Z1 = z1 + PAD_MARGIN, Top = spot.Y, Material = H.PadMaterial })
end
do
	local S = HillLayout.SCRAPYARD
	local back = S.X - S.Facing * 52
	table.insert(flats, { X0 = math.min(S.X, back) - 4, X1 = math.max(S.X, back) + 4, Z0 = S.Z - 64, Z1 = S.Z + 64, Top = S.Y, Material = H.PadMaterial })
end

-- Height of the pad over (x, z), else the natural ground.
local function FlatAt(x: number, z: number): number
	for _, f in flats do
		if x >= f.X0 and x < f.X1 and z >= f.Z0 and z < f.Z1 then
			return f.Top
		end
	end
	return HillLayout.Natural(x, z)
end

-- Building pads go in after the buildings' Roots are on the ground they stand on.
for _, b in BUILDINGS do
	local x, z, facing = b[1] :: number, b[2] :: number, b[3] :: Vector3
	local top = FlatAt(x, z)
	local centre = Vector3.new(x, 0, z) - facing * 8
	local across = Vector3.new(math.abs(facing.Z), 0, math.abs(facing.X)) * BUILDING_PAD.X / 2
	local deep = Vector3.new(math.abs(facing.X), 0, math.abs(facing.Z)) * BUILDING_PAD.Y / 2
	local half = across + deep
	table.insert(flats, { X0 = centre.X - half.X, X1 = centre.X + half.X, Z0 = centre.Z - half.Z, Z1 = centre.Z + half.Z, Top = top })
end

-- Pads cut into higher ground (garages, the Scrapyard, buildings; not the mountain ledges, whose
-- banks are the next road's): how many PadBatter steps their bank needs, so the stepped slope
-- overtakes the natural ground all round (BuildTerrain clears above each step).
type Batter = { Flat: Flat, Steps: number }
local batters: { Batter } = {}
do
	local step, run = H.PadBatter.Step, H.PadBatter.Step / H.PadBatter.Grade
	for i = #FLATS + 1, #flats do
		local f = flats[i]
		local steps = 0
		-- Is the natural ground anywhere just past expansion e above the current step?
		local function Above(e: number): boolean
			local x0, x1, z0, z1 = f.X0 - e - 2, f.X1 + e + 2, f.Z0 - e - 2, f.Z1 + e + 2
			local limit = f.Top + steps * step + 0.5
			for x = x0, x1, 4 do
				if HillLayout.Natural(x, z0) > limit or HillLayout.Natural(x, z1) > limit then
					return true
				end
			end
			for z = z0, z1, 4 do
				if HillLayout.Natural(x0, z) > limit or HillLayout.Natural(x1, z) > limit then
					return true
				end
			end
			return false
		end
		while steps < 40 and Above(steps * run) do
			steps += 1
		end
		if steps > 0 then
			table.insert(batters, { Flat = f, Steps = steps })
		end
	end
end

-- Driveways: from the road's centreline (under it) straight to each garage's Apron.
for index, spot in HillLayout.GARAGE_SPOTS do
	local _, _, _, _, driveZ = HillLayout.GarageBox(spot)
	local apronX = spot.X - spot.Side * HillLayout.GARAGE_FOOTPRINT.Front
	-- The nearest road along X on the open side: the main road, the east road or the river road.
	local roadX: number? = nil
	for _, x in { 32, 224, -352 } do
		if (apronX - x) * spot.Side > 0 and (roadX == nil or math.abs(apronX - x) < math.abs(apronX - roadX)) then
			roadX = x
		end
	end
	assert(roadX, "HillMap: garage spot " .. index .. " has no road in front of it")
	-- Level under the road, then up (or down) to the Apron from the road's edge.
	local roadY = HillLayout.FloorAt(driveZ)
	local edgeX = roadX + spot.Side * HALF
	table.insert(EXTRA_ROADS, {
		Name = "Driveway" .. index,
		Points = { P(roadX, roadY, driveZ), P(edgeX, roadY, driveZ), P(apronX, spot.Y, driveZ) },
		Width = DRIVEWAY_WIDTH,
		Lift = DRIVEWAY_LIFT,
	})
end

---------------------------------------------------------------------------
-- Cells taken by a tile. Kind "Cell" (a one-cell straight, slope, stair or tunnel tile; Rise
-- its climb toward Root's -Z), "Curve" or "Hairpin" (Path: the arc the route markers follow).
---------------------------------------------------------------------------
type Claim = { Kind: string, Root: CFrame, Rise: number, Path: { Vector3 }? }
local claims: { [string]: Claim } = {}

local function CellKey(p: Vector3): string
	return string.format("%d,%d", math.floor(p.X / CELL), math.floor(p.Z / CELL))
end

local function ClaimAt(p: Vector3): Claim?
	return claims[CellKey(p)]
end

-- Height of a slope tile's surface d studs in from its entry edge.
local function Profile(d: number, rise: number): number
	local m = rise / (CELL - TILE_EASE)
	if d <= TILE_EASE then
		return m * d * d / (2 * TILE_EASE)
	elseif d >= CELL - TILE_EASE then
		return rise - m * (CELL - d) ^ 2 / (2 * TILE_EASE)
	end
	return m * (d - TILE_EASE / 2)
end

-- at moved onto the road surface: slope tiles ease where the block road is straight.
local function OnSurface(at: Vector3): Vector3
	local claim = ClaimAt(at)
	if not claim or claim.Rise == 0 then
		return at
	end
	local d = math.clamp(CELL / 2 - claim.Root:PointToObjectSpace(at).Z, 0, CELL)
	return Vector3.new(at.X, claim.Root.Y + Profile(d, claim.Rise), at.Z)
end

-- The hairpin tile's centreline (Root space: up the left leg, round a radius-32 arc about
-- (32, -40), back down the right leg), rising HAIRPIN_RISE evenly along it, in world space.
local function HairpinPath(root: CFrame): { Vector3 }
	local flat = { Vector3.new(0, 0, CELL / 2), Vector3.new(0, 0, -40) }
	for k = 1, 11 do
		local a = math.pi * (1 - k / 12)
		table.insert(flat, Vector3.new(32 + 32 * math.cos(a), 0, -40 - 32 * math.sin(a)))
	end
	table.insert(flat, Vector3.new(CELL, 0, -40))
	table.insert(flat, Vector3.new(CELL, 0, CELL / 2))
	local along = { 0 }
	for i = 2, #flat do
		along[i] = along[i - 1] + (flat[i] - flat[i - 1]).Magnitude
	end
	local out = {}
	for i, p in flat do
		out[i] = root * (p + Vector3.new(0, HAIRPIN_RISE * along[i] / along[#flat], 0))
	end
	return out
end

local function Excluded(p: Vector3): boolean
	for _, box in NO_BARRIER do
		if p.X >= box.X0 and p.X <= box.X1 and p.Z >= box.Z0 and p.Z <= box.Z1 then
			return true
		end
	end
	return false
end

---------------------------------------------------------------------------
-- Collecting the road network (shared stretches of route are built once)
---------------------------------------------------------------------------
-- Bed: how far below the ground line the terrain under the road itself sits (SupportGap below
-- the surface; on a slope also the eased tile's dip).
type Segment = { A: Vector3, B: Vector3, Kind: string?, Width: number, Lift: number, TrimA: number, TrimB: number, Ops: boolean, Bed: number }
type Pad = { At: Vector3, In: Vector3?, Out: Vector3?, Hairpin: boolean, Ops: boolean, Lift: number }

local segments: { Segment } = {}
local segmentByKey: { [string]: Segment } = {}
local pads: { Pad } = {}
local padByKey: { [string]: Pad } = {}
local hairpinsByRoute: { { Vector3 } } = {}

local function Key(v: Vector3): string
	return string.format("%d,%d,%d", math.round(v.X), math.round(v.Y), math.round(v.Z))
end

local function Flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- Does the ground under a-b differ from the road (raised, cut or bridged)?
local function NeedsGround(a: Vector3, b: Vector3): boolean
	local steps = math.max(1, math.ceil(Flat(b - a).Magnitude / 16))
	for i = 0, steps do
		local p = a:Lerp(b, i / steps)
		if math.abs(FlatAt(p.X, p.Z) - p.Y) > 0.5 then
			return true
		end
	end
	return false
end

local function AddPad(at: Vector3, inDir: Vector3?, outDir: Vector3?, lift: number): Pad
	local key = Key(at)
	local pad = padByKey[key]
	if not pad then
		pad = { At = at, In = inDir, Out = outDir, Hairpin = false, Ops = math.abs(FlatAt(at.X, at.Z) - at.Y) > 0.5, Lift = lift }
		padByKey[key] = pad
		table.insert(pads, pad)
	end
	return pad
end

-- Adds a polyline; returns the corners where it turns back on itself (hairpins).
local function AddRoad(points: { Point }, width: number?, lift: number?): { Vector3 }
	local w, l = width or ROAD_WIDTH, lift or LIFT
	local mine: { Segment } = {}
	for i = 1, #points - 1 do
		local a, b = points[i].At, points[i + 1].At
		local ka, kb = Key(a), Key(b)
		local key = if ka < kb then ka .. "|" .. kb else kb .. "|" .. ka
		local segment = segmentByKey[key]
		if not segment then
			local bed = l - H.SupportGap - (if math.abs(b.Y - a.Y) > 0.01 then EASE_DIP else 0)
			segment = { A = a, B = b, Kind = points[i].Kind, Width = w, Lift = l, TrimA = 0, TrimB = 0, Ops = NeedsGround(a, b), Bed = bed }
			segmentByKey[key] = segment
			table.insert(segments, segment)
		end
		mine[i] = segment
	end
	local corners: { { At: Vector3, Turn: number } } = {}
	for i = 2, #points - 1 do
		local v = points[i].At
		local a = Flat(v - points[i - 1].At).Unit
		local b = Flat(points[i + 1].At - v).Unit
		if a:Dot(b) < 0.99 then
			if math.abs(points[i - 1].At.Y - v.Y) > 0.01 or math.abs(points[i + 1].At.Y - v.Y) > 0.01 then
				warn(string.format("[NightThief] HillMap: corner at %s is on a slope", Key(v)))
			end
			AddPad(v, a, b, l)
			local before, after = mine[i - 1], mine[i]
			if before.B == v then before.TrimB = HALF else before.TrimA = HALF end
			if after.A == v then after.TrimA = HALF else after.TrimB = HALF end
			table.insert(corners, { At = v, Turn = math.sign(a.Z * b.X - a.X * b.Z) })
		end
	end
	local hairpins = {}
	for i = 1, #corners - 1 do
		local c, d = corners[i], corners[i + 1]
		if c.Turn == d.Turn and Flat(d.At - c.At).Magnitude <= 2 * CELL then
			padByKey[Key(c.At)].Hairpin = true
			padByKey[Key(d.At)].Hairpin = true
			table.insert(hairpins, c.At)
			table.insert(hairpins, d.At)
		end
	end
	return hairpins
end

for index, route in ROUTES do
	hairpinsByRoute[index] = AddRoad(route)
end
for _, road in EXTRA_ROADS do
	AddRoad(road.Points, road.Width, road.Lift)
end
for _, at in JUNCTIONS do
	AddPad(at, nil, nil, LIFT)
end

-- Width of the ground a road levels: a cell for a raised or cut full-width road (its
-- embankment or cutting), else just the road.
local function BandWidth(s: Segment): number
	return if s.Ops and s.Width == ROAD_WIDTH and s.Kind ~= "Tunnel" then CELL else s.Width
end

-- What a car stands on at (x, z) once every flat and road is in: a road's surface, beside a
-- raised road its embankment (bed), beside a cut road its cutting floor (the road's ground
-- line), else the flat or natural ground. Barriers look at this just past each edge
-- (tests/hillcheck.py resolves the terrain the same way, with the bed under each road).
local function GroundAt(x: number, z: number): number
	local carve, support, surface = math.huge, -math.huge, -math.huge
	-- One road piece covering (x, z) `across` from its centreline (or centre, for a pad).
	local function Cover(groundLine: number, bed: number, lift: number, across: number, halfRoad: number, ops: boolean, band: number, bridge: boolean)
		if across > band / 2 then
			return
		elseif across <= halfRoad then
			carve = math.min(carve, groundLine + bed)
			surface = math.max(surface, groundLine + lift)
		elseif ops then
			carve = math.min(carve, groundLine)
		end
		if not bridge then
			support = math.max(support, groundLine + bed)
		end
	end
	local p = Vector3.new(x, 0, z)
	for _, s in segments do
		local a, b = Flat(s.A), Flat(s.B)
		local ab = b - a
		local t = (p - a):Dot(ab) / ab:Dot(ab)
		if t >= 0 and t <= 1 and s.Kind ~= "Tunnel" then
			Cover(s.A.Y + (s.B.Y - s.A.Y) * t, s.Bed, s.Lift, (p - (a + ab * t)).Magnitude, s.Width / 2, s.Ops, BandWidth(s), s.Kind == "Bridge")
		end
	end
	for _, pad in pads do
		local across = math.max(math.abs(x - pad.At.X), math.abs(z - pad.At.Z))
		Cover(pad.At.Y, pad.Lift - H.SupportGap, pad.Lift, across, HALF, pad.Ops, if pad.Ops then CELL else ROAD_WIDTH, false)
	end
	return math.max(math.min(FlatAt(x, z), carve), support, surface)
end

---------------------------------------------------------------------------
-- Barriers
---------------------------------------------------------------------------
-- Barriers along one side of a road. a, b: the road edge at road-top height; out: away from the
-- road. Wherever the ground just past the embankment (GroundAt, other roads and flats included)
-- is lower than the road, the barrier stands on the road edge.
local function SideBarriers(a: Vector3, b: Vector3, out: Vector3, parent: Instance)
	local n = math.max(1, math.round((b - a).Magnitude / SAMPLE))
	local runMode, runStart = nil :: string?, 0
	local function Close(i: number)
		if runMode then
			local inset = -out * BARRIER / 2
			BarrierBox("Barrier", a:Lerp(b, runStart / n) + inset, a:Lerp(b, i / n) + inset, parent, runMode == "Hidden")
		end
	end
	for i = 0, n - 1 do
		local p = a:Lerp(b, (i + 0.5) / n)
		local probe = p + out * (PROBE - HALF)
		local claim = ClaimAt(p)
		local mode: string? = nil
		if (claim and claim.Kind ~= "Cell") or Excluded(p) or Excluded(probe) then
			mode = nil -- curves and hairpins: their own barriers only (the block line would cross them)
		elseif p.Y > GroundAt(probe.X, probe.Z) + 1.5 then
			mode = if claim then "Hidden" else "Low"
		end
		if mode ~= runMode then
			Close(i)
			runMode, runStart = mode, i
		end
	end
	Close(n)
end

---------------------------------------------------------------------------
-- Building the roads
---------------------------------------------------------------------------
-- Terrain boxes BuildTerrain applies: carves (air), then supports (ground), then late carves.
local carves: { { CFrame: CFrame, Size: Vector3 } } = {}
local supports: { { CFrame: CFrame, Size: Vector3 } } = {}
-- Air cleared after the supports. Cylinder: a disc about the CFrame's Y (Size: height, diameter).
local lateCarves: { { CFrame: CFrame, Size: Vector3, Cylinder: boolean? } } = {}
-- Boxes (min, max corners) where Grass becomes Config.Hill.VergeMaterial.
local clearings: { { Min: Vector3, Max: Vector3 } } = {}
-- Tunnel mouths that meet open ground: road surface at the face, facing out (BuildTerrain's collar).
local portals: { CFrame } = {}

local function Clearing(x0: number, x1: number, y0: number, y1: number, z0: number, z1: number)
	local c = H.GrassClear
	table.insert(clearings, { Min = Vector3.new(x0 - c, y0, z0 - c), Max = Vector3.new(x1 + c, y1, z1 + c) })
end

local function TileName(kind: string?, grade: number): string
	if kind == "Bridge" then
		return "RoadBridge"
	elseif kind == "Tunnel" then
		return "RoadTunnel"
	elseif kind == "Stair" then
		return "StairRamp"
	elseif grade < 0.01 then
		return "RoadStraight"
	elseif grade <= 0.13 then
		return "RoadSlopeGentle"
	end
	return "RoadSlopeSteep"
end

-- Parameters along a-b (0..1) where it crosses a cell edge, so each piece is one cell.
local function CellCuts(a: Vector3, b: Vector3): { number }
	local cuts = { 0, 1 }
	local function Axis(from: number, to: number)
		if math.abs(to - from) < 1e-3 then
			return
		end
		for m = math.floor(math.min(from, to) / CELL) + 1, math.ceil(math.max(from, to) / CELL) - 1 do
			table.insert(cuts, (m * CELL - from) / (to - from))
		end
	end
	Axis(a.X, b.X)
	Axis(a.Z, b.Z)
	table.sort(cuts)
	return cuts
end

-- How many segments and pads touch each cell: a tile only goes where it is the only road.
local cellUse: { [string]: number } = {}
for _, s in segments do
	local seen = {}
	local cuts = CellCuts(s.A, s.B)
	for i = 1, #cuts - 1 do
		local p0, p1 = s.A:Lerp(s.B, cuts[i]), s.A:Lerp(s.B, cuts[i + 1])
		local key = CellKey((p0 + p1) / 2)
		if (p1 - p0).Magnitude > 0.05 and not seen[key] then
			seen[key] = true
			cellUse[key] = (cellUse[key] or 0) + 1
		end
	end
end
for _, pad in pads do
	local key = CellKey(pad.At)
	cellUse[key] = (cellUse[key] or 0) + 1
end

-- Raea's one-cell tile for a whole piece of s that climbs rise (nil: keep the block).
local function CellTile(s: Segment, rise: number, raisedOrCut: boolean): string?
	if s.Width ~= ROAD_WIDTH then
		return nil
	end
	local flat, rise8, rise16 = rise < 0.01, math.abs(rise - 8) < 0.01, math.abs(rise - 16) < 0.01
	if s.Kind == "Tunnel" then
		return if flat then "RoadTunnel" elseif rise16 then "RoadSlopeSteep" else nil
	elseif s.Kind == "Stair" then
		return if rise16 then "StairRamp" else nil
	elseif s.Kind == nil then
		return if rise8 then "RoadSlopeGentle" elseif rise16 then "RoadSlopeSteep" elseif flat and raisedOrCut then "RoadStraight" else nil
	end
	return nil
end

-- Kinds that name a cable station model: that piece is the station's own ramp when it exists.
local STATIONS = { CableStationLow = true, CableStationHigh = true }

-- Rails with the cart-drop gap, the gap marker and trestles; over Raea's RoadBridge (tile) only
-- the rails, as invisible walls (its railings are low) with the same gap as its own. The bridge
-- runs along X over the river; the gap is on its downstream side over the river's middle.
local function BridgeRails(s: Segment, right: Vector3, parent: Instance, gapFolder: Instance, tile: boolean)
	local up = Vector3.new(0, s.Lift, 0)
	local run = Flat(s.B - s.A).Magnitude
	local gapSide = if right:Dot(DOWNSTREAM) > 0 then 1 else -1
	local mid = (RIVER.X0 + RIVER.X1) / 2
	local tMid = (mid - s.A.X) / (s.B.X - s.A.X)
	local g0, g1 = tMid - 6 / run, tMid + 6 / run
	for _, side in { -1, 1 } do
		local inset = right * side * (HALF - BARRIER / 2)
		local a, b = s.A + up + inset, s.B + up + inset
		if side == gapSide then
			BarrierBox("BridgeRail", a, a:Lerp(b, g0), parent, tile)
			BarrierBox("BridgeRail", a:Lerp(b, g1), b, parent, tile)
			if not tile then
				local at = a:Lerp(b, tMid)
				Marker("Gap1", CFrame.lookAt(at, b) * CFrame.new(0, 2, 0), Vector3.new(BARRIER, 4, 12), gapFolder)
			end
		else
			BarrierBox("BridgeRail", a, b, parent, tile)
		end
	end
	if tile then
		return
	end
	-- Trestles under the deck edges, standing on the river bed.
	local bed = HillLayout.FloorAt(s.A.Z) - HillLayout.RIVER_DEPTH
	for _, x in { RIVER.X0 + 16, RIVER.X1 - 16 } do
		local t = (x - s.A.X) / (s.B.X - s.A.X)
		local deckBottom = s.A:Lerp(s.B, t).Y + s.Lift - ROAD_THICKNESS
		for _, side in { -1, 1 } do
			local h = deckBottom - bed
			local at = Vector3.new(x, bed + h / 2, s.A.Z) + right * side * (HALF - 2)
			NewPart({ Name = "Trestle", Size = Vector3.new(2, h, 2), Position = at, Color = WOOD, Parent = parent })
		end
	end
end

local function TunnelPortal(at: Vector3, dir: Vector3, parent: Instance)
	local cf = CFrame.lookAt(at, at + Flat(dir))
	local h = H.TunnelHeight
	for _, side in { -1, 1 } do
		NewPart({ Name = "TunnelPortal", Size = Vector3.new(3, h, 3), CFrame = cf * CFrame.new(side * (HALF + 1.5), h / 2, 0), Color = palette.Yellow, Parent = parent })
	end
	NewPart({ Name = "TunnelPortal", Size = Vector3.new(ROAD_WIDTH + 6, 3, 3), CFrame = cf * CFrame.new(0, h + 1.5, 0), Color = palette.Yellow, Parent = parent })
end

-- Raea's RoadTunnel lamps lit all day (their hidden _On twins), the middle one with a dim light.
local function LightTunnel(model: Model)
	for _, part in model:GetDescendants() do
		local number = part:IsA("BasePart") and string.match(part.Name, "^TunnelLamp(%d+)_On$")
		if number then
			local lamp = part :: BasePart
			lamp.Transparency = tonumber(lamp:GetAttribute("ShowTransparency")) or 0
			if number == "2" then
				local light = Instance.new("PointLight")
				light.Brightness = H.TunnelLight.Brightness
				light.Range = H.TunnelLight.Range
				light.Color = H.TunnelLight.Color
				light.Shadows = false
				light.Parent = lamp
			end
		end
	end
end

local function BuildSegment(s: Segment, roads: Instance, barriers: Instance, gapFolder: Instance)
	local up = Vector3.new(0, s.Lift, 0)
	local dir = (s.B - s.A).Unit
	local flatDir = Flat(s.B - s.A).Unit
	local right = flatDir:Cross(Vector3.yAxis)
	local run = Flat(s.B - s.A).Magnitude
	local grade = math.abs(s.B.Y - s.A.Y) / run
	local color = if s.Kind == "Bridge" then WOOD else palette.Road

	-- The bridge: one RoadBridge over the whole flat 2-cell span, entered from the end that puts
	-- its right railing (the cart-drop gap) downstream.
	local bridgeTile: Model? = nil
	if s.Kind == "Bridge" and math.abs(s.B.Y - s.A.Y) < 0.01 and math.abs(run - 2 * CELL) < 0.5 then
		local downstreamRight = right:Dot(DOWNSTREAM) > 0
		local look = if downstreamRight then flatDir else -flatDir
		local entry = if downstreamRight then s.A else s.B
		local at = entry + look * CELL / 2 + up
		local root = CFrame.lookAt(at, at + look)
		bridgeTile = PlaceTile("RoadBridge", root, roads)
		if bridgeTile then
			Expect(bridgeTile, "RoadOut", root * Vector3.new(0, 0, -3 * CELL / 2))
			local gap = bridgeTile:FindFirstChild("CartFallGap")
			if gap and gap:IsA("BasePart") then
				Marker("Gap1", gap.CFrame, gap.Size, gapFolder)
			else
				warn("[NightThief] HillMap: RoadBridge has no CartFallGap marker")
			end
		end
	end
	local noRoad = bridgeTile ~= nil
	-- A cable station's entry ramp: the model is visual only (HillRides), so the block ramp stays
	-- as its invisible collider.
	local hidden = s.Kind ~= nil and STATIONS[s.Kind] == true and Assets.Has(s.Kind)

	local tiles, tunnelTile = 0, false
	local cuts = CellCuts(s.A, s.B)
	for i = 1, #cuts - 1 do
		local p0, p1 = s.A:Lerp(s.B, cuts[i]), s.A:Lerp(s.B, cuts[i + 1])
		local length = (p1 - p0).Magnitude
		local mid = (p0 + p1) / 2
		if length > 0.05 and not noRoad and not ClaimAt(mid) then
			local whole = math.abs((cuts[i + 1] - cuts[i]) * run - CELL) < 0.5
			local rise = math.abs(p1.Y - p0.Y)
			local name = if whole and cellUse[CellKey(mid)] == 1 then CellTile(s, rise, NeedsGround(p0, p1)) else nil
			local model: Model? = nil
			if name then
				local low = if p1.Y < p0.Y then p1 else p0
				local high = if p1.Y < p0.Y then p0 else p1
				local at = Vector3.new(mid.X, low.Y + s.Lift, mid.Z)
				local root = CFrame.lookAt(at, at + Flat(high - low).Unit)
				model = PlaceTile(name, root, roads)
				if model then
					Expect(model, "RoadOut", root * Vector3.new(0, rise, -CELL / 2))
					claims[CellKey(mid)] = { Kind = "Cell", Root = root, Rise = rise }
					tiles += 1
					if name == "RoadTunnel" then
						tunnelTile = true
						LightTunnel(model)
					end
				end
			end
			if not model then
				local top = mid + up
				local block = RoadBlock(TileName(s.Kind, grade), CFrame.lookAt(top, top + dir), Vector3.new(s.Width, ROAD_THICKNESS, length), color, roads)
				if hidden then
					block.Transparency = 1
					block.CastShadow = false
				end
			end
		end
	end
	if s.Kind == "Stair" and tiles == 0 then -- white step lines every 8 studs on the block ramp
		local length = (s.B - s.A).Magnitude
		for d = 4, length - 4, 8 do
			local at = s.A + dir * d + up
			NewPart({
				Name = "StairStep",
				Size = Vector3.new(s.Width - 2 * BARRIER, 0.1, 1.2),
				CFrame = CFrame.lookAt(at, at + dir) * CFrame.new(0, 0.05, 0),
				Color = palette.White,
				CanCollide = false,
				CanQuery = false,
				CastShadow = false,
				Parent = roads,
			})
		end
	end

	-- The ground: under the road its bed (the block or tile always covers it), a raised or cut
	-- road's cell-wide embankment or cutting, the tunnel's bore. Supports reach down to y = 0.
	do
		local mid = (s.A + s.B) / 2
		local length = (s.B - s.A).Magnitude
		local frame = CFrame.lookAt(mid, mid + dir)
		local h = H.CarveHeight
		if s.Kind == "Tunnel" then
			-- Inside Raea's tile frame (wider and taller than its opening), else the block portal's.
			local width, top = ROAD_WIDTH + 4, H.TunnelHeight
			if tunnelTile then
				width, top = H.TunnelBore.Width, H.TunnelBore.Height
			end
			local bore = top - s.Bed
			table.insert(carves, { CFrame = frame * CFrame.new(0, s.Bed + bore / 2, 0), Size = Vector3.new(width, bore, length) })
		else
			table.insert(carves, { CFrame = frame * CFrame.new(0, s.Bed + (h - s.Bed) / 2, 0), Size = Vector3.new(s.Width, h - s.Bed, length) })
			if s.Ops then
				table.insert(carves, { CFrame = frame * CFrame.new(0, h / 2, 0), Size = Vector3.new(BandWidth(s), h, length) })
			end
		end
		if s.Kind ~= "Bridge" then
			local depth = math.max(mid.Y + s.Bed, 4)
			table.insert(supports, { CFrame = frame * CFrame.new(0, s.Bed - depth / 2, 0), Size = Vector3.new(BandWidth(s), depth, length) })
		end
		local half = BandWidth(s) / 2
		Clearing(math.min(s.A.X, s.B.X) - half, math.max(s.A.X, s.B.X) + half, math.min(s.A.Y, s.B.Y) - 16, math.max(s.A.Y, s.B.Y) + h, math.min(s.A.Z, s.B.Z) - half, math.max(s.A.Z, s.B.Z) + half)
	end

	if s.Kind == "Bridge" then
		BridgeRails(s, right, barriers, gapFolder, bridgeTile ~= nil)
	elseif s.Kind == "Tunnel" then
		-- Portals only where the bore meets open ground (a tunnel can be several segments), and
		-- none on a segment where Raea's RoadTunnel brings its own.
		local before, after = s.A - flatDir * 2, s.B + flatDir * 2
		for _, mouth in { { s.A, before, -flatDir }, { s.B, after, flatDir } } do
			local at, past, out = mouth[1] :: Vector3, mouth[2] :: Vector3, mouth[3] :: Vector3
			if HillLayout.Natural(past.X, past.Z) < at.Y + H.TunnelHeight then
				table.insert(portals, CFrame.lookAt(at + up, at + up + out))
				if not tunnelTile then
					TunnelPortal(at + up, -out, roads)
				end
			end
		end
	elseif s.Ops and s.Width == ROAD_WIDTH then -- not the driveways: they lie on the ground
		local a, b = s.A:Lerp(s.B, s.TrimA / run) + up, s.A:Lerp(s.B, 1 - s.TrimB / run) + up
		for _, side in { -1, 1 } do
			local edge = right * side * s.Width / 2
			SideBarriers(a + edge, b + edge, right * side, barriers)
		end
	end
end

-- Corner tiles, before the segments so their pieces in these cells are skipped: the
-- hairpins, then every raised 90-degree corner that is the only road in its cell.
-- Invisible 3.5-stud walls on both barrier lines (13 either side of the centreline) of a curved
-- tile: its own barrier boxes are 1.5 tall, under the cars' StepLimit.
local function PathWalls(path: { Vector3 }, parent: Instance)
	local function Right(i: number): Vector3
		local a, b = path[math.max(i - 1, 1)], path[math.min(i + 1, #path)]
		return Flat(b - a).Unit:Cross(Vector3.yAxis) * (HALF - BARRIER / 2)
	end
	for _, side in { -1, 1 } do
		for i = 1, #path - 1 do
			BarrierBox("Barrier", path[i] + Right(i) * side, path[i + 1] + Right(i + 1) * side, parent, true)
		end
	end
end

local function BuildCornerTiles(roads: Instance, barriers: Instance)
	local lift = Vector3.new(0, LIFT, 0)
	for _, tile in HAIRPIN_TILES do
		local root = CFrame.lookAt(tile.At + lift, tile.At + lift + tile.Heading)
		local model = PlaceTile("RoadHairpin", root, roads)
		if model then
			Expect(model, "RoadOut", root * Vector3.new(CELL, HAIRPIN_RISE, CELL / 2))
			local claim: Claim = { Kind = "Hairpin", Root = root, Rise = 0, Path = HairpinPath(root) }
			for _, offset in { Vector3.zero, Vector3.new(CELL, 0, 0), Vector3.new(0, 0, -CELL), Vector3.new(CELL, 0, -CELL) } do
				claims[CellKey(root * offset)] = claim
			end
			PathWalls(claim.Path :: { Vector3 }, barriers)
			-- The island between the legs: closed where it meets the high leg's ground.
			BarrierBox("Barrier", root * Vector3.new(HALF - 1, HAIRPIN_RISE, CELL / 2), root * Vector3.new(CELL - HALF + 1, HAIRPIN_RISE, CELL / 2), barriers, true)
			-- After the supports (laid for the block geometry), SupportGap under the surface: the
			-- low leg's raised half whole; on the high leg's (cut) side only inside the outer
			-- barrier (the arc's radius-46 disc and the straight leg), so no pit opens outside it.
			local h, gap = H.CarveHeight, H.SupportGap
			table.insert(lateCarves, { CFrame = root * CFrame.new(0, h / 2 - gap, -CELL / 2), Size = Vector3.new(CELL, h, 2 * CELL) })
			table.insert(lateCarves, { CFrame = root * CFrame.new(32, h / 2 + HAIRPIN_RISE / 2 - gap, -40), Size = Vector3.new(h, 2 * (HALF + 32), 2 * (HALF + 32)), Cylinder = true })
			table.insert(lateCarves, { CFrame = root * CFrame.new(CELL, h / 2 + HAIRPIN_RISE * 0.7 - gap, -4), Size = Vector3.new(2 * HALF, h, 72) })
		end
	end
	for _, pad in pads do
		local a, b = pad.In, pad.Out
		if a and b and pad.Ops and not pad.Hairpin and math.abs(a:Dot(b)) < 0.01 and cellUse[CellKey(pad.At)] == 3 and not ClaimAt(pad.At) then
			-- RoadCurve90 turns right; a left turn is the same tile entered from the way out.
			local look = if a:Cross(Vector3.yAxis):Dot(b) > 0 then a else -b
			local at = pad.At + Vector3.new(0, pad.Lift, 0)
			local root = CFrame.lookAt(at, at + look)
			local model = PlaceTile("RoadCurve90", root, roads)
			if model then
				Expect(model, "RoadOut", root * Vector3.new(CELL / 2, 0, 0))
				local path = {} -- the centreline: radius 32 about Root-space (32, 0, 32)
				for k = 0, 6 do
					local angle = k * math.pi / 12
					path[k + 1] = root * Vector3.new(32 - 32 * math.cos(angle), 0, 32 - 32 * math.sin(angle))
				end
				claims[CellKey(pad.At)] = { Kind = "Curve", Root = root, Rise = 0, Path = path }
				PathWalls(path, barriers)
			end
		end
	end
end

local function BuildPad(pad: Pad, roads: Instance, barriers: Instance)
	if not ClaimAt(pad.At) then
		local top = pad.At + Vector3.new(0, pad.Lift + 0.03, 0) -- a hair above the roads it joins
		local facing = if pad.Out then CFrame.lookAt(top, top + pad.Out) else CFrame.new(top)
		local name = if pad.Hairpin then "RoadHairpin" elseif pad.In then "RoadCorner" else "RoadJunction"
		RoadBlock(name, facing, Vector3.new(ROAD_WIDTH, ROAD_THICKNESS, ROAD_WIDTH), palette.Road, roads)
	end
	-- The ground, as for a segment: bed under the pad, a cell around a raised or cut corner.
	local bed = pad.Lift - H.SupportGap
	local h = H.CarveHeight
	local band = if pad.Ops then CELL else ROAD_WIDTH
	table.insert(carves, { CFrame = CFrame.new(pad.At + Vector3.new(0, bed + (h - bed) / 2, 0)), Size = Vector3.new(ROAD_WIDTH, h - bed, ROAD_WIDTH) })
	if pad.Ops then
		table.insert(carves, { CFrame = CFrame.new(pad.At + Vector3.new(0, h / 2, 0)), Size = Vector3.new(CELL, h, CELL) })
	end
	local depth = math.max(pad.At.Y + bed, 4)
	table.insert(supports, { CFrame = CFrame.new(pad.At + Vector3.new(0, bed - depth / 2, 0)), Size = Vector3.new(band, depth, band) })
	Clearing(pad.At.X - band / 2, pad.At.X + band / 2, pad.At.Y - 16, pad.At.Y + h, pad.At.Z - band / 2, pad.At.Z + band / 2)
	if not pad.Ops then
		return
	end
	-- Barriers on the two sides no road joins: beyond the way in, and behind the way out.
	if pad.In and pad.Out then
		for _, n in { pad.In, -pad.Out } do
			local m = Vector3.new(-n.Z, 0, n.X)
			local centre = pad.At + Vector3.new(0, pad.Lift, 0) + n * HALF
			SideBarriers(centre + m * HALF, centre - m * HALF, n, barriers)
		end
	end
end

---------------------------------------------------------------------------
-- Markers along paths
---------------------------------------------------------------------------
-- Points every spacing studs along a polyline (first and last included), each with the index
-- of the piece it lies on.
local function Resample(points: { Vector3 }, spacing: number): { { At: Vector3, Piece: number } }
	local out = { { At = points[1], Piece = 1 } }
	local carry = 0
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local length = (b - a).Magnitude
		local d = spacing - carry
		while d < length - 0.5 do
			table.insert(out, { At = a:Lerp(b, d / length), Piece = i })
			d += spacing
		end
		carry = length - (d - spacing)
	end
	table.insert(out, { At = points[#points], Piece = #points - 1 })
	return out
end

-- Numbered markers prefix1..N along a polyline, each facing the way to the next.
-- onRoad: each point moved onto the road surface (OnSurface).
local function PathMarkers(prefix: string, points: { Vector3 }, spacing: number, parent: Instance, onRoad: boolean, tag: ((at: Vector3, piece: number, part: BasePart) -> ())?)
	local list = Resample(points, spacing)
	if onRoad then
		for _, item in list do
			item.At = OnSurface(item.At)
		end
	end
	for i, item in list do
		local nextAt = if i < #list then list[i + 1].At else item.At + (item.At - list[i - 1].At)
		local part = Marker(prefix .. i, CFrame.lookAt(item.At, nextAt), SPOT_SIZE, parent)
		if tag then
			tag(item.At, item.Piece, part)
		end
	end
	return list
end

-- A route as the truck drives it: through a curve or hairpin tile it follows the tile's arc
-- instead of the block road's square corners. kinds[i]: the kind of the piece from point i.
local function Driven(points: { Vector3 }, kinds: { string? }): ({ Vector3 }, { string? })
	local out: { Vector3 }, outKinds: { string? } = {}, {}
	local current: Claim? = nil
	for i, p in points do
		local claim = ClaimAt(p)
		local path = claim and claim.Path
		if claim and path then
			if claim ~= current then
				local last = out[#out]
				local reverse = last ~= nil and (last - path[#path]).Magnitude < (last - path[1]).Magnitude
				for k = 1, #path do
					table.insert(out, path[if reverse then #path + 1 - k else k])
					outKinds[#out] = nil
				end
				current = claim
			end
		else
			current = nil
			table.insert(out, p)
			outKinds[#out] = kinds[i]
		end
	end
	return out, outKinds
end

---------------------------------------------------------------------------
-- Props (block blockouts until Raea's models exist)
---------------------------------------------------------------------------
local function Windmill(parent: Instance)
	local base = WINDMILL
	NewPart({ Name = "WindmillTower", Size = Vector3.new(14, 36, 14), Position = base + Vector3.new(0, 18, 0), Color = palette.White, Parent = parent })
	NewPart({ Name = "WindmillRoof", Size = Vector3.new(16, 6, 16), Position = base + Vector3.new(0, 39, 0), Color = palette.Red, Parent = parent })
	local hub = base + Vector3.new(-9, 34, 0) -- blades face the valley (-X)
	NewPart({ Name = "WindmillHub", Size = Vector3.new(2, 3, 3), Position = hub, Color = palette.Dark, Parent = parent })
	for k = 0, 3 do
		local angle = k * math.pi / 2 + math.pi / 4
		NewPart({
			Name = "WindmillBlade",
			Size = Vector3.new(1, 22, 4),
			CFrame = CFrame.new(hub) * CFrame.Angles(angle, 0, 0) * CFrame.new(-0.5, 11, 0),
			Color = palette.Orange,
			CanCollide = false,
			Parent = parent,
		})
	end
end

-- Blinks a lamp's lit twin (hidden at Transparency 1, real value in ShowTransparency): one
-- property change a beat, so it replicates cheaply.
local function BlinkLamp(lamp: Instance?)
	if not (lamp and lamp:IsA("BasePart")) then
		return
	end
	local shown = lamp:GetAttribute("ShowTransparency")
	local lit = if type(shown) == "number" then shown else 0
	task.spawn(function()
		local on = false
		while lamp.Parent do
			on = not on
			lamp.Transparency = if on then lit else 1
			task.wait(H.MastBlinkSeconds)
		end
	end)
end

local function RadioMast(parent: Instance)
	local base = MAST
	NewPart({ Name = "MastHut", Size = Vector3.new(10, 8, 10), Position = base + Vector3.new(0, 4, 0), Color = palette.Blue, Parent = parent })
	NewPart({ Name = "Mast", Size = Vector3.new(2, 80, 2), Position = base + Vector3.new(0, 40, 0), Color = palette.Red, Parent = parent })
	for _, y in { 25, 50, 72 } do
		NewPart({ Name = "MastBar", Size = Vector3.new(10, 1, 1), Position = base + Vector3.new(0, y, 0), Color = palette.White, CanCollide = false, Parent = parent })
	end
	NewPart({ Name = "MastLight", Size = Vector3.new(2, 2, 2), Position = base + Vector3.new(0, 81, 0), Color = palette.Red, Material = Enum.Material.Neon, CanCollide = false, Parent = parent })
end

-- Height of a spot above the valley floor -> its Height attribute.
local function HeightName(at: Vector3): string
	local above = at.Y - HillLayout.FloorAt(at.Z)
	return if above < 24 then "Valley" elseif above < 200 then "Middle" else "Summit"
end

---------------------------------------------------------------------------
-- Build (parts and markers). kit: Main's prop helpers { Tree(position, index, parent),
-- Building(center, facing, parent) }. Returns the number of each Town.Spawns marker.
---------------------------------------------------------------------------
function HillMap.Build(world: Instance, kit): { [string]: number }
	local hill = Instance.new("Folder")
	hill.Name = "Hill"
	local roads = NewFolder("Roads", hill)
	local barriers = NewFolder("Barriers", hill)
	local props = NewFolder("Props", hill)
	local gapFolder = NewFolder("CartFallGap", hill)

	BuildCornerTiles(roads, barriers)
	for _, s in segments do
		BuildSegment(s, roads, barriers, gapFolder)
	end
	for _, pad in pads do
		BuildPad(pad, roads, barriers)
	end
	for _, f in flats do
		Clearing(f.X0, f.X1, f.Top - 16, f.Top + H.PadCarve, f.Z0, f.Z1)
	end
	-- Railings round the ledges and lookouts up the mountains, wherever the ground beyond drops
	-- (none where a road comes in at the same height).
	for _, f in FLATS do
		if f.Top - HillLayout.FloorAt((f.Z0 + f.Z1) / 2) > 16 then
			local c = { Vector3.new(f.X0, f.Top, f.Z0), Vector3.new(f.X1, f.Top, f.Z0), Vector3.new(f.X1, f.Top, f.Z1), Vector3.new(f.X0, f.Top, f.Z1) }
			local outs = { -Vector3.zAxis, Vector3.xAxis, Vector3.zAxis, -Vector3.xAxis }
			for i = 1, 4 do
				SideBarriers(c[i], c[i % 4 + 1], outs[i], barriers)
			end
		end
	end

	-- Gravel chute: slides cars down from EastClimb's second leg to its first; climbing it is
	-- impossible (Cars). The ground over it is carved out (BuildTerrain).
	do
		local rise = GRAVEL_HIGH - GRAVEL_LOW
		local centre = Vector3.new((GRAVEL_LOW.X + GRAVEL_HIGH.X) / 2, GRAVEL_LOW.Y + rise.Y / 2, GRAVEL_LOW.Z)
		local gravel = NewPart({
			Name = "GravelSlope",
			Size = Vector3.new(H.GravelWidth, rise.Y, rise.X),
			CFrame = CFrame.lookAt(centre, centre - Vector3.xAxis), -- high edge (+Z) to the east
			Color = palette.Yellow,
			Parent = props,
		}, "WedgePart")
		gravel:SetAttribute("Effect", "Gravel")
		for _, side in { -1, 1 } do
			local dz = Vector3.new(0, 0, side * (H.GravelWidth / 2 + BARRIER / 2))
			BarrierBox("GravelRail", GRAVEL_LOW + dz, GRAVEL_HIGH + dz, props)
		end
		local face = (GRAVEL_LOW + GRAVEL_HIGH) / 2
		table.insert(lateCarves, { CFrame = CFrame.lookAt(face, face + rise) * CFrame.new(0, 10, 0), Size = Vector3.new(H.GravelWidth + 2, 20, rise.Magnitude + 8) })
	end

	-- The jump: a kicker in the south field, launching west.
	do
		local K = H.Kicker
		local centre = KICKER_AT + Vector3.new(0, K.Height / 2, 0)
		NewPart({
			Name = "JumpKicker",
			Size = Vector3.new(K.Width, K.Height, K.Length),
			CFrame = CFrame.lookAt(centre, centre + Vector3.xAxis), -- high edge (+Z) to the west
			Color = palette.Orange,
			Parent = props,
		}, "WedgePart")
		Clearing(KICKER_AT.X - K.Length, KICKER_AT.X + K.Length, KICKER_AT.Y - 16, KICKER_AT.Y + 16, KICKER_AT.Z - K.Width, KICKER_AT.Z + K.Width)
	end

	-- Depot (the truck leaves heading -Z down the valley), windmill, radio mast; cable car
	-- docks; route signs.
	local depot = NewFolder("Depot", hill)
	local truckStart = Marker("TruckStart", CFrame.lookAt(DEPOT + Vector3.new(0, LIFT, 0), DEPOT + Vector3.new(0, LIFT, -1)), SPOT_SIZE, depot)
	Marker("TruckEnd", CFrame.lookAt(TRUCK_END + Vector3.new(0, LIFT, 0), TRUCK_END + Vector3.new(0, LIFT, -1)), SPOT_SIZE, depot)
	-- Raea's DepotGate (static, door shut; Truck.server works its RollerDoor and lamps): its own
	-- TruckStart marker 15 in front of Root, on Hill.Depot.TruckStart. Behind it the carts of a
	-- long train wait in a bore into the end wall (BuildTerrain). Else the old block yard and shed.
	local gate = PlaceTile("DepotGate", truckStart.CFrame * CFrame.new(0, 0, 15), depot)
	if gate then
		Expect(gate, "TruckStart", truckStart.Position)
		NewPart({ Name = "DepotYard", Size = Vector3.new(CELL, 0.4, CELL / 2), Position = DEPOT + Vector3.new(0, 0.2, -CELL / 4), Color = palette.Floor, Parent = props })
	else
		NewPart({ Name = "DepotYard", Size = Vector3.new(CELL, 0.4, CELL), Position = DEPOT + Vector3.new(0, 0.2, 0), Color = palette.Floor, Parent = props })
		NewPart({ Name = "DepotShed", Size = Vector3.new(20, 14, 30), Position = DEPOT + Vector3.new(36, 7, 40), Color = palette.Orange, Parent = props })
	end
	if not PlaceTile("Windmill", CFrame.lookAt(WINDMILL, WINDMILL - Vector3.xAxis), props) then -- sails face the valley
		Windmill(props)
	end
	local mast = PlaceTile("RadioMast", CFrame.lookAt(MAST, MAST + Vector3.xAxis), props)
	if mast then
		BlinkLamp(mast:FindFirstChild("MastLamp_On", true))
	else
		RadioMast(props)
	end
	-- Each dock's floor, 4 above the ground (the stations' ramps run down 4 to their RampFoot).
	-- The station models (HillRides) are visual only, so with one in place this floor stays as
	-- its invisible collider: HillRides parks the car on what its ray hits under the dock.
	for name, at in { CableStationLow = LOW_DOCK, CableStationHigh = HIGH_DOCK } do
		local art = Assets.Has(name)
		NewPart({
			Name = "CableDock",
			Size = Vector3.new(40, 0.4, 40),
			Position = at + Vector3.new(0, LIFT + 0.05 - 0.2, 0),
			Color = palette.Floor,
			Transparency = if art then 1 else 0,
			CastShadow = not art,
			Parent = props,
		})
	end
	for _, sign in ROUTE_SIGNS do
		local name, at, facing = sign[1] :: string, sign[2] :: Vector3, sign[3] :: Vector3
		local cf = CFrame.lookAt(at, at + facing)
		if not PlaceTile(name, cf, props) then
			NewPart({ Name = name, Size = Vector3.new(0.6, 9, 0.6), CFrame = cf * CFrame.new(0, 4.5, 0), Color = palette.White, Parent = props })
			NewPart({ Name = name, Size = Vector3.new(5, 4, 0.4), CFrame = cf * CFrame.new(0, 8, -0.5), Color = palette.Green, CanCollide = false, Parent = props })
		end
	end

	-- Markers: routes, river, winches, cable car.
	local routes = NewFolder("Routes", hill)
	for index, route in ROUTES do
		local folder = NewFolder("Route" .. index, routes)
		local points: { Vector3 }, kinds: { string? } = {}, {}
		for i, point in route do
			points[i] = point.At + Vector3.new(0, LIFT, 0)
			kinds[i] = point.Kind
		end
		points, kinds = Driven(points, kinds)
		local hairpins = hairpinsByRoute[index]
		PathMarkers("P", points, ROUTE_SPACING, folder, true, function(at, piece, part)
			local kind = kinds[piece]
			local slow = kind == "Bridge" or kind == "Tunnel"
			for _, corner in hairpins do
				if (at - corner - Vector3.new(0, LIFT, 0)).Magnitude <= SLOW_RADIUS then
					slow = true
				end
			end
			if slow then
				part:SetAttribute("Slow", true)
			end
			if kind == "Bridge" then
				part:SetAttribute("Bridge", true)
			end
		end)
	end
	PathMarkers("R", RIVER_PATH, RIVER_SPACING, NewFolder("River", hill), false)
	local winches = NewFolder("Winches", hill)
	for index, path in WINCHES do
		local folder = NewFolder("Winch" .. index, winches)
		local points = {}
		for i, at in path do
			points[i] = OnSurface(at + Vector3.new(0, LIFT, 0))
		end
		Marker("Foot", CFrame.lookAt(points[1], points[2]), SPOT_SIZE, folder)
		Marker("Top", CFrame.lookAt(points[#points], points[#points] + (points[#points] - points[#points - 1])), SPOT_SIZE, folder)
		PathMarkers("P", points, ROUTE_SPACING, folder, true)
	end
	local cable = NewFolder("CableCar", hill)
	local cablePoints = table.clone(CABLE)
	cablePoints[1] += Vector3.new(0, LIFT + 0.05, 0) -- on the dock floors
	cablePoints[#cablePoints] += Vector3.new(0, LIFT + 0.05, 0)
	local dir = Flat(HIGH_DOCK - LOW_DOCK).Unit
	Marker("Low", CFrame.lookAt(cablePoints[1], cablePoints[1] + dir), SPOT_SIZE, cable)
	Marker("High", CFrame.lookAt(cablePoints[#cablePoints], cablePoints[#cablePoints] + dir), SPOT_SIZE, cable)
	PathMarkers("P", cablePoints, ROUTE_SPACING, cable, false)

	-- Town: loot markers over the valley, ledges and lookouts, then the buildings and trees.
	local town = Instance.new("Folder")
	town.Name = "Town"
	local spawns = NewFolder("Spawns", town)
	local counts = {}
	for name, list in SPOTS do
		local size = if name == "WreckSpot" then WRECK_SIZE elseif name == "DropZone" then DROP_SIZE else SPOT_SIZE
		for _, xz in list do
			local at = Vector3.new(xz[1], FlatAt(xz[1], xz[2]), xz[2])
			local spot = Marker(name, CFrame.lookAt(at, at + Vector3.zAxis), size, spawns)
			spot:SetAttribute("Height", HeightName(at))
		end
		counts[name] = #list
	end
	-- Drive-up markers for the roadside shops (Roadside.server): on the ground at each shop's
	-- front centre, facing the road. Built with or without the shop's art.
	local shops = NewFolder("Shops", town)
	for _, b in BUILDINGS do
		if string.match(b[4], "^Shop") then
			local at = Vector3.new(b[1], FlatAt(b[1], b[2]), b[2]) + b[3] * SHOP_FRONT
			Marker(b[4], CFrame.lookAt(at, at + b[3]), SPOT_SIZE, shops)
		end
	end
	local dressing = NewFolder("Dressing", town)
	local ok, err = pcall(function()
		for _, b in BUILDINGS do
			local at = Vector3.new(b[1], FlatAt(b[1], b[2]), b[2])
			if not PlaceTile(b[4], CFrame.lookAt(at, at + b[3]), dressing) then
				kit.Building(at, b[3], dressing)
			end
		end
		for k, xz in TREES do
			kit.Tree(Vector3.new(xz[1], FlatAt(xz[1], xz[2]), xz[2]), k, dressing)
		end
	end)
	if not ok then
		warn("[NightThief] HillMap dressing failed to build: " .. tostring(err))
	end

	hill.Parent = world
	town.Parent = world
	local summary = {}
	for name, n in placedCounts do
		table.insert(summary, name .. " " .. n)
	end
	table.sort(summary)
	print("[NightThief] HillMap models placed: " .. (if #summary > 0 then table.concat(summary, ", ") else "none (all blocks)"))
	return counts
end

---------------------------------------------------------------------------
-- BuildTerrain: the floor, the two ranges, the end walls, the spur, the river; then the flats,
-- the road cuts and fills, and no Grass near any of it. Boxes and wedges only (phone
-- performance; nothing per voxel). Yields every so many fills.
---------------------------------------------------------------------------
local CHUNK = 512 -- studs; keeps each fill well under Terrain's region limits
local ROW = 8 -- the ranges are built in rows this thick along Z
local FILLS_PER_YIELD = 128

function HillMap.BuildTerrain()
	local started = os.clock()
	local terrain = workspace.Terrain
	for _, entry in H.TerrainColors do
		terrain:SetMaterialColor(entry.Material, entry.Color)
	end
	terrain.WaterColor = H.WaterColor
	terrain.WaterTransparency = H.WaterTransparency
	terrain.WaterReflectance = H.WaterReflectance
	terrain.WaterWaveSize = H.WaterWaveSize
	terrain.WaterWaveSpeed = H.WaterWaveSpeed

	local L = HillLayout
	local E = L.TERRAIN_EDGE
	local AIR, WATER = Enum.Material.Air, Enum.Material.Water
	local GRASS, ROCK, GROUND, SAND = Enum.Material.Grass, Enum.Material.Rock, Enum.Material.Ground, Enum.Material.Sand
	local fills = 0
	local function Tick()
		fills += 1
		if fills % FILLS_PER_YIELD == 0 then
			task.wait()
		end
	end
	-- An axis box (chunked).
	local function Block(x0: number, x1: number, y0: number, y1: number, z0: number, z1: number, material: Enum.Material)
		if x1 <= x0 or y1 <= y0 or z1 <= z0 then
			return
		end
		for x = x0, x1 - 1, CHUNK do
			for z = z0, z1 - 1, CHUNK do
				local xe, ze = math.min(x + CHUNK, x1), math.min(z + CHUNK, z1)
				terrain:FillBlock(CFrame.new((x + xe) / 2, (y0 + y1) / 2, (z + ze) / 2), Vector3.new(xe - x, y1 - y0, ze - z), material)
				Tick()
			end
		end
	end
	-- A wedge filling the box from y0 at its low side to y1 at its high side (high: +-X or +-Z).
	local function Wedge(x0: number, x1: number, y0: number, y1: number, z0: number, z1: number, high: Vector3, material: Enum.Material)
		if x1 <= x0 or y1 <= y0 or z1 <= z0 then
			return
		end
		local alongX = math.abs(high.X) > 0.5
		-- Chunk across the slope only.
		local a0, a1 = if alongX then z0 else x0, if alongX then z1 else x1
		for a = a0, a1 - 1, CHUNK do
			local ae = math.min(a + CHUNK, a1)
			local centre = if alongX then Vector3.new((x0 + x1) / 2, (y0 + y1) / 2, (a + ae) / 2) else Vector3.new((a + ae) / 2, (y0 + y1) / 2, (z0 + z1) / 2)
			local along = if alongX then x1 - x0 else z1 - z0
			terrain:FillWedge(CFrame.lookAt(centre, centre - high), Vector3.new(ae - a, y1 - y0, along), material)
			Tick()
		end
	end

	-- The valley floor right across the map: flat pieces and the ramps between them, each with
	-- a 4-stud grass skin.
	local breaks = { -E }
	for _, c in L.FLOOR_RAMPS do
		table.insert(breaks, c - CELL / 2)
		table.insert(breaks, c + CELL / 2)
	end
	table.insert(breaks, E)
	for i = 1, #breaks - 1 do
		local za, zb = breaks[i], breaks[i + 1]
		local ya, yb = L.FloorAt(za), L.FloorAt(zb)
		Block(-E, E, 0, ya - 4, za, zb, GROUND)
		Block(-E, E, ya - 4, ya, za, zb, GRASS)
		if yb > ya then
			Wedge(-E, E, ya, yb, za, zb, Vector3.zAxis, GRASS)
			Wedge(-E, E, ya - 4, yb - 4, za, zb, Vector3.zAxis, GROUND)
		end
	end

	-- The ranges, row by row: grass foot, rock face to the crest, the back, flat beyond.
	local footTop = L.FOOT + L.FOOT_RUN
	for z = -E, E - ROW, ROW do
		local zc = z + ROW / 2
		local f = L.FloorAt(zc)
		for _, side in { 1, -1 } do
			local c = L.CrestAt(if side > 0 then "East" else "West", zc)
			local out = Vector3.xAxis * side
			-- x range [a, b] on this side, in |x| terms.
			local function Span(a: number, b: number): (number, number)
				return math.min(a * side, b * side), math.max(a * side, b * side)
			end
			local x0, x1 = Span(L.FOOT, footTop)
			Wedge(x0, x1, f, f + L.FOOT_RISE, z, z + ROW, out, GRASS)
			Wedge(x0, x1, f - 4, f + L.FOOT_RISE - 4, z, z + ROW, out, GROUND)
			x0, x1 = Span(footTop, E)
			Block(x0, x1, f, f + L.FOOT_RISE, z, z + ROW, ROCK)
			x0, x1 = Span(footTop, L.CREST_X)
			Wedge(x0, x1, f + L.FOOT_RISE, c, z, z + ROW, out, ROCK)
			x0, x1 = Span(L.CREST_X, E)
			Block(x0, x1, f + L.FOOT_RISE, c - L.BACK_DROP, z, z + ROW, ROCK)
			x0, x1 = Span(L.CREST_X, L.BACK_X)
			Wedge(x0, x1, c - L.BACK_DROP, c, z, z + ROW, -out, ROCK)
		end
	end

	-- End walls past both ends of the valley.
	local wallRun = L.END_RISE / L.END_GRADE
	for _, e in { 1, -1 } do
		local f = L.FloorAt(e * L.EXTENT)
		local z0, z1 = math.min(e * L.EXTENT, e * (L.EXTENT + wallRun)), math.max(e * L.EXTENT, e * (L.EXTENT + wallRun))
		Wedge(-E, E, f, f + L.END_RISE, z0, z1, Vector3.zAxis * e, ROCK)
		z0, z1 = math.min(e * (L.EXTENT + wallRun), e * E), math.max(e * (L.EXTENT + wallRun), e * E)
		Block(-E, E, f, f + L.END_RISE, z0, z1, ROCK)
	end

	-- The spur: a flat-topped rock ridge, its tip sloping to the floor; its sides slope back (in
	-- ROW-wide columns, from DIP under the floor) except in the notch round the tunnel portals.
	do
		local f = L.FloorAt(SPUR.Z0)
		Block(SPUR.X0, SPUR.X1, 0, SPUR.TOP, SPUR.Z0, SPUR.Z1, ROCK)
		Wedge(SPUR.TIP_X, SPUR.X0, f, SPUR.TOP, SPUR.Z0, SPUR.Z1, Vector3.xAxis, ROCK)
		for x = SPUR.TIP_X, SPUR.X1 - ROW, ROW do
			local xc = x + ROW / 2
			if xc < SPUR.NOTCH_X0 or xc >= SPUR.NOTCH_X1 then
				for _, face in { { SPUR.Z0, -1 }, { SPUR.Z1, 1 } } do
					local z, out = face[1], face[2]
					local floor = L.FloorAt(z)
					local top = if xc < SPUR.X0 then floor + (SPUR.TOP - floor) * (xc - SPUR.TIP_X) / (SPUR.X0 - SPUR.TIP_X) else SPUR.TOP
					local bottom = floor - SPUR.DIP
					local run = (top - bottom) / SPUR.SLOPE
					Wedge(x, x + ROW, bottom, top, math.min(z, z + out * run), math.max(z, z + out * run), Vector3.zAxis * -out, ROCK)
				end
			end
		end
	end

	-- The river: per floor piece a channel (slabs tilted with the floor), sand bed, water; the pond.
	do
		local function Slab(x0: number, x1: number, za: number, zb: number, from: number, to: number, material: Enum.Material)
			local ya, yb = L.FloorAt(za), L.FloorAt(zb)
			local a, b = Vector3.new((x0 + x1) / 2, ya, za), Vector3.new((x0 + x1) / 2, yb, zb)
			local cf = CFrame.lookAt((a + b) / 2, b) * CFrame.new(0, (from + to) / 2, 0)
			terrain:FillBlock(cf, Vector3.new(x1 - x0, to - from, (b - a).Magnitude + 0.5), material)
			Tick()
		end
		local zs = { RIVER.Z0 }
		for _, c in L.FLOOR_RAMPS do
			for _, edge in { c - CELL / 2, c + CELL / 2 } do
				if edge > RIVER.Z0 and edge < RIVER.Z1 then
					table.insert(zs, edge)
				end
			end
		end
		table.insert(zs, RIVER.Z1)
		local depth, water = L.RIVER_DEPTH, L.RIVER_WATER
		for i = 1, #zs - 1 do
			Slab(RIVER.X0, RIVER.X1, zs[i], zs[i + 1], -depth, 8, AIR)
			Slab(RIVER.X0, RIVER.X1, zs[i], zs[i + 1], -depth - 2, -depth, SAND)
			Slab(RIVER.X0, RIVER.X1, zs[i], zs[i + 1], -depth, -water, WATER)
		end
		local P = L.POND
		local f = L.FloorAt(P.Z0)
		Block(P.X0, P.X1, f - depth, f + 16, P.Z0, P.Z1, AIR)
		Block(P.X0, P.X1, f - depth - 2, f - depth, P.Z0, P.Z1, SAND)
		Block(P.X0, P.X1, f - depth, f - water, P.Z0, P.Z1, WATER)
	end

	-- Flats: level ground at their top (filled from the bottom, cleared above).
	for _, f in flats do
		Block(f.X0, f.X1, 0, f.Top, f.Z0, f.Z1, f.Material or GROUND)
		Block(f.X0, f.X1, f.Top, f.Top + H.PadCarve, f.Z0, f.Z1, AIR)
	end
	-- Pads cut into higher ground: the bank steps back, step k cleared from half a step under its
	-- height out to k runs (before the roads, whose supports fill their own beds back).
	for _, b in batters do
		local f, step = b.Flat, H.PadBatter.Step
		for k = 1, b.Steps do
			local e = k * step / H.PadBatter.Grade
			Block(f.X0 - e, f.X1 + e, f.Top + (k - 0.5) * step, f.Top + b.Steps * step + H.PadCarve, f.Z0 - e, f.Z1 + e, AIR)
		end
	end

	-- Roads: clear the air above every road (and its cutting) first, then fill under every
	-- raised one, then the hairpins' and the gravel chute's own clearances.
	for _, box in carves do
		terrain:FillBlock(box.CFrame, box.Size, AIR)
		Tick()
	end
	for _, box in supports do
		terrain:FillBlock(box.CFrame, box.Size, GROUND)
		Tick()
	end
	for _, box in lateCarves do
		if box.Cylinder then
			terrain:FillCylinder(box.CFrame, box.Size.X, box.Size.Y / 2, AIR)
		else
			terrain:FillBlock(box.CFrame, box.Size, AIR)
		end
		Tick()
	end
	-- Room for a long train behind the depot gate: a bore from the gate's back into the end wall.
	local boreStart = DEPOT.Z + 28
	terrain:FillBlock(CFrame.new(DEPOT.X, DEPOT.Y + 8, boreStart + DEPOT_BORE_LENGTH / 2), Vector3.new(30, 16, DEPOT_BORE_LENGTH), AIR)

	-- Tunnel mouths: a rock collar proud of the face round the tile's frame, a few boulders on
	-- it, then the hole through it (a little bigger than the frame) and the air just in front.
	local C = H.TunnelCollar
	for _, cf in portals do
		terrain:FillBlock(cf * CFrame.new(0, (C.Height - H.SupportGap) / 2, -C.Depth / 2), Vector3.new(C.Width, C.Height + H.SupportGap, C.Depth), ROCK)
		for _, ball in { { -0.36, 0.9, 7 }, { 0.32, 0.95, 8 }, { 0, 1, 6 }, { -0.5, 0.45, 6 }, { 0.5, 0.5, 7 } } do
			terrain:FillBall((cf * CFrame.new(ball[1] * C.Width, ball[2] * C.Height, -C.Depth / 2)).Position, ball[3], ROCK)
		end
		local depth = C.Depth + 12
		terrain:FillBlock(cf * CFrame.new(0, (C.HoleHeight - H.SupportGap) / 2, -depth / 2), Vector3.new(C.HoleWidth, C.HoleHeight + H.SupportGap, depth), AIR)
		Tick()
	end
	-- Quarry boulders by the river road, two thirds above the ground.
	for _, at in QUARRY_ROCKS do
		local r = 5 + (math.abs(at[1]) % 7) / 2
		terrain:FillBall(Vector3.new(at[1], FlatAt(at[1], at[2]) + r / 3, at[2]), r, ROCK)
	end

	-- No grass blades near roads, pads and buildings: a gravel verge, then a ragged strip of short
	-- grass (each Step of every edge reaching out by fixed noise) before the Grass.
	for _, box in clearings do
		local region = Region3.new(box.Min, box.Max):ExpandToGrid(4)
		terrain:ReplaceMaterial(region, 4, GRASS, H.VergeMaterial)
		Tick()
	end
	local V = H.VergeEdge
	local function Reach(x: number, z: number): number
		return V.Min + (V.Max - V.Min) * math.clamp(math.noise(x / 37.3, z / 37.3, 0.37) * 1.4 + 0.5, 0, 1)
	end
	local function Edge(x0: number, x1: number, y0: number, y1: number, z0: number, z1: number)
		terrain:ReplaceMaterial(Region3.new(Vector3.new(x0, y0, z0), Vector3.new(x1, y1, z1)):ExpandToGrid(4), 4, GRASS, V.Material)
		Tick()
	end
	for _, box in clearings do
		local lo, hi = box.Min, box.Max
		for x = lo.X - V.Max, hi.X + V.Max - 1, V.Step do
			local xe = x + V.Step
			Edge(x, xe, lo.Y, hi.Y, lo.Z - Reach(x, lo.Z), lo.Z)
			Edge(x, xe, lo.Y, hi.Y, hi.Z, hi.Z + Reach(x, hi.Z))
		end
		for z = lo.Z, hi.Z - 1, V.Step do
			local ze = z + V.Step
			Edge(lo.X - Reach(lo.X, z), lo.X, lo.Y, hi.Y, z, ze)
			Edge(hi.X, hi.X + Reach(hi.X, z), lo.Y, hi.Y, z, ze)
		end
	end
	print(string.format("[NightThief] Valley terrain built in %.1f s (%d fills, %d grass clearings)", os.clock() - started, fills, #clearings))
end

return HillMap
