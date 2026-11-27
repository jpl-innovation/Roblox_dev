-- The valley Loot & Run map: shared constants, the natural ground shape and the marker
-- contract between the scripts that build the map (HillMap, Main) and the scripts that use it
-- (Truck, Loot, Cars, HillRides). Redesigned 2026-11-27: a valley between two mountain ranges.
-- Pure numbers and functions (no Roblox types), so tests/hillcheck.py can run it through the
-- standalone Luau interpreter and compare with its own copy of the maths.
--
-- Grid (matches Raea's round 4 road kit): cells are CELL x CELL studs, heights come in STEP
-- studs, every road is ROAD_WIDTH wide (24 drivable + 2-stud barriers). The ground is Roblox
-- Terrain (grass, rock, river water); roads and buildings are parts or Raea's tiles.
--
-- MARKER CONTRACT. Everything lives under workspace.NightThiefWorld. Markers are anchored,
-- invisible parts with CanCollide/CanQuery/CanTouch off, as in Main.server.luau.
--   Town.Spawns                 CrateSpot, HeapSpot, WreckSpot, DropZone (each part's Position).
--                                 Attribute Height = "Summit" | "Middle" | "Valley" on each spot:
--                                 Valley on the floor, Middle on the mountain side roads' ledges,
--                                 Summit on the lookouts (rarer loot up high; Loot reads it).
--   Town.Shops                  Shop1..Shop4: each roadside shop's front centre on the ground,
--                                 LookVector toward the road (Roadside.server's drive-up spot).
--   Town.Dressing               the buildings (Raea's Shop1-4 / House1-3 when they loaded) and trees.
--   Hill.Routes.Route1..4       the truck's four ways down the valley, in this order: Valley (the
--                                 main road), Quarry (the river road, over the bridge), Forest (the
--                                 east road through the trees), RailCutting (the east road through
--                                 the spur tunnel). Each is a Folder of parts P1..PN in order, about
--                                 8 studs apart, on the road centreline at road-surface height,
--                                 each facing the direction of travel. P1 is at the depot
--                                 (Hill.Depot.TruckStart), PN at the low end (Hill.Depot.TruckEnd).
--                                 Point attributes: Slow = true on hairpins, the bridge and in the
--                                 tunnel (the truck slows there); Bridge = true on the bridge.
--   Hill.Depot                  TruckStart, TruckEnd (parts).
--   Hill.CartFallGap            parts where a runaway cart can drop off the bridge into the river.
--   Hill.River                  Folder of parts R1..RN downstream along the river centreline at
--                                 the water surface (floating carts drift along it).
--   Hill.Winches.WinchN         Folder: Foot (where a towed wreck waits), Top (where it ends),
--                                 P1..PN the road centreline from Foot to Top.
--   Hill.CableCar               Folder: Low (lower dock, the car's stop), High (upper dock),
--                                 P1..PN the cable path from Low to High at cabin-floor height.
--   Ground with Effect          any ground part (or its model) with attribute Effect = "Gravel"
--                                 is a slide-down-only slope; Cars reads it from the ground ray.
--   Garage<N>.Apron             the paved area in front of each bay: no ramming there.
-- Road barriers are solid parts; runaway carts and cars must not get through them.
local HillLayout = {}

HillLayout.CELL = 64
HillLayout.STEP = 8
HillLayout.ROAD_WIDTH = 28
HillLayout.ROAD_LIFT = 0.2 -- road tops sit this far above the ground they are laid on
HillLayout.ROUTE_NAMES = { "Valley", "Quarry", "Forest", "RailCutting" }
HillLayout.HEIGHTS = { "Summit", "Middle", "Valley" }

-- The play area is x, z in [-EXTENT, EXTENT]. The valley runs along Z: the depot is at the
-- high end (+Z), the truck ends at the low end (-Z). Terrain is built out to +-TERRAIN_EDGE.
HillLayout.EXTENT = 768
HillLayout.TERRAIN_EDGE = 1024

-- Valley floor: FLOOR_BASE at the low end, rising RAMP_RISE over each one-cell ramp (cell
-- centres in FLOOR_RAMPS) toward +Z, flat between. Every road along the valley has the same
-- ramps at the same z, so a road's whole cells there take Raea's RoadSlopeGentle.
HillLayout.FLOOR_BASE = 16
HillLayout.RAMP_RISE = 8
HillLayout.FLOOR_RAMPS = { -480, -288, -96, 96, 288, 480 }

-- The two mountain ranges, one each side (x > 0 East, x < 0 West). Across a range, from the
-- valley floor at |x| = FOOT: a gentle grass foot rising FOOT_RISE to FOOT + FOOT_RUN, the steep
-- rock face up to the crest at |x| = CREST_X, the back down BACK_DROP to BACK_X, flat beyond.
-- Crest heights (absolute) along z, linear between the points: peaks and saddles.
HillLayout.FOOT = 384
HillLayout.FOOT_RUN = 64
HillLayout.FOOT_RISE = 16
HillLayout.CREST_X = 704
HillLayout.BACK_X = 832
HillLayout.BACK_DROP = 48
HillLayout.CRESTS = {
	East = {
		{ -1024, 225 }, { -768, 225 }, { -608, 215 }, { -416, 250 }, { -224, 255 }, { -32, 205 },
		{ 128, 190 }, { 320, 235 }, { 512, 215 }, { 704, 265 }, { 1024, 265 },
	},
	West = {
		{ -1024, 215 }, { -704, 255 }, { -448, 200 }, { -192, 175 }, { 0, 220 }, { 192, 270 },
		{ 416, 285 }, { 640, 240 }, { 1024, 240 },
	},
}
-- Both valley ends close in rock walls past |z| = EXTENT: END_GRADE up to END_RISE above the floor.
HillLayout.END_GRADE = 1.5
HillLayout.END_RISE = 160

-- The spur: a rock ridge off the east range, flat-topped between Z0 and Z1, its tip sloping down
-- to the floor from X0 to TIP_X. Its two sides fall SLOPE per stud from the top's edge (at Z0 and
-- Z1) to DIP below the floor (under it from there), except in the notch NOTCH_X0..NOTCH_X1: there
-- the faces stand vertical round the RailCutting tunnel's portals (the east road's cutting).
HillLayout.SPUR = { TIP_X = 64, X0 = 128, X1 = 544, Z0 = 320, Z1 = 448, TOP = 120, SLOPE = 1.25, DIP = 8, NOTCH_X0 = 192, NOTCH_X1 = 256 }

-- The river along the west of the valley, from a spring pond at its head down to the low end.
-- Bed RIVER_DEPTH below the floor, water surface RIVER_WATER below the floor.
HillLayout.RIVER = { X0 = -256, X1 = -192, Z0 = -768, Z1 = 448 }
HillLayout.POND = { X0 = -288, X1 = -160, Z0 = 416, Z1 = 480 }
HillLayout.RIVER_DEPTH = 12
HillLayout.RIVER_WATER = 3

-- The eight garage spots (Main gives each server's garages a shuffled order of them). Origin
-- (X, Y, Z) is the workshop floor centre on its pad; Side = 1: the garage opens toward -X (the
-- road is west of it), -1: toward +X. In garage space (Main), "depth" runs from the road to the
-- back and the bay is on the -Side * Z side. GARAGE_FOOTPRINT, studs from Origin:
--   Front  to the Apron's road edge (where the driveway meets it), toward the road
--   Back   to the Lot pad's back edge
--   Bay    along Z on the bay side: past the Lot's crusher (LotArea centre 8, half 27, gap 1,
--          Raea's crusher up to 19.8 deep)
--   Far    along Z on the other side: the GarageDecade model's end (64.1 long, centred 8 off)
--   Drive  the driveway's centre along Z (the bay's centre), on the bay side
-- Footprints keep at least GARAGE_GAP between each other (tests/hillcheck.py).
HillLayout.GARAGE_FOOTPRINT = { Front = 31, Back = 51, Bay = 55.8, Far = 24.05, Drive = 23 }
HillLayout.GARAGE_GAP = 8
HillLayout.GARAGE_SPOTS = {
	{ X = -40, Y = 48, Z = 164, Side = -1 }, -- west of the main road
	{ X = 120, Y = 64, Z = 592, Side = 1 }, -- near the depot, east of the main road
	{ X = 120, Y = 40, Z = -28, Side = -1 }, -- facing the east road
	{ X = 360, Y = 40, Z = 28, Side = 1 }, -- at the east foot (its back cut into the foot)
	{ X = 110, Y = 24, Z = -360, Side = 1 }, -- east of the main road, low
	{ X = -53, Y = 24, Z = -400, Side = -1 }, -- west of the main road, low
	{ X = -60, Y = 16, Z = -700, Side = -1 }, -- west of the main road, at the low end
	{ X = -23, Y = 56, Z = 360, Side = -1 }, -- west of the main road, by the pond
}

-- The Scrapyard (Main) on the floor by the main road: its open front's middle, facing +X
-- (Facing = 1) onto the road; the yard runs 51.5 back and 60.5 each way along Z.
HillLayout.SCRAPYARD = { X = 12, Y = 32, Z = -192, Facing = 1 }

---------------------------------------------------------------------------
-- The natural ground (before roads and pads flatten it)
---------------------------------------------------------------------------
local function Lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

-- Valley floor height at z.
function HillLayout.FloorAt(z: number): number
	local y = HillLayout.FLOOR_BASE
	for _, c in HillLayout.FLOOR_RAMPS do
		y += HillLayout.RAMP_RISE * math.clamp((z - c + HillLayout.CELL / 2) / HillLayout.CELL, 0, 1)
	end
	return y
end

-- Crest height of a range ("East" or "West") at z.
function HillLayout.CrestAt(side: string, z: number): number
	local points = HillLayout.CRESTS[side]
	if z <= points[1][1] then
		return points[1][2]
	end
	for i = 2, #points do
		local a, b = points[i - 1], points[i]
		if z <= b[1] then
			return Lerp(a[2], b[2], (z - a[1]) / (b[1] - a[1]))
		end
	end
	return points[#points][2]
end

-- Is (x, z) in the river channel or its pond?
function HillLayout.InRiver(x: number, z: number): boolean
	local r, p = HillLayout.RIVER, HillLayout.POND
	return (x >= r.X0 and x < r.X1 and z >= r.Z0 and z < r.Z1) or (x >= p.X0 and x < p.X1 and z >= p.Z0 and z < p.Z1)
end

-- Height of the mountain range at |x| = ax over a floor f with crest c.
function HillLayout.RangeAt(ax: number, f: number, c: number): number
	local L = HillLayout
	local footTop = L.FOOT + L.FOOT_RUN
	if ax <= L.FOOT then
		return f
	elseif ax <= footTop then
		return f + L.FOOT_RISE * (ax - L.FOOT) / L.FOOT_RUN
	elseif ax <= L.CREST_X then
		return Lerp(f + L.FOOT_RISE, c, (ax - footTop) / (L.CREST_X - footTop))
	elseif ax <= L.BACK_X then
		return Lerp(c, c - L.BACK_DROP, (ax - L.CREST_X) / (L.BACK_X - L.CREST_X))
	end
	return c - L.BACK_DROP
end

-- The natural ground height at (x, z): floor, ranges, end walls, spur; the river bed in the river.
function HillLayout.Natural(x: number, z: number): number
	local L = HillLayout
	local f = L.FloorAt(z)
	if L.InRiver(x, z) then
		return f - L.RIVER_DEPTH
	end
	local g = L.RangeAt(math.abs(x), f, L.CrestAt(if x > 0 then "East" else "West", z))
	local over = math.abs(z) - L.EXTENT
	if over > 0 then
		g = math.max(g, f + math.min(L.END_RISE, over * L.END_GRADE))
	end
	local s = L.SPUR
	if x >= s.TIP_X and x < s.X1 then
		-- The top's height at x over a floor fl (the tip ramps up from the floor).
		local function Top(fl: number): number
			return if x < s.X0 then Lerp(fl, s.TOP, (x - s.TIP_X) / (s.X0 - s.TIP_X)) else s.TOP
		end
		if z >= s.Z0 and z < s.Z1 then
			g = math.max(g, Top(f))
		elseif x < s.NOTCH_X0 or x >= s.NOTCH_X1 then
			local face = if z < s.Z0 then s.Z0 else s.Z1
			g = math.max(g, Top(L.FloorAt(face)) - math.abs(z - face) * s.SLOPE)
		end
	end
	return g
end

-- A garage spot's footprint box (x0, x1, z0, z1) and its driveway's z.
function HillLayout.GarageBox(spot): (number, number, number, number, number)
	local F = HillLayout.GARAGE_FOOTPRINT
	local x0, x1 = spot.X - spot.Side * F.Front, spot.X + spot.Side * F.Back
	local z0, z1 = spot.Z - spot.Side * F.Bay, spot.Z + spot.Side * F.Far
	return math.min(x0, x1), math.max(x0, x1), math.min(z0, z1), math.max(z0, z1), spot.Z - spot.Side * F.Drive
end

return HillLayout
