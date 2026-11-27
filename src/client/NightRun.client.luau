-- Night Run HUD, local lighting and sounds. Display only: the server decides
-- everything; this only sends "CashOut", "Leave", "Refuel", "Repair" and "Ping", index
-- (the remote contract is documented at the top of NightRun.server.luau).
-- Lighting changed here is local to this player, so Loot & Run players keep their look.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Lighting = game:GetService("Lighting")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Look = require(Shared:WaitForChild("Look"))
local Parts = require(Shared:WaitForChild("Parts"))
local Assets = require(Shared:WaitForChild("Assets"))
local Ui = Config.Ui
local NR = Config.NightRun
local NRArt = Config.NightRunArt
local palette = Config.Palette

local FADE_SECONDS = 0.8
local RESULT_SECONDS = 3.5 -- result card stays up this long before the fade back in
local ATMOSPHERE_NAME = "LookAtmosphere" -- made by Look.Apply

local FAILURE_TEXT = {
	Wrecked = "ENGINE WRECKED",
	Engine = "ENGINE FAILING",
	FlatTyre = "FLAT TYRE",
	Headlight = "HEADLIGHT OUT",
}

local player = Players.LocalPlayer
local remote = ReplicatedStorage:WaitForChild("NightRun") :: RemoteEvent

local function AddStroke(parent: Instance, mode: Enum.ApplyStrokeMode, color: Color3)
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = mode
	stroke.Color = color
	stroke.Thickness = Ui.StrokeThickness
	stroke.Parent = parent
	return stroke
end

local function AddCorner(parent: Instance)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, Ui.CornerRadius)
	corner.Parent = parent
end

local function AddSizeLimit(parent: Instance, minSize: Vector2, maxSize: Vector2)
	local limit = Instance.new("UISizeConstraint")
	limit.MinSize = minSize
	limit.MaxSize = maxSize
	limit.Parent = parent
end

local function MakeLabel(parent: Instance, size: UDim2, position: UDim2, maxTextSize: number): TextLabel
	local label = Instance.new("TextLabel")
	label.Size = size
	label.Position = position
	label.BackgroundTransparency = 1
	label.Font = Ui.Font
	label.Text = ""
	label.TextColor3 = Ui.TextColor
	label.TextScaled = true
	label.Parent = parent
	local limit = Instance.new("UITextSizeConstraint")
	limit.MinTextSize = 10
	limit.MaxTextSize = maxTextSize
	limit.Parent = label
	AddStroke(label, Enum.ApplyStrokeMode.Contextual, Ui.StrokeColor)
	return label
end

-- Rounded dark panel with a white border and one outlined label filling it.
local function MakePanel(parent: Instance, size: UDim2, position: UDim2, maxTextSize: number): (Frame, TextLabel)
	local panel = Instance.new("Frame")
	panel.Size = size
	panel.Position = position
	panel.BackgroundColor3 = Ui.PanelColor
	panel.Parent = parent
	AddCorner(panel)
	AddStroke(panel, Enum.ApplyStrokeMode.Border, palette.White)
	local label = MakeLabel(panel, UDim2.fromScale(0.88, 0.8), UDim2.fromScale(0.06, 0.1), maxTextSize)
	return panel, label
end

local function MakeButton(parent: Instance, text: string, size: UDim2, position: UDim2, fill: Color3, maxTextSize: number): (TextButton, TextLabel)
	local button = Instance.new("TextButton")
	button.Size = size
	button.Position = position
	button.BackgroundColor3 = fill
	button.AutoButtonColor = true
	button.Text = ""
	button.Parent = parent
	AddCorner(button)
	AddStroke(button, Enum.ApplyStrokeMode.Border, palette.White)
	local label = MakeLabel(button, UDim2.fromScale(0.86, 0.72), UDim2.fromScale(0.07, 0.14), maxTextSize)
	label.Text = text
	return button, label
end

-- Panel-coloured bar with a fill (resized by the caller) under a label.
local function MakeBar(parent: Instance, size: UDim2, fillColor: Color3): (Frame, Frame, TextLabel)
	local bar = Instance.new("Frame")
	bar.Size = size
	bar.BackgroundColor3 = Ui.PanelColor
	bar.ClipsDescendants = true
	bar.Parent = parent
	AddCorner(bar)
	AddStroke(bar, Enum.ApplyStrokeMode.Border, palette.White)
	local fill = Instance.new("Frame")
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = fillColor
	fill.BorderSizePixel = 0
	fill.Parent = bar
	AddCorner(fill)
	local label = MakeLabel(bar, UDim2.fromScale(0.9, 0.8), UDim2.fromScale(0.05, 0.1), 30)
	label.ZIndex = 2
	return bar, fill, label
end

local function FormatCash(amount: number): string
	local digits = string.format("%d", math.abs(amount))
	local grouped = digits:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if grouped:sub(1, 1) == "," then
		grouped = grouped:sub(2)
	end
	return (amount < 0 and "-$" or "$") .. grouped
end

local function FormatTime(seconds: number): string
	local whole = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", whole // 60, whole % 60)
end

---------------------------------------------------------------------------
-- HUD (left column; car column top right; REFUEL / REPAIR bottom right, left of
-- the jump button; speed and danger meter at the bottom centre; the thumbstick is
-- bottom-left)
---------------------------------------------------------------------------
local hudGui = Instance.new("ScreenGui")
hudGui.Name = "NightRunHud"
hudGui.ResetOnSpawn = false
hudGui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
hudGui.DisplayOrder = 10
hudGui.Enabled = false
hudGui.Parent = player:WaitForChild("PlayerGui")

local function MakeColumn(anchorX: number, position: UDim2, height: number): Frame
	local frame = Instance.new("Frame")
	frame.AnchorPoint = Vector2.new(anchorX, 0)
	frame.Position = position
	frame.Size = UDim2.fromScale(0.2, height)
	frame.BackgroundTransparency = 1
	frame.Parent = hudGui
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0.025, 0)
	layout.Parent = frame
	return frame
end

local column = MakeColumn(0, UDim2.new(0, 12, 0, 8), 0.62)
AddSizeLimit(column, Vector2.new(120, 180), Vector2.new(260, 380))

local rowSize = UDim2.fromScale(1, 0.18)
local nightPanel, nightLabel = MakePanel(column, rowSize, UDim2.new(), 30)
nightPanel.LayoutOrder = 1
local timePanel, timeLabel = MakePanel(column, rowSize, UDim2.new(), 30)
timePanel.LayoutOrder = 2
local distancePanel, distanceLabel = MakePanel(column, rowSize, UDim2.new(), 30)
distancePanel.LayoutOrder = 3
local cashPanel, cashLabel = MakePanel(column, rowSize, UDim2.new(), 30)
cashPanel.LayoutOrder = 4
local leaveButton = MakeButton(column, "LEAVE RUN", UDim2.fromScale(0.8, 0.15), UDim2.new(), palette.Dark, 22)
leaveButton.LayoutOrder = 5

-- Car column, top right: fuel, health, failures, and the parts found (mornings).
local carColumn = MakeColumn(1, UDim2.new(1, -12, 0, 8), 0.4)
AddSizeLimit(carColumn, Vector2.new(120, 150), Vector2.new(260, 320))
local fuelBar, fuelFill, fuelLabel = MakeBar(carColumn, UDim2.fromScale(1, 0.15), palette.Yellow)
fuelBar.LayoutOrder = 1
local healthBar, healthFill, healthLabel = MakeBar(carColumn, UDim2.fromScale(1, 0.15), palette.Green)
healthBar.LayoutOrder = 2
healthLabel.Text = "CAR"
local failureLabel = MakeLabel(carColumn, UDim2.fromScale(1, 0.24), UDim2.new(), 24)
failureLabel.TextColor3 = palette.Red
failureLabel.LayoutOrder = 3
local partsLabel = MakeLabel(carColumn, UDim2.fromScale(1, 0.38), UDim2.new(), 22)
partsLabel.RichText = true
partsLabel.TextYAlignment = Enum.TextYAlignment.Top
partsLabel.LayoutOrder = 4

-- Big thumb buttons, bottom right just left of the mobile jump button: a row of crew
-- pings (crew of 2+), then REFUEL and REPAIR (hidden for the driver of a crew at night).
local actions = Instance.new("Frame")
actions.AnchorPoint = Vector2.new(1, 1)
actions.Position = UDim2.new(1, -110, 1, -16)
actions.Size = UDim2.fromScale(0.15, 0.4)
actions.BackgroundTransparency = 1
actions.Parent = hudGui
AddSizeLimit(actions, Vector2.new(110, 150), Vector2.new(200, 250))
local pingButtons = {}
for index, text in NR.Pings do
	local width = 1 / #NR.Pings
	local button = MakeButton(actions, text, UDim2.fromScale(width - 0.03, 0.2), UDim2.fromScale((index - 1) * width, 0), palette.Purple, 18)
	button.Activated:Connect(function()
		remote:FireServer("Ping", index)
	end)
	table.insert(pingButtons, button)
end
local refuelButton, refuelLabel = MakeButton(actions, "REFUEL", UDim2.fromScale(1, 0.36), UDim2.fromScale(0, 0.24), palette.Orange, 34)
local repairButton, repairLabel = MakeButton(actions, "REPAIR", UDim2.fromScale(1, 0.36), UDim2.fromScale(0, 0.64), palette.Blue, 34)

-- Bottom centre: speed above a wide danger meter.
local bottom = Instance.new("Frame")
bottom.AnchorPoint = Vector2.new(0.5, 1)
bottom.Position = UDim2.new(0.5, 0, 1, -12)
bottom.Size = UDim2.fromScale(0.42, 0.2)
bottom.BackgroundTransparency = 1
bottom.Parent = hudGui
AddSizeLimit(bottom, Vector2.new(220, 70), Vector2.new(560, 130))

local speedLabel = MakeLabel(bottom, UDim2.fromScale(1, 0.48), UDim2.fromScale(0, 0), 44)

local meter = Instance.new("Frame")
meter.AnchorPoint = Vector2.new(0.5, 1)
meter.Position = UDim2.fromScale(0.5, 1)
meter.Size = UDim2.fromScale(1, 0.46)
meter.BackgroundColor3 = Ui.PanelColor
meter.ClipsDescendants = true
meter.Parent = bottom
AddCorner(meter)
local meterStroke = AddStroke(meter, Enum.ApplyStrokeMode.Border, palette.White)
local meterScale = Instance.new("UIScale")
meterScale.Parent = meter

local meterFill = Instance.new("Frame")
meterFill.Size = UDim2.fromScale(0, 1)
meterFill.BackgroundColor3 = palette.Green
meterFill.BorderSizePixel = 0
meterFill.Parent = meter
AddCorner(meterFill)

local meterLabel = MakeLabel(meter, UDim2.fromScale(0.9, 0.8), UDim2.fromScale(0.05, 0.1), 30)
meterLabel.ZIndex = 2
meterLabel.Text = "BANDITS"

-- Morning: a line of text and CASH OUT at the top centre, out of the way of looting.
local morningLabel = MakeLabel(hudGui, UDim2.fromScale(0.5, 0.07), UDim2.fromScale(0.25, 0.02), 34)
morningLabel.Visible = false
local cashOutButton, cashOutLabel = MakeButton(hudGui, "CASH OUT", UDim2.fromScale(0.22, 0.11), UDim2.fromScale(0.39, 0.1), palette.Green, 44)
cashOutButton.Visible = false

-- Short messages: loot found, refusals.
local toastLabel = MakeLabel(hudGui, UDim2.fromScale(0.5, 0.07), UDim2.fromScale(0.25, 0.24), 34)
toastLabel.TextColor3 = palette.Yellow
toastLabel.Visible = false
local toastToken = 0

local function ShowToast(text: string)
	toastToken += 1
	local mine = toastToken
	toastLabel.Text = text
	toastLabel.Visible = true
	task.delay(Ui.NotifySeconds, function()
		if toastToken == mine then
			toastLabel.Visible = false
		end
	end)
end

cashOutButton.Activated:Connect(function()
	remote:FireServer("CashOut")
end)
leaveButton.Activated:Connect(function()
	remote:FireServer("Leave")
end)
refuelButton.Activated:Connect(function()
	remote:FireServer("Refuel")
end)
repairButton.Activated:Connect(function()
	remote:FireServer("Repair")
end)

---------------------------------------------------------------------------
-- Fade and result card (full screen, above everything)
---------------------------------------------------------------------------
local fadeGui = Instance.new("ScreenGui")
fadeGui.Name = "NightRunFade"
fadeGui.ResetOnSpawn = false
fadeGui.ScreenInsets = Enum.ScreenInsets.None
fadeGui.DisplayOrder = 30
fadeGui.Enabled = false
fadeGui.Parent = player:WaitForChild("PlayerGui")

local fade = Instance.new("Frame")
fade.Size = UDim2.fromScale(1, 1)
fade.BackgroundColor3 = Ui.StrokeColor -- black
fade.BackgroundTransparency = 1
fade.Active = true
fade.Parent = fadeGui

local resultTitle = MakeLabel(fade, UDim2.fromScale(0.8, 0.18), UDim2.fromScale(0.1, 0.3), 80)
local resultCash = MakeLabel(fade, UDim2.fromScale(0.6, 0.12), UDim2.fromScale(0.2, 0.52), 56)
resultCash.TextColor3 = palette.Yellow
local resultParts = MakeLabel(fade, UDim2.fromScale(0.6, 0.08), UDim2.fromScale(0.2, 0.66), 40)

local RESULT_TITLES = {
	Caught = "The bandits caught up!",
	Lost = "Off the road!",
	Win = "You reached the summit!",
	CashOut = "Cashed out!",
	Left = "Run over",
}

---------------------------------------------------------------------------
-- Looped sounds (only those whose asset exists): engine by speed, and wind.
---------------------------------------------------------------------------
local LOOP_NAMES = { "EngineIdle", "EngineHigh", "Wind" }
local loops = {} -- name -> { sound, volume } while a run lasts

local function StartLoops()
	for _, name in LOOP_NAMES do
		local sound = Look.PlayLoop(name)
		if sound then
			loops[name] = { sound = sound, volume = sound.Volume }
			sound.Volume = 0
		end
	end
end

local function StopLoops()
	for _, loop in loops do
		loop.sound:Destroy()
	end
	table.clear(loops)
end

local function SetLoop(name: string, level: number, pitch: number)
	local loop = loops[name]
	if loop then
		loop.sound.Volume = loop.volume * level
		loop.sound.PlaybackSpeed = pitch
	end
end

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------
local active = false
local phase = "Night"
local night = 0
local danger = 0 -- last value from the server
local shownDanger = 0 -- smoothed for display
local lastDanger = 0
local filling = false
local speedKmh = 0
local hasParts = false
local roadY = 0
local buggy: Model? = nil -- the bandit buggy, local set dressing (see UpdateBuggy)

local function SetMorningUi(isMorning: boolean)
	morningLabel.Visible = isMorning
	cashOutButton.Visible = isMorning
	partsLabel.Visible = isMorning and hasParts
end

local function OnStarted(payload)
	active = true
	phase = "Night"
	night = 0
	danger, shownDanger, lastDanger = 0, 0, 0
	filling = false
	hasParts = false
	partsLabel.Text = ""
	SetMorningUi(false)
	toastLabel.Visible = false
	nightLabel.Text = ""
	timeLabel.Text = ""
	distanceLabel.Text = ""
	cashLabel.Text = ""
	speedLabel.Text = ""
	failureLabel.Text = ""
	hudGui.Enabled = true
	StopLoops()
	StartLoops()
	speedKmh = 0
	roadY = tonumber(payload.RoadY) or 0
	Look.Apply("NightRun")
end

local function OnState(payload)
	if not active then
		return
	end
	local newPhase = payload.Phase
	if newPhase ~= phase then
		if newPhase == "Morning" then
			Look.Sunrise()
		elseif newPhase == "Night" then
			Look.Dusk()
		end
		phase = newPhase
		SetMorningUi(phase == "Morning")
	end
	local newNight = tonumber(payload.Night) or 0
	if newNight ~= night then
		night = newNight
		-- Later nights have thicker fog (Config.NightRun.Ramp).
		local row = NR.Ramp[night]
		local atmosphere = Lighting:FindFirstChild(ATMOSPHERE_NAME)
		if row and row.Fog and atmosphere and atmosphere:IsA("Atmosphere") then
			atmosphere.Density = row.Fog
		end
	end
	local newDanger = tonumber(payload.Danger) or 0
	filling = newDanger > lastDanger
	lastDanger = newDanger
	danger = newDanger

	local timeLeft = tonumber(payload.TimeLeft) or 0
	speedKmh = tonumber(payload.Speed) or 0
	speedLabel.Text = string.format("%d km/h  (min %d)", speedKmh, tonumber(payload.MinSpeed) or 0)
	nightLabel.Text = string.format("Night %d / %d", night, tonumber(payload.Nights) or 0)
	timeLabel.Text = (phase == "Morning" and "Morning " or "Night ") .. FormatTime(timeLeft)
	distanceLabel.Text = string.format("%.1f km", tonumber(payload.Distance) or 0)
	cashLabel.Text = "Run " .. FormatCash(tonumber(payload.Cash) or 0)

	if phase == "Morning" then
		if timeLeft <= NR.HornSeconds then
			-- TODO(Studio): horn sound from the car; needs an asset id in Config.
			morningLabel.Text = string.format("HONK! Back on the road in %d", math.ceil(timeLeft))
		else
			morningLabel.Text = "MORNING! Loot the stop, or cash out."
		end
	end

	local fuel = math.clamp(tonumber(payload.Fuel) or 0, 0, 1)
	local lowFuel = fuel < NR.LowFuel
	fuelFill.Size = UDim2.fromScale(fuel, 1)
	fuelFill.BackgroundColor3 = lowFuel and palette.Red or palette.Yellow
	fuelLabel.Text = fuel <= 0 and "OUT OF FUEL!" or lowFuel and "LOW FUEL!" or "FUEL"

	local health = math.clamp(tonumber(payload.Health) or 0, 0, 1)
	healthFill.Size = UDim2.fromScale(health, 1)
	healthFill.BackgroundColor3 = palette.Red:Lerp(palette.Green, health)

	local lines = {}
	if typeof(payload.Failures) == "table" then
		for _, kind in payload.Failures do
			table.insert(lines, FAILURE_TEXT[kind] or tostring(kind))
		end
	end
	failureLabel.Text = table.concat(lines, "\n")

	local job = payload.Job
	local jobLeft = math.ceil(tonumber(payload.JobLeft) or 0)
	refuelLabel.Text = job == "Refuel" and string.format("POURING %d", jobLeft) or string.format("REFUEL x%d", tonumber(payload.Cans) or 0)
	repairLabel.Text = job == "Repair" and string.format("FIXING %d", jobLeft) or string.format("REPAIR x%d", tonumber(payload.Kits) or 0)

	-- Crew: the driver drives, passengers refuel and repair (solo does both).
	local crew = tonumber(payload.Crew) or 1
	local canFix = crew <= 1 or payload.Driver ~= player.UserId or phase == "Morning"
	refuelButton.Visible = canFix
	repairButton.Visible = canFix
	for _, button in pingButtons do
		button.Visible = crew > 1
	end
	cashOutLabel.Text = if crew > 1
		then string.format("VOTE CASH OUT %d/%d", tonumber(payload.Votes) or 0, tonumber(payload.VotesNeeded) or 0)
		else "CASH OUT"
end

local function OnFound(payload)
	ShowToast(tostring(payload.Text))
	if typeof(payload.Parts) ~= "table" then
		return
	end
	local lines = { "ROAD PARTS (kept at the summit)" }
	for _, part in payload.Parts do
		if Parts.IsPart(part) then
			local rarity = Config.Rarities[part.Rarity]
			table.insert(lines, string.format('<font color="#%s">%s %s %s</font>', rarity.Color:ToHex(), rarity.Name, part.Slot, Parts.Grade(part)))
		end
	end
	partsLabel.Text = table.concat(lines, "\n")
	hasParts = #lines > 1
	SetMorningUi(phase == "Morning")
end

local function OnEnded(payload)
	active = false
	hudGui.Enabled = false
	if buggy then
		buggy.Parent = nil
	end
	StopLoops()
	resultTitle.Text = RESULT_TITLES[payload.Result] or "Run over"
	resultCash.Text = string.format("+%s   +%d Chrome", FormatCash(tonumber(payload.Cash) or 0), tonumber(payload.Chrome) or 0)
	local parts = tonumber(payload.Parts) or 0
	local scraps = tonumber(payload.Scraps) or 0
	resultParts.Text = if parts > 0
		then string.format("%d road part%s sent to your garage", parts, parts == 1 and "" or "s")
		elseif scraps > 0 then string.format("Road parts lost: +%d Scraps instead", scraps)
		else ""
	local texts = { resultTitle, resultCash, resultParts }
	for _, label in texts do
		label.TextTransparency = 1
	end
	fade.BackgroundTransparency = 1
	fadeGui.Enabled = true

	local fadeInfo = TweenInfo.new(FADE_SECONDS)
	TweenService:Create(fade, fadeInfo, { BackgroundTransparency = 0 }):Play()
	for _, label in texts do
		TweenService:Create(label, fadeInfo, { TextTransparency = 0 }):Play()
	end

	task.delay(FADE_SECONDS + RESULT_SECONDS, function()
		if active then
			return -- a new run already started; it owns the screen now
		end
		-- Back in the garage by now: restore the daytime look, then fade the black away.
		Look.Apply("LootAndRun")
		TweenService:Create(fade, fadeInfo, { BackgroundTransparency = 1 }):Play()
		for _, label in texts do
			TweenService:Create(label, fadeInfo, { TextTransparency = 1 }):Play()
		end
		task.delay(FADE_SECONDS, function()
			if not active then
				fadeGui.Enabled = false
			end
		end)
	end)
end

remote.OnClientEvent:Connect(function(payload)
	if typeof(payload) ~= "table" then
		return
	end
	if payload.Type == "Started" then
		fadeGui.Enabled = false
		OnStarted(payload)
	elseif payload.Type == "State" then
		OnState(payload)
	elseif payload.Type == "Found" then
		if active then
			OnFound(payload)
		end
	elseif payload.Type == "Ping" then
		local text = NR.Pings[tonumber(payload.Index) or 0]
		if active and text then
			ShowToast(string.format("%s: %s", tostring(payload.From), text))
		end
	elseif payload.Type == "Error" then
		-- Before a run, ModeSelect shows errors; during one, they show here.
		if active then
			ShowToast(tostring(payload.Text))
		end
	elseif payload.Type == "Ended" then
		OnEnded(payload)
	end
end)

---------------------------------------------------------------------------
-- Per-frame: meter animation, sound levels and wheels
---------------------------------------------------------------------------

-- Turns the car model's wheels (the server's "WheelWeld" welds at each axle) by speed, and
-- the front pair by the driver's steering. Local only.
local WHEEL_RADIUS = 1.4 -- studs; 1 stud/s is about 1 km/h
local MAX_STEER = math.rad(30)
local wheelCar: Instance? = nil
local wheels: { { weld: Weld, rest: CFrame, steers: boolean } } = {}
local wheelAngle = 0

local function SpinWheels(seatPart: BasePart?, dt: number)
	local car = seatPart and seatPart.Parent
	if car ~= wheelCar then
		wheelCar = car
		table.clear(wheels)
		for _, d in (if car then car:GetDescendants() else {}) do
			if d:IsA("Weld") and d.Name == "WheelWeld" and d.Part1 then
				table.insert(wheels, { weld = d, rest = d.C0, steers = d.Part1:GetAttribute("SteerMax") ~= nil })
			end
		end
	end
	if not car then
		return
	end
	wheelAngle = (wheelAngle - speedKmh / WHEEL_RADIUS * dt) % (2 * math.pi) -- top of the wheel moves forward (-Z)
	local driverSeat = car:FindFirstChild("DriverSeat")
	local steer = if driverSeat and driverSeat:IsA("VehicleSeat") then -driverSeat.SteerFloat * MAX_STEER else 0
	for _, wheel in wheels do
		wheel.weld.C0 = wheel.rest * CFrame.Angles(0, if wheel.steers then steer else 0, 0) * CFrame.Angles(wheelAngle, 0, 0)
	end
end

-- Bandit buggy: set dressing only, never touches the car. At night it trails the car down
-- the road, closer as the danger meter fills, with a Bandit in the driver's seat.
local BANDIT_HIP = 1.8 -- studs from the Bandit's base to its leg hinges (PARTS.md LegL/LegR)
local buggyPivot = CFrame.identity -- the buggy's pivot with its base at the origin
local buggyX = 0

local function MakeBuggy(): Model?
	local model = Assets.Place("BanditBuggy", CFrame.identity)
	if not model then
		return nil
	end
	local seat = model:FindFirstChild("SeatDriver", true)
	if seat and seat:IsA("BasePart") then
		Assets.Place("Bandit", CFrame.new(seat.Position - Vector3.new(0, BANDIT_HIP, 0)), model)
	end
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.CanCollide = false -- the driver's client simulates the car: Collider helpers would hit it
			part.CanTouch = false
			part.CanQuery = false
			if string.match(part.Name, "_On$") then
				part.Transparency = tonumber(part:GetAttribute("ShowTransparency")) or 0 -- headlights on
			end
		end
	end
	buggyPivot = model:GetPivot()
	return model
end

local function UpdateBuggy(root: BasePart?, dt: number)
	if not root or phase ~= "Night" or shownDanger < NRArt.BanditShowAt then
		if buggy then
			buggy.Parent = nil
		end
		return
	end
	buggy = buggy or MakeBuggy()
	local model = buggy
	if not model then
		return
	end
	if not model.Parent then
		buggyX = root.Position.X
	end
	buggyX += (root.Position.X - buggyX) * math.min(1, dt * 2)
	local distance = NRArt.BanditFarStuds + (NRArt.BanditNearStuds - NRArt.BanditFarStuds) * shownDanger
	local at = Vector3.new(buggyX, roadY, root.Position.Z - distance)
	model:PivotTo(CFrame.lookAt(at, at + Vector3.zAxis) * buggyPivot) -- the road runs +Z
	model.Parent = workspace
end

-- Tumbleweeds (server-placed, tagged): roll across the road and wrap round, turning on the
-- Weed hinge (axle = the model's X, so it rolls along its front).
local TUMBLEWEED_VIEW = 400 -- studs; farther ones are left still
local tumbleHinges: { [Instance]: CFrame } = setmetatable({}, { __mode = "k" }) :: any

local function RollTumbleweeds(root: BasePart)
	local t = os.clock()
	for _, model in CollectionService:GetTagged("NightRunTumbleweed") do
		local start, distance = model:GetAttribute("RollStart"), model:GetAttribute("RollDistance")
		if not model:IsA("Model") or typeof(start) ~= "CFrame" or type(distance) ~= "number" or distance <= 0 then
			continue
		end
		if (start.Position - root.Position).Magnitude > TUMBLEWEED_VIEW then
			continue
		end
		local hinge = tumbleHinges[model]
		if not hinge then
			local weed = model:FindFirstChild("Weed", true)
			if not (weed and weed:IsA("BasePart")) then
				continue
			end
			hinge = model:GetPivot():ToObjectSpace(weed:GetPivot())
			tumbleHinges[model] = hinge
		end
		local s = (t * NRArt.TumbleweedSpeed + (start.Position.Z % distance)) % distance
		-- Rolling toward -Z, the top moves forward: a negative turn about +X.
		model:PivotTo(start * CFrame.new(0, 0, -s) * hinge * CFrame.Angles(-s / math.max(hinge.Position.Y, 0.5), 0, 0) * hinge:Inverse())
	end
end

RunService.RenderStepped:Connect(function(dt)
	if not active then
		return
	end
	shownDanger += (danger - shownDanger) * math.min(1, dt * 10)

	meterFill.Size = UDim2.fromScale(shownDanger, 1)
	meterFill.BackgroundColor3 = palette.Green:Lerp(palette.Red, shownDanger)
	local t = os.clock()
	if filling and phase == "Night" then
		meterScale.Scale = 1 + 0.06 * math.abs(math.sin(t * 8))
		meterStroke.Color = palette.Red
		meterLabel.Text = "BANDITS ARE CATCHING UP!"
	else
		meterScale.Scale = 1
		meterStroke.Color = palette.White
		meterLabel.Text = "BANDITS"
	end

	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	SpinWheels(humanoid and humanoid.SeatPart, dt)
	UpdateBuggy(humanoid and humanoid.SeatPart, dt) -- only behind the car, not a member on foot
	local root = character and character.PrimaryPart
	if root then
		RollTumbleweeds(root)
	end

	local revs = math.clamp(speedKmh / NR.TopSpeedKmh, 0, 1)
	SetLoop("EngineIdle", 1 - revs, 1)
	SetLoop("EngineHigh", revs, 0.8 + 0.6 * revs)
	SetLoop("Wind", revs, 1)
end)
