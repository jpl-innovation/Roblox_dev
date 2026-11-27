-- The hillside Loot & Run map: shared constants and the marker contract between the scripts
-- that build the hill (HillMap, Main) and the scripts that use it (Truck, Loot, Cars, HillRides).
-- Built 2026-11-27 from the plan's "The map", "The delivery truck" and "How the hill is built".
--
-- Grid (matches Raea's round 4 road kit): cells are CELL x CELL studs, heights come in STEP
-- studs, every road is ROAD_WIDTH wide (24 drivable + 2-stud barriers). The hill body is Roblox
-- Terrain (grass, rock, river water); roads, terraces and buildings are parts or Raea's tiles.
--
-- MARKER CONTRACT. Everything lives under workspace.NightThiefWorld. Markers are anchored,
-- invisible parts with CanCollide/CanQuery/CanTouch off, as in Main.server.luau.
--   Town.Spawns                 kept at the same path as the flat town, so Loot needs no change:
--                                 CrateSpot, HeapSpot, WreckSpot, DropZone (each part's Position).
--                                 Attribute Height = "Summit" | "Middle" | "Valley" on each spot
--                                 (rarer loot up the hill; Loot reads it).
--   Hill.Routes.Route1..4       the truck's four ways down, in this order: Switchbacks, Quarry,
--                                 Forest, RailCutting. Each is a Folder of parts P1..PN in order,
--                                 about 8 studs apart, on the road centreline at road-surface height,
--                                 each facing the direction of travel. P1 is at the summit depot
--                                 (Hill.Depot.TruckStart), PN at the valley end (Hill.Depot.TruckEnd).
--                                 Point attributes: Slow = true on hairpins, the bridge and the
--                                 tunnel climb (the truck slows there); Bridge = true on the bridge.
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
-- Terrace barriers are solid parts; runaway carts and cars must not get through them.
local HillLayout = {}

HillLayout.CELL = 64
HillLayout.STEP = 8
HillLayout.ROAD_WIDTH = 28
HillLayout.ROUTE_NAMES = { "Switchbacks", "Quarry", "Forest", "RailCutting" }
HillLayout.HEIGHTS = { "Summit", "Middle", "Valley" }

-- The hill as built by HillMap (added 2026-11-27). Uphill is +X. The play area is x, z in
-- [-EXTENT, EXTENT]; Terrain rims stand outside it. The hill is six flat shelves running the
-- full length in Z, each a whole number of CELLs wide, separated by vertical Terrain walls.
-- Road centrelines and corners sit on cell centres (64k + 32); road tops are ROAD_LIFT above
-- the ground they are laid on. Height is the Town.Spawns attribute for loot on that shelf.
HillLayout.EXTENT = 768
HillLayout.ROAD_LIFT = 0.2
HillLayout.SHELVES = {
	{ Name = "Valley", X0 = -768, X1 = -320, Top = 16, Height = "Valley" }, -- river, Scrapyard, highway
	{ Name = "LowTown", X0 = -320, X1 = -128, Top = 48, Height = "Valley" },
	{ Name = "TerraceA", X0 = -128, X1 = 64, Top = 80, Height = "Middle" }, -- garages 1-4
	{ Name = "TerraceB", X0 = 64, X1 = 256, Top = 112, Height = "Middle" }, -- garages 5-8
	{ Name = "UpperSlopes", X0 = 256, X1 = 448, Top = 144, Height = "Summit" },
	{ Name = "Summit", X0 = 448, X1 = 768, Top = 160, Height = "Summit" }, -- depot, windmill, mast
}
-- Garages 1-4 stand on SHELVES[GARAGE_SHELVES[1]], 5-8 on SHELVES[GARAGE_SHELVES[2]], all with
-- Side = 1 (open front facing -X, downhill). Garage Origin = (X0 + GARAGE_DEPTH, Top, GARAGE_Z[n]);
-- the terrace street runs along Z at X0 + GARAGE_STREET.
HillLayout.GARAGE_SHELVES = { 3, 4 }
-- 88 apart: each garage's footprint along Z is zc - 56 (the Lot's crusher, beside the LotArea on
-- the -Z side) to zc + 24 (the 64-long GarageDecade model), so neighbours keep an 8-stud gap.
HillLayout.GARAGE_Z = { -120, -32, 56, 144 }
HillLayout.GARAGE_STREET = 32
HillLayout.GARAGE_DEPTH = 77
-- The Scrapyard (Main) on the river bank: its open front's middle, facing +X onto the river
-- road; the yard runs 50 back to x = -690, z -60..60.
HillLayout.SCRAPYARD_FRONT = Vector3.new(-640, 16, 0)

return HillLayout
