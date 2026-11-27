-- Loot & Run "Tow & Strip" world.
-- Live servers get the valley map: HillMap builds the valley, its roads, props and markers,
-- and each garage's pad and driveway (HillLayout has the grid, the ground shape and the marker
-- contract); this script puts the 8 garages on HillLayout.GARAGE_SPOTS (scattered round the
-- valley, each facing its road along X: Side = 1 opens toward -X, -1 toward +X; which garage
-- gets which spot is shuffled once per server), the Scrapyard by the main road
-- (HillLayout.SCRAPYARD), registers each garage with Garages and sends players home to theirs. Garage state, bolting and income
-- live in Garages; money and saving in PlayerData. Everything is decided here on the server.
-- Each garage has an Apron: the paved area between its bay and the street (no ramming there).
--
-- Test track (Config.Hill.Map == "TestTrack", only ever built in Studio): the old flat world
-- below, for tuning driving, ramming and towing. Never built on a live server.
-- Test track layout (studs, ground at y = 0):
--   Garage street: road along Z at x = 0, z = -RoadLength/2 .. RoadLength/2 (-200 .. 200).
--     Garages at x = +-45, rows at z = -120, -40, 40, 120 (Origin = workshop floor centre).
--     Each shell is the 30 x 30 workshop plus a BAY_WIDTH bay at the -Z end (x > 0 garages) or
--     the +Z end (x < 0), so in CarSpawn space the workshop is always at local -X and open
--     ground beside the bay at local +X.
--     Lot pad behind each garage, |x| = 61 .. 95.
--   Scrapyard: yard x = -60 .. 60, z = -250 .. -200; building at its back, facing the street.
--   Town: x = -285 .. 285, z = 200 .. 770 (ring road outer edges), grass verge 40 beyond.
--     North-south roads at x = -270, -135, 0, 135, 270; east-west at z = 215, 485, 755.
--     Blocks (105 x 240) between them: south row Buildings, Buildings, Park + car park, Buildings;
--     north row Junkyard (north-west corner), Buildings + plaza, Buildings, Buildings + empty lot.
--     Jump ramps on the cross avenue (x = -202, z = 478) and the main avenue (x = 7, z = 620).
--
-- Named parts other scripts look up (all under workspace.NightThiefWorld):
--   Garage<i>.CarSpawn    bay floor, LookVector out to the street (the Cars.Spawn point)
--   Garage<i>.LotArea     54 x 32 behind the garage: local X = 6 spaces of 9, local Z = 2 rows
--                         of 16; LookVector toward the garage
--   Garage<i>.PitArea     10 x 6 on the workshop floor, clear of the lift; LookVector to the street
--   Garage<i>.BenchTop    workbench (Scraps); on the model's Bench marker when the model loaded
--   Garage<i>.<Config.GarageArt.ModelName>  the artist's GarageDecade<N> (Lot swaps it per decade);
--                         markers CarSpawn, LiftTop, Shelf1-8, Bench, Pit1-7, Lot1-12, Sign
--   Garage<i>.StationShelf / StationBench / StationLift / StationScrapChute / StationPit and
--                         Config.GarageArt.SignName / DressName: round 4 art on the decade model's
--                         Root (only when it loaded), visual only
--   Scrapyard.ScrapyardCounter  (inside the artist's Scrapyard model when it loaded)
--   Town.Spawns: CrateSpot, HeapSpot, WreckSpot (LookVector along the parking spot, Size is the
--                spot), DropZone (Size is the clear area)
-- Every marker is anchored, invisible and not collidable, queryable or touchable. Its Position
-- is on the surface it marks (y = top of that floor), Size.Y = 0.2.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local HillLayout = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("HillLayout"))
require(script.Parent.AssetLoader) -- waits for the uploaded models
local Assets = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Assets"))
local PlayerData = require(script.Parent.PlayerData)
local Garages = require(script.Parent.Garages)
local HillMap = require(script.Parent.HillMap)

local TEST_TRACK = Config.Hill.Map == "TestTrack" and RunService:IsStudio()
if Config.Hill.Map == "TestTrack" and not TEST_TRACK then
	warn("[NightThief] Config.Hill.Map is TestTrack, which is Studio only: building the hill")
end

-- Surfaces. Every step a car crosses stays at 0.25 studs or less (Cars hovers 0.4 up).
local ROAD_TOP = 0.2 -- every road and parking pad
local WALK_TOP = 0.45 -- sidewalks, kerbs and the town blocks
local INSET_TOP = 0.55 -- park grass, plaza tiles, lots and the junkyard inside a block
local FLOOR_TOP = 0.4 -- garage floors, driveways and Lot pads

local ROAD_WIDTH = 30
local BAY_WIDTH = 16 -- drive-in bay beside each workshop; a car chassis is 6.8 x 13
local CAR_SPAWN_DEPTH = -1 -- garage depth of the car's centre in the bay (-15 is the open front)
local LOT_WIDTH = 6 * 9 -- 6 spaces of 9 studs along the street...
local LOT_DEPTH = 2 * 16 -- ...in 2 rows of 16
local PIT_SIZE = Vector3.new(10, 0.2, 6)

local TOWN_ROADS_X = { -270, -135, 0, 135, 270 } -- north-south; 0 continues the garage street
local TOWN_BLOCK_KINDS = {
	{ "Buildings", "Buildings", "Park", "Buildings" }, -- south row, west to east
	{ "Junkyard", "Plaza", "Buildings", "EmptyLot" }, -- north row
}
local VERGE = 40 -- grass beyond the ring road
local RAMP_SIZE = Vector3.new(12, 5, 22) -- width, lip height, length: about 13 degrees
local BUILDING_COLORS = { "Blue", "Purple", "Pink", "Orange", "Cyan", "Yellow", "Red", "Green" }

local SPOT_SIZE = Vector3.new(2, 0.2, 2)
local WRECK_SIZE = Vector3.new(10, 0.2, 18)
local DROP_SIZE = Vector3.new(40, 0.2, 40)
local SPAWN_MINIMUMS = { CrateSpot = 30, HeapSpot = 15, WreckSpot = 10, DropZone = 6 }

local world = Instance.new("Folder")
world.Name = "NightThiefWorld"
world.Parent = workspace

local palette = Config.Palette

local function newFolder(name, parent)
	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = parent
	return folder
end

local function makePart(props, className)
	local part = Instance.new(className or "Part")
	part.Anchored = true
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	for key, value in pairs(props) do
		part[key] = value
	end
	return part
end

-- Small decorative part: nothing collides with it and it casts no shadow.
local function deco(props)
	props.CanCollide = false
	props.CastShadow = false
	return makePart(props)
end

-- Invisible marker another script finds by name.
local function marker(name, cframe, size, parent)
	return makePart({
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

-- Axis-aligned block from x1..x2, z1..z2 with its top at top.
local function slab(name, x1, x2, z1, z2, top, thickness, color, parent)
	return makePart({
		Name = name,
		Size = Vector3.new(x2 - x1, thickness, z2 - z1),
		Position = Vector3.new((x1 + x2) / 2, top - thickness / 2, (z1 + z2) / 2),
		Color = color,
		Parent = parent,
	})
end

-- A cylinder's axis is its X axis; UPRIGHT stands it up. Always give cylinders
-- Size.Y == Size.Z and balls a uniform Size.
local UPRIGHT = CFrame.Angles(0, 0, math.pi / 2)

local function makeCylinder(name, size, cframe, parent, color)
	return makePart({
		Name = name,
		Shape = Enum.PartType.Cylinder,
		Size = size,
		CFrame = cframe,
		Color = color,
		CanCollide = false,
		Parent = parent,
	})
end

-- Runs a purely decorative builder; a mistake in it is reported but cannot stop
-- garages, markers or players from loading.
local function buildSafely(name, builder)
	local ok, err = pcall(builder)
	if not ok then
		warn(string.format("[NightThief] %s failed to build: %s", name, tostring(err)))
	end
end

-- Recolours the parts an asset model marks as its main colour.
local function tint(model, color, material)
	for _, part in ipairs(model:GetDescendants()) do
		if part.Name == "Tint" and part:IsA("BasePart") then
			part.Color = color
			part.Material = material or part.Material
		end
	end
end

-- An asset model placed with its base centre at cframe, or nil when the asset is missing.
-- solid keeps the asset's colliders; otherwise nothing collides with it and it casts no shadow.
local function placeProp(name, cframe, parent, solid)
	local model = Assets.Place(name, cframe, nil)
	if model then
		for _, part in ipairs(model:GetDescendants()) do
			if part:IsA("BasePart") then
				part.Anchored = true
				if not solid then
					part.CanCollide = false
					part.CastShadow = false
				end
			end
		end
		model.Parent = parent
	end
	return model
end

---------------------------------------------------------------------------
-- Props shared by the street and the town (asset first, blocks when it is missing)
---------------------------------------------------------------------------
local function makeTree(position, scale, leafColor, parent)
	makePart({
		Name = "Trunk",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(5 * scale, 1.4 * scale, 1.4 * scale),
		CFrame = CFrame.new(position + Vector3.new(0, 2.5 * scale, 0)) * UPRIGHT,
		Color = palette.Dark,
		Parent = parent,
	})
	makePart({
		Name = "Leaves",
		Shape = Enum.PartType.Ball,
		Size = Vector3.one * 7 * scale,
		Position = position + Vector3.new(0, 6.5 * scale, 0),
		Color = leafColor,
		CanCollide = false,
		Parent = parent,
	})
	makePart({
		Name = "Leaves",
		Shape = Enum.PartType.Ball,
		Size = Vector3.one * 4.5 * scale,
		Position = position + Vector3.new(1.2 * scale, 9.4 * scale, 0.6 * scale),
		Color = leafColor,
		CanCollide = false,
		Parent = parent,
	})
end

local function tree(position, index, parent)
	if not placeProp("Tree" .. (index % 2 + 1), CFrame.new(position) * CFrame.Angles(0, index, 0), parent, true) then
		makeTree(position, 1.2, (index % 3 == 0) and palette.Pink or palette.Green, parent)
	end
end

-- Street lamp at the sidewalk edge, its head reaching out along facing (over the road).
local function lamp(position, facing, parent)
	local cf = CFrame.lookAt(position, position + facing)
	local post = placeProp("LampPost", cf, parent, true)
	if post then
		for _, part in ipairs(post:GetDescendants()) do
			if part:IsA("BasePart") then
				part.CastShadow = false
			end
		end
		return
	end
	makePart({
		Name = "LampPole",
		CastShadow = false,
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(11, 0.6, 0.6),
		CFrame = cf * CFrame.new(0, 5.5, 0) * UPRIGHT,
		Color = palette.Dark,
		Parent = parent,
	})
	deco({ Name = "LampArm", Size = Vector3.new(0.4, 0.4, 3.4), CFrame = cf * CFrame.new(0, 11, -1.5), Color = palette.Dark, Parent = parent })
	deco({
		Name = "LampHead",
		Size = Vector3.new(1.2, 0.5, 1.8),
		CFrame = cf * CFrame.new(0, 10.8, -3),
		Color = palette.White,
		Material = Enum.Material.Neon,
		Parent = parent,
	})
end

local function cone(position, parent)
	if not placeProp("Cone", CFrame.new(position), parent, false) then
		deco({
			Name = "Cone",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(1.8, 1.1, 1.1),
			CFrame = CFrame.new(position + Vector3.new(0, 0.9, 0)) * UPRIGHT,
			Color = palette.Orange,
			Parent = parent,
		})
	end
end

-- An old car shell for the junkyard and the Scrapyard. Solid.
local function junkCar(x, y, z, turn, color, parent)
	local cf = CFrame.new(x, y, z) * CFrame.Angles(0, turn, 0)
	makePart({ Name = "JunkCar", Size = Vector3.new(7, 3, 13), CFrame = cf * CFrame.new(0, 1.5, 0), Color = color, Parent = parent })
	makePart({ Name = "JunkCab", Size = Vector3.new(6, 2.4, 6), CFrame = cf * CFrame.new(0, 4.2, 1), Color = palette.Dark, Parent = parent })
end

---------------------------------------------------------------------------
-- Test track ground and garage street; the Scrapyard (both maps)
---------------------------------------------------------------------------
local STREET_HALF = Config.RoadLength / 2
local TOWN_SOUTH = STREET_HALF + ROAD_WIDTH / 2 -- the town's south ring road meets the street end
local TOWN_ROADS_Z = { TOWN_SOUTH, TOWN_SOUTH + 270, TOWN_SOUTH + 540 } -- east-west
local RING_OUTER_X = TOWN_ROADS_X[#TOWN_ROADS_X] + ROAD_WIDTH / 2
local RING_OUTER_Z = TOWN_ROADS_Z[#TOWN_ROADS_Z] + ROAD_WIDTH / 2
local YARD_DEPTH = 50 -- Scrapyard yard south of the street end
local SCRAPYARD_ART_FLOOR = 0.3 -- the artist's Scrapyard floor collider top above its Root
local SCRAPYARD_REPLACED = { Floor = true, BackWall = true, SideWall = true, Roof = true, ScrapyardCounter = true, Sign = true }

local function garageRowZ(row)
	return -STREET_HALF + row * Config.RoadLength / 5
end

local function buildTestStreet()
	-- Top sits at y = 0.05 so it does not z-fight a default Baseplate at y = 0.
	slab("Ground", -RING_OUTER_X - VERGE, RING_OUTER_X + VERGE, -STREET_HALF - YARD_DEPTH - 10, RING_OUTER_Z + VERGE, 0.05, 1, palette.Ground, world)

	local road = newFolder("Road", world)

	makePart({
		Name = "Road",
		Size = Vector3.new(ROAD_WIDTH, ROAD_TOP, Config.RoadLength),
		Position = Vector3.new(0, ROAD_TOP / 2, 0),
		Color = palette.Road,
		Parent = road,
	})

	-- Flat paint on the road. Layer 1 sits on top of layer 0 so overlaps do not flicker.
	local function paint(name, sizeX, sizeZ, x, z, color, layer)
		return deco({
			Name = name,
			Size = Vector3.new(sizeX, 0.1, sizeZ),
			Position = Vector3.new(x, 0.25 + layer * 0.05, z),
			Color = color,
			Parent = road,
		})
	end

	-- Kerbs with red-white rumble strips, then a raised sidewalk on each side.
	local RUMBLE_PERIOD = 12 -- studs: half red, half white
	for _, sx in ipairs({ -1, 1 }) do
		makePart({
			Name = "Kerb",
			Size = Vector3.new(1.5, 0.4, Config.RoadLength),
			Position = Vector3.new(sx * 15.75, 0.25, 0),
			Color = palette.White,
			Parent = road,
		})
		makePart({
			Name = "Sidewalk",
			Size = Vector3.new(5.5, 0.4, Config.RoadLength),
			Position = Vector3.new(sx * 19.25, 0.25, 0),
			Color = palette.Floor,
			Parent = road,
		})
		paint("EdgeLine", 0.6, Config.RoadLength, sx * 13.6, 0, palette.White, 0)
	end

	buildSafely("Road dressing", function()
		for _, sx in ipairs({ -1, 1 }) do
			for k = 0, math.floor(Config.RoadLength / RUMBLE_PERIOD) - 1 do
				deco({
					Name = "Rumble",
					Size = Vector3.new(1.6, 0.44, RUMBLE_PERIOD / 2),
					Position = Vector3.new(sx * 15.75, 0.27, -STREET_HALF + (k + 0.25) * RUMBLE_PERIOD),
					Color = palette.Red,
					Parent = road,
				})
			end
		end

		-- Zebra crossing in front of each pair of garages, a street lamp between the rows.
		for row = 1, 4 do
			for k = -3, 3 do
				paint("Zebra", 2, 8, k * 4, garageRowZ(row), palette.White, 0)
			end
			for _, sx in ipairs({ -1, 1 }) do
				lamp(Vector3.new(sx * 21, WALK_TOP, garageRowZ(row) + Config.RoadLength / 10), Vector3.new(-sx, 0, 0), road)
			end
		end
	end)

	buildSafely("Scenery", function()
		local scenery = newFolder("Scenery", world)
		local rng = Random.new(1234) -- fixed seed: the same scenery on every server

		local function makeBush(position, scale)
			deco({
				Name = "Bush",
				Shape = Enum.PartType.Ball,
				Size = Vector3.one * 4 * scale,
				Position = position + Vector3.new(0, 1.2 * scale, 0),
				Color = palette.Green,
				Parent = scenery,
			})
			deco({
				Name = "Bush",
				Shape = Enum.PartType.Ball,
				Size = Vector3.one * 3 * scale,
				Position = position + Vector3.new(1.8 * scale, 0.9 * scale, 0.8 * scale),
				Color = palette.Green,
				Parent = scenery,
			})
		end

		-- Two bands of trees and bushes outside the Lots (Lots end at x = +-95).
		local TREE_ROWS = 14
		local spread = STREET_HALF - 10
		for _, sx in ipairs({ -1, 1 }) do
			for k = 0, TREE_ROWS - 1 do
				local z = -spread + k * (2 * spread / (TREE_ROWS - 1)) + rng:NextNumber(-8, 8)
				local position = Vector3.new(sx * rng:NextNumber(105, 130), 0, z)
				if k % 2 == 0 then
					tree(position, k, scenery)
				else
					makeBush(position, rng:NextNumber(0.9, 1.3))
				end
			end
		end
	end)
end

-- Scrapyard: a paved yard YARD_DEPTH deep, the building at its back facing out of the yard.
-- front: the middle of the yard's open front at ground height, LookVector out of the yard.
-- In front's space: X across the yard (-60..60), d = depth into the yard (+Z, 0..50).
-- Built outside buildSafely: ScrapyardCounter is looked up by name.
local function buildScrapyard(front)
	local folder = newFolder("Scrapyard", world)
	local function yard(name, x1, x2, d1, d2, top, thickness, color)
		return makePart({
			Name = name,
			Size = Vector3.new(x2 - x1, thickness, d2 - d1),
			CFrame = front * CFrame.new((x1 + x2) / 2, top - thickness / 2, (d1 + d2) / 2),
			Color = color,
			Parent = folder,
		})
	end
	yard("Yard", -60, 60, 0, YARD_DEPTH, ROAD_TOP, ROAD_TOP, palette.Road)
	yard("Floor", -25, 25, 28, 50, FLOOR_TOP, FLOOR_TOP, palette.Floor)
	yard("BackWall", -25, 25, 48.5, 50, FLOOR_TOP + 14, 14, palette.Orange)
	yard("SideWall", -25, -23.5, 28, 50, FLOOR_TOP + 14, 14, palette.Orange)
	yard("SideWall", 23.5, 25, 28, 50, FLOOR_TOP + 14, 14, palette.Orange)
	yard("Roof", -26, 26, 27, 51, FLOOR_TOP + 15, 1, palette.White)
	yard("ScrapyardCounter", -9, 9, 29.5, 32, FLOOR_TOP + 3.5, 3.5, palette.Yellow)
	for _, sx in ipairs({ -1, 1 }) do
		yard("Fence", sx * 60 - 0.5, sx * 60 + 0.5, 0, 51, ROAD_TOP + 5, 5, palette.Dark)
	end
	yard("Fence", -60.5, 60.5, 50.5, 51.5, ROAD_TOP + 5, 5, palette.Dark)

	local sign = makePart({
		Name = "Sign",
		Size = Vector3.new(30, 4, 0.6),
		CFrame = front * CFrame.new(0, FLOOR_TOP + 12, 26.6),
		Color = palette.Orange,
		CanCollide = false,
		Parent = folder,
	})
	local surface = Instance.new("SurfaceGui")
	surface.Face = Enum.NormalId.Front -- out of the yard
	surface.PixelsPerStud = 20
	surface.Parent = sign
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Config.Ui.Font
	label.Text = "SCRAPYARD"
	label.TextColor3 = Config.Ui.TextColor
	label.TextScaled = true
	label.Parent = surface
	local stroke = Instance.new("UIStroke")
	stroke.Color = Config.Ui.StrokeColor
	stroke.Thickness = Config.Ui.StrokeThickness
	stroke.Parent = label

	-- The artist's Scrapyard (51 x 22, open to the road) replaces the block building at the back
	-- (d = 28..50), its floor top level with FLOOR_TOP. It brings its own ScrapyardCounter marker
	-- (Loot finds the first one in the world), so the block counter goes with the building.
	local building = placeProp("Scrapyard", front * CFrame.new(0, FLOOR_TOP - SCRAPYARD_ART_FLOOR, 39), folder, true)
	if building then
		for _, child in ipairs(folder:GetChildren()) do
			if SCRAPYARD_REPLACED[child.Name] then
				child:Destroy()
			end
		end
		Garages.Light(building, "YardLamp_On", true) -- under its roof, always on
		local spot = building:FindFirstChild("CrusherSpot")
		if spot and spot:IsA("BasePart") then
			placeProp("Crusher", spot.CFrame, folder, true) -- dressing: crushing happens on the Lots
		end
	end

	buildSafely("Scrapyard junk", function()
		for _, car in ipairs({ { -45, 0, 0.3, palette.Blue }, { 45, 0, -0.4, palette.Red }, { 45, 3, 0.2, palette.Green } }) do
			local at = front * Vector3.new(car[1], ROAD_TOP + car[2], 38)
			junkCar(at.X, at.Y, at.Z, car[3], car[4], folder)
		end
	end)
end

buildSafely("Clouds", function()
	local clouds = workspace.Terrain:FindFirstChildOfClass("Clouds") or Instance.new("Clouds")
	clouds.Cover = 0.5
	clouds.Density = 0.2
	clouds.Color = palette.White
	clouds.Parent = workspace.Terrain
end)

---------------------------------------------------------------------------
-- The map: the hill on every live server, the flat test track only in Studio when asked
---------------------------------------------------------------------------
local buildingCount = 0
-- A building on a block, its front (doors) facing the road along facing.
local function townBuilding(center, facing, parent)
	buildingCount += 1
	local i = buildingCount
	local cf = CFrame.lookAt(center, center + facing)
	if placeProp("Building" .. ((i - 1) % 4 + 1), cf, parent, true) then
		return
	end
	local height = 20 + (i * 7) % 26
	local color = palette[BUILDING_COLORS[(i - 1) % #BUILDING_COLORS + 1]]
	makePart({ Name = "Building", Size = Vector3.new(24, height, 20), CFrame = cf * CFrame.new(0, height / 2, 0), Color = color, Parent = parent })
	makePart({ Name = "RoofTrim", Size = Vector3.new(25, 1.2, 21), CFrame = cf * CFrame.new(0, height + 0.6, 0), Color = palette.White, Parent = parent })
	deco({ Name = "Windows", Size = Vector3.new(20, 3, 0.4), CFrame = cf * CFrame.new(0, height * 0.6, -10.1), Color = palette.White, Parent = parent })
	deco({ Name = "Door", Size = Vector3.new(5, 7, 0.4), CFrame = cf * CFrame.new(0, 3.5, -10.1), Color = palette.Dark, Parent = parent })
end

local hillSpawnCounts = nil
if TEST_TRACK then
	buildTestStreet()
	buildScrapyard(CFrame.lookAt(Vector3.new(0, 0, -STREET_HALF), Vector3.new(0, 0, -STREET_HALF + 1)))
else
	hillSpawnCounts = HillMap.Build(world, { Tree = tree, Building = townBuilding })
	local yard = HillLayout.SCRAPYARD
	local front = Vector3.new(yard.X, yard.Y, yard.Z)
	buildScrapyard(CFrame.lookAt(front, front + Vector3.new(yard.Facing, 0, 0)))
end

---------------------------------------------------------------------------
-- Garages
---------------------------------------------------------------------------
local SLOT_OFFSETS = {
	Engine = Vector3.new(0, 1.25, -4),
	Turbo = Vector3.new(0, 1.25, -1.5),
	Armour = Vector3.new(0, 1.25, 1.5),
	FuelTank = Vector3.new(0, 1.25, 4.5),
	Tyres = Vector3.new(-4, 0, 4),
	Suspension = Vector3.new(4, 0, 4),
	BodyKit = Vector3.new(4, 0, -4),
	Headlights = Vector3.new(-4, 0, -4),
}
-- Block shell parts a GarageDecade model replaces (its colliders cover floor, Lot pad and walls).
local REPLACED_BY_MODEL = {
	Floor = true, Threshold = true, BackWall = true, SideWall = true, DoorPillar = true, RoofRail = true,
	DoorHeader = true, Awning = true, AwningTrim = true, BayLine = true, LotPad = true,
	ShelfSide = true, ShelfBoard = true, BenchLeg = true, Toolbox = true, ToolboxHandle = true,
}
local WALL_THICKNESS = 1.5
local SIDE_WALL_HEIGHT = 6 -- low enough for the camera to see in from the road
local BACK_WALL_HEIGHT = 12 -- also the height of the door frame and roof rails

-- Which valley spot each garage gets: shuffled once per server, so the first player's garage
-- (Garages.Claim hands them out in index order) is anywhere in the valley.
local spotOrder = {}
for i = 1, #HillLayout.GARAGE_SPOTS do
	spotOrder[i] = i
end
do
	local rng = Random.new()
	for i = #spotOrder, 2, -1 do
		local j = rng:NextInteger(1, i)
		spotOrder[i], spotOrder[j] = spotOrder[j], spotOrder[i]
	end
end

-- Garage <index>'s workshop floor centre and side (1: the street is at -X, -1: at +X).
local function garageSpot(index)
	if TEST_TRACK then
		local side = (index % 2 == 1) and -1 or 1
		return Vector3.new(side * 45, 0, garageRowZ(math.ceil(index / 2))), side
	end
	local spot = HillLayout.GARAGE_SPOTS[spotOrder[index]]
	return Vector3.new(spot.X, spot.Y, spot.Z), spot.Side
end
-- Apron depth: from the street edge to the open front (d = -15). On the test track the
-- sidewalk takes the first 8 studs, so the apron starts behind it, where the old driveway was.
local APRON_FROM = TEST_TRACK and -23 or -31
local APRON_PAST_BAY = 9 -- the apron reaches past the bay wall, where Loot parks a delivered wreck

for index = 1, 8 do
	local origin, side = garageSpot(index)
	local wallColor = palette[Config.GarageColors[index]]
	-- Everything facing out of the garage, toward the street.
	local toStreet = Vector3.new(-side, 0, 0)

	local folder = newFolder("Garage" .. index, world)

	-- The block shell below is the fallback; when GarageDecade1 loads it replaces most of it (end of this loop).
	-- The garage shell is placed by depth d: -15 is the open road side, +15 the back
	-- wall. Garages on the left of the road are mirrored. The car is not mirrored.
	-- Along the street the workshop is z = -15..15 and the drive-in bay the next BAY_WIDTH
	-- studs on the baySign side.
	local function shell(name, size, d, y, z, color, detail)
		return makePart({
			Name = name,
			Size = size,
			Position = origin + Vector3.new(side * d, y, z),
			Color = color,
			CanCollide = not detail,
			CastShadow = not detail,
			Parent = folder,
		})
	end
	local wallInset = 15 - WALL_THICKNESS / 2
	local roofY = FLOOR_TOP + BACK_WALL_HEIGHT
	local shellLength = 30 + BAY_WIDTH
	local baySign = -side -- the bay is on the right of the workshop, facing out to the street
	local shellZ = baySign * BAY_WIDTH / 2 -- centre of the shell along the street
	local bayZ = baySign * (15 + BAY_WIDTH / 2)

	shell("Floor", Vector3.new(30, FLOOR_TOP, shellLength), 0, FLOOR_TOP / 2, shellZ, palette.Floor)
	shell("Threshold", Vector3.new(1.2, 0.1, shellLength - 3), -14.2, 0.45, shellZ, palette.Yellow, true)
	shell("BackWall", Vector3.new(WALL_THICKNESS, BACK_WALL_HEIGHT, shellLength), wallInset, FLOOR_TOP + BACK_WALL_HEIGHT / 2, shellZ, wallColor)
	for _, wallZ in ipairs({ -baySign * wallInset, baySign * (15 + BAY_WIDTH - WALL_THICKNESS / 2) }) do
		shell("SideWall", Vector3.new(30 - WALL_THICKNESS, SIDE_WALL_HEIGHT, WALL_THICKNESS), -WALL_THICKNESS / 2, FLOOR_TOP + SIDE_WALL_HEIGHT / 2, wallZ, wallColor)
		-- Slightly fatter and taller than the wall so no faces line up and flicker.
		shell("DoorPillar", Vector3.new(WALL_THICKNESS + 0.2, BACK_WALL_HEIGHT + 0.2, WALL_THICKNESS + 0.2), -wallInset, 0.5 + BACK_WALL_HEIGHT / 2, wallZ, palette.White)
		shell("RoofRail", Vector3.new(29.6, 1, WALL_THICKNESS), 0, roofY - 0.5, wallZ, palette.White)
	end
	-- Open front: a header beam and the owner-colour sign over the workshop.
	shell("DoorHeader", Vector3.new(WALL_THICKNESS, 2, shellLength), -wallInset, roofY - 1, shellZ, palette.White)
	local ownerSign = makePart({
		Name = "Sign",
		Size = Vector3.new(0.4, 2.8, 14),
		Position = origin + Vector3.new(side * -15.2, roofY - 1, 0),
		Color = wallColor,
		Material = Enum.Material.Neon,
		CanCollide = false,
		CastShadow = false,
		Parent = folder,
	})
	-- Awning over the back third only, so the camera and the label stay clear.
	shell("Awning", Vector3.new(10, 0.8, shellLength + 1), 10, roofY + 0.4, shellZ, wallColor)
	shell("AwningTrim", Vector3.new(0.8, 1, shellLength + 1.2), 5, roofY + 0.4, shellZ, palette.White, true)

	-- Drive-in bay: a yellow line marks it off from the workshop.
	shell("BayLine", Vector3.new(26, 0.1, 0.6), -2, FLOOR_TOP + 0.05, baySign * 15, palette.Yellow, true)
	-- Apron: paved from the street edge to the open front, along the workshop and bay and a
	-- little past the bay wall. No ramming on it (Loot reads it by name).
	local apronFar = baySign * (15 + BAY_WIDTH + APRON_PAST_BAY)
	shell("Apron", Vector3.new(-15 - APRON_FROM, FLOOR_TOP, 30 + BAY_WIDTH + APRON_PAST_BAY), (APRON_FROM - 15) / 2, FLOOR_TOP / 2, (apronFar - baySign * 15) / 2, palette.Floor)
	local carSpawn = origin + Vector3.new(side * CAR_SPAWN_DEPTH, FLOOR_TOP, bayZ)
	local spawnMarker = marker("CarSpawn", CFrame.lookAt(carSpawn, carSpawn + toStreet), Vector3.new(6.8, 0.2, 13), folder)

	-- Lot behind the back wall (d = 17..49), centred on the shell.
	local lotD = 15 + 2 + LOT_DEPTH / 2
	shell("LotPad", Vector3.new(LOT_DEPTH + 2, FLOOR_TOP, LOT_WIDTH + 2), lotD, FLOOR_TOP / 2, shellZ, palette.Road)
	local lot = origin + Vector3.new(side * lotD, FLOOR_TOP, shellZ)
	marker("LotArea", CFrame.lookAt(lot, lot + toStreet), Vector3.new(LOT_WIDTH, 0.2, LOT_DEPTH), folder)

	-- Pit at the front corner of the workshop away from the bay (d = -12..-6, |z| = 4..14):
	-- clear of the lift, its posts, the shelf and the bench.
	local pit = origin + Vector3.new(side * -9, FLOOR_TOP, -baySign * 9)
	marker("PitArea", CFrame.lookAt(pit, pit + toStreet), PIT_SIZE, folder)

	-- Parts shelf at the back (visual only for now).
	for _, sz in ipairs({ -12, -4 }) do
		shell("ShelfSide", Vector3.new(2.6, 7, 0.4), 12.2, 3.9, sz, palette.Dark, true)
	end
	for _, y in ipairs({ 1.2, 3.6, 6 }) do
		shell("ShelfBoard", Vector3.new(2.6, 0.3, 8), 12.2, y, -8, palette.White, true)
	end

	-- Workbench with a toolbox.
	local benchTop = shell("BenchTop", Vector3.new(3, 0.5, 6), 12, 3.15, 6, palette.Orange, true)
	for _, sz in ipairs({ 3.4, 8.6 }) do
		shell("BenchLeg", Vector3.new(2.6, 2.5, 0.4), 12, 1.65, sz, palette.Dark, true)
	end
	shell("Toolbox", Vector3.new(1.6, 1, 2.4), 12, 3.9, 5, palette.Red, true)
	shell("ToolboxHandle", Vector3.new(0.3, 0.3, 1.4), 12, 4.55, 5, palette.Dark, true)

	-- Car lift with two posts, and the car chassis on it.
	local lift = makePart({
		Name = "Lift",
		Size = Vector3.new(8, 1, 14),
		Position = origin + Vector3.new(0, 0.9, 0),
		Color = palette.Dark,
		Parent = folder,
	})
	for _, sz in ipairs({ -1, 1 }) do
		shell("LiftPost", Vector3.new(1.2, 6, 1.2), 0, 3.4, sz * 8.6, palette.Yellow)
	end
	local frame = makePart({
		Name = "CarFrame",
		Size = Vector3.new(6, 1, 12),
		Position = origin + Vector3.new(0, 1.9, 0),
		Color = palette.White,
		Parent = folder,
	})
	-- The ToyCar asset sits on the lift (both front -Z, not mirrored) and fills the lift's
	-- footprint; the frame then only carries the label.
	local toyCar = Assets.Place(
		"ToyCar",
		CFrame.new(lift.Position + Vector3.new(0, lift.Size.Y / 2, 0)),
		folder,
		Vector2.new(lift.Size.X, lift.Size.Z)
	)
	if toyCar then
		frame.Transparency = 1
		frame.CanCollide = false
		tint(toyCar, wallColor)
	else
		-- Toy car around the slot markers: bumpers, an open cabin outline (bars only, so
		-- the markers stay visible) and a rear spoiler. Front of the car is -Z (Engine).
		local function carPart(name, size, offset, color)
			return makePart({
				Name = name,
				Size = size,
				Position = frame.Position + offset,
				Color = color,
				CanCollide = false,
				CastShadow = false,
				Parent = folder,
			})
		end
		for _, sz in ipairs({ -1, 1 }) do
			carPart("Bumper", Vector3.new(5.6, 0.8, 0.8), Vector3.new(0, 0, sz * 6.4), palette.Dark)
			for _, sx in ipairs({ -1, 1 }) do
				carPart("CabinPillar", Vector3.new(0.4, 2.6, 0.4), Vector3.new(sx * 2.7, 1.8, sz * 2.6), wallColor)
			end
			carPart("CabinBar", Vector3.new(5.8, 0.4, 0.4), Vector3.new(0, 3.3, sz * 2.6), wallColor)
		end
		for _, sx in ipairs({ -1, 1 }) do
			carPart("CabinRail", Vector3.new(0.4, 0.4, 5.6), Vector3.new(sx * 2.7, 3.3, 0), wallColor)
			carPart("SpoilerPost", Vector3.new(0.4, 1.6, 0.4), Vector3.new(sx * 2, 1.3, 6), wallColor)
		end
		carPart("Spoiler", Vector3.new(5.6, 0.4, 1.4), Vector3.new(0, 2.3, 6.3), wallColor)
		-- Wheels sit on the lift at the frame corners, clear of the slot markers.
		for _, wx in ipairs({ -3.6, 3.6 }) do
			for _, wz in ipairs({ -6.2, 6.2 }) do
				makeCylinder("Wheel", Vector3.new(1.4, 2.4, 2.4), CFrame.new(frame.Position + Vector3.new(wx, 0.5, wz)), folder, palette.Dark)
			end
		end
	end

	-- Garages paints each slot's marker. On the ToyCar that is its child named after the slot
	-- (a Model's PrimaryPart or first part); a slot the car lacks gets a block marker.
	local markers = {}
	for slot, offset in pairs(SLOT_OFFSETS) do
		local child = toyCar and (toyCar:FindFirstChild("Spot" .. slot) or toyCar:FindFirstChild(slot)) -- artist names the visible mesh Spot<Slot>
		if child and child:IsA("Model") then
			child = child.PrimaryPart or child:FindFirstChildWhichIsA("BasePart", true)
		end
		markers[slot] = (child and child:IsA("BasePart")) and child
			or makePart({
				Name = slot,
				Size = Vector3.new(2, 1.5, 2),
				Position = frame.Position + offset,
				CanCollide = false,
				Parent = folder,
			})
	end

	local billboard = Instance.new("BillboardGui")
	billboard.Size = UDim2.new(0, 220, 0, 60)
	billboard.StudsOffset = Vector3.new(0, 9, 0)
	billboard.AlwaysOnTop = true
	billboard.Parent = frame
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, 0, 1, 0)
	label.BackgroundTransparency = 1
	label.TextColor3 = Config.Ui.TextColor
	label.TextScaled = true
	label.Font = Config.Ui.Font
	label.Parent = billboard
	local stroke = Instance.new("UIStroke")
	stroke.Color = Config.Ui.StrokeColor
	stroke.Thickness = Config.Ui.StrokeThickness
	stroke.Parent = label

	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Bolt part"
	prompt.ObjectText = "Car lift"
	prompt.HoldDuration = Config.BoltTime
	prompt.MaxActivationDistance = 14
	prompt.RequiresLineOfSight = false
	prompt.Parent = lift

	-- The artist's decade garage (Lot swaps it to the owner's decade). All six sets put Root at
	-- the Lot's front edge (d = 17) on the shell's centre line, front toward the street and +X
	-- toward the bay; their markers and colliders match this shell. The block shell it replaces
	-- goes; the bolt display, driveway, owner sign, BenchTop and markers stay (nothing is ever
	-- parented into the model, so a swap keeps every prompt and label).
	local rootAt = origin + Vector3.new(side * (15 + 2), 0, shellZ)
	local rootCF = CFrame.lookAt(rootAt, rootAt + toStreet)
	local building = Assets.Place("GarageDecade1", rootCF, nil)
	if building then
		building.Name = Config.GarageArt.ModelName
		building:SetAttribute("Decade", 1)
		for _, child in ipairs(folder:GetChildren()) do
			if REPLACED_BY_MODEL[child.Name] then
				child:Destroy()
			end
		end
		local function spot(name)
			local found = building:FindFirstChild(name)
			return found and found:IsA("BasePart") and found or nil
		end
		local sign, bench, spawnSpot = spot("Sign"), spot("Bench"), spot("CarSpawn")
		if sign then
			ownerSign.CFrame = sign.CFrame
			ownerSign.Size = Vector3.new(14, 2.8, 0.4)
		end
		if bench then -- Scraps hangs its prompts on BenchTop; the model draws the bench
			benchTop.Position = bench.Position - Vector3.new(0, benchTop.Size.Y / 2, 0)
			benchTop.Transparency = 1
		end
		if spawnSpot and (spawnSpot.Position - spawnMarker.Position).Magnitude > 0.5 then
			warn(string.format("[NightThief] Garage%d: GarageDecade CarSpawn is %.1f studs off Main's", index, (spawnSpot.Position - spawnMarker.Position).Magnitude))
		end
		building.Parent = folder

		-- Round 4 stations on the same Root, visual only (Garages.PlaceArt: nothing collides or is
		-- queryable, so prompts keep their line of sight). Each is optional: without it the decade
		-- model's own shelf, bench, lift and pit stands show (Garages.HideCovered). Garages drives
		-- the lift, Lot / Shelf / Scraps light the Glow_On twins, Lot swaps the sign and dressing.
		for _, name in ipairs({ "StationShelf", "StationBench", "StationLift", "StationPit" }) do
			Garages.PlaceArt(name, rootCF, folder)
		end
		Garages.PlaceArt("StationScrapChute", rootCF * CFrame.new(Config.GarageArt.ChuteShift), folder)
		local stationLift = folder:FindFirstChild("StationLift")
		local platformCollider = stationLift and stationLift:FindFirstChild("PlatformCollider", true)
		if platformCollider then
			platformCollider:Destroy() -- the lift is visual: it never lifts (or bumps) the car
		end
		for _, set in ipairs({ { "DecadeSign", Config.GarageArt.SignName }, { "GarageDress", Config.GarageArt.DressName } }) do
			local model = Garages.PlaceArt(set[1] .. "1", rootCF, nil)
			if model then
				model.Name = set[2]
				model:SetAttribute("Decade", 1)
				model.Parent = folder
			end
		end
		if folder:FindFirstChild(Config.GarageArt.SignName) then
			ownerSign.Transparency = 1 -- the decade sign carries the owner's name in the garage colour
		end
	end

	-- Where this garage's owner spawns (Players section sets RespawnLocation), and its work light.
	makePart({
		Name = "GarageSpawn",
		Size = Vector3.new(4, 0.2, 4),
		Position = origin + Vector3.new(0, 0.1, -side * 11),
		Transparency = 1,
		CanCollide = false,
		CanQuery = false,
		Duration = 0, -- no spawn force field
		Neutral = true,
		Parent = folder,
	}, "SpawnLocation")
	local GA = Config.GarageArt
	local lampPart = makePart({
		Name = "WorkLight",
		Size = Vector3.new(1, 1, 1),
		Position = origin + Vector3.new(0, GA.LightHeight, 0),
		Transparency = 1,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Parent = folder,
	})
	local workLight = Instance.new("SpotLight")
	workLight.Face = Enum.NormalId.Bottom
	workLight.Color = GA.LightColor
	workLight.Brightness = GA.LightBrightness
	workLight.Range = GA.LightRange
	workLight.Angle = GA.LightAngle
	workLight.Shadows = true
	workLight.Parent = lampPart

	Garages.HideCovered(Garages.Register({
		Index = index,
		Origin = origin,
		Side = side,
		Folder = folder,
		Markers = markers,
		Label = label,
		LiftPrompt = prompt,
	}))
end

---------------------------------------------------------------------------
-- Test track town (the hill's Town is HillMap's)
---------------------------------------------------------------------------
local function buildTestTown()
	-- Town is parented to the world only once every block has run, so a script waiting for
	-- Town.Spawns sees all of its markers. Each block places its markers before its dressing.
	local town = Instance.new("Folder")
	town.Name = "Town"
	local spawns = newFolder("Spawns", town)
	local spawnCounts = {}

	local function spot(name, cframe, size)
		marker(name, cframe, size or SPOT_SIZE, spawns)
		spawnCounts[name] = (spawnCounts[name] or 0) + 1
	end

	local function dropZone(x, y, z)
		spot("DropZone", CFrame.new(x, y, z), DROP_SIZE)
	end

	local function wreckSpot(x, y, z, facing)
		local position = Vector3.new(x, y, z)
		spot("WreckSpot", CFrame.lookAt(position, position + facing), WRECK_SIZE)
	end

	-- One block between roads (x1..x2 = 105 wide, z1..z2 = 240 long). The outer 6 studs are
	-- sidewalk; buildings stand 6 back, 3 to a row at z1 + 40, the middle and z2 - 40.
	local function buildBlock(kind, x1, x2, z1, z2, folder)
		local cx, cz = (x1 + x2) / 2, (z1 + z2) / 2
		local westRow, eastRow = kind == "Buildings" or kind == "Plaza", kind == "Buildings" or kind == "EmptyLot"

		-- Markers. Crates on both sidewalks between the buildings.
		for _, x in ipairs({ x1 + 3, x2 - 3 }) do
			for _, z in ipairs({ z1 + 80, z2 - 80 }) do
				spot("CrateSpot", CFrame.new(x, WALK_TOP, z))
			end
		end
		-- Park layout: grass z1+6..cz-3 split by cross paths into four lawns; car park cz+3..z2-6.
		local parkZ = (z1 + cz + 3) / 2
		local lawnW, lawnE = (x1 + cx + 3) / 2, (cx + x2 - 3) / 2
		local lawnS, lawnN = (z1 + parkZ + 3) / 2, (parkZ + cz) / 2
		local carParkZ = (cz + z2 - 3) / 2
		if kind == "Buildings" then
			-- Back yards between the two rows.
			spot("HeapSpot", CFrame.new(cx, WALK_TOP, z1 + 80))
			spot("HeapSpot", CFrame.new(cx, WALK_TOP, z2 - 80))
		elseif kind == "Park" then
			dropZone(lawnW, INSET_TOP, lawnS)
			dropZone(lawnW, INSET_TOP, lawnN)
			for _, at in ipairs({ { cx, lawnS }, { cx, lawnN }, { lawnE, parkZ }, { lawnE, lawnN } }) do
				spot("CrateSpot", CFrame.new(at[1], INSET_TOP, at[2]))
			end
			spot("HeapSpot", CFrame.new(x1 + 9, INSET_TOP, parkZ))
			spot("HeapSpot", CFrame.new(x2 - 9, INSET_TOP, parkZ))
			wreckSpot(x1 + 20, INSET_TOP, carParkZ - 30, Vector3.xAxis)
			wreckSpot(x1 + 20, INSET_TOP, carParkZ + 30, Vector3.xAxis)
			dropZone(x2 - 34, INSET_TOP, carParkZ)
		elseif kind == "Junkyard" then
			dropZone(cx, INSET_TOP, cz)
			for _, x in ipairs({ x1 + 20, x2 - 20 }) do
				for _, z in ipairs({ z1 + 25, z1 + 60, z2 - 60, z2 - 25 }) do
					spot("HeapSpot", CFrame.new(x, INSET_TOP, z))
				end
			end
		elseif kind == "Plaza" then
			dropZone((x1 + 33 + x2 - 6) / 2, INSET_TOP, z1 + 60)
		elseif kind == "EmptyLot" then
			local lotX = (x1 + 6 + x2 - 33) / 2
			dropZone(lotX, INSET_TOP, cz)
			wreckSpot(lotX, INSET_TOP, z1 + 30, Vector3.zAxis)
			wreckSpot(lotX, INSET_TOP, z2 - 30, Vector3.zAxis)
		end

		-- Dressing.
		buildSafely(folder.Name, function()
			slab("Sidewalk", x1, x2, z1, z2, WALK_TOP, WALK_TOP, palette.Floor, folder)
			for _, z in ipairs({ z1 + 40, z2 - 40 }) do
				lamp(Vector3.new(x1 + 2, WALK_TOP, z), -Vector3.xAxis, folder)
				lamp(Vector3.new(x2 - 2, WALK_TOP, z), Vector3.xAxis, folder)
			end
			for _, z in ipairs({ z1 + 40, cz, z2 - 40 }) do
				if westRow then
					townBuilding(Vector3.new(x1 + 17, WALK_TOP, z), -Vector3.xAxis, folder)
				end
				if eastRow then
					townBuilding(Vector3.new(x2 - 17, WALK_TOP, z), Vector3.xAxis, folder)
				end
			end

			if kind == "Park" then
				slab("Grass", x1 + 6, x2 - 6, z1 + 6, cz - 3, INSET_TOP, 0.2, palette.Green, folder)
				slab("CarPark", x1 + 6, x2 - 6, cz + 3, z2 - 6, INSET_TOP, 0.2, palette.Road, folder)
				deco({ Name = "Path", Size = Vector3.new(6, 0.1, cz - z1 - 9), Position = Vector3.new(cx, INSET_TOP + 0.02, parkZ), Color = palette.Floor, Parent = folder })
				deco({ Name = "Path", Size = Vector3.new(x2 - x1 - 12, 0.1, 6), Position = Vector3.new(cx, INSET_TOP + 0.02, parkZ), Color = palette.Floor, Parent = folder })
				makePart({ Name = "Pond", Size = Vector3.new(24, 0.1, 24), Position = Vector3.new(lawnE, INSET_TOP + 0.03, lawnS), Color = palette.Cyan, Parent = folder })
				local trees = {
					{ lawnE - 14, lawnN - 16 }, { lawnE + 14, lawnN - 16 }, { lawnE - 14, lawnN + 16 }, { lawnE + 14, lawnN + 16 },
					{ cx + 8, z1 + 12 }, { x2 - 10, z1 + 12 },
				}
				for k, at in ipairs(trees) do
					tree(Vector3.new(at[1], INSET_TOP, at[2]), k, folder)
				end
			elseif kind == "Junkyard" then
				local ix1, ix2, iz1, iz2 = x1 + 6, x2 - 6, z1 + 6, z2 - 6
				slab("Yard", ix1, ix2, iz1, iz2, INSET_TOP, 0.2, palette.Dark, folder)
				-- Fence with a gate on the east road (z = cz +- 20) and on the south road (x = cx +- 15).
				local fenceTop, h = INSET_TOP + 5, 5
				slab("Fence", ix1, ix1 + 1, iz1, iz2, fenceTop, h, palette.Orange, folder)
				slab("Fence", ix1, ix2, iz2 - 1, iz2, fenceTop, h, palette.Orange, folder)
				slab("Fence", ix2 - 1, ix2, iz1, cz - 20, fenceTop, h, palette.Orange, folder)
				slab("Fence", ix2 - 1, ix2, cz + 20, iz2, fenceTop, h, palette.Orange, folder)
				slab("Fence", ix1, cx - 15, iz1, iz1 + 1, fenceTop, h, palette.Orange, folder)
				slab("Fence", cx + 15, ix2, iz1, iz1 + 1, fenceTop, h, palette.Orange, folder)
				junkCar(x1 + 20, INSET_TOP, cz, 0.4, palette.Blue, folder)
				junkCar(x2 - 20, INSET_TOP, cz + 35, -0.3, palette.Purple, folder)
				junkCar(cx, INSET_TOP, z1 + 40, 1.4, palette.Red, folder)
				junkCar(cx, INSET_TOP, z2 - 40, -1.2, palette.Yellow, folder)
				junkCar(cx, INSET_TOP + 3, z2 - 40, -1.0, palette.Green, folder) -- stacked
				cone(Vector3.new(x2 - 3, WALK_TOP, cz - 24), folder)
				cone(Vector3.new(x2 - 3, WALK_TOP, cz + 24), folder)
			elseif kind == "Plaza" then
				local px = (x1 + 33 + x2 - 6) / 2
				slab("Plaza", x1 + 33, x2 - 6, z1 + 6, z2 - 6, INSET_TOP, 0.2, palette.White, folder)
				makePart({
					Name = "Fountain",
					Shape = Enum.PartType.Cylinder,
					Size = Vector3.new(1.2, 14, 14),
					CFrame = CFrame.new(px, INSET_TOP + 0.6, z2 - 60) * UPRIGHT,
					Color = palette.Cyan,
					Parent = folder,
				})
				makePart({ Name = "Spout", Size = Vector3.new(1.5, 6, 1.5), Position = Vector3.new(px, INSET_TOP + 3, z2 - 60), Color = palette.White, Parent = folder })
			elseif kind == "EmptyLot" then
				slab("Lot", x1 + 6, x2 - 33, z1 + 6, z2 - 6, INSET_TOP, 0.2, palette.Road, folder)
			end
		end)
	end

	-- Roadside parking spots on the grass verge outside the ring road, for wrecks.
	local vergeSpots = {}
	for _, dz in ipairs({ 85, 205, 345, 465 }) do
		for _, sx in ipairs({ -1, 1 }) do
			table.insert(vergeSpots, { Vector3.new(sx * (RING_OUTER_X + 14), ROAD_TOP, TOWN_SOUTH + dz), Vector3.zAxis })
		end
	end
	for _, sx in ipairs({ -1, 1 }) do
		table.insert(vergeSpots, { Vector3.new(sx * 150, ROAD_TOP, RING_OUTER_Z + 14), Vector3.xAxis })
	end
	for _, verge in ipairs(vergeSpots) do
		wreckSpot(verge[1].X, verge[1].Y, verge[1].Z, verge[2])
	end

	for r, kinds in ipairs(TOWN_BLOCK_KINDS) do
		for c, kind in ipairs(kinds) do
			local folder = newFolder(kind .. r .. c, town)
			buildBlock(kind, TOWN_ROADS_X[c] + ROAD_WIDTH / 2, TOWN_ROADS_X[c + 1] - ROAD_WIDTH / 2, TOWN_ROADS_Z[r] + ROAD_WIDTH / 2, TOWN_ROADS_Z[r + 1] - ROAD_WIDTH / 2, folder)
		end
	end

	buildSafely("Town roads", function()
		local roads = newFolder("Roads", town)
		local zMid = (TOWN_ROADS_Z[1] + TOWN_ROADS_Z[#TOWN_ROADS_Z]) / 2
		local zLength = TOWN_ROADS_Z[#TOWN_ROADS_Z] - TOWN_ROADS_Z[1]
		local xLength = TOWN_ROADS_X[#TOWN_ROADS_X] - TOWN_ROADS_X[1]
		for _, x in ipairs(TOWN_ROADS_X) do
			makePart({ Name = "Road", Size = Vector3.new(ROAD_WIDTH, ROAD_TOP, zLength + ROAD_WIDTH), Position = Vector3.new(x, ROAD_TOP / 2, zMid), Color = palette.Road, Parent = roads })
			deco({ Name = "CentreLine", Size = Vector3.new(0.6, 0.1, zLength), Position = Vector3.new(x, 0.25, zMid), Color = palette.White, Parent = roads })
		end
		for _, z in ipairs(TOWN_ROADS_Z) do
			makePart({ Name = "Road", Size = Vector3.new(xLength + ROAD_WIDTH, ROAD_TOP, ROAD_WIDTH), Position = Vector3.new(0, ROAD_TOP / 2, z), Color = palette.Road, Parent = roads })
			deco({ Name = "CentreLine", Size = Vector3.new(xLength, 0.1, 0.6), Position = Vector3.new(0, 0.25, z), Color = palette.White, Parent = roads })
		end

		for _, verge in ipairs(vergeSpots) do
			makePart({
				Name = "ParkingPad",
				Size = Vector3.new(12, ROAD_TOP, 22),
				CFrame = CFrame.lookAt(verge[1], verge[1] + verge[2]) * CFrame.new(0, -ROAD_TOP / 2, 0),
				Color = palette.Road,
				Parent = roads,
			})
		end
		-- Verge trees, kept 60 studs from the parking spots.
		local k = 0
		for _, dz in ipairs({ 25, 145, 275, 405, 525 }) do
			for _, sx in ipairs({ -1, 1 }) do
				k += 1
				tree(Vector3.new(sx * (RING_OUTER_X + 24), 0, TOWN_SOUTH + dz), k, roads)
			end
		end
		for _, x in ipairs({ -240, -60, 60, 240 }) do
			k += 1
			tree(Vector3.new(x, 0, RING_OUTER_Z + 24), k, roads)
		end

		-- Jump ramps: one on the cross avenue heading east, one on the main avenue heading north.
		-- A WedgePart's high edge is at its local +Z, so it faces away from the way cars climb it.
		local ramps = {
			{ Vector3.new((TOWN_ROADS_X[1] + TOWN_ROADS_X[2]) / 2, 0, TOWN_ROADS_Z[2] - 7), Vector3.xAxis },
			{ Vector3.new(TOWN_ROADS_X[3] + 7, 0, (TOWN_ROADS_Z[2] + TOWN_ROADS_Z[3]) / 2), Vector3.zAxis },
		}
		for _, ramp in ipairs(ramps) do
			local at, dir = ramp[1], ramp[2]
			local centre = at + Vector3.new(0, ROAD_TOP + RAMP_SIZE.Y / 2, 0)
			makePart({ Name = "Ramp", Size = RAMP_SIZE, CFrame = CFrame.lookAt(centre, centre - dir), Color = palette.Orange, Parent = roads }, "WedgePart")
			local across = Vector3.new(dir.Z, 0, dir.X) -- sideways on the road
			for _, s in ipairs({ -1, 1 }) do
				cone(at - dir * (RAMP_SIZE.Z / 2 + 2) + across * s * (RAMP_SIZE.X / 2 + 1.5) + Vector3.new(0, ROAD_TOP, 0), roads)
			end
		end
	end)

	town.Parent = world
	return spawnCounts
end

local spawnCounts = if TEST_TRACK then buildTestTown() else hillSpawnCounts
for name, need in pairs(SPAWN_MINIMUMS) do
	if (spawnCounts[name] or 0) < need then
		warn(string.format("[NightThief] Town has %d %s markers, wants %d", spawnCounts[name] or 0, name, need))
	end
end
if not TEST_TRACK then
	task.spawn(HillMap.BuildTerrain) -- after the garages and markers: it yields between fills
end

---------------------------------------------------------------------------
-- Players (leaving is handled by PlayerData and Garages)
---------------------------------------------------------------------------
-- The place's own SpawnLocation (on the road) and grid Baseplate are not ours: players spawn in
-- their garage (GarageSpawn), and the ground past the world's edge is plain toy green.
for _, item in ipairs(workspace:GetDescendants()) do
	if item:IsA("SpawnLocation") and item.Name ~= "GarageSpawn" then
		item:Destroy()
	end
end
local baseplate = workspace:FindFirstChild("Baseplate")
if baseplate and baseplate:IsA("BasePart") then
	for _, child in ipairs(baseplate:GetChildren()) do
		if child:IsA("Texture") or child:IsA("Decal") then
			child:Destroy()
		end
	end
	baseplate.Material = Enum.Material.SmoothPlastic
	baseplate.Color = palette.Ground
end

-- Prompts and tags (Config.Tidy): short-range, in-sight prompts and distance-limited tags.
local function tidy(item)
	if item:IsA("ProximityPrompt") then
		if not CollectionService:HasTag(item, "LootPrompt") then
			item.MaxActivationDistance = math.min(item.MaxActivationDistance, Config.Tidy.PromptDistance)
			item.RequiresLineOfSight = true
		end
	elseif item:IsA("BillboardGui") and item.MaxDistance == math.huge then
		item.MaxDistance = Config.Tidy.TagDistance
	end
end
for _, item in ipairs(workspace:GetDescendants()) do
	tidy(item)
end
workspace.DescendantAdded:Connect(tidy)

local function sendHome(player, character)
	local garage = Garages.Of(player)
	if garage then
		local spawn = garage.Folder:FindFirstChild("GarageSpawn")
		if spawn and spawn:IsA("SpawnLocation") then
			player.RespawnLocation = spawn
		end
		-- In the workshop on the bay side, within Cars' seat range of CarSpawn.
		character:PivotTo(CFrame.new(garage.Origin + Vector3.new(0, 5, -garage.Side * 11)))
	end
end

local function onCharacter(player, character)
	Garages.ClearCarry(player)
	local humanoid = character:WaitForChild("Humanoid")
	humanoid.WalkSpeed = Config.WalkSpeed
	humanoid.Died:Connect(function()
		Garages.ClearCarry(player)
	end)
	task.wait(0.2)
	sendHome(player, character)
end

local function onPlayer(player)
	player.CharacterAdded:Connect(function(character)
		onCharacter(player, character)
	end)
	if player.Character then
		task.spawn(onCharacter, player, player.Character)
	end
	-- The first character can spawn while the save loads; send it home once the garage is ours.
	PlayerData.Load(player)
	if Garages.Claim(player) and player.Character then
		sendHome(player, player.Character)
	end
end

Players.PlayerAdded:Connect(onPlayer)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(onPlayer, player)
end
