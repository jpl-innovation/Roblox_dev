--!strict
-- Roadside: the valley's four shops, one drive-up job each (Config.Roadside). Each job is a
-- LootPrompt with DriverOnly on the shop's Town.Shops marker; every press is checked here (the
-- player drives their own car within Range of the marker) and Cash is spent only through
-- PlayerData.AddCash, after every other check passed. Answers go out through Garages.Notify.
--
--   Nuts N Bolts  sells the rack cargo of the wanted slot at Bonus x the Scrapyard price
--                 (Loot.server sells it: LootEvents.SellCargo). The slot changes every
--                 WantedSeconds by the clock (RoadsideRules.Wanted), so every server agrees.
--   Pie Hill      a pie: top speed +SpeedPercent for Seconds (Cars.SetBoost "Speed").
--   Hubcap Hut    grippy tyres for Seconds: less uphill speed lost (Cars.SetBoost "Climb"/"Tow").
--   Paint Pot     the next colour of Paint.Colors on the car (Cars.SetColor), saved in
--                 PlayerData (Paint) and put back on every car the player spawns.
-- Pies and tyres never stack: one at a time, the next Cooldown seconds after it wears off.
-- Each shop's art (Town.Dressing.ShopN) gets its ShopLamp_On twins lit and a floating label.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local RoadsideRules = require(Shared:WaitForChild("RoadsideRules"))
local Cars = require(script.Parent.Cars)
local Garages = require(script.Parent.Garages)
local PlayerData = require(script.Parent.PlayerData)
local LootEvents = require(script.Parent.LootEvents)

local R = Config.Roadside
local MARKER_WAIT = 120 -- seconds for HillMap's Town (the TestTrack map has no shops)
local HEIGHT_LIMIT = 10 -- studs between car and marker that still count as at the shop
local RANGE_SLACK = 4 -- extra studs the server allows over the prompt's range (lag)
local PRESS_COOLDOWN = 1 -- seconds between one player's shop presses

type Effect = { endsAt: number, readyAt: number }
local effects: { [Player]: { [string]: Effect } } = {}
local lastPress: { [Player]: number } = {}

-- The player's own car, only while they sit alive in its driver seat within range of marker.
local function DrivingAt(player: Player, marker: BasePart): boolean
	local now = os.clock()
	if now - (lastPress[player] or -math.huge) < PRESS_COOLDOWN then
		return false
	end
	lastPress[player] = now
	local car = Cars.Of(player)
	local occupant = car and car.Seat.Occupant
	if not (car and occupant and occupant.Parent == player.Character and occupant.Health > 0) then
		return false
	end
	local d = car.Root.Position - marker.Position
	return math.abs(d.Y) <= HEIGHT_LIMIT and d.X * d.X + d.Z * d.Z <= (R.Range + RANGE_SLACK) ^ 2
end

local function Pay(player: Player, price: number): boolean
	if PlayerData.AddCash(player, -price) then
		return true
	end
	Garages.Notify(player, string.format("That costs $%d.", price))
	return false
end

-- A timed effect: apply(true) now, apply(false) after row.Seconds.
local function BuyTimed(player: Player, kind: string, row: { Price: number, Seconds: number, Cooldown: number }, apply: (boolean) -> (), done: string)
	local mine = effects[player] or {}
	effects[player] = mine
	local now = os.clock()
	local current = mine[kind]
	if current and now < current.endsAt then
		Garages.Notify(player, string.format("Still going: %d s left.", math.ceil(current.endsAt - now)))
		return
	elseif current and now < current.readyAt then
		Garages.Notify(player, string.format("Come back in %d s.", math.ceil(current.readyAt - now)))
		return
	end
	if not Pay(player, row.Price) then
		return
	end
	local entry = { endsAt = now + row.Seconds, readyAt = now + row.Seconds + row.Cooldown }
	mine[kind] = entry
	apply(true)
	Garages.Notify(player, done)
	task.delay(row.Seconds, function()
		if mine[kind] == entry then
			apply(false) -- a player who left has no Cars profile: nothing happens
		end
	end)
end

local function Pie(player: Player)
	BuyTimed(player, "Pie", R.Pie, function(on)
		Cars.SetBoost(player, "Speed", if on then 1 + R.Pie.SpeedPercent / 100 else nil)
	end, string.format("Pie power! +%d%% top speed for %d s.", R.Pie.SpeedPercent, R.Pie.Seconds))
end

local function Tyres(player: Player)
	BuyTimed(player, "Tyres", R.Tyres, function(on)
		Cars.SetBoost(player, "Climb", if on then R.Tyres.ClimbScale else nil)
		Cars.SetBoost(player, "Tow", if on then R.Tyres.TowScale else nil)
	end, string.format("Grippy tyres on: hills feel flatter for %d s.", R.Tyres.Seconds))
end

local function Paint(player: Player)
	local profile = PlayerData.Get(player)
	if not profile then
		return
	end
	local index = RoadsideRules.NextPaint(profile.Paint, #R.Paint.Colors)
	if not Pay(player, R.Paint.Price) then
		return
	end
	PlayerData.SetPaint(player, index)
	local row = R.Paint.Colors[index]
	Cars.SetColor(player, row.Color)
	Garages.Notify(player, string.format("Fresh coat of %s!", row.Name))
end

local function Wanted(): string
	return (RoadsideRules.Wanted(os.time(), R.Bolts.WantedSeconds, Config.Slots))
end

local function SellWanted(player: Player, marker: BasePart)
	LootEvents.SellCargo:Fire(player, marker.Position, R.Range, Wanted(), R.Bolts.Bonus)
end

-- Saved paint goes back on every car the player gets (Driving spawns it in the garage colour).
Cars.CarAdded:Connect(function(car: Cars.Car)
	local profile = PlayerData.Get(car.Owner)
	local row = profile and R.Paint.Colors[profile.Paint]
	if row then
		Cars.SetColor(car.Owner, row.Color)
	end
end)

Players.PlayerRemoving:Connect(function(player)
	effects[player] = nil
	lastPress[player] = nil
end)

---------------------------------------------------------------------------
-- The shops
---------------------------------------------------------------------------
local function Prompt(marker: BasePart, action: string, object: string): ProximityPrompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = action
	prompt.ObjectText = object
	prompt.MaxActivationDistance = R.Range
	prompt.RequiresLineOfSight = false
	prompt.HoldDuration = 0.5 -- no buying by accident while driving past
	prompt.Exclusivity = Enum.ProximityPromptExclusivity.AlwaysShow
	prompt.KeyboardKeyCode = Enum.KeyCode.F
	prompt.GamepadKeyCode = Enum.KeyCode.ButtonY
	prompt:SetAttribute("DriverOnly", true)
	CollectionService:AddTag(prompt, "LootPrompt") -- before parenting: Main's prompt tidy checks the tag
	prompt.Parent = marker
	return prompt
end

local function Label(marker: BasePart, text: string): TextLabel
	local gui = Instance.new("BillboardGui")
	gui.Name = "ShopLabel"
	gui.Size = UDim2.fromScale(16, 4) -- studs
	gui.StudsOffsetWorldSpace = Vector3.new(0, R.LabelHeight, 0)
	gui.LightInfluence = 0
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Config.Ui.Font
	label.TextColor3 = Config.Ui.TextColor
	label.TextScaled = true
	label.Text = text
	local stroke = Instance.new("UIStroke")
	stroke.Color = Config.Ui.StrokeColor
	stroke.Thickness = Config.Ui.StrokeThickness
	stroke.Parent = label
	label.Parent = gui
	gui.Parent = marker
	return label
end

-- Shows every ShopLamp_On twin in the shop's art (Garages.Light's way, for each of them).
local function LightLamps(art: Instance?)
	if not art then
		return
	end
	for _, part in art:GetDescendants() do
		if part.Name == "ShopLamp_On" and part:IsA("BasePart") then
			local shown = part:GetAttribute("ShowTransparency")
			part.Transparency = if type(shown) == "number" then shown else 0
			for _, light in part:GetChildren() do
				if light:IsA("Light") then
					light.Enabled = true
				end
			end
		end
	end
end

local world = workspace:WaitForChild("NightThiefWorld", MARKER_WAIT)
local town = world and world:WaitForChild("Town", MARKER_WAIT)
local shops = town and town:FindFirstChild("Shops")
if not (town and shops) then
	warn("Roadside: no NightThiefWorld.Town.Shops; the roadside shops are closed")
	return
end
local dressing = town:FindFirstChild("Dressing")

local function Open(row: { Shop: string, Name: string }, action: string, text: string, use: (Player, BasePart) -> ()): (ProximityPrompt?, TextLabel?)
	local marker = shops:FindFirstChild(row.Shop)
	if not (marker and marker:IsA("BasePart")) then
		warn("Roadside: no Town.Shops." .. row.Shop .. "; " .. row.Name .. " is closed")
		return nil, nil
	end
	LightLamps(dressing and dressing:FindFirstChild(row.Shop))
	local prompt = Prompt(marker, action, row.Name)
	prompt.Triggered:Connect(function(player)
		if DrivingAt(player, marker) then
			use(player, marker)
		end
	end)
	return prompt, Label(marker, row.Name .. "\n" .. text)
end

Open(R.Pie, string.format("Buy a pie ($%d)", R.Pie.Price), string.format("Pie: +%d%% top speed, $%d", R.Pie.SpeedPercent, R.Pie.Price), Pie)
Open(R.Tyres, string.format("Grippy tyres ($%d)", R.Tyres.Price), string.format("Grippy tyres for hills, $%d", R.Tyres.Price), Tyres)
Open(R.Paint, string.format("Repaint ($%d)", R.Paint.Price), string.format("New colour, $%d", R.Paint.Price), Paint)

local boltsPrompt, boltsLabel = Open(R.Bolts, "Sell", "", SellWanted)
if boltsPrompt and boltsLabel then
	while true do
		local slot, left = RoadsideRules.Wanted(os.time(), R.Bolts.WantedSeconds, Config.Slots)
		boltsPrompt.ActionText = string.format("Sell %s parts (%dx)", slot, R.Bolts.Bonus)
		boltsLabel.Text = string.format("%s\nBuying %s parts at %dx", R.Bolts.Name, slot, R.Bolts.Bonus)
		task.wait(left)
	end
end
