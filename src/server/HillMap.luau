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
--   Route1 (Switchbacks): depot (736, 32) -> summit road north -> wooden bridge over the ravine
--     at z = 416 -> tunnel down to TerraceB -> TerraceB street (x = 96) south past garages 5-8
--     -> hairpin, ramp north on x = 32, west at z = 224 -> TerraceA street (x = -96) south past garages 1-4 ->
--     hairpin, ramp north on x = -160 -> jog west at z = 96 -> ramp north on x = -352 to the
--     valley -> river road (x = -608) south to the end (-608, -736).
--   Route2-4 (Quarry z = -480, Forest z = -608, RailCutting z = -736): summit road south, then
--     straight west down the hill (2-cell ramps across each wall, cut and fill), river road south.
--   Highway with the drag strip: x = -480, z -416..416 (40 wide), on-ramp from the river road.
--   Stair-ramps (14 degrees): LowTown -> TerraceA on x = -160 (z 160..288), TerraceA -> TerraceB
--     on x = 32 (z 288..416). Winches on both and on Route1's valley ramp.
--   Gravel slope (Effect = "Gravel"): x 192..256 at z = -224, UpperSlopes down to TerraceB.
--   Jump: kicker on TerraceA's edge at z = -224, over Route1's ramp below, landing on LowTown.
--   Cable car: Low dock (-480, 16, 608) in the valley, High dock (608, 160, 608) on the summit.
--   Summit: depot yard at (736, 32), windmill (736, 544), radio mast (736, -544).
-- Barriers: solid parts, on every raised road edge, cutting top and shelf edge (TerraceWall on
-- the garage terraces); never CanQuery, so the cars' ground rays never ride up on them.
-- Tiles: each full-cell road piece, corner and wall run first tries Assets.Place(<tile name>)
-- (base centre on the road top, -Z along the road) and falls back to a block part of that name.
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
		P(672, 160, 416), P(544, 160, 416, "Bridge"), P(416, 144, 416), P(352, 144, 416),
		P(320, 144, 416, "Tunnel"), P(128, 112, 416), P(96, 112, 416),
		P(96, 112, -352), P(32, 112, -352), P(32, 112, -288), P(32, 80, -32), P(32, 80, 224),
		P(-96, 80, 224), P(-96, 80, -352), P(-160, 80, -352), P(-160, 80, -288), P(-160, 48, -32),
		P(-160, 48, 96), P(-352, 48, 96), P(-352, 48, 160), P(-352, 16, 416), P(-352, 16, 480),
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
	{ Name = "StairA", Points = { P(-160, 48, 96), P(-160, 48, 160, "Stair"), P(-160, 80, 288), P(-160, 80, 352), P(-96, 80, 352), P(-96, 80, 224) } },
	{ Name = "StairB", Points = { P(32, 80, 224), P(32, 80, 288, "Stair"), P(32, 112, 416), P(32, 112, 480), P(96, 112, 480), P(96, 112, 416) } },
	{ Name = "DockRoadLow", Points = { P(-608, 16, 480), P(-608, 16, 608), P(LOW_DOCK.X, LOW_DOCK.Y, LOW_DOCK.Z) } },
	{ Name = "DockRoadHigh", Points = { P(672, 160, 416), P(672, 160, 608), P(HIGH_DOCK.X, HIGH_DOCK.Y, HIGH_DOCK.Z) } },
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
	{ Vector3.new(-160, 48, 160), Vector3.new(-160, 80, 288), Vector3.new(-160, 80, 320) },
	{ Vector3.new(32, 80, 288), Vector3.new(32, 112, 416), Vector3.new(32, 112, 448) },
	{ Vector3.new(-352, 16, 416), Vector3.new(-352, 48, 160), Vector3.new(-352, 48, 144) },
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
		{ -32, -288 }, { -32, -416 }, { -32, 288 }, { -32, 416 }, { -119, -288 }, { -119, -32 }, { -119, 96 }, { -119, 224 },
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

local BUILDINGS = { -- position (x, z) and the way its front faces
	{ -672, 416, Vector3.xAxis }, { -544, 416, -Vector3.xAxis }, { -224, -96, -Vector3.xAxis }, { -32, 352, -Vector3.xAxis },
	{ 224, 96, -Vector3.xAxis }, { 288, -160, Vector3.xAxis }, { 608, -288, Vector3.xAxis },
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

-- A tile: Raea's model when it exists and the piece is a whole cell, else a block of that name.
-- top: the piece's top centre, -Z along the road.
local function Tile(name: string, top: CFrame, size: Vector3, color: Color3, parent: Instance, whole: boolean)
	if whole and Assets.Place(name, top, parent) then
		return
	end
	NewPart({ Name = name, Size = size, CFrame = top * CFrame.new(0, -size.Y / 2, 0), Color = color, Parent = parent })
end

-- A solid barrier box from a to b (its bottom line), height up.
local function BarrierBox(name: string, a: Vector3, b: Vector3, parent: Instance)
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
		CanQuery = false,
		Parent = parent,
	})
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
		if runMode == "Low" then
			local inset = -out * BARRIER / 2
			BarrierBox("Barrier", a:Lerp(b, runStart / n) + inset, a:Lerp(b, i / n) + inset, parent)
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
		local mode: string? = nil
		if Excluded(p) or Excluded(probe) or ground >= NOWHERE then
			mode = nil
		elseif p.Y > ground + 1.5 then
			mode = "Low"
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
-- Whole-cell runs use Raea's tile of that name when it exists.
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
		local cells = math.round(length / CELL)
		if cells >= 1 and math.abs(length - cells * CELL) < 0.5 and Assets.Has(name) then
			local dir = (p1 - p0).Unit
			for c = 0, cells - 1 do
				local at = p0 + dir * (c + 0.5) * CELL
				Assets.Place(name, CFrame.lookAt(at, at + dir), parent)
			end
		else
			BarrierBox(name, p0, p1, parent)
		end
		start = nil
	end
	for i = 0, n - 1 do
		local p = a:Lerp(b, (i + 0.5) / n)
		local open = Excluded(p) or NearRoad(p.X, p.Z)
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

local function BridgeRails(s: Segment, right: Vector3, parent: Instance, gapFolder: Instance)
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
			BarrierBox("BridgeRail", a, a:Lerp(b, g0), parent)
			BarrierBox("BridgeRail", a:Lerp(b, g1), b, parent)
			local at = a:Lerp(b, tMid)
			Marker("Gap1", CFrame.lookAt(at, b) * CFrame.new(0, 2, 0), Vector3.new(BARRIER, 4, 12), gapFolder)
		else
			BarrierBox("BridgeRail", a, b, parent)
		end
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

	local cuts = CellCuts(s.A, s.B)
	for i = 1, #cuts - 1 do
		local p0, p1 = s.A:Lerp(s.B, cuts[i]), s.A:Lerp(s.B, cuts[i + 1])
		local length = (p1 - p0).Magnitude
		if length > 0.05 then
			local top = (p0 + p1) / 2 + up
			local whole = math.abs((cuts[i + 1] - cuts[i]) * run - CELL) < 0.5
			Tile(TileName(s.Kind, grade), CFrame.lookAt(top, top + dir), Vector3.new(s.Width, ROAD_THICKNESS, length), color, roads, whole)
		end
	end
	if s.Kind == "Stair" then -- white step lines every 8 studs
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
			table.insert(supports, { CFrame = frame * CFrame.new(0, s.Lift - H.SupportGap - depth / 2, 0), Size = Vector3.new(CELL, depth, length) })
		end
	end

	if s.Kind == "Bridge" then
		BridgeRails(s, right, barriers, gapFolder)
	elseif s.Kind == "Tunnel" then
		TunnelPortal(s.A + up, dir, roads)
		TunnelPortal(s.B + up, -dir, roads)
	elseif s.Ops then
		local a, b = s.A:Lerp(s.B, s.TrimA / run) + up, s.A:Lerp(s.B, 1 - s.TrimB / run) + up
		for _, side in { -1, 1 } do
			local edge = right * side * HALF
			SideBarriers(a + edge, b + edge, right * side, barriers)
		end
	end
end

local function BuildPad(pad: Pad, roads: Instance, barriers: Instance)
	local top = pad.At + Vector3.new(0, pad.Lift + 0.03, 0) -- a hair above the roads it joins
	local facing = if pad.Out then CFrame.lookAt(top, top + pad.Out) else CFrame.new(top)
	local name = if pad.Hairpin then "RoadHairpin" elseif pad.In then "RoadCorner" else "RoadJunction"
	Tile(name, facing, Vector3.new(HillLayout.ROAD_WIDTH, ROAD_THICKNESS, HillLayout.ROAD_WIDTH), palette.Road, roads, false)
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
local function PathMarkers(prefix: string, points: { Vector3 }, spacing: number, parent: Instance, tag: ((at: Vector3, piece: number, part: BasePart) -> ())?)
	local list = Resample(points, spacing)
	for i, item in list do
		local nextAt = if i < #list then list[i + 1].At else item.At + (item.At - list[i - 1].At)
		local part = Marker(prefix .. i, CFrame.lookAt(item.At, nextAt), SPOT_SIZE, parent)
		if tag then
			tag(item.At, item.Piece, part)
		end
	end
	return list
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
		local name = if table.find(HillLayout.GARAGE_SHELVES, i + 1) then "TerraceWall" else "Barrier"
		local zEnd = if w == RAVINE.X0 then RAVINE.Z0 else STREAM_Z0
		EdgeBarrier(name, w + BARRIER / 2, -EXTENT, w + BARRIER / 2, zEnd, upper.Top, barriers)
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

	-- Summit depot, windmill, radio mast; cable car docks.
	local depot = NewFolder("Depot", hill)
	NewPart({ Name = "DepotYard", Size = Vector3.new(CELL, 0.4, CELL), Position = DEPOT + Vector3.new(0, 0.2, 0), Color = palette.Floor, Parent = props })
	NewPart({ Name = "DepotShed", Size = Vector3.new(20, 14, 30), Position = DEPOT + Vector3.new(16, 7, 64), Color = palette.Orange, Parent = props })
	Marker("TruckStart", CFrame.lookAt(DEPOT + Vector3.new(0, LIFT, 0), DEPOT + Vector3.new(-1, LIFT, 0)), SPOT_SIZE, depot)
	Marker("TruckEnd", CFrame.lookAt(TRUCK_END + Vector3.new(0, LIFT, 0), TRUCK_END + Vector3.new(0, LIFT, -1)), SPOT_SIZE, depot)
	Windmill(props)
	RadioMast(props)
	for _, at in { LOW_DOCK, HIGH_DOCK } do
		NewPart({ Name = "CableDock", Size = Vector3.new(40, 0.4, 40), Position = at + Vector3.new(0, LIFT + 0.05 - 0.2, 0), Color = palette.Floor, Parent = props })
	end

	-- Highway paint: drag strip start and finish lines.
	for name, z in { DragStart = -352, DragFinish = 352 } do
		NewPart({ Name = name, Size = Vector3.new(38, 0.1, 3), Position = Vector3.new(-480, 16.2, z), Color = palette.White, CanCollide = false, CanQuery = false, CastShadow = false, Parent = props })
	end

	-- Markers: routes, river, winches, cable car.
	local routes = NewFolder("Routes", hill)
	for index, route in ROUTES do
		local folder = NewFolder("Route" .. index, routes)
		local points = {}
		for i, point in route do
			points[i] = point.At + Vector3.new(0, LIFT, 0)
		end
		local hairpins = hairpinsByRoute[index]
		PathMarkers("P", points, ROUTE_SPACING, folder, function(at, piece, part)
			local kind = route[piece].Kind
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
	PathMarkers("R", RIVER_PATH, RIVER_SPACING, NewFolder("River", hill))
	local winches = NewFolder("Winches", hill)
	for index, path in WINCHES do
		local folder = NewFolder("Winch" .. index, winches)
		local points = {}
		for i, at in path do
			points[i] = at + Vector3.new(0, LIFT, 0)
		end
		Marker("Foot", CFrame.lookAt(points[1], points[2]), SPOT_SIZE, folder)
		Marker("Top", CFrame.lookAt(points[#points], points[#points] + (points[#points] - points[#points - 1])), SPOT_SIZE, folder)
		PathMarkers("P", points, ROUTE_SPACING, folder)
	end
	local cable = NewFolder("CableCar", hill)
	local cablePoints = table.clone(CABLE)
	cablePoints[1] += Vector3.new(0, LIFT + 0.05, 0) -- on the dock floors
	cablePoints[#cablePoints] += Vector3.new(0, LIFT + 0.05, 0)
	local dir = Flat(HIGH_DOCK - LOW_DOCK).Unit
	Marker("Low", CFrame.lookAt(cablePoints[1], cablePoints[1] + dir), SPOT_SIZE, cable)
	Marker("High", CFrame.lookAt(cablePoints[#cablePoints], cablePoints[#cablePoints] + dir), SPOT_SIZE, cable)
	PathMarkers("P", cablePoints, ROUTE_SPACING, cable)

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
			kit.Building(Vector3.new(b[1], GroundAt(b[1], b[2]), b[2]), b[3], dressing)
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
	print(string.format("[NightThief] Hill terrain built in %.1f s", os.clock() - started))
end

return HillMap
