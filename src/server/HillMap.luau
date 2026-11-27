-- HillMap: the hillside Loot & Run map. Builds the block roads with their barriers, the props
-- and every marker in HillLayout's contract (Hill.*, Town.Spawns), then the Terrain hill.
-- Main calls Build (parts and markers, no yields) before the garages and BuildTerrain (yields
-- between fills) at the end, so markers are there at once and the hill fills in after.
--
-- Layout (studs; uphill is +X; shelf x ranges and tops are HillLayout.SHELVES):
--   Shelves, all z = -768..768: Valley x -768..-320 top 16, LowTown -320..-128 top 48,
--     TerraceA -128..64 top 80 (garages 1-4), TerraceB 64..256 top 112 (garages 5-8),
--     UpperSlopes 256..448 top 144, Summit 448..768 top 160. Rims of Terrain outside +-768.
--   River: x -768..-704 the whole length, water at 10 (floor 2). Scrapyard on its bank, x -690..-640.
--   Ravine: x 448..512, z 192..768 (floor 112, water 128), between UpperSlopes and Summit.
--   Stream: z 704..768 from the ravine west down every shelf to the river (waterfalls at walls).
--   Rock outcrop: x 128..320, z 384..448, top 176; the tunnel (3 cells, 9.5 degrees) runs through it.
--   Route1 (Switchbacks): depot (736, 32) -> summit road north -> one steep cell down to 144
--     (x 640..576) -> flat wooden bridge over the ravine (x 416..544, z = 416; its cart-drop gap
--     at x = 480 on the downstream +Z side) -> tunnel (one flat cell, two steep) down to TerraceB
--     -> TerraceB street (x = 96) south past garages 5-8 -> hairpin (2 x 2 cells, rising 8 to
--     the street), ramp north on x = 32 (z -320..-64), west at z = 224 -> TerraceA street
--     (x = -96) south past garages 1-4 -> hairpin, ramp north on x = -160 (z -320..-64) -> jog
--     west at z = 96 -> ramp north on x = -352 (z 128..384) to the valley -> river road
--     (x = -608) south to the end (-608, -736).
--   Route2-4 (Quarry z = -480, Forest z = -608, RailCutting z = -736): summit road south, then
--     straight west down the hill (2-cell ramps across each wall, cut and fill), river road south.
--   Highway with the drag strip: x = -480, z -416..416 (40 wide), on-ramp from the river road.
--   Stair-ramps (two 16-rise cells each): LowTown -> TerraceA on x = -160 (z 128..256),
--     TerraceA -> TerraceB on x = 32 (z 256..384). Winches on both and on Route1's valley ramp.
--   Cable dock roads end at the stations' RampFoot (4 below the dock, 30 behind it); the last
--     30 studs up to the dock are block road only when the station model is missing.
--   Gravel slope (Effect = "Gravel"): x 192..256 at z = -224, UpperSlopes down to TerraceB.
--   Jump: kicker on TerraceA's edge at z = -224, over Route1's ramp below, landing on LowTown.
--   Cable car: Low dock (-480, 16, 608) in the valley, High dock (608, 160, 608) on the summit.
--   Summit: depot yard at (736, 32), windmill (736, 544), radio mast (736, -544).
-- Barriers: solid parts, on every raised road edge, cutting top and shelf edge (TerraceWall on
-- the garage terraces); never CanQuery, so the cars' ground rays never ride up on them.
-- Tiles (Raea's round 4 kit; every one falls back to the block road): Root = the centre of the
-- ENTRY cell on the entry road surface, the tile climbing toward its -Z. Tiles only go where the
-- block road has barriers anyway (their own barriers would wall cars off the open shelves):
--   whole cells of a raised or cut road: RoadStraight (flat), RoadSlopeGentle (rise 8),
--     RoadSlopeSteep (16), StairRamp (16 on a stair), RoadTunnel (the flat tunnel cell);
--   raised 90-degree corners: RoadCurve90 (it only turns right, so a left turn is entered from
--     the other end); the two hairpins: RoadHairpin (fixed in HAIRPIN_TILES); the bridge.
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
local HALF = HillLayout.ROAD_WIDTH / 2
local LIFT = HillLayout.ROAD_LIFT
local EXTENT = HillLayout.EXTENT
local SHELVES = HillLayout.SHELVES
local BARRIER = H.BarrierThickness
local BARRIER_HEIGHT = H.BarrierHeight
local PROBE = CELL / 2 + 2 -- from a raised road's centreline to just past its one-cell embankment
local ROAD_THICKNESS = 2
local SAMPLE = 4 -- barrier sampling step along an edge
local ROUTE_SPACING = 8
local RIVER_SPACING = 16
local SLOW_RADIUS = 32 -- route points this close to a hairpin corner are Slow
local NOWHERE = 1e4 -- ground height reported for the rims (no barrier against a wall)
local SPOT_SIZE = Vector3.new(2, 0.2, 2)
local WRECK_SIZE = Vector3.new(10, 0.2, 18)
local DROP_SIZE = Vector3.new(40, 0.2, 40)
local WOOD = palette.Orange

local RIVER = { X0 = -768, X1 = -704, Floor = 2, Water = 10 }
local RAVINE = { X0 = 448, X1 = 512, Z0 = 192, Floor = 112, Water = 128 }
local STREAM_Z0 = 704
local OUTCROP = { X0 = 128, X1 = 320, Z0 = 384, Z1 = 448, Top = 176 }
local GRAVEL_AT = Vector3.new(224, 128, -224) -- centre of the gravel wedge (x 192..256, y 112..144)
local KICKER_AT = Vector3.new(-119, 80, -224) -- centre of the kicker's footprint (x -128..-110, the street's edge)
local LOW_DOCK = Vector3.new(-480, 16, 608)
local HIGH_DOCK = Vector3.new(608, 160, 608)
local WINDMILL = Vector3.new(736, 160, 544)
local MAST = Vector3.new(736, 160, -544)
local DEPOT = Vector3.new(736, 160, 32)
local TRUCK_END = Vector3.new(-608, 16, -736)
local TILE_EASE = 12 -- slope tiles ease in and out over this many studs at each end
local EASE_DIP = 1.2 -- the most a 16-rise tile's eased surface falls below the straight line
local HAIRPIN_RISE = 8
-- RoadHairpin Roots (the low leg's entry cell, road height without the lift), heading -Z and
-- turning right: the high leg comes back out one cell to +X, HAIRPIN_RISE up.
local HAIRPIN_TILES = { Vector3.new(32, 104, -288), Vector3.new(-160, 72, -288) }
-- Room behind the depot gate for a road train's carts: a bore into the summit's back rim.
local DEPOT_BORE_LENGTH = 66

---------------------------------------------------------------------------
-- Ground heights (what the Terrain will be; used for barriers and markers)
---------------------------------------------------------------------------
local function ShelfAt(x: number)
	for _, shelf in SHELVES do
		if x < shelf.X1 then
			return shelf
		end
	end
	return SHELVES[#SHELVES]
end

-- The stream's floor and water level where it crosses a shelf.
local function Stream(shelf): (number, number)
	if shelf == SHELVES[1] then
		return RIVER.Floor, RIVER.Water
	end
	return shelf.Top - 32, shelf.Top - 16
end

local function GroundAt(x: number, z: number): number
	if math.abs(z) > EXTENT or x > EXTENT or x < RIVER.X0 then
		return NOWHERE
	elseif x < RIVER.X1 then
		return RIVER.Floor
	elseif x >= RAVINE.X0 and x < RAVINE.X1 and z >= RAVINE.Z0 then
		return RAVINE.Floor
	elseif x >= OUTCROP.X0 and x < OUTCROP.X1 and z >= OUTCROP.Z0 and z < OUTCROP.Z1 then
		return OUTCROP.Top
	end
	local shelf = ShelfAt(x)
	if z >= STREAM_Z0 and x < RAVINE.X0 then
		return (Stream(shelf))
	end
	return shelf.Top
end

---------------------------------------------------------------------------
-- Roads. P(x, y, z, kind): a corner of a road at ground height y; kind ("Bridge", "Tunnel",
-- "Stair") is the kind of the piece that starts there. Every corner sits on a cell centre.
---------------------------------------------------------------------------
type Point = { At: Vector3, Kind: string? }

local function P(x: number, y: number, z: number, kind: string?): Point
	return { At = Vector3.new(x, y, z), Kind = kind }
end

local function Join(...: { Point }): { Point }
	local out = {}
	for _, list in { ... } do
		for _, point in list do
			table.insert(out, point)
		end
	end
	return out
end

local START = { P(DEPOT.X, DEPOT.Y, DEPOT.Z), P(672, 160, 32) }

-- West down the hill at z: two-cell ramps across each wall, one flat cell between.
local function Descent(z: number): { Point }
	return {
		P(512, 160, z), P(384, 144, z), P(320, 144, z), P(192, 112, z), P(128, 112, z),
		P(0, 80, z), P(-64, 80, z), P(-192, 48, z), P(-256, 48, z), P(-384, 16, z), P(-608, 16, z),
	}
end

local ROUTES = {
	Join(START, {
		P(672, 160, 416), P(640, 160, 416), P(576, 144, 416), P(544, 144, 416, "Bridge"), P(416, 144, 416), P(352, 144, 416),
		P(320, 144, 416, "Tunnel"), P(256, 144, 416, "Tunnel"), P(128, 112, 416), P(96, 112, 416),
		P(96, 112, -352), P(32, 112, -352), P(32, 112, -320), P(32, 80, -64), P(32, 80, 224),
		P(-96, 80, 224), P(-96, 80, -352), P(-160, 80, -352), P(-160, 80, -320), P(-160, 48, -64),
		P(-160, 48, 96), P(-352, 48, 96), P(-352, 48, 128), P(-352, 16, 384), P(-352, 16, 480),
		P(-608, 16, 480), P(-608, 16, -480), P(-608, 16, -608), P(TRUCK_END.X, TRUCK_END.Y, TRUCK_END.Z),
	}),
	Join(START, { P(672, 160, -224), P(672, 160, -480) }, Descent(-480), { P(-608, 16, -608), P(-608, 16, -736) }),
	Join(START, { P(672, 160, -224), P(672, 160, -480), P(672, 160, -608) }, Descent(-608), { P(-608, 16, -736) }),
	Join(START, { P(672, 160, -224), P(672, 160, -480), P(672, 160, -608), P(672, 160, -736) }, Descent(-736)),
}

-- Roads that are no truck route. Width and Lift default to ROAD_WIDTH and ROAD_LIFT; a lower
-- Lift lets a road run under another's crossing without flicker.
local EXTRA_ROADS = {
	{ Name = "SummitLink", Points = { P(672, 160, -224), P(416, 160, -224), P(416, 160, -160), P(416, 144, -32), P(416, 144, 32), P(352, 144, 32) } },
	{ Name = "UpperStreet", Points = { P(352, 144, -352), P(352, 144, 416) } },
	{ Name = "LowStreet", Points = { P(-288, 48, -352), P(-288, 48, 352) }, Lift = 0.15 },
	{ Name = "StairA", Points = { P(-160, 48, 96), P(-160, 48, 128, "Stair"), P(-160, 80, 256), P(-160, 80, 352), P(-96, 80, 352), P(-96, 80, 224) } },
	{ Name = "StairB", Points = { P(32, 80, 224), P(32, 80, 256, "Stair"), P(32, 112, 384), P(32, 112, 480), P(96, 112, 480), P(96, 112, 416) } },
	-- Down to the station's RampFoot (4 below the dock floor, 30 behind it); the piece from there
	-- to the dock (kind = the station model) is only built when that model is missing.
	{ Name = "DockRoadLow", Points = { P(-608, 16, 480), P(-608, 16, 608), P(-540, 16, 608), P(-510, 12.05, 608, "CableStationLow"), P(LOW_DOCK.X, LOW_DOCK.Y, LOW_DOCK.Z) } },
	{ Name = "DockRoadHigh", Points = { P(672, 160, 416), P(672, 160, 608), P(658, 160, 608), P(638, 156.05, 608, "CableStationHigh"), P(HIGH_DOCK.X, HIGH_DOCK.Y, HIGH_DOCK.Z) } },
	{ Name = "Highway", Points = { P(-480, 16, -416), P(-480, 16, 416) }, Width = 40, Lift = 0.15 },
	{ Name = "OnRamp", Points = { P(-608, 16, -224), P(-480, 16, -96) }, Lift = 0.1 },
}

-- Where one road ends on the side of another at the same height: a pad covers the overlap.
local JUNCTIONS = {
	Vector3.new(352, 144, 32), Vector3.new(352, 144, 416), Vector3.new(672, 160, -224), Vector3.new(-608, 16, -736),
}

-- No barrier here (the kicker's lip, the gravel slope's top).
local NO_BARRIER = {
	{ X0 = KICKER_AT.X - 18, X1 = KICKER_AT.X + 18, Z0 = KICKER_AT.Z - 12, Z1 = KICKER_AT.Z + 12 },
	{ X0 = 250, X1 = 262, Z0 = GRAVEL_AT.Z - 16, Z1 = GRAVEL_AT.Z + 16 },
}

-- Winches pull a towed wreck up a stair-ramp or ramp: Foot, then the road to Top.
local WINCHES = {
	{ Vector3.new(-160, 48, 128), Vector3.new(-160, 80, 256), Vector3.new(-160, 80, 288) },
	{ Vector3.new(32, 80, 256), Vector3.new(32, 112, 384), Vector3.new(32, 112, 416) },
	{ Vector3.new(-352, 16, 416), Vector3.new(-352, 16, 384), Vector3.new(-352, 48, 128), Vector3.new(-352, 48, 112) },
}

-- Cable car path at cabin-floor height, Low dock to High dock, rising over each wall.
local CABLE = {
	LOW_DOCK, Vector3.new(-352, 68, 608), Vector3.new(-160, 100, 608), Vector3.new(32, 132, 608),
	Vector3.new(224, 164, 608), Vector3.new(480, 180, 608), HIGH_DOCK,
}

-- Floating carts drift from under the bridge down the ravine, the stream and the river.
local RIVER_PATH = {
	Vector3.new(480, 128, 416), Vector3.new(480, 128, 736), Vector3.new(256, 128, 736), Vector3.new(232, 96, 736),
	Vector3.new(64, 96, 736), Vector3.new(40, 64, 736), Vector3.new(-128, 64, 736), Vector3.new(-152, 32, 736),
	Vector3.new(-320, 32, 736), Vector3.new(-344, 10, 736), Vector3.new(-736, 10, 736), Vector3.new(-736, 10, -736),
}

-- Loot markers (x, z); y and Height come from the shelf. Fewer up the hill, rarer there (Loot).
local SPOTS = {
	CrateSpot = {
		{ -544, -672 }, { -544, -544 }, { -544, -352 }, { -544, -32 }, { -544, 96 }, { -544, 224 }, { -544, 352 },
		{ -416, -288 }, { -416, -96 }, { -416, 160 }, { -224, -288 }, { -224, -32 }, { -224, 224 },
		{ -32, -288 }, { -32, -416 }, { -32, 288 }, { -32, 416 }, { -224, -224 }, { -119, -32 }, { -119, 96 }, { -119, 224 },
		{ 160, -416 }, { 160, 224 }, { 160, 320 }, { 224, -288 }, { 224, 32 }, { 224, 224 }, { 73, -160 }, { 73, 32 },
		{ 288, -288 }, { 288, -96 }, { 288, 96 }, { 288, 288 }, { 416, -352 }, { 416, 160 }, { 416, 288 },
		{ 544, -352 }, { 544, -96 }, { 544, 96 }, { 608, 288 }, { 736, -288 }, { 736, 416 },
	},
	HeapSpot = {
		{ -544, -416 }, { -544, 160 }, { -416, -224 }, { -416, 288 }, { -224, -160 }, { -224, 352 },
		{ -32, 456 }, { -119, -416 }, { 160, -288 }, { 224, -32 }, { 224, 352 },
		{ 288, -224 }, { 288, 224 }, { 416, -416 }, { 608, -160 }, { 736, -416 }, { 544, 288 },
	},
	WreckSpot = {
		{ -544, -96 }, { -416, 32 }, { -672, -288 }, { -224, 160 }, { -32, -352 }, { 224, 160 }, { 160, -352 },
		{ 288, 32 }, { 416, 96 }, { 608, -416 }, { 736, 224 }, { 608, 160 },
	},
	DropZone = { { -672, -544 }, { -672, 224 }, { -224, -416 }, { -32, 512 }, { 224, -416 }, { 288, -416 }, { 608, -32 } },
}

local BUILDINGS = { -- position (x, z), the way its front faces, Raea's model (else Main's block building)
	{ -672, 416, Vector3.xAxis, "Shop1" }, { -544, 416, -Vector3.xAxis, "House1" }, { -224, -96, -Vector3.xAxis, "Shop2" },
	{ -32, 352, -Vector3.xAxis, "House2" }, { 224, 96, -Vector3.xAxis, "Shop3" }, { 288, -160, Vector3.xAxis, "House3" },
	{ 608, -288, Vector3.xAxis, "Shop4" },
}

-- Route signs where each way down leaves the summit road, facing the truck coming toward them.
local ROUTE_SIGNS = {
	{ "RouteSignSwitchbacks", Vector3.new(648, 160, 56), Vector3.xAxis },
	{ "RouteSignQuarry", Vector3.new(696, 160, -456), Vector3.zAxis },
	{ "RouteSignForest", Vector3.new(696, 160, -584), Vector3.zAxis },
	{ "RouteSignRailCutting", Vector3.new(696, 160, -712), Vector3.zAxis },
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
local function RoadBlock(name: string, top: CFrame, size: Vector3, color: Color3, parent: Instance)
	NewPart({ Name = name, Size = size, CFrame = top * CFrame.new(0, -size.Y / 2, 0), Color = color, Parent = parent })
end

-- Raea's model placed with its Root at root (see Assets.Place), counted for the summary print.
-- Its visual meshes never collide, so rays skip them too (only its Collider boxes are hit; a
-- tile's 1.5-tall barrier boxes are under Config.CarHill.StepLimit, so road tiles get HillMap's
-- invisible 3.5-stud walls on the same lines). nil when the model is missing.
local placedCounts: { [string]: number } = {}
local function PlaceTile(name: string, root: CFrame, parent: Instance): Model?
	local model = Assets.Place(name, root, parent)
	if not model then
		return nil
	end
	placedCounts[name] = (placedCounts[name] or 0) + 1
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and not part:GetAttribute("NightThiefHelper") then
			part.CanQuery = false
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
type Segment = { A: Vector3, B: Vector3, Kind: string?, Width: number, Lift: number, TrimA: number, TrimB: number, Ops: boolean }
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
		if math.abs(GroundAt(p.X, p.Z) - p.Y) > 0.5 then
			return true
		end
	end
	return false
end

local function AddPad(at: Vector3, inDir: Vector3?, outDir: Vector3?, lift: number): Pad
	local key = Key(at)
	local pad = padByKey[key]
	if not pad then
		pad = { At = at, In = inDir, Out = outDir, Hairpin = false, Ops = math.abs(GroundAt(at.X, at.Z) - at.Y) > 0.5, Lift = lift }
		padByKey[key] = pad
		table.insert(pads, pad)
	end
	return pad
end

-- Adds a polyline; returns the corners where it turns back on itself (hairpins).
local function AddRoad(points: { Point }, width: number?, lift: number?): { Vector3 }
	local w, l = width or HillLayout.ROAD_WIDTH, lift or LIFT
	local mine: { Segment } = {}
	for i = 1, #points - 1 do
		local a, b = points[i].At, points[i + 1].At
		local ka, kb = Key(a), Key(b)
		local key = if ka < kb then ka .. "|" .. kb else kb .. "|" .. ka
		local segment = segmentByKey[key]
		if not segment then
			segment = { A = a, B = b, Kind = points[i].Kind, Width = w, Lift = l, TrimA = 0, TrimB = 0, Ops = NeedsGround(a, b) }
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

-- Is (x, z) on or beside a road? Raised and cut roads count out to their embankment edge.
local function NearRoad(x: number, z: number): boolean
	local p = Vector3.new(x, 0, z)
	for _, s in segments do
		local a, b = Flat(s.A), Flat(s.B)
		local ab = b - a
		local t = math.clamp((p - a):Dot(ab) / ab:Dot(ab), 0, 1)
		local radius = if s.Ops then PROBE else s.Width / 2 + 4
		if (p - (a + ab * t)).Magnitude <= radius then
			return true
		end
	end
	for _, pad in pads do
		local radius = if pad.Ops then PROBE else HALF + 4
		if math.abs(x - pad.At.X) <= radius and math.abs(z - pad.At.Z) <= radius then
			return true
		end
	end
	return false
end

---------------------------------------------------------------------------
-- Barriers
---------------------------------------------------------------------------
-- Barriers along one side of a road. a, b: the road edge at road-top height; out: away from the
-- road. Where the ground beyond is lower the barrier stands on the road edge; where it is
-- higher (a cutting) it stands on the ground at the top of the cut.
local function SideBarriers(a: Vector3, b: Vector3, out: Vector3, parent: Instance)
	local n = math.max(1, math.round((b - a).Magnitude / SAMPLE))
	local runMode, runGround, runStart = nil :: string?, 0, 0
	local function Close(i: number)
		if runMode == "Low" or runMode == "Hidden" then
			local inset = -out * BARRIER / 2
			BarrierBox("Barrier", a:Lerp(b, runStart / n) + inset, a:Lerp(b, i / n) + inset, parent, runMode == "Hidden")
		elseif runMode == "High" then
			local shift = out * (PROBE - HALF)
			local p0, p1 = a:Lerp(b, runStart / n) + shift, a:Lerp(b, i / n) + shift
			BarrierBox("Barrier", Vector3.new(p0.X, runGround, p0.Z), Vector3.new(p1.X, runGround, p1.Z), parent)
		end
	end
	for i = 0, n - 1 do
		local p = a:Lerp(b, (i + 0.5) / n)
		local probe = p + out * (PROBE - HALF)
		local ground = GroundAt(probe.X, probe.Z)
		local claim = ClaimAt(p)
		local mode: string? = nil
		if (claim and claim.Kind ~= "Cell") or Excluded(p) or Excluded(probe) or ground >= NOWHERE then
			mode = nil -- curves and hairpins: their own barriers only (the block line would cross them)
		elseif p.Y > ground + 1.5 then
			mode = if claim then "Hidden" else "Low"
		elseif ground > p.Y + 3 then
			mode = "High"
		end
		if mode ~= runMode or (mode == "High" and ground ~= runGround) then
			Close(i)
			runMode, runGround, runStart = mode, ground, i
		end
	end
	Close(n)
end

-- A barrier along a shelf edge at height top, broken wherever a road crosses or runs beside it.
-- Each run is as many of Raea's 64-long pieces of that name as fit (when the model exists,
-- length along the edge, front toward the left of a->b), blocks for the rest at both ends.
local function EdgeBarrier(name: string, x0: number, z0: number, x1: number, z1: number, top: number, parent: Instance)
	local a, b = Vector3.new(x0, top, z0), Vector3.new(x1, top, z1)
	local n = math.max(1, math.round((b - a).Magnitude / SAMPLE))
	local start: number? = nil
	local function Close(i: number)
		if not start then
			return
		end
		local p0, p1 = a:Lerp(b, start / n), a:Lerp(b, i / n)
		local length = (p1 - p0).Magnitude
		local dir = (p1 - p0).Unit
		local cells = if Assets.Has(name) then math.floor(length / CELL) else 0
		local rest = (length - cells * CELL) / 2
		BarrierBox(name, p0, p0 + dir * rest, parent)
		for c = 0, cells - 1 do
			local at = p0 + dir * (rest + (c + 0.5) * CELL)
			if not PlaceTile(name, CFrame.fromMatrix(at, dir, Vector3.yAxis), parent) then
				BarrierBox(name, at - dir * CELL / 2, at + dir * CELL / 2, parent)
			end
		end
		BarrierBox(name, p1 - dir * rest, p1, parent)
		start = nil
	end
	for i = 0, n - 1 do
		local p = a:Lerp(b, (i + 0.5) / n)
		local open = ClaimAt(p) ~= nil or Excluded(p) or NearRoad(p.X, p.Z)
		if open then
			Close(i)
		elseif not start then
			start = i
		end
	end
	Close(n)
end

---------------------------------------------------------------------------
-- Building the roads
---------------------------------------------------------------------------
local carves: { { CFrame: CFrame, Size: Vector3 } } = {}
local supports: { { CFrame: CFrame, Size: Vector3 } } = {}
-- Air cleared after the supports. Cylinder: a disc about the CFrame's Y (Size: height, diameter).
local lateCarves: { { CFrame: CFrame, Size: Vector3, Cylinder: boolean? } } = {}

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
	if s.Width ~= HillLayout.ROAD_WIDTH then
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
-- the rails, as invisible walls (its railings are low) with the same gap as its own.
local function BridgeRails(s: Segment, right: Vector3, parent: Instance, gapFolder: Instance, tile: boolean)
	local up = Vector3.new(0, s.Lift, 0)
	local run = Flat(s.B - s.A).Magnitude
	-- Gap on the downstream (+Z) side over the middle of the ravine.
	local gapSide = if right.Z > 0 then 1 else -1
	local mid = (RAVINE.X0 + RAVINE.X1) / 2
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
	-- Trestles under the deck edges, standing on the ravine floor.
	for _, x in { RAVINE.X0 + 16, RAVINE.X1 - 16 } do
		local t = (x - s.A.X) / (s.B.X - s.A.X)
		local deckBottom = s.A:Lerp(s.B, t).Y + s.Lift - ROAD_THICKNESS
		for _, side in { -1, 1 } do
			local h = deckBottom - RAVINE.Floor
			local at = Vector3.new(x, RAVINE.Floor + h / 2, s.A.Z) + right * side * (HALF - 2)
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
	NewPart({ Name = "TunnelPortal", Size = Vector3.new(HillLayout.ROAD_WIDTH + 6, 3, 3), CFrame = cf * CFrame.new(0, h + 1.5, 0), Color = palette.Yellow, Parent = parent })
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
	-- its right railing (the cart-drop gap) downstream (+Z).
	local bridgeTile: Model? = nil
	if s.Kind == "Bridge" and math.abs(s.B.Y - s.A.Y) < 0.01 and math.abs(run - 2 * CELL) < 0.5 then
		local look = if right.Z > 0 then flatDir else -flatDir
		local entry = if right.Z > 0 then s.A else s.B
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
	local noRoad = bridgeTile ~= nil or (s.Kind ~= nil and STATIONS[s.Kind] == true and Assets.Has(s.Kind))

	local tiles, slopeTiles, tunnelTile = 0, 0, false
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
					tunnelTile = tunnelTile or name == "RoadTunnel"
					if rise > 0 and s.Ops then
						-- The eased surface dips up to EASE_DIP under the straight line: clear a slab
						-- to SupportGap under that (the skirt hides it), and lower the support fill.
						slopeTiles += 1
						local bottom = s.Lift - EASE_DIP - H.SupportGap
						table.insert(carves, { CFrame = CFrame.lookAt(mid, p1) * CFrame.new(0, (bottom + s.Lift + 2) / 2, 0), Size = Vector3.new(HillLayout.ROAD_WIDTH, s.Lift + 2 - bottom, length) })
					end
				end
			end
			if not model then
				local top = mid + up
				RoadBlock(TileName(s.Kind, grade), CFrame.lookAt(top, top + dir), Vector3.new(s.Width, ROAD_THICKNESS, length), color, roads)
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

	if s.Ops then
		local mid = (s.A + s.B) / 2
		local length = (s.B - s.A).Magnitude
		local frame = CFrame.lookAt(mid, mid + dir)
		local tunnel = s.Kind == "Tunnel"
		local h = if tunnel then H.TunnelHeight else H.CarveHeight
		local width = if tunnel then HillLayout.ROAD_WIDTH + 4 else CELL
		table.insert(carves, { CFrame = frame * CFrame.new(0, s.Lift + h / 2, 0), Size = Vector3.new(width, h, length) })
		if s.Kind ~= "Bridge" then
			local depth = H.SupportDepth
			local dip = if slopeTiles > 0 then EASE_DIP else 0
			table.insert(supports, { CFrame = frame * CFrame.new(0, s.Lift - dip - H.SupportGap - depth / 2, 0), Size = Vector3.new(CELL, depth, length) })
		end
	end

	if s.Kind == "Bridge" then
		BridgeRails(s, right, barriers, gapFolder, bridgeTile ~= nil)
	elseif s.Kind == "Tunnel" then
		-- Portals only where the bore meets open ground (a tunnel can be several segments), and
		-- none on a segment where Raea's RoadTunnel brings its own.
		if not tunnelTile then
			local before, after = s.A - flatDir * 2, s.B + flatDir * 2
			if GroundAt(before.X, before.Z) ~= OUTCROP.Top then
				TunnelPortal(s.A + up, dir, roads)
			end
			if GroundAt(after.X, after.Z) ~= OUTCROP.Top then
				TunnelPortal(s.B + up, -dir, roads)
			end
		end
	elseif s.Ops then
		local a, b = s.A:Lerp(s.B, s.TrimA / run) + up, s.A:Lerp(s.B, 1 - s.TrimB / run) + up
		for _, side in { -1, 1 } do
			local edge = right * side * HALF
			SideBarriers(a + edge, b + edge, right * side, barriers)
		end
	end
end

-- Corner tiles, before the segments so their pieces in these cells are skipped: the two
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
	for _, at in HAIRPIN_TILES do
		local root = CFrame.lookAt(at + lift, at + lift - Vector3.zAxis)
		local model = PlaceTile("RoadHairpin", root, roads)
		if model then
			Expect(model, "RoadOut", root * Vector3.new(CELL, HAIRPIN_RISE, CELL / 2))
			local claim: Claim = { Kind = "Hairpin", Root = root, Rise = 0, Path = HairpinPath(root) }
			for _, offset in { Vector3.zero, Vector3.new(CELL, 0, 0), Vector3.new(0, 0, -CELL), Vector3.new(CELL, 0, -CELL) } do
				claims[CellKey(root * offset)] = claim
			end
			PathWalls(claim.Path :: { Vector3 }, barriers)
			-- The island between the legs: closed where it meets the high leg's terrace.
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
		RoadBlock(name, facing, Vector3.new(HillLayout.ROAD_WIDTH, ROAD_THICKNESS, HillLayout.ROAD_WIDTH), palette.Road, roads)
	end
	if not pad.Ops then
		return
	end
	table.insert(carves, { CFrame = CFrame.new(pad.At + Vector3.new(0, pad.Lift + H.CarveHeight / 2, 0)), Size = Vector3.new(CELL, H.CarveHeight, CELL) })
	table.insert(supports, { CFrame = CFrame.new(pad.At + Vector3.new(0, pad.Lift - H.SupportGap - H.SupportDepth / 2, 0)), Size = Vector3.new(CELL, H.SupportDepth, CELL) })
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
	local hub = base + Vector3.new(-9, 34, 0) -- blades face downhill, toward the garages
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

	-- Shelf edges, the ravine, the stream banks and the river bank.
	for i = 1, #SHELVES - 1 do
		local upper = SHELVES[i + 1]
		local w = SHELVES[i].X1
		-- The garage terraces' lips: Raea's TerraceBarrier (front toward the shelf, its back 1.95
		-- behind Root, so Root 2 in from the lip), the other shelves plain blocks.
		local garage = table.find(HillLayout.GARAGE_SHELVES, i + 1) ~= nil
		local name = if garage then "TerraceBarrier" else "Barrier"
		local x = w + (if garage then 2 else BARRIER / 2)
		local zEnd = if w == RAVINE.X0 then RAVINE.Z0 else STREAM_Z0
		EdgeBarrier(name, x, -EXTENT, x, zEnd, upper.Top, barriers)
	end
	EdgeBarrier("Barrier", RAVINE.X0 - BARRIER / 2, RAVINE.Z0, RAVINE.X0 - BARRIER / 2, STREAM_Z0, SHELVES[5].Top, barriers)
	EdgeBarrier("Barrier", RAVINE.X1 + BARRIER / 2, RAVINE.Z0, RAVINE.X1 + BARRIER / 2, EXTENT, SHELVES[6].Top, barriers)
	EdgeBarrier("Barrier", RAVINE.X0, RAVINE.Z0 - BARRIER / 2, RAVINE.X1, RAVINE.Z0 - BARRIER / 2, SHELVES[6].Top, barriers)
	for i = 1, #SHELVES - 1 do
		local shelf = SHELVES[i]
		EdgeBarrier("Barrier", math.max(shelf.X0, RIVER.X1), STREAM_Z0 - BARRIER / 2, math.min(shelf.X1, RAVINE.X0), STREAM_Z0 - BARRIER / 2, shelf.Top, barriers)
	end
	EdgeBarrier("Barrier", RIVER.X1 + BARRIER / 2, -EXTENT, RIVER.X1 + BARRIER / 2, STREAM_Z0, SHELVES[1].Top, barriers)

	-- Gravel slope: slides cars down from UpperSlopes to TerraceB; climbing it is impossible (Cars).
	do
		local gravel = NewPart({
			Name = "GravelSlope",
			Size = Vector3.new(H.GravelWidth, 32, CELL),
			CFrame = CFrame.lookAt(GRAVEL_AT, GRAVEL_AT - Vector3.xAxis), -- high edge (+Z) to the east
			Color = palette.Yellow,
			Parent = props,
		}, "WedgePart")
		gravel:SetAttribute("Effect", "Gravel")
		for _, side in { -1, 1 } do
			local z = GRAVEL_AT.Z + side * (H.GravelWidth / 2 + BARRIER / 2)
			BarrierBox("GravelRail", Vector3.new(GRAVEL_AT.X - CELL / 2, GRAVEL_AT.Y - 16, z), Vector3.new(GRAVEL_AT.X + CELL / 2, GRAVEL_AT.Y + 16, z), props)
		end
	end

	-- The jump: a kicker on TerraceA's edge, launching west over Route1's ramp onto LowTown.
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
	end

	-- Summit depot, windmill, radio mast; cable car docks; route signs.
	local depot = NewFolder("Depot", hill)
	local truckStart = Marker("TruckStart", CFrame.lookAt(DEPOT + Vector3.new(0, LIFT, 0), DEPOT + Vector3.new(-1, LIFT, 0)), SPOT_SIZE, depot)
	Marker("TruckEnd", CFrame.lookAt(TRUCK_END + Vector3.new(0, LIFT, 0), TRUCK_END + Vector3.new(0, LIFT, -1)), SPOT_SIZE, depot)
	-- Raea's DepotGate (static, door shut; Truck.server works its RollerDoor and lamps): its own
	-- TruckStart marker 15 in front of Root, on Hill.Depot.TruckStart. Behind it the carts of a
	-- long train wait in a bore into the rim (BuildTerrain). Else the old block yard and shed.
	local gate = PlaceTile("DepotGate", truckStart.CFrame * CFrame.new(0, 0, 15), depot)
	if gate then
		Expect(gate, "TruckStart", truckStart.Position)
		NewPart({ Name = "DepotYard", Size = Vector3.new(CELL / 2, 0.4, CELL), Position = DEPOT + Vector3.new(-CELL / 4, 0.2, 0), Color = palette.Floor, Parent = props })
	else
		NewPart({ Name = "DepotYard", Size = Vector3.new(CELL, 0.4, CELL), Position = DEPOT + Vector3.new(0, 0.2, 0), Color = palette.Floor, Parent = props })
		NewPart({ Name = "DepotShed", Size = Vector3.new(20, 14, 30), Position = DEPOT + Vector3.new(16, 7, 64), Color = palette.Orange, Parent = props })
	end
	if not PlaceTile("Windmill", CFrame.lookAt(WINDMILL, WINDMILL - Vector3.xAxis), props) then -- sails face downhill
		Windmill(props)
	end
	local mast = PlaceTile("RadioMast", CFrame.lookAt(MAST, MAST - Vector3.xAxis), props)
	if mast then
		BlinkLamp(mast:FindFirstChild("MastLamp_On", true))
	else
		RadioMast(props)
	end
	-- The station models (HillRides) bring their own deck and entry ramp.
	for name, at in { CableStationLow = LOW_DOCK, CableStationHigh = HIGH_DOCK } do
		if not Assets.Has(name) then
			NewPart({ Name = "CableDock", Size = Vector3.new(40, 0.4, 40), Position = at + Vector3.new(0, LIFT + 0.05 - 0.2, 0), Color = palette.Floor, Parent = props })
		end
	end
	for _, sign in ROUTE_SIGNS do
		local name, at, facing = sign[1] :: string, sign[2] :: Vector3, sign[3] :: Vector3
		local cf = CFrame.lookAt(at, at + facing)
		if not PlaceTile(name, cf, props) then
			NewPart({ Name = name, Size = Vector3.new(0.6, 9, 0.6), CFrame = cf * CFrame.new(0, 4.5, 0), Color = palette.White, Parent = props })
			NewPart({ Name = name, Size = Vector3.new(5, 4, 0.4), CFrame = cf * CFrame.new(0, 8, -0.5), Color = palette.Green, CanCollide = false, Parent = props })
		end
	end

	-- Highway paint: drag strip start and finish lines.
	for name, z in { DragStart = -352, DragFinish = 352 } do
		NewPart({ Name = name, Size = Vector3.new(38, 0.1, 3), Position = Vector3.new(-480, 16.2, z), Color = palette.White, CanCollide = false, CanQuery = false, CastShadow = false, Parent = props })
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

	-- Town: loot markers spread over the hill, then a few buildings and trees.
	local town = Instance.new("Folder")
	town.Name = "Town"
	local spawns = NewFolder("Spawns", town)
	local counts = {}
	for name, list in SPOTS do
		local size = if name == "WreckSpot" then WRECK_SIZE elseif name == "DropZone" then DROP_SIZE else SPOT_SIZE
		for _, xz in list do
			local at = Vector3.new(xz[1], GroundAt(xz[1], xz[2]), xz[2])
			local spot = Marker(name, CFrame.lookAt(at, at + Vector3.zAxis), size, spawns)
			spot:SetAttribute("Height", ShelfAt(at.X).Height)
		end
		counts[name] = #list
	end
	local dressing = NewFolder("Dressing", town)
	local ok, err = pcall(function()
		for _, b in BUILDINGS do
			local at = Vector3.new(b[1], GroundAt(b[1], b[2]), b[2])
			if not PlaceTile(b[4], CFrame.lookAt(at, at + b[3]), dressing) then
				kit.Building(at, b[3], dressing)
			end
		end
		local k = 0
		for _, x in { -288, -160, -32, 96, 224, 352, 544 } do -- the Forest track
			for _, dz in { -48, 48 } do
				k += 1
				kit.Tree(Vector3.new(x, GroundAt(x, -608 + dz), -608 + dz), k, dressing)
			end
		end
		for _, at in { { 160, -432 }, { 160, -528 }, { 352, -528 }, { 32, -528 } } do -- the Quarry road
			local size = 10 + (at[1] % 7)
			NewPart({ Name = "QuarryRock", Size = Vector3.one * size, Position = Vector3.new(at[1], GroundAt(at[1], at[2]) + size / 2 - 1, at[2]), Color = palette.Floor, Parent = dressing })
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
-- BuildTerrain: the hill, the river, the ravine, the stream; then the road cuts and fills.
-- Coarse boxes only (phone performance). Yields between fills.
---------------------------------------------------------------------------
local CHUNK = 512 -- studs; keeps each FillBlock well under Terrain's region limits

local function Fill(x0: number, x1: number, y0: number, y1: number, z0: number, z1: number, material: Enum.Material)
	if x1 <= x0 or y1 <= y0 or z1 <= z0 then
		return
	end
	local terrain = workspace.Terrain
	for x = x0, x1 - 1, CHUNK do
		for z = z0, z1 - 1, CHUNK do
			local xe, ze = math.min(x + CHUNK, x1), math.min(z + CHUNK, z1)
			terrain:FillBlock(CFrame.new((x + xe) / 2, (y0 + y1) / 2, (z + ze) / 2), Vector3.new(xe - x, y1 - y0, ze - z), material)
		end
	end
	task.wait()
end

-- Rock body with a grass top.
local function Ground(x0: number, x1: number, z0: number, z1: number, top: number)
	Fill(x0, x1, 8, top - 4, z0, z1, Enum.Material.Rock)
	Fill(x0, x1, top - 4, top, z0, z1, Enum.Material.Grass)
end

function HillMap.BuildTerrain()
	local started = os.clock()
	local terrain = workspace.Terrain
	terrain.Decoration = false
	for _, entry in H.TerrainColors do
		terrain:SetMaterialColor(entry.Material, entry.Color)
	end
	terrain.WaterColor = H.WaterColor
	terrain.WaterTransparency = H.WaterTransparency
	terrain.WaterReflectance = H.WaterReflectance
	terrain.WaterWaveSize = H.WaterWaveSize
	terrain.WaterWaveSpeed = H.WaterWaveSpeed

	local AIR, WATER = Enum.Material.Air, Enum.Material.Water
	local RIM = 64
	-- A flat green floor over the old Baseplate's whole area, then the shelves and rims.
	Fill(-1024, 1024, 0, 8, -1024, 1024, Enum.Material.Grass)
	for _, shelf in SHELVES do
		Ground(shelf.X0, shelf.X1, -EXTENT, EXTENT, shelf.Top)
		Ground(shelf.X0, shelf.X1, EXTENT, EXTENT + RIM, shelf.Top + 24)
		Ground(shelf.X0, shelf.X1, -EXTENT - RIM, -EXTENT, shelf.Top + 24)
	end
	Ground(-EXTENT - RIM, -EXTENT, -EXTENT - RIM, EXTENT + RIM, SHELVES[1].Top + 32)
	Ground(EXTENT, EXTENT + RIM, -EXTENT - RIM, EXTENT + RIM, SHELVES[#SHELVES].Top + 40)
	Fill(OUTCROP.X0, OUTCROP.X1, 8, OUTCROP.Top, OUTCROP.Z0, OUTCROP.Z1, Enum.Material.Rock)

	-- River, ravine, stream (cut, then water), and the waterfalls where the stream drops a shelf.
	Fill(RIVER.X0, RIVER.X1, RIVER.Floor, SHELVES[1].Top + 1, -EXTENT, EXTENT, AIR)
	Fill(RIVER.X0, RIVER.X1, RIVER.Floor - 2, RIVER.Floor, -EXTENT, EXTENT, Enum.Material.Sand)
	Fill(RIVER.X0, RIVER.X1, RIVER.Floor, RIVER.Water, -EXTENT, EXTENT, WATER)
	Fill(RAVINE.X0, RAVINE.X1, RAVINE.Floor, SHELVES[6].Top + 1, RAVINE.Z0, EXTENT, AIR)
	Fill(RAVINE.X0, RAVINE.X1, RAVINE.Floor, RAVINE.Water, RAVINE.Z0, EXTENT, WATER)
	for i = 1, #SHELVES - 1 do
		local shelf = SHELVES[i]
		local floor, water = Stream(shelf)
		local x0, x1 = math.max(shelf.X0, RIVER.X1), math.min(shelf.X1, RAVINE.X0)
		Fill(x0, x1, floor, shelf.Top + 1, STREAM_Z0, EXTENT, AIR)
		Fill(x0, x1, floor, water, STREAM_Z0, EXTENT, WATER)
		if i > 1 then
			local _, lowerWater = Stream(SHELVES[i - 1])
			local centre = Vector3.new(shelf.X0 - 12, (lowerWater + water) / 2, (STREAM_Z0 + EXTENT) / 2)
			terrain:FillWedge(CFrame.lookAt(centre, centre - Vector3.xAxis), Vector3.new(EXTENT - STREAM_Z0, water - lowerWater, 24), WATER)
		end
	end

	-- Roads: clear the air above every cut road first, then fill under every raised one.
	for _, box in carves do
		terrain:FillBlock(box.CFrame, box.Size, AIR)
	end
	task.wait()
	for _, box in supports do
		terrain:FillBlock(box.CFrame, box.Size, Enum.Material.Ground)
	end
	for _, box in lateCarves do
		if box.Cylinder then
			terrain:FillCylinder(box.CFrame, box.Size.X, box.Size.Y / 2, AIR)
		else
			terrain:FillBlock(box.CFrame, box.Size, AIR)
		end
	end
	-- Room for a long train behind the depot gate: a bore from the gate's back into the rim.
	local boreStart = DEPOT.X + 28
	terrain:FillBlock(CFrame.new(boreStart + DEPOT_BORE_LENGTH / 2, DEPOT.Y + 8, DEPOT.Z), Vector3.new(DEPOT_BORE_LENGTH, 16, 30), AIR)
	print(string.format("[NightThief] Hill terrain built in %.1f s", os.clock() - started))
end

return HillMap
