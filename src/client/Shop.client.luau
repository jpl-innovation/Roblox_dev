-- Shop: a SHOP button under MODES that opens a panel of perks bought with Chrome.
-- The client only asks ("Buy", perkId); the server decides and answers with a toast
-- and { Type = "Perks", Owned = { [perkId]: true } } (Shop.server.luau).
-- A Robux button shows only for perks whose PassId is not 0. Hidden during a Night Run.
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Ui = Config.Ui
local palette = Config.Palette

local ROW_HEIGHT = 84 -- px per perk row
local CLOSE_SIZE = 52 -- px, the X button

local player = Players.LocalPlayer

local function AddStroke(parent: Instance, mode: Enum.ApplyStrokeMode, color: Color3)
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = mode
	stroke.Color = color
	stroke.Thickness = Ui.StrokeThickness
	stroke.Parent = parent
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

local function MakeLabel(parent: Instance, text: string, size: UDim2, position: UDim2, maxTextSize: number): TextLabel
	local label = Instance.new("TextLabel")
	label.Size = size
	label.Position = position
	label.BackgroundTransparency = 1
	label.Font = Ui.Font
	label.Text = text
	label.TextColor3 = Ui.TextColor
	label.TextScaled = true
	label.TextWrapped = true
	label.Parent = parent
	local limit = Instance.new("UITextSizeConstraint")
	limit.MinTextSize = 10
	limit.MaxTextSize = maxTextSize
	limit.Parent = label
	AddStroke(label, Enum.ApplyStrokeMode.Contextual, Ui.StrokeColor)
	return label
end

-- Text sits in a child label so the button's border and the text outline do not clash.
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
	local label = MakeLabel(button, text, UDim2.fromScale(0.86, 0.7), UDim2.fromScale(0.07, 0.15), maxTextSize)
	return button, label
end

local gui = Instance.new("ScreenGui")
gui.Name = "Shop"
gui.ResetOnSpawn = false
gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
gui.DisplayOrder = 15 -- over the HUDs, under the mode menu (20) so its backdrop blocks this
gui.Parent = player:WaitForChild("PlayerGui")

---------------------------------------------------------------------------
-- SHOP button: top-left under MODES (same x and size; MODES is at most 56 px tall
-- at y 8). The top-right is left to the Roblox player list.
---------------------------------------------------------------------------
local shopButton = MakeButton(gui, "SHOP", UDim2.fromScale(0.14, 0.1), UDim2.new(0, 12, 0, 72), palette.Cyan, 28)
AddSizeLimit(shopButton, Vector2.new(96, 40), Vector2.new(150, 56))

---------------------------------------------------------------------------
-- Panel
---------------------------------------------------------------------------
local panel = Instance.new("Frame")
panel.AnchorPoint = Vector2.new(0.5, 0.5)
panel.Position = UDim2.fromScale(0.5, 0.5)
panel.Size = UDim2.fromScale(0.75, 0.85)
panel.BackgroundColor3 = Ui.PanelColor
panel.Active = true -- swallow taps so nothing behind the panel is pressed
panel.Visible = false
panel.Parent = gui
AddCorner(panel)
AddStroke(panel, Enum.ApplyStrokeMode.Border, palette.White)
AddSizeLimit(panel, Vector2.new(320, 240), Vector2.new(680, 520))

MakeLabel(panel, "SHOP", UDim2.fromScale(0.3, 0.13), UDim2.fromScale(0.04, 0.03), 44)
local chromeLabel = MakeLabel(panel, "", UDim2.fromScale(0.42, 0.1), UDim2.fromScale(0.36, 0.045), 32)
chromeLabel.TextColor3 = palette.Cyan

local closeButton = MakeButton(panel, "X", UDim2.fromOffset(CLOSE_SIZE, CLOSE_SIZE), UDim2.new(1, -10, 0, 10), palette.Red, 36)
closeButton.AnchorPoint = Vector2.new(1, 0)

local list = Instance.new("ScrollingFrame")
list.Position = UDim2.fromScale(0.04, 0.2)
list.Size = UDim2.fromScale(0.92, 0.76)
list.BackgroundTransparency = 1
list.BorderSizePixel = 0
list.ScrollBarThickness = 6
list.CanvasSize = UDim2.new()
list.AutomaticCanvasSize = Enum.AutomaticSize.Y
list.Parent = panel

local listLayout = Instance.new("UIListLayout")
listLayout.Padding = UDim.new(0, 10)
listLayout.SortOrder = Enum.SortOrder.LayoutOrder
listLayout.Parent = list

local shopRemote: RemoteEvent? = nil -- set once the server has made it
local owned: { [string]: boolean } = {}
local rows = {}

for order, perk in Config.Shop.Perks do
	local row = Instance.new("Frame")
	row.LayoutOrder = order
	row.Size = UDim2.new(1, -10, 0, ROW_HEIGHT)
	row.BackgroundColor3 = palette.Dark
	row.Parent = list
	AddCorner(row)

	local name = MakeLabel(row, perk.Name, UDim2.fromScale(0.52, 0.42), UDim2.fromScale(0.03, 0.08), 30)
	name.TextXAlignment = Enum.TextXAlignment.Left
	local text = MakeLabel(row, perk.Text, UDim2.fromScale(0.52, 0.4), UDim2.fromScale(0.03, 0.52), 20)
	text.TextXAlignment = Enum.TextXAlignment.Left

	local hasPass = perk.PassId ~= 0
	local buyWidth = hasPass and 0.2 or 0.4
	local buyButton, buyLabel =
		MakeButton(row, "", UDim2.fromScale(buyWidth, 0.76), UDim2.fromScale(0.57, 0.12), palette.Blue, 26)
	buyButton.Activated:Connect(function()
		if shopRemote and not owned[perk.Id] then
			shopRemote:FireServer("Buy", perk.Id)
		end
	end)

	local robuxButton
	if hasPass then
		robuxButton = MakeButton(row, "ROBUX", UDim2.fromScale(0.18, 0.76), UDim2.fromScale(0.79, 0.12), palette.Green, 26)
		robuxButton.Activated:Connect(function()
			MarketplaceService:PromptGamePassPurchase(player, perk.PassId)
		end)
	end

	rows[perk.Id] = { Button = buyButton, Label = buyLabel, Robux = robuxButton, Price = perk.Chrome }
end

local function ShowOwned()
	for id, row in rows do
		local has = owned[id] == true
		row.Label.Text = has and "OWNED" or (row.Price .. " CHROME")
		row.Button.BackgroundColor3 = has and palette.Green or palette.Blue
		row.Button.AutoButtonColor = not has
		if row.Robux then
			row.Robux.Visible = not has
		end
	end
end
ShowOwned()

shopButton.Activated:Connect(function()
	panel.Visible = not panel.Visible
end)
closeButton.Activated:Connect(function()
	panel.Visible = false
end)

---------------------------------------------------------------------------
-- Server data (after the UI exists, so nothing above waits on the server)
---------------------------------------------------------------------------
task.spawn(function()
	local chrome = player:WaitForChild("leaderstats"):WaitForChild("Chrome") :: IntValue
	local function ShowChrome()
		chromeLabel.Text = chrome.Value .. " Chrome"
	end
	ShowChrome()
	chrome.Changed:Connect(ShowChrome)
end)

task.spawn(function()
	local shop = ReplicatedStorage:WaitForChild("Shop") :: RemoteEvent
	shopRemote = shop
	shop.OnClientEvent:Connect(function(payload)
		if typeof(payload) == "table" and payload.Type == "Perks" and typeof(payload.Owned) == "table" then
			owned = payload.Owned
			ShowOwned()
		end
	end)
end)

task.spawn(function()
	local nightRun = ReplicatedStorage:WaitForChild("NightRun") :: RemoteEvent
	nightRun.OnClientEvent:Connect(function(payload)
		if typeof(payload) ~= "table" then
			return
		end
		if payload.Type == "Started" then
			shopButton.Visible = false
			panel.Visible = false
		elseif payload.Type == "Ended" then
			shopButton.Visible = true
		end
	end)
end)
