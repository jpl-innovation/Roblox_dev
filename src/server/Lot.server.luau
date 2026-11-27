--!strict
-- Lot (Loot & Run): signing cars, the Lot of signed cars, the crusher, the Pit and Garage Decades.
-- Garages owns the data and the rules (SignCar, CrushCar, AdvanceDecade); this script builds the
-- prompts and the block-built displays and shows the toasts.
--
-- Prompts (owner only; distance, rate and hold time are checked on the server):
--   Sign car (Q, hold Config.Lot.SignHoldTime) on the lift: enabled while every slot is bolted.
--   Crush a car (hold CRUSH_HOLD) on the crusher at the end of the Lot: crushes the lowest-income car.
--   Next decade (hold DECADE_HOLD) on the decade sign on the back wall: Garages.AdvanceDecade.
-- Displays wait up to MARKER_WAIT seconds for Main's invisible marker parts "LotArea" (12 spaces of
-- 9x16 studs) and "PitArea" (10x6 studs) in the garage Folder, and are skipped if one is missing.
-- Decade looks recolour Main's Floor / BackWall / SideWall / Awning / trim parts by name; when Main
-- placed the artist's GarageDecade model instead, Redraw swaps in GarageDecade<decade> and the Lot
-- and Pit use its Lot1-12 / Pit1-7 markers. The crusher is the artist's Crusher model when it loaded.
-- Round 4: Redraw also swaps DecadeSign<N> / GarageDress<N>, puts LotBay (LotBayLocked on the spaces
-- the next decade opens) on the Lot markers with the car's name on the plate, and lights the sign,
-- dressing and StationPit (grates up while the Pit holds parts; a PointLight in its Glow_On lights
-- the stands with it). A code-built poster on the bay's back wall shows the next Garage Decade and
-- what moves the garage there (signed cars and Cash), or "TOP DECADE" at the last one.
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Parts = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Parts"))
local Assets = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Assets"))
local Garages = require(script.Parent.Garages)
local PlayerData = require(script.Parent.PlayerData)

local REACH = 16 -- studs from a prompt's part the server accepts a trigger
local PROMPT_DISTANCE = 12
local COOLDOWN = 1 -- seconds between one player's sign / crush / decade actions
local HOLD_SLACK = 0.5 -- seconds of network jitter allowed on a hold
local CRUSH_HOLD = 2
local DECADE_HOLD = 1
local MARKER_WAIT = 10 -- seconds to wait for LotArea / PitArea
local SPACE_WIDTH, SPACE_LENGTH = 9, 16 -- one Lot space, studs
local CRUSHER_SIZE = 6
local STAR_RARITY = 5 -- Legendary and up earn a star on the windscreen sticker
local STICKER_DISTANCE = 60
local PLAQUE_DISTANCE = 30
local BURST_SECONDS = 0.4 -- particle emitters run this long, then are removed
local DECADE_MOMENT = 2 -- seconds of dust before the new decade's look appears
local BRASS = Color3.fromRGB(190, 150, 70)
local LOCKED_COLOR = Color3.fromRGB(120, 120, 125)
local PIT_COLOR = Color3.fromRGB(25, 25, 32)
local INK = Color3.fromRGB(35, 30, 25) -- text on stickers and plaques

local palette = Config.Palette
local art = Config.GarageArt
local accents = art.Accents
local maxSpaces = Config.Decades[#Config.Decades].LotSpaces

-- One look per Config.Decades row. Missing styles keep Main's original look, so decade 1 is the
-- garage as Main built it. Walls keep their garage colour: players find their garage by it.
type Style = { Color: Color3?, Material: Enum.Material?, Transparency: number? }
type Look = { Font: Enum.Font, Board: Color3, Floor: Style?, Wall: Style?, Trim: Style? }
local LOOKS: { Look } = {
	{ Font = Enum.Font.Antique, Board = Color3.fromRGB(150, 95, 60) },
	{
		Font = Enum.Font.Highway, Board = palette.Red,
		Floor = { Color = Color3.fromRGB(205, 205, 200), Material = Enum.Material.Concrete },
		Wall = { Material = Enum.Material.Brick },
		Trim = { Color = palette.Red },
	},
	{
		Font = Enum.Font.Bangers, Board = Color3.fromRGB(120, 80, 40),
		Floor = { Color = Color3.fromRGB(165, 125, 85), Material = Enum.Material.WoodPlanks },
		Wall = { Material = Enum.Material.WoodPlanks },
		Trim = { Color = palette.Orange },
	},
	{
		Font = Enum.Font.Arcade, Board = palette.Dark,
		Floor = { Color = palette.Dark },
		Trim = { Color = palette.Pink, Material = Enum.Material.Neon },
	},
	{
		Font = Enum.Font.SciFi, Board = palette.Dark,
		Floor = { Color = palette.Road, Material = Enum.Material.DiamondPlate },
		Wall = { Material = Enum.Material.Metal },
		Trim = { Color = palette.Cyan, Material = Enum.Material.Neon },
	},
	{
		Font = Enum.Font.Michroma, Board = palette.White,
		Floor = { Color = palette.White, Material = Enum.Material.Marble },
		Wall = { Material = Enum.Material.Glass, Transparency = 0.4 },
		Trim = { Color = Color3.fromRGB(200, 205, 215), Material = Enum.Material.Metal },
	},
}
local ROLES = {
	Floor = "Floor",
	BackWall = "Wall", SideWall = "Wall", Awning = "Wall",
	DoorPillar = "Trim", RoofRail = "Trim", DoorHeader = "Trim", AwningTrim = "Trim",
}

type Original = { Part: BasePart, Color: Color3, Material: Enum.Material, Transparency: number }
type State = {
	Lift: BasePart,
	SignPrompt: ProximityPrompt,
	Board: BasePart,
	BoardText: TextLabel,
	DecadePrompt: ProximityPrompt,
	Poster: { TextLabel }, -- title, signed cars, Cash
	Floor: BasePart?,
	Styled: { Floor: { Original }, Wall: { Original }, Trim: { Original } },
	LotArea: BasePart?,
	PitArea: BasePart?,
	CrushPrompt: ProximityPrompt?,
	Display: Folder,
}

local states: { [Garages.Garage]: State } = {}
local lastAction: { [Player]: number } = {}

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function Money(amount: number): string
	local reversed = string.gsub(string.reverse(tostring(math.floor(amount))), "(%d%d%d)", "%1,")
	return "$" .. (string.gsub(string.reverse(reversed), "^,", ""))
end
assert(Money(5000) == "$5,000" and Money(400000) == "$400,000" and Money(50) == "$50")

-- The next-decade poster's three lines for a garage in `decade` with `signed` cars signed so far.
local function PosterLines(decade: number, signed: number): (string, string, string)
	local nextRow = Config.Decades[decade + 1]
	if not nextRow then
		return "TOP DECADE", Config.Decades[decade].Name, ""
	end
	local need = nextRow.SignedCars
	return "NEXT: " .. nextRow.Name,
		string.format("Sign %d car%s (%d/%d)", need, if need == 1 then "" else "s", math.min(signed, need), need),
		if nextRow.Cash > 0 then "and " .. Money(nextRow.Cash) else ""
end
do
	local title, cars, cash = PosterLines(1, 0)
	assert(title == "NEXT: " .. Config.Decades[2].Name and string.find(cars, "/" .. Config.Decades[2].SignedCars .. ")", 1, true) and cash ~= "")
	assert(PosterLines(#Config.Decades, 99) == "TOP DECADE")
end

local function CarWorth(car: Garages.LotCar): number
	local worth = 0
	for _, part in car.Parts do
		worth += Config.Rarities[part.Rarity].Price * Parts.Multiplier(part)
	end
	return worth
end

local function CarIncome(car: Garages.LotCar): number
	local income = 0
	for _, part in car.Parts do
		income += Parts.Income(part)
	end
	return income
end

local function NewPart(name: string, size: Vector3, cframe: CFrame, color: Color3, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Anchored = true
	part.CanCollide = false
	part.CastShadow = false
	part.Parent = parent
	return part
end

local function NewText(parent: Instance, text: string, color: Color3, top: number, height: number, stroke: boolean): TextLabel
	local label = Instance.new("TextLabel")
	label.Position = UDim2.fromScale(0, top)
	label.Size = UDim2.fromScale(1, height)
	label.BackgroundTransparency = 1
	label.Font = Config.Ui.Font
	label.TextColor3 = color
	label.TextScaled = true
	label.Text = text
	if stroke then
		local outline = Instance.new("UIStroke")
		outline.Color = Config.Ui.StrokeColor
		outline.Thickness = Config.Ui.StrokeThickness
		outline.Parent = label
	end
	label.Parent = parent
	return label
end

-- A BillboardGui with a coloured rounded panel; size in studs.
local function NewPanel(parent: BasePart, size: Vector2, height: number, color: Color3, maxDistance: number): Frame
	local billboard = Instance.new("BillboardGui")
	billboard.Size = UDim2.fromScale(size.X, size.Y)
	billboard.StudsOffset = Vector3.new(0, height, 0)
	billboard.MaxDistance = maxDistance
	billboard.LightInfluence = 0
	local panel = Instance.new("Frame")
	panel.Size = UDim2.fromScale(1, 1)
	panel.BackgroundColor3 = color
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.15, 0)
	corner.Parent = panel
	panel.Parent = billboard
	billboard.Parent = parent
	return panel
end

local function NewPrompt(parent: Instance, action: string, object: string, hold: number): ProximityPrompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = action
	prompt.ObjectText = object
	prompt.HoldDuration = hold
	prompt.MaxActivationDistance = PROMPT_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Parent = parent
	return prompt
end

-- Runs handler(player) only for the garage owner, near `near`, after the full hold, and not
-- more often than COOLDOWN.
local function Guard(garage: Garages.Garage, prompt: ProximityPrompt, near: BasePart, handler: (Player) -> ())
	local heldSince: { [Player]: number } = {}
	prompt.PromptButtonHoldBegan:Connect(function(player)
		heldSince[player] = os.clock()
	end)
	prompt.Triggered:Connect(function(player)
		local since = heldSince[player]
		heldSince[player] = nil
		if garage.Owner ~= player then
			Garages.Notify(player, "This is not your garage.")
			return
		end
		local now = os.clock()
		if prompt.HoldDuration > 0 and (not since or now - since < prompt.HoldDuration - HOLD_SLACK) then
			return
		end
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not root or (root.Position - near.Position).Magnitude > REACH then
			return
		end
		if now - (lastAction[player] or -math.huge) < COOLDOWN then
			return
		end
		lastAction[player] = now
		handler(player)
	end)
end

-- A short particle burst from `parent`'s surface; confetti or dust.
local function Burst(parent: BasePart, colors: ColorSequence, size: number, speed: number, rate: number)
	local emitter = Instance.new("ParticleEmitter")
	emitter.Color = colors
	emitter.Size = NumberSequence.new(size)
	emitter.Transparency = NumberSequence.new(0, 1)
	emitter.Speed = NumberRange.new(speed * 0.5, speed)
	emitter.SpreadAngle = Vector2.new(60, 60)
	emitter.Lifetime = NumberRange.new(1, 2)
	emitter.Rotation = NumberRange.new(0, 360)
	emitter.RotSpeed = NumberRange.new(-180, 180)
	emitter.Acceleration = Vector3.new(0, -speed, 0)
	emitter.Rate = rate
	emitter.LightInfluence = 0
	emitter.Parent = parent
	task.delay(BURST_SECONDS, function()
		emitter.Enabled = false
	end)
	Debris:AddItem(emitter, BURST_SECONDS + 3)
end

local CONFETTI = ColorSequence.new({
	ColorSequenceKeypoint.new(0, palette.Red),
	ColorSequenceKeypoint.new(0.25, palette.Yellow),
	ColorSequenceKeypoint.new(0.5, palette.Green),
	ColorSequenceKeypoint.new(0.75, palette.Blue),
	ColorSequenceKeypoint.new(1, palette.Pink),
})
local DUST = ColorSequence.new(Color3.fromRGB(190, 175, 150))

local function ProfileOf(garage: Garages.Garage): PlayerData.Profile?
	return garage.Owner and PlayerData.Get(garage.Owner)
end

-- The garage's decade model, or nil when Main kept the block shell.
local function BuildingOf(garage: Garages.Garage): Model?
	local model = garage.Folder:FindFirstChild(art.ModelName)
	return if model and model:IsA("Model") then model else nil
end

-- A named marker of the decade model (same place in all six sets), or nil.
local function Spot(garage: Garages.Garage, name: string): BasePart?
	local model = BuildingOf(garage)
	local spot = model and model:FindFirstChild(name)
	return if spot and spot:IsA("BasePart") then spot else nil
end

-- Swaps in GarageDecade<decade>, DecadeSign<decade> and GarageDress<decade> at the building's Root
-- (all three share it). Each one missing for this decade keeps the current one.
local function SetBuilding(garage: Garages.Garage, decade: number)
	local current = BuildingOf(garage)
	local root = current and current.PrimaryPart
	if not current or not root then
		return
	end
	local at = root.CFrame * CFrame.new(0, -root.Size.Y / 2, 0)
	for _, set in { { "GarageDecade", art.ModelName }, { "DecadeSign", art.SignName }, { "GarageDress", art.DressName } } do
		local old = garage.Folder:FindFirstChild(set[2])
		if not old or old:GetAttribute("Decade") == decade then
			continue
		end
		-- The building keeps its colliders (floor, walls); the sign and dressing are visual only.
		local model = if set[1] == "GarageDecade" then Assets.Place(set[1] .. decade, at, nil) else Garages.PlaceArt(set[1] .. decade, at, nil)
		if model then
			model.Name = set[2]
			model:SetAttribute("Decade", decade)
			old:Destroy() -- no yield between: nothing sees the garage without a model
			model.Parent = garage.Folder
		end
	end
end

-- Lowest-income Lot car's index, or nil if the Lot is empty.
local function Lowest(lot: { Garages.LotCar }): number?
	local best, bestIncome = nil, math.huge
	for i, car in lot do
		local income = CarIncome(car)
		if income < bestIncome then
			best, bestIncome = i, income
		end
	end
	return best
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
-- Space frames in the LotArea, cars facing along each frame's Z. Spaces lie whichever way more fit.
local function SpaceFrames(area: BasePart): ({ CFrame }, number, number)
	local size = area.Size
	local upright = math.floor(size.X / SPACE_WIDTH) * math.floor(size.Z / SPACE_LENGTH)
	local turned = math.floor(size.X / SPACE_LENGTH) * math.floor(size.Z / SPACE_WIDTH) > upright
	local w, l = SPACE_WIDTH, SPACE_LENGTH
	local alongX = if turned then l else w
	local columns = math.max(1, math.floor(size.X / alongX))
	local rows = math.ceil(maxSpaces / columns)
	local base = area.CFrame * CFrame.new(0, -size.Y / 2, 0)
	local frames = {}
	for i = 1, maxSpaces do
		local column, row = (i - 1) % columns, (i - 1) // columns
		local x = (column - (columns - 1) / 2) * alongX
		local z = (row - (rows - 1) / 2) * (if turned then w else l)
		frames[i] = base * CFrame.new(x, 0, z) * (if turned then CFrame.Angles(0, math.pi / 2, 0) else CFrame.identity)
	end
	return frames, w, l
end

local function DrawCar(frame: CFrame, car: Garages.LotCar, ownerName: string, parent: Instance)
	local best, stars = 1, 0
	for _, part in car.Parts do
		best = math.max(best, part.Rarity)
		if part.Rarity >= STAR_RARITY then
			stars += 1
		end
	end
	local body = NewPart("LotCar", Vector3.new(6, 1.6, 12), frame * CFrame.new(0, 1.7, 0), Config.Rarities[best].Color, parent)
	body.CanCollide = true
	NewPart("Cabin", Vector3.new(5, 1.5, 5.5), frame * CFrame.new(0, 3.25, 0.8), palette.Dark, parent).Transparency = 0.2
	for _, x in { -3.1, 3.1 } do
		for _, z in { -4, 4 } do
			local wheel = NewPart("Wheel", Vector3.new(1, 2, 2), frame * CFrame.new(x, 1, z), palette.Dark, parent)
			wheel.Shape = Enum.PartType.Cylinder
		end
	end
	local sticker = NewPanel(body, Vector2.new(5, 2.6), 4.6, palette.White, STICKER_DISTANCE)
	NewText(sticker, car.Name, INK, 0.04, 0.3, false)
	NewText(sticker, ownerName, INK, 0.34, 0.2, false)
	NewText(sticker, string.format("Worth %s", Money(math.round(CarWorth(car)))), palette.Green, 0.55, 0.22, true)
	NewText(sticker, string.rep("★", stars), palette.Yellow, 0.77, 0.2, true)
end

-- Bay<i> in the bay folder becomes kind ("LotBay", "LotBayLocked" or nil: none). Kept between
-- redraws; only a change of kind places a new model.
local function SetBay(bays: Instance, i: number, kind: string?, frame: CFrame): Model?
	local name = "Bay" .. i
	local bay = bays:FindFirstChild(name)
	if bay and bay:GetAttribute("Kind") ~= kind then
		bay:Destroy()
		bay = nil
	end
	if not bay and kind then
		bay = Garages.PlaceArt(kind, frame, nil)
		if bay then
			bay.Name = name
			bay:SetAttribute("Kind", kind)
			bay.Parent = bays
		end
	end
	return if bay and bay:IsA("Model") then bay else nil
end

local function DrawLot(garage: Garages.Garage, state: State, profile: PlayerData.Profile?)
	local area = state.LotArea
	local bays: Instance = garage.Folder:FindFirstChild(art.BayFolder) or (function()
		local folder = Instance.new("Folder")
		folder.Name = art.BayFolder
		folder.Parent = garage.Folder
		return folder
	end)()
	if not area or not profile then
		bays:ClearAllChildren()
		return
	end
	local frames, w, l = SpaceFrames(area)
	for i in frames do
		local spot = Spot(garage, "Lot" .. i)
		if spot then
			frames[i] = spot.CFrame
		end
	end
	local painted = Spot(garage, "Lot1") ~= nil -- the model paints its own space lines
	local lot = Garages.GetLot(garage.Owner :: Player)
	local unlocked = Config.Decades[profile.Decade].LotSpaces
	-- Padlocked bays only for the spaces the next decade opens: 1688-triangle bays on every
	-- locked space would be too much for a phone. The rest keep the flat LockedSpace.
	local nextRow = Config.Decades[profile.Decade + 1]
	local padlocked = if nextRow then nextRow.LotSpaces else unlocked
	local ownerName = (garage.Owner :: Player).DisplayName
	for i, frame in frames do
		local car = lot[i]
		local kind = if not painted then nil elseif i <= unlocked then "LotBay" elseif i <= padlocked then "LotBayLocked" else nil
		local bay = SetBay(bays, i, kind, frame)
		if bay then
			Garages.Light(bay, "Glow_On", car ~= nil)
			Garages.Label(bay, if car then car.Name else "", Config.Ui.TextColor)
		end
		if car then
			DrawCar(frame, car, ownerName, state.Display)
		elseif i > unlocked then
			if not bay then
				NewPart("LockedSpace", Vector3.new(w - 0.6, 0.05, l - 0.6), frame * CFrame.new(0, 0.03, 0), LOCKED_COLOR, state.Display).Transparency = 0.3
			end
		elseif not painted then
			for _, x in { -w / 2, w / 2 } do
				NewPart("SpaceLine", Vector3.new(0.3, 0.05, l - 1), frame * CFrame.new(x, 0.03, 0), palette.White, state.Display)
			end
		end
	end
	local crush = state.CrushPrompt
	if crush then
		local lowest = Lowest(lot)
		crush.Enabled = lowest ~= nil
		crush.ObjectText = if lowest then lot[lowest].Name else "Crusher"
	end
end

local function DrawPit(garage: Garages.Garage, state: State, profile: PlayerData.Profile?, pit: { Garages.Part })
	local area = state.PitArea
	if not area or not profile then
		return
	end
	local display = state.Display
	local count = Config.Decades[profile.Decade].PitSlots
	-- Stand tops: the model's Pit<i> markers (it draws the stands), else block-built stands.
	local tops: { CFrame } = {}
	for i = 1, count do
		local spot = Spot(garage, "Pit" .. i)
		if not spot then
			table.clear(tops)
			break
		end
		tops[i] = spot.CFrame
	end
	if #tops == 0 then
		-- Lay the pit out along its long side (local X after the turn).
		local size = area.Size
		local turned = size.Z > size.X
		local long, short = math.max(size.X, size.Z), math.min(size.X, size.Z)
		local base = area.CFrame * CFrame.new(0, -size.Y / 2, 0) * (if turned then CFrame.Angles(0, math.pi / 2, 0) else CFrame.identity)
		local recess = NewPart("PitRecess", Vector3.new(long, 0.2, short), base * CFrame.new(0, 0.1, 0), PIT_COLOR, display)
		local light = Instance.new("PointLight")
		light.Range = long
		light.Brightness = 1
		light.Color = Color3.fromRGB(255, 225, 170)
		light.Parent = recess
		for x = -long / 2 + 0.5, long / 2 - 0.5, 1 do
			NewPart("Grate", Vector3.new(0.15, 0.1, short - 0.4), base * CFrame.new(x, 0.25, 0), palette.Dark, display)
		end
		local spacing = long / count
		for i = 1, count do
			local stand = base * CFrame.new(-long / 2 + spacing * (i - 0.5), 0, 0)
			NewPart("PitStand", Vector3.new(0.9, 1.2, 0.9), stand * CFrame.new(0, 0.8, 0), palette.Dark, display)
			NewPart("PitLamp", Vector3.new(1, 0.1, 1), stand * CFrame.new(0, 1.45, 0), Color3.fromRGB(255, 235, 190), display).Material = Enum.Material.Neon
			tops[i] = stand * CFrame.new(0, 1.5, 0)
		end
	end
	for i, top in tops do
		local part = pit[i]
		if part then
			local block = NewPart("PitPart", Vector3.one * 0.8, top * CFrame.new(0, 0.4, 0), Config.Rarities[part.Rarity].Color, display)
			-- Stagger the plaques so neighbours do not cover each other.
			local plaque = NewPanel(block, Vector2.new(3.2, 0.6), 1 + (i % 2) * 0.8, BRASS, PLAQUE_DISTANCE)
			NewText(plaque, string.format("%s · %s · %s", part.Slot, Config.Rarities[part.Rarity].Name, Parts.Grade(part)), INK, 0.1, 0.8, false)
		end
	end
end

local function Restyle(list: { Original }, style: Style?)
	for _, original in list do
		local part = original.Part
		part.Color = style and style.Color or original.Color
		part.Material = style and style.Material or original.Material
		part.Transparency = style and style.Transparency or original.Transparency
	end
end

local function Redraw(garage: Garages.Garage)
	local state = states[garage]
	if not state then
		return
	end
	local owner = garage.Owner
	local profile = ProfileOf(garage)
	state.Display:ClearAllChildren()

	-- Sign car: only while every slot is bolted (Garages re-checks everything on trigger).
	local full = profile ~= nil and garage.Job == nil
	if profile then
		for _, slot in Config.Slots do
			if not profile.Slots[slot] then
				full = false
			end
		end
	end
	state.SignPrompt.Enabled = full

	-- Decade sign and look.
	local decade = profile and profile.Decade or 1
	local look = LOOKS[decade] or LOOKS[1]
	SetBuilding(garage, decade)
	Restyle(state.Styled.Floor, look.Floor)
	Restyle(state.Styled.Wall, look.Wall)
	Restyle(state.Styled.Trim, look.Trim)
	state.Board.Color = look.Board
	state.BoardText.Font = look.Font
	state.BoardText.Text = if owner then Config.Decades[decade].Name else ""
	local lines = if profile then { PosterLines(decade, profile.SignedTotal) } else { "", "", "" }
	for i, label in state.Poster do
		label.Text = lines[i]
	end
	local nextRow = Config.Decades[decade + 1]
	state.DecadePrompt.Enabled = profile ~= nil and nextRow ~= nil
	if profile and nextRow then
		state.DecadePrompt.ActionText = "Next decade: " .. nextRow.Name
		state.DecadePrompt.ObjectText = string.format("Signed cars %d/%d · %s", math.min(profile.SignedTotal, nextRow.SignedCars), nextRow.SignedCars, Money(nextRow.Cash))
	end

	DrawLot(garage, state, profile)
	local pit = if owner then Garages.GetPit(owner) else {}
	DrawPit(garage, state, profile, pit)
	if state.CrushPrompt and not profile then
		state.CrushPrompt.Enabled = false
	end

	-- Round 4 art (each model may be missing): the decade sign lit with the owner's name (the decade
	-- name while nobody owns the garage) in the garage colour, the dressing lit while owned, the pit
	-- lit with its grates up while it holds parts.
	local folder = garage.Folder
	local sign = folder:FindFirstChild(art.SignName)
	Garages.Light(sign, "Glow_On", owner ~= nil)
	Garages.Label(sign, if owner then owner.DisplayName else Config.Decades[decade].Name,(palette :: any)[Config.GarageColors[garage.Index]] or Config.Ui.TextColor)
	Garages.Light(folder:FindFirstChild(art.DressName), "Glow_On", owner ~= nil)
	local pitArt = folder:FindFirstChild("StationPit")
	local pitGlow = pitArt and pitArt:FindFirstChild("Glow_On", true)
	if pitGlow and not pitGlow:FindFirstChild("StandLight") then -- Garages.Light switches it with the glow
		local light = Instance.new("PointLight")
		light.Name = "StandLight"
		light.Range = accents.PitLightRange
		light.Brightness = accents.PitLightBrightness
		light.Color = accents.PitLightColor
		light.Shadows = false
		light.Enabled = false
		light.Parent = pitGlow
	end
	if pitArt then
		Garages.Light(pitArt, "Glow_On", #pit > 0)
		Garages.Drive(pitArt, if #pit > 0 then 1 else 0, art.GrateTime, function(at)
			for _, part in pitArt:GetDescendants() do
				if part:IsA("BasePart") and part:GetAttribute("JointKind") then
					Garages.Pose(part, at)
				end
			end
		end)
	end
	Garages.HideCovered(garage) -- after the bays, and again after a decade swap brings the built-ins back
end

---------------------------------------------------------------------------
-- Actions
---------------------------------------------------------------------------
local function Sign(garage: Garages.Garage, player: Player)
	local ok, reason = Garages.SignCar(player)
	if not ok then
		Garages.Notify(player, reason or "Could not sign this car.")
		return
	end
	local lot = Garages.GetLot(player)
	local car = lot[#lot]
	local state = states[garage]
	if state then
		Burst(state.Lift, CONFETTI, 0.5, 30, 300)
	end
	Garages.Notify(player, string.format("You signed %s! It is on your Lot now.", car and car.Name or "your car"))
end

local function Crush(player: Player, slam: () -> ())
	local lot = Garages.GetLot(player)
	local index = Lowest(lot)
	local profile = PlayerData.Get(player)
	if not index or not profile then
		Garages.Notify(player, "Your Lot is empty.")
		return
	end
	local before = profile.Scraps
	if not Garages.CrushCar(player, index) then
		return
	end
	slam()
	Garages.Notify(player, string.format("Crushed %s: +%d scraps.", lot[index].Name, profile.Scraps - before))
end

local function Advance(player: Player)
	local ok, reason = Garages.AdvanceDecade(player)
	if not ok then
		Garages.Notify(player, reason or "Could not move to the next decade.")
		return
	end
	local profile = PlayerData.Get(player)
	local row = profile and Config.Decades[profile.Decade]
	Garages.Notify(player, string.format("Welcome to the %s!", row and row.Name or "next decade"))
end

-- DecadeChanged: dust first, then the new look and sign.
local function DecadeMoment(garage: Garages.Garage)
	local state = states[garage]
	if not state then
		return
	end
	state.DecadePrompt.Enabled = false -- its text is stale until Redraw
	Burst(state.Floor or state.Board, DUST, 4, 6, 150)
	task.wait(DECADE_MOMENT)
	Redraw(garage)
end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------
local function WaitForMarker(garage: Garages.Garage, name: string): BasePart?
	local marker = garage.Folder:WaitForChild(name, MARKER_WAIT)
	if marker and marker:IsA("BasePart") then
		return marker
	end
	warn(string.format("[NightThief] No %s part in %s; skipping it.", name, garage.Folder.Name))
	return nil
end

-- Offset from the LotArea's centre to a crusher of this footprint, just past the Lot's long end.
local function Beside(size: Vector3, footprint: Vector3): Vector3
	return if size.X >= size.Z
		then Vector3.new(size.X / 2 + footprint.X / 2 + 1, 0, 0)
		else Vector3.new(0, 0, size.Z / 2 + footprint.Z / 2 + 1)
end

-- The Crusher model's slam: Top turns 0..JointMax degrees about JointAxis at its hinge pivot (Root
-- space, written by FinishAssets) down onto CrushSpot, dust, then back open. One slam at a time;
-- a crush during a slam only puffs dust.
local function Slammer(model: Model, spot: BasePart): () -> ()
	local function Dust()
		Burst(spot, DUST, 3, 8, 120)
	end
	local top = model:FindFirstChild("Top", true)
	if not top or not top:IsA("BasePart") then
		return Dust
	end
	local axis, max = top:GetAttribute("JointAxis"), top:GetAttribute("JointMax")
	if typeof(axis) ~= "Vector3" or type(max) ~= "number" then
		return Dust
	end
	local rest = top:GetPivot() -- at travel 0; the pivot is in Root's orientation
	local beacon = model:FindFirstChild("Beacon_On", true)
	local busy = false
	local function Swing(seconds: number, from: number, to: number, direction: Enum.EasingDirection)
		local start = os.clock()
		repeat
			local alpha = math.min((os.clock() - start) / seconds, 1)
			local angle = from + (to - from) * TweenService:GetValue(alpha, Enum.EasingStyle.Quad, direction)
			top:PivotTo(rest * CFrame.fromAxisAngle(axis, math.rad(angle)))
			if alpha < 1 then
				RunService.Heartbeat:Wait()
			end
		until alpha >= 1
	end
	local function Light(on: boolean)
		if beacon and beacon:IsA("BasePart") then
			beacon.Transparency = if on then (beacon:GetAttribute("ShowTransparency") or 0) :: number else 1
		end
	end
	return function()
		if busy then
			Dust()
			return
		end
		busy = true
		task.spawn(function()
			Light(true)
			Swing(art.CrusherCloseTime, 0, max, Enum.EasingDirection.In)
			Dust()
			task.wait(art.CrusherShutTime)
			Swing(art.CrusherOpenTime, max, 0, Enum.EasingDirection.Out)
			Light(false)
			busy = false
		end)
	end
end

local function BuildCrusher(garage: Garages.Garage, state: State, area: BasePart)
	local size = area.Size
	local base = area.CFrame * CFrame.new(0, -size.Y / 2, 0)
	local near: BasePart
	local slam: () -> ()
	local model = Assets.Place("Crusher", base, nil)
	local spot = model and model:FindFirstChild("CrushSpot")
	if model and spot and spot:IsA("BasePart") then
		local _, extents = model:GetBoundingBox()
		model:PivotTo(model:GetPivot() + base:VectorToWorldSpace(Beside(size, extents)))
		model.Parent = garage.Folder
		near = spot
		slam = Slammer(model, spot)
	else
		if model then
			model:Destroy()
		end
		local cframe = base * CFrame.new(Beside(size, Vector3.one * CRUSHER_SIZE) + Vector3.new(0, CRUSHER_SIZE / 2, 0))
		local crusher = NewPart("Crusher", Vector3.one * CRUSHER_SIZE, cframe, palette.Dark, garage.Folder)
		crusher.Material = Enum.Material.DiamondPlate
		crusher.CanCollide = true
		crusher.CastShadow = true
		NewPart("CrusherJaw", Vector3.new(CRUSHER_SIZE + 0.4, 1, CRUSHER_SIZE + 0.4), cframe * CFrame.new(0, CRUSHER_SIZE / 2 + 0.5, 0), palette.Yellow, garage.Folder)
		near = crusher
		slam = function()
			Burst(crusher, DUST, 3, 8, 120)
		end
	end
	local prompt = NewPrompt(near, "Crush a car", "Crusher", CRUSH_HOLD)
	prompt.Enabled = false
	Guard(garage, prompt, near, function(player)
		Crush(player, slam)
	end)
	state.CrushPrompt = prompt
end

local function Collect(folder: Folder): { Floor: { Original }, Wall: { Original }, Trim: { Original } }
	local found = { Floor = {}, Wall = {}, Trim = {} }
	for _, child in folder:GetChildren() do
		local role = ROLES[child.Name]
		if role and child:IsA("BasePart") then
			table.insert(found[role], { Part = child, Color = child.Color, Material = child.Material, Transparency = child.Transparency })
		end
	end
	return found
end

local function Ensure(garage: Garages.Garage)
	if states[garage] then
		return
	end
	local origin, side = garage.Origin, garage.Side
	local lift = garage.LiftPrompt.Parent :: BasePart

	local signPrompt = NewPrompt(lift, "Sign car", "Lift", Config.Lot.SignHoldTime)
	signPrompt.KeyboardKeyCode = Enum.KeyCode.Q
	signPrompt.GamepadKeyCode = Enum.KeyCode.ButtonL1
	signPrompt.UIOffset = Vector2.new(0, -72) -- above the lift's Bolt prompt
	signPrompt.MaxActivationDistance = 14 -- same as Main's lift prompt
	signPrompt.Enabled = false

	-- Decade sign high on the back wall, facing into the garage (Main's back wall is at depth 15).
	local boardPosition = origin + Vector3.new(side * 13.3, 9, 0)
	local board = NewPart("DecadeSign", Vector3.new(8, 2.6, 0.3), CFrame.lookAt(boardPosition, origin + Vector3.new(0, 9, 0)), palette.White, garage.Folder)
	local surface = Instance.new("SurfaceGui")
	surface.Face = Enum.NormalId.Front
	surface.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	surface.PixelsPerStud = 50
	surface.LightInfluence = 0
	surface.Parent = board
	local boardText = NewText(surface, "", Config.Ui.TextColor, 0.08, 0.84, true)
	local attachment = Instance.new("Attachment")
	attachment.Position = Vector3.new(0, -5.5, -1.5) -- down at player height, in front of the wall
	attachment.Parent = board
	local decadePrompt = NewPrompt(attachment, "Next decade", "", DECADE_HOLD)
	decadePrompt.Enabled = false

	-- Next-decade poster level with the board on the same back wall, but across the drive-in bay
	-- (Main's CarSpawn is the bay centre), so a car driving in faces it between the lift posts.
	-- Without the marker it hangs beside the board.
	local bay = garage.Folder:FindFirstChild("CarSpawn")
	local posterSize = accents.PosterSize
	local along = if bay and bay:IsA("BasePart") then (bay.Position - board.Position):Dot(board.CFrame.RightVector) else board.Size.X / 2 + accents.PosterGap + posterSize.X / 2
	local poster = NewPart("DecadePoster", posterSize, board.CFrame * CFrame.new(along, 0, 0), accents.SignPlateColor, garage.Folder)
	poster.CanQuery, poster.CanTouch = false, false
	local posterGui = Instance.new("SurfaceGui")
	posterGui.Face = Enum.NormalId.Front
	posterGui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	posterGui.PixelsPerStud = 50
	posterGui.LightInfluence = 0
	posterGui.Parent = poster
	local posterLines = {
		NewText(posterGui, "", palette.Yellow, 0.06, 0.32, true),
		NewText(posterGui, "", Config.Ui.TextColor, 0.42, 0.26, true),
		NewText(posterGui, "", palette.Green, 0.7, 0.24, true),
	}

	local display = Instance.new("Folder")
	display.Name = "LotDisplay"
	display.Parent = garage.Folder

	local floor = garage.Folder:FindFirstChild("Floor")
	local state: State = {
		Lift = lift,
		SignPrompt = signPrompt,
		Board = board,
		BoardText = boardText,
		DecadePrompt = decadePrompt,
		Poster = posterLines,
		Floor = if floor and floor:IsA("BasePart") then floor else nil,
		Styled = Collect(garage.Folder),
		LotArea = nil,
		PitArea = nil,
		CrushPrompt = nil,
		Display = display,
	}
	states[garage] = state -- before the waits below, so nothing sets it up twice

	Guard(garage, signPrompt, lift, function(player)
		Sign(garage, player)
	end)
	Guard(garage, decadePrompt, board, Advance)

	task.spawn(function()
		local lotArea = WaitForMarker(garage, "LotArea")
		if lotArea then
			state.LotArea = lotArea
			BuildCrusher(garage, state, lotArea)
		end
		state.PitArea = WaitForMarker(garage, "PitArea")
		Redraw(garage)
	end)
end

local function OnChange(garage: Garages.Garage)
	Ensure(garage)
	Redraw(garage)
end

Garages.OwnerChanged:Connect(OnChange)
Garages.SlotsChanged:Connect(OnChange)
Garages.LotChanged:Connect(OnChange)
Garages.PitChanged:Connect(OnChange)
Garages.DecadeChanged:Connect(function(garage)
	Ensure(garage)
	DecadeMoment(garage)
end)
for _, garage in Garages.List do
	OnChange(garage)
end

Players.PlayerRemoving:Connect(function(player)
	lastAction[player] = nil
end)
