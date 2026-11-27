-- HUD: Cash, Car Level, Chrome and Scraps pills at the top, plus a toast for server messages.
-- Each pill is a chunky toy key with its own icon and colour; a value change bumps the number
-- and floats the difference ("+$120", "-50") under the pill. Placement: Ui.HudLayout.
-- Display only: nothing here is ever sent to the server.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local UiStyle = require(script.Parent:WaitForChild("Ui"))
local Ui = Config.Ui
local colors = UiStyle.Colors

local TOAST_DISPLAY_ORDER = 17

local notify = ReplicatedStorage:WaitForChild("Notify")
local player = Players.LocalPlayer

local function makeGui(name, displayOrder)
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets -- stay clear of the Roblox top bar
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = displayOrder
	gui.Parent = player:WaitForChild("PlayerGui")
	return gui
end

local hudGui = makeGui("NightThiefHud", 0)

-- The toast has its own gui above the shop panel (15) and under the mode menu (20), so shop
-- answers stay visible. It sits in a centred column under a spacer as tall as the stats.
local toastColumn = Instance.new("Frame")
toastColumn.Size = UDim2.fromScale(1, 1)
toastColumn.BackgroundTransparency = 1
toastColumn.Parent = makeGui("NightThiefToast", TOAST_DISPLAY_ORDER)
local columnLayout = Instance.new("UIListLayout")
columnLayout.FillDirection = Enum.FillDirection.Vertical
columnLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
columnLayout.SortOrder = Enum.SortOrder.LayoutOrder
columnLayout.Padding = UDim.new(0, 8)
columnLayout.Parent = toastColumn
local toastSpacer = Instance.new("Frame")
toastSpacer.LayoutOrder = 1
toastSpacer.BackgroundTransparency = 1
toastSpacer.Parent = toastColumn

---------------------------------------------------------------------------
-- Cash, Car Level, Chrome and Scraps
---------------------------------------------------------------------------
local statsRow = Instance.new("Frame")
statsRow.BackgroundTransparency = 1
statsRow.Parent = hudGui

local statsGrid = Instance.new("UIGridLayout")
statsGrid.SortOrder = Enum.SortOrder.LayoutOrder
statsGrid.CellPadding = UDim2.fromOffset(Ui.StatGap, Ui.StatGap)
statsGrid.Parent = statsRow

local stats = {}

local function makeStat(order, icon, caption, color)
	local holder = Instance.new("Frame") -- the grid cell; the pill pops inside it
	holder.LayoutOrder = order
	holder.BackgroundTransparency = 1
	holder.Parent = statsRow

	local pill = Instance.new("Frame")
	pill.AnchorPoint = Vector2.new(0.5, 0.5)
	pill.Position = UDim2.fromScale(0.5, 0.5)
	pill.Size = UDim2.fromScale(1, 1)
	pill.Parent = holder
	local face = UiStyle.Chunky(pill, color)
	local scale = Instance.new("UIScale")
	scale.Parent = pill

	UiStyle.Icon(icon, face, UDim2.fromScale(0.8, 0.8), UDim2.new(0, 6, 0.1, 0))
	local captionLabel = UiStyle.Text(face, caption, UDim2.new(), UDim2.new(), 13, { Align = Enum.TextXAlignment.Left, Color = colors.Cream, Stroke = 2, Min = 8 })
	local valueLabel = UiStyle.Text(face, "", UDim2.new(), UDim2.new(), 30, { Align = Enum.TextXAlignment.Left, Color = Color3.new(1, 1, 1), Stroke = 2 })

	local stat = { Holder = holder, Scale = scale, Caption = captionLabel, Label = valueLabel, Value = nil, BoundAt = 0 }
	table.insert(stats, stat)
	return stat
end

local cashStat = makeStat(1, "Coin", "CASH", colors.Green)
local levelStat = makeStat(2, "Gauge", "CAR LEVEL", colors.Blue)
local chromeStat = makeStat(3, "Gem", "CHROME", colors.Night)
local scrapsStat = makeStat(4, "Gear", "SCRAPS", colors.Rust)

-- Text starts right of the icon, which is 80% of the face height (the pill minus its lip).
local function fitStats()
	local screen = hudGui.AbsoluteSize
	local layout = UiStyle.HudLayout(screen.X, screen.Y, Ui)
	statsGrid.FillDirectionMaxCells = layout.PerRow
	statsGrid.CellSize = UDim2.fromOffset(layout.Pill.X, layout.Pill.Y)
	statsRow.Position = UDim2.fromOffset(layout.Stats.X, layout.Stats.Y)
	statsRow.Size = UDim2.fromOffset(layout.StatsSize.X, layout.StatsSize.Y)
	toastSpacer.Size = UDim2.fromOffset(layout.StatsSize.X, layout.Stats.Y + layout.StatsSize.Y)
	local textX = 12 + math.floor(0.8 * (layout.Pill.Y - Ui.Lip))
	for _, stat in stats do
		stat.Caption.Position = UDim2.new(0, textX, 0.08, 0)
		stat.Caption.Size = UDim2.new(1, -textX - 8, 0.32, 0)
		stat.Label.Position = UDim2.new(0, textX, 0.36, 0)
		stat.Label.Size = UDim2.new(1, -textX - 8, 0.56, 0)
	end
end
fitStats()
hudGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitStats)

local function groupDigits(amount)
	local digits = string.format("%d", math.abs(amount))
	local grouped = digits:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if grouped:sub(1, 1) == "," then
		grouped = grouped:sub(2)
	end
	return grouped
end
assert(groupDigits(1234567) == "1,234,567" and groupDigits(123) == "123")

local function formatCash(amount)
	return (amount < 0 and "-$" or "$") .. groupDigits(amount)
end

local function formatCount(amount)
	return (amount < 0 and "-" or "") .. groupDigits(amount)
end

local function formatDelta(stat, delta)
	local sign = delta < 0 and "-" or "+"
	return sign .. (stat == cashStat and "$" or "") .. groupDigits(delta)
end

-- The difference drifts down from under the pill and fades (the pills sit at the top edge).
local function floatDelta(stat, delta)
	local label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(0.5, 0)
	label.Position = UDim2.new(0.5, 0, 1, 2)
	label.Size = UDim2.new(1, 0, 0, 22)
	label.BackgroundTransparency = 1
	label.Font = Ui.Font
	label.TextSize = 22
	label.Text = formatDelta(stat, delta)
	label.TextColor3 = delta > 0 and UiStyle.Shade(colors.Green, 0.35) or colors.Tomato
	label.ZIndex = 5
	label.Parent = stat.Holder
	local stroke = UiStyle.Stroke(label, colors.Ink, 2, true)
	local info = TweenInfo.new(Ui.DeltaSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	TweenService:Create(label, info, { Position = UDim2.new(0.5, 0, 1, 2 + Ui.DeltaDrop), TextTransparency = 1 }):Play()
	TweenService:Create(stroke, info, { Transparency = 1 }):Play()
	task.delay(Ui.DeltaSeconds, function()
		label:Destroy()
	end)
end

-- No bump or delta for the first value, nor while the save is still loading in.
local function show(stat, value, format)
	local old = stat.Value
	stat.Value = value
	stat.Label.Text = format(value)
	if old == nil or value == old then
		return
	end
	UiStyle.Pop(stat.Scale)
	if os.clock() - stat.BoundAt >= Ui.DeltaGraceSeconds then
		floatDelta(stat, value - old)
	end
end

local function bind(value, stat, format)
	stat.BoundAt = os.clock()
	show(stat, value.Value, format)
	value.Changed:Connect(function(newValue)
		show(stat, newValue, format)
	end)
end

task.spawn(function()
	local leaderstats = player:WaitForChild("leaderstats")
	bind(leaderstats:WaitForChild("Cash"), cashStat, formatCash)
	bind(leaderstats:WaitForChild("CarLevel"), levelStat, formatCount)
	bind(leaderstats:WaitForChild("Chrome"), chromeStat, formatCount)
end)

-- Scraps is a player attribute, unset until the save loads (that first value shows quietly).
local function showScraps()
	local scraps = player:GetAttribute("Scraps")
	if scraps == nil then
		scrapsStat.Label.Text = formatCount(0)
	else
		show(scrapsStat, scraps, formatCount)
	end
end
scrapsStat.BoundAt = os.clock()
showScraps()
player:GetAttributeChangedSignal("Scraps"):Connect(showScraps)

---------------------------------------------------------------------------
-- Toast
---------------------------------------------------------------------------
local toast = Instance.new("Frame")
toast.LayoutOrder = 2
toast.Size = UDim2.fromScale(0.6, 0.13)
toast.Visible = false
toast.Parent = toastColumn
local toastBorder = UiStyle.Panel(toast, colors.Panel, colors.PanelDeep)
toastBorder.Thickness = Ui.Outline + 1
local toastLimit = Instance.new("UISizeConstraint")
toastLimit.MinSize = Vector2.new(260, 56)
toastLimit.MaxSize = Vector2.new(640, 88)
toastLimit.Parent = toast
local toastScale = Instance.new("UIScale")
toastScale.Parent = toast
local toastLabel = UiStyle.Text(toast, "", UDim2.new(1, -2 * Ui.CornerRadius, 1, -8), UDim2.new(0, Ui.CornerRadius, 0, 4), 36, { Min = 12 })

-- Whole-word match, longest name wins, so "Uncommon" never reads as "Common".
-- ponytail: names go into the pattern unescaped; fine for plain words, escape if a name ever has punctuation.
local function findRarity(text)
	local best
	for _, rarity in ipairs(Config.Rarities) do
		if text:find("%f[%a]" .. rarity.Name .. "%f[%A]") and (not best or #rarity.Name > #best.Name) then
			best = rarity
		end
	end
	return best
end

for _, rarity in ipairs(Config.Rarities) do
	assert(findRarity("Got " .. rarity.Name .. " Engine.") == rarity, rarity.Name)
end

local token = 0
notify.OnClientEvent:Connect(function(text)
	token += 1
	local mine = token
	local rarity = findRarity(text)
	toastBorder.Color = rarity and rarity.Color or colors.Ink
	toastLabel.Text = text
	toast.Visible = true
	UiStyle.Pop(toastScale, 0.85)
	task.delay(Ui.NotifySeconds, function()
		if token == mine then
			toast.Visible = false
		end
	end)
end)
