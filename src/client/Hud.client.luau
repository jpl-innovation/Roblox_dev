-- HUD: Cash, Car Level, Chrome and Scraps readouts at the top, plus a toast for server messages.
-- Display only: nothing here is ever sent to the server.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Ui = Config.Ui

local STAT_MIN_WIDTH = 130 -- px; narrowest pill that still reads on a phone
local STAT_MAX_WIDTH = 200 -- px
local STAT_GAP = 8 -- px between pills
local TOAST_DISPLAY_ORDER = 17

local notify = ReplicatedStorage:WaitForChild("Notify")
local player = Players.LocalPlayer

-- Column down the top-centre of the screen: stats row, then the toast.
-- Nothing sits at the bottom, so the touch jump button and prompts stay clear.
local function makeColumn(name, displayOrder)
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets -- stay clear of the Roblox top bar
	gui.DisplayOrder = displayOrder
	gui.Parent = player:WaitForChild("PlayerGui")

	local column = Instance.new("Frame")
	column.Size = UDim2.fromScale(1, 1)
	column.BackgroundTransparency = 1
	column.Parent = gui

	local columnLayout = Instance.new("UIListLayout")
	columnLayout.FillDirection = Enum.FillDirection.Vertical
	columnLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	columnLayout.SortOrder = Enum.SortOrder.LayoutOrder
	columnLayout.Padding = UDim.new(0, 8)
	columnLayout.Parent = column

	local columnPadding = Instance.new("UIPadding")
	columnPadding.PaddingTop = UDim.new(0, 8)
	columnPadding.Parent = column
	return column
end

local column = makeColumn("NightThiefHud", 0)
-- The toast has its own gui above the shop panel (15) and under the mode menu (20),
-- so shop answers stay visible. A spacer keeps it just under the stats.
local toastColumn = makeColumn("NightThiefToast", TOAST_DISPLAY_ORDER)
local toastSpacer = Instance.new("Frame")
toastSpacer.LayoutOrder = 1
toastSpacer.BackgroundTransparency = 1
toastSpacer.Parent = toastColumn

local function addStroke(parent, mode, color)
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = mode
	stroke.Color = color
	stroke.Thickness = Ui.StrokeThickness
	stroke.Parent = parent
	return stroke
end

-- Rounded panel with a coloured border and one big outlined label inside.
local function makePanel(parent, size, minSize, maxSize)
	local panel = Instance.new("Frame")
	panel.Size = size
	panel.BackgroundColor3 = Ui.PanelColor
	panel.Parent = parent

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, Ui.CornerRadius)
	corner.Parent = panel

	if minSize then
		local sizeLimit = Instance.new("UISizeConstraint")
		sizeLimit.MinSize = minSize
		sizeLimit.MaxSize = maxSize
		sizeLimit.Parent = panel
	end

	local border = addStroke(panel, Enum.ApplyStrokeMode.Border, Config.Palette.White)

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, Ui.CornerRadius)
	padding.PaddingRight = UDim.new(0, Ui.CornerRadius)
	padding.PaddingTop = UDim.new(0, 4)
	padding.PaddingBottom = UDim.new(0, 4)
	padding.Parent = panel

	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Ui.Font
	label.TextColor3 = Ui.TextColor
	label.TextScaled = true
	label.Text = ""
	label.Parent = panel

	local textLimit = Instance.new("UITextSizeConstraint")
	textLimit.MinTextSize = 12
	textLimit.MaxTextSize = 40
	textLimit.Parent = label

	addStroke(label, Enum.ApplyStrokeMode.Contextual, Ui.StrokeColor)

	return panel, label, border
end

---------------------------------------------------------------------------
-- Cash, Car Level, Chrome and Scraps
---------------------------------------------------------------------------
local statsRow = Instance.new("Frame")
statsRow.LayoutOrder = 1
statsRow.BackgroundTransparency = 1
statsRow.Parent = column

local statsGrid = Instance.new("UIGridLayout")
statsGrid.HorizontalAlignment = Enum.HorizontalAlignment.Center
statsGrid.SortOrder = Enum.SortOrder.LayoutOrder
statsGrid.CellPadding = UDim2.fromOffset(STAT_GAP, STAT_GAP)
statsGrid.Parent = statsRow

local function makeStat(order)
	local panel, label, border = makePanel(statsRow, UDim2.new())
	panel.LayoutOrder = order
	return label, border
end

local cashLabel = makeStat(1)
local levelLabel = makeStat(2)
local chromeLabel, chromeBorder = makeStat(3)
chromeBorder.Color = Config.Palette.Cyan
local scrapsLabel, scrapsBorder = makeStat(4)
scrapsBorder.Color = Config.Palette.Orange

-- Four pills in one row, or two rows of two when one row would squeeze them below
-- STAT_MIN_WIDTH. The row stays clear of the MODES and SHOP buttons on the left
-- (sized like them: 14% of the width, 96-150 px) and mirrors that gap on the right.
local function fitStats()
	local screen = column.AbsoluteSize
	local side = math.clamp(screen.X * 0.14, 96, 150) + 24
	local width = math.max(screen.X - 2 * side, 2 * STAT_MIN_WIDTH + STAT_GAP)
	local perRow = width >= 4 * STAT_MIN_WIDTH + 3 * STAT_GAP and 4 or 2
	local rows = 4 / perRow
	local pillWidth = math.floor(math.min((width - (perRow - 1) * STAT_GAP) / perRow, STAT_MAX_WIDTH))
	local pillHeight = math.floor(math.clamp(screen.Y * 0.1, 40, 64))
	statsGrid.FillDirectionMaxCells = perRow
	statsGrid.CellSize = UDim2.fromOffset(pillWidth, pillHeight)
	statsRow.Size = UDim2.fromOffset(
		perRow * pillWidth + (perRow - 1) * STAT_GAP,
		rows * pillHeight + (rows - 1) * STAT_GAP
	)
	toastSpacer.Size = statsRow.Size
end
fitStats()
column:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitStats)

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

local function formatLevel(level)
	return "Car Lv " .. level
end

local function formatChrome(amount)
	return groupDigits(amount) .. " Chrome"
end

local function formatScraps(amount)
	return groupDigits(amount) .. " Scraps"
end

local function bind(value, label, format)
	label.Text = format(value.Value)
	value.Changed:Connect(function(newValue)
		label.Text = format(newValue)
	end)
end

task.spawn(function()
	local stats = player:WaitForChild("leaderstats")
	bind(stats:WaitForChild("Cash"), cashLabel, formatCash)
	bind(stats:WaitForChild("CarLevel"), levelLabel, formatLevel)
	bind(stats:WaitForChild("Chrome"), chromeLabel, formatChrome)
end)

-- Scraps is a player attribute, unset until the save loads.
local function showScraps()
	scrapsLabel.Text = formatScraps(player:GetAttribute("Scraps") or 0)
end
showScraps()
player:GetAttributeChangedSignal("Scraps"):Connect(showScraps)

---------------------------------------------------------------------------
-- Toast
---------------------------------------------------------------------------
local toast, toastLabel, toastBorder = makePanel(
	toastColumn,
	UDim2.fromScale(0.6, 0.13),
	Vector2.new(260, 56),
	Vector2.new(640, 88)
)
toast.LayoutOrder = 2
toast.Visible = false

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
	toastBorder.Color = rarity and rarity.Color or Config.Palette.White
	toastLabel.Text = text
	toast.Visible = true
	task.delay(Ui.NotifySeconds, function()
		if token == mine then
			toast.Visible = false
		end
	end)
end)
