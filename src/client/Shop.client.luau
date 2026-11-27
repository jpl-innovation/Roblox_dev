-- Shop: a SHOP button by MODES that opens a panel of perks bought with Chrome.
-- The client only asks ("Buy", perkId); the server decides and answers with a toast
-- and { Type = "Perks", Owned = { [perkId]: true } } (Shop.server.luau).
-- A Robux button shows only for perks whose PassId is not 0. Hidden during a Night Run.
-- Look: chunky toy buttons and gradient panels from Ui.luau.
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local UiStyle = require(script.Parent:WaitForChild("Ui"))
local Ui = Config.Ui
local colors = UiStyle.Colors

local ROW_HEIGHT = 84 -- px per perk row
local CLOSE_SIZE = 52 -- px, the X button
local HEADER_HEIGHT = 52 -- px, the title strip (as tall as the X)

local player = Players.LocalPlayer

local function AddSizeLimit(parent: Instance, minSize: Vector2, maxSize: Vector2)
	local limit = Instance.new("UISizeConstraint")
	limit.MinSize = minSize
	limit.MaxSize = maxSize
	limit.Parent = parent
end

-- Chunky button; the label sits on its face.
local function MakeButton(parent: Instance, text: string, size: UDim2, position: UDim2, fill: Color3, maxTextSize: number): (TextButton, TextLabel)
	local button = Instance.new("TextButton")
	button.Size = size
	button.Position = position
	button.Parent = parent
	local face = UiStyle.Chunky(button, fill)
	local label = UiStyle.Text(face, text, UDim2.fromScale(0.86, 0.7), UDim2.fromScale(0.07, 0.15), maxTextSize)
	UiStyle.Feedback(button)
	return button, label
end

local gui = Instance.new("ScreenGui")
gui.Name = "Shop"
gui.ResetOnSpawn = false
gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.DisplayOrder = 15 -- over the HUDs, under the mode menu (20) so its backdrop blocks this
gui.Parent = player:WaitForChild("PlayerGui")

---------------------------------------------------------------------------
-- SHOP button: under MODES, or beside it on short screens (Ui.HudLayout). The top-right is
-- left to the Roblox player list.
---------------------------------------------------------------------------
local shopButton = MakeButton(gui, "SHOP", UDim2.new(), UDim2.new(), colors.Gold, 28)

local function PlaceButton()
	local layout = UiStyle.HudLayout(gui.AbsoluteSize.X, gui.AbsoluteSize.Y, Ui)
	shopButton.Position = UDim2.fromOffset(layout.Shop.X, layout.Shop.Y)
	shopButton.Size = UDim2.fromOffset(layout.Button.X, layout.Button.Y)
end
PlaceButton()
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(PlaceButton)

---------------------------------------------------------------------------
-- Panel
---------------------------------------------------------------------------
local panel = Instance.new("Frame")
panel.AnchorPoint = Vector2.new(0.5, 0.5)
panel.Position = UDim2.fromScale(0.5, 0.5)
panel.Size = UDim2.fromScale(0.75, 0.85)
panel.Active = true -- swallow taps so nothing behind the panel is pressed
panel.Visible = false
panel.Parent = gui
UiStyle.Panel(panel, colors.Panel, colors.PanelDeep)
AddSizeLimit(panel, Vector2.new(320, 240), Vector2.new(680, 520))
local panelScale = Instance.new("UIScale")
panelScale.Parent = panel

-- Title strip: an orange plate with SHOP on the left and your Chrome on the right.
local header = Instance.new("Frame")
header.Position = UDim2.fromOffset(10, 10)
header.Size = UDim2.new(1, -(CLOSE_SIZE + 30), 0, HEADER_HEIGHT)
header.Parent = panel
UiStyle.Panel(header, UiStyle.Shade(colors.Orange, 0.15), UiStyle.Shade(colors.Orange, -0.15))
UiStyle.Shine(header)
UiStyle.Text(header, "SHOP", UDim2.new(0.4, 0, 0.8, 0), UDim2.new(0, 12, 0.1, 0), 40, { Font = Ui.TitleFont, Align = Enum.TextXAlignment.Left })
UiStyle.Icon("Gem", header, UDim2.fromScale(0.7, 0.7), UDim2.new(0.5, 0, 0.15, 0))
local chromeLabel = UiStyle.Text(header, "", UDim2.new(0.5, -40, 0.7, 0), UDim2.new(0.5, 36, 0.15, 0), 30, { Align = Enum.TextXAlignment.Left })

local closeButton = MakeButton(panel, "X", UDim2.fromOffset(CLOSE_SIZE, CLOSE_SIZE + Ui.Lip), UDim2.new(1, -10, 0, 8), colors.Tomato, 36)
closeButton.AnchorPoint = Vector2.new(1, 0)

local list = Instance.new("ScrollingFrame")
list.Position = UDim2.new(0, 10, 0, HEADER_HEIGHT + 24)
list.Size = UDim2.new(1, -20, 1, -(HEADER_HEIGHT + 34))
list.BackgroundTransparency = 1
list.BorderSizePixel = 0
list.ScrollBarThickness = 6
list.ScrollBarImageColor3 = colors.Cream
list.CanvasSize = UDim2.new()
list.AutomaticCanvasSize = Enum.AutomaticSize.Y
list.Parent = panel

local listLayout = Instance.new("UIListLayout")
listLayout.Padding = UDim.new(0, 10)
listLayout.SortOrder = Enum.SortOrder.LayoutOrder
listLayout.Parent = list
local listPadding = Instance.new("UIPadding") -- room for the row outlines
listPadding.PaddingTop = UDim.new(0, 4)
listPadding.PaddingLeft = UDim.new(0, 4)
listPadding.Parent = list

local shopRemote: RemoteEvent? = nil -- set once the server has made it
local owned: { [string]: boolean } = {}
local rows = {}

for order, perk in Config.Shop.Perks do
	local row = Instance.new("Frame")
	row.LayoutOrder = order
	row.Size = UDim2.new(1, -14, 0, ROW_HEIGHT)
	row.Parent = list
	UiStyle.Panel(row, UiStyle.Shade(colors.Panel, 0.12), colors.Panel)

	local name = UiStyle.Text(row, perk.Name, UDim2.fromScale(0.52, 0.42), UDim2.fromScale(0.03, 0.08), 30, { Align = Enum.TextXAlignment.Left })
	name.TextColor3 = colors.Cream
	UiStyle.Text(row, perk.Text, UDim2.fromScale(0.52, 0.4), UDim2.fromScale(0.03, 0.52), 20, { Align = Enum.TextXAlignment.Left, Color = colors.CreamSoft, Stroke = 1.5 })

	local hasPass = perk.PassId ~= 0
	local buyWidth = hasPass and 0.2 or 0.4
	-- Green price button with a gem on it; the price label leaves room for the gem.
	local buyButton, buyLabel =
		MakeButton(row, "", UDim2.fromScale(buyWidth, 0.8), UDim2.fromScale(0.57, 0.1), colors.Green, 26)
	local buyFace = buyButton:FindFirstChild("Face") :: Frame
	local gem = UiStyle.Icon("Gem", buyFace, UDim2.fromScale(0.62, 0.62), UDim2.new(0, 8, 0.19, 0))
	buyButton.Activated:Connect(function()
		if shopRemote and not owned[perk.Id] then
			shopRemote:FireServer("Buy", perk.Id)
		end
	end)

	local robuxButton
	if hasPass then
		robuxButton = MakeButton(row, "ROBUX", UDim2.fromScale(0.18, 0.8), UDim2.fromScale(0.79, 0.1), colors.Gold, 26)
		robuxButton.Activated:Connect(function()
			MarketplaceService:PromptGamePassPurchase(player, perk.PassId)
		end)
	end

	rows[perk.Id] = { Button = buyButton, Label = buyLabel, Gem = gem, Robux = robuxButton, Price = perk.Chrome }
end

local function ShowOwned()
	for id, row in rows do
		local has = owned[id] == true
		row.Label.Text = has and "OWNED" or tostring(row.Price)
		row.Gem.Visible = not has
		-- With the gem showing, the price sits to its right.
		row.Label.Position = has and UDim2.fromScale(0.07, 0.15) or UDim2.new(0, 50, 0.15, 0)
		row.Label.Size = has and UDim2.fromScale(0.86, 0.7) or UDim2.new(1, -58, 0.7, 0)
		UiStyle.SetColor(row.Button, has and colors.Grey or colors.Green)
		row.Button.AutoButtonColor = false
		if row.Robux then
			row.Robux.Visible = not has
		end
	end
end
ShowOwned()

panel:GetPropertyChangedSignal("Visible"):Connect(function()
	if panel.Visible then
		UiStyle.Pop(panelScale, 0.9)
	end
end)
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
