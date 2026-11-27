-- Mode select: a full-screen menu on join with the two modes, plus a small MODES
-- button to reopen it while in Loot & Run. NIGHT RUN asks the server to open a crew
-- lobby ("Start"); this script also shows that lobby (START NOW / LEAVE) and a one-tap
-- JOIN banner for other players' open lobbies ("Join", leaderId). The server decides
-- everything. Nothing here depends on chat.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Ui = Config.Ui
local palette = Config.Palette

local START_TIMEOUT = 10 -- seconds before the Night Run card gives up waiting for the server

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local function AddStroke(parent: Instance, mode: Enum.ApplyStrokeMode, color: Color3, thickness: number)
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = mode
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Parent = parent
end

local function AddCorner(parent: Instance)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, Ui.CornerRadius)
	corner.Parent = parent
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
	AddStroke(label, Enum.ApplyStrokeMode.Contextual, Ui.StrokeColor, Ui.StrokeThickness)
	return label
end

---------------------------------------------------------------------------
-- Full-screen menu
---------------------------------------------------------------------------
local menuGui = Instance.new("ScreenGui")
menuGui.Name = "ModeSelect"
menuGui.ResetOnSpawn = false
menuGui.ScreenInsets = Enum.ScreenInsets.None -- backdrop covers the whole screen
menuGui.DisplayOrder = 20
menuGui.Parent = playerGui

local backdrop = Instance.new("Frame")
backdrop.Size = UDim2.fromScale(1, 1)
backdrop.BackgroundColor3 = Ui.PanelColor
backdrop.BackgroundTransparency = 0.15
backdrop.Active = true -- swallow taps so nothing behind the menu is pressed
backdrop.Parent = menuGui

-- Content area kept clear of the Roblox top bar and phone notches.
local content = Instance.new("Frame")
content.AnchorPoint = Vector2.new(0.5, 0.5)
content.Position = UDim2.fromScale(0.5, 0.55)
content.Size = UDim2.fromScale(0.9, 0.78)
content.BackgroundTransparency = 1
content.Parent = backdrop

MakeLabel(content, "CHOOSE A MODE", UDim2.fromScale(1, 0.14), UDim2.fromScale(0, 0), 48)

local message = MakeLabel(content, "", UDim2.fromScale(1, 0.09), UDim2.fromScale(0, 0.91), 28)
message.TextColor3 = palette.Yellow

local cardRow = Instance.new("Frame")
cardRow.Position = UDim2.fromScale(0, 0.17)
cardRow.Size = UDim2.fromScale(1, 0.72)
cardRow.BackgroundTransparency = 1
cardRow.Parent = content

local rowLayout = Instance.new("UIListLayout")
rowLayout.FillDirection = Enum.FillDirection.Horizontal
rowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
rowLayout.Padding = UDim.new(0.04, 0)
rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
rowLayout.Parent = cardRow

-- A whole card is one big tap target.
local function MakeCard(order: number, title: string, line: string, fill: Color3, border: Color3): (TextButton, TextLabel)
	local card = Instance.new("TextButton")
	card.LayoutOrder = order
	card.Size = UDim2.fromScale(0.46, 1)
	card.BackgroundColor3 = fill
	card.AutoButtonColor = true
	card.Text = ""
	card.Parent = cardRow
	AddCorner(card)
	AddStroke(card, Enum.ApplyStrokeMode.Border, border, Ui.StrokeThickness + 2)

	local titleLabel = MakeLabel(card, title, UDim2.fromScale(0.86, 0.4), UDim2.fromScale(0.07, 0.12), 56)
	MakeLabel(card, line, UDim2.fromScale(0.86, 0.34), UDim2.fromScale(0.07, 0.56), 30)
	return card, titleLabel
end

local lootCard = MakeCard(1, "LOOT & RUN", "Drive out. Grab loot. Tow it home.", palette.Orange, palette.White)
local nightCard, nightTitle = MakeCard(2, "NIGHT RUN", "Road trip to the summit. Keep moving.", palette.Dark, palette.Purple)

---------------------------------------------------------------------------
-- MODES button: top-left under the top bar, clear of the top-centre stats and
-- toast (Hud.client.luau) and of the bottom of the screen (jump, thumbstick).
---------------------------------------------------------------------------
local buttonGui = Instance.new("ScreenGui")
buttonGui.Name = "ModesButton"
buttonGui.ResetOnSpawn = false
buttonGui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
buttonGui.DisplayOrder = 5
buttonGui.Parent = playerGui

local modesButton = Instance.new("TextButton")
modesButton.Position = UDim2.new(0, 12, 0, 8)
modesButton.Size = UDim2.fromScale(0.14, 0.1)
modesButton.BackgroundColor3 = Ui.PanelColor
modesButton.AutoButtonColor = true
modesButton.Text = ""
modesButton.Parent = buttonGui
AddCorner(modesButton)
AddStroke(modesButton, Enum.ApplyStrokeMode.Border, palette.White, Ui.StrokeThickness)
local modesLimit = Instance.new("UISizeConstraint")
modesLimit.MinSize = Vector2.new(96, 40)
modesLimit.MaxSize = Vector2.new(150, 56)
modesLimit.Parent = modesButton
-- Text lives in a child label so the button's Border stroke and the text outline do not clash.
MakeLabel(modesButton, "MODES", UDim2.fromScale(0.8, 0.7), UDim2.fromScale(0.1, 0.15), 28)

---------------------------------------------------------------------------
-- Night Run crew: the lobby panel (leader and members) and the one-tap JOIN banner
-- other players see while a lobby is open. Above the menu, so it is seen there too.
---------------------------------------------------------------------------
local MAX_CREW = Config.NightRun.MaxCrew

local crewGui = Instance.new("ScreenGui")
crewGui.Name = "NightRunCrew"
crewGui.ResetOnSpawn = false
crewGui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
crewGui.DisplayOrder = 25
crewGui.Parent = playerGui

local function AddSizeLimit(parent: Instance, minSize: Vector2, maxSize: Vector2)
	local limit = Instance.new("UISizeConstraint")
	limit.MinSize = minSize
	limit.MaxSize = maxSize
	limit.Parent = parent
end

local function MakeButton(parent: Instance, text: string, size: UDim2, position: UDim2, fill: Color3): (TextButton, TextLabel)
	local button = Instance.new("TextButton")
	button.Size = size
	button.Position = position
	button.BackgroundColor3 = fill
	button.AutoButtonColor = true
	button.Text = ""
	button.Parent = parent
	AddCorner(button)
	AddStroke(button, Enum.ApplyStrokeMode.Border, palette.White, Ui.StrokeThickness)
	local label = MakeLabel(button, text, UDim2.fromScale(0.86, 0.7), UDim2.fromScale(0.07, 0.15), 34)
	return button, label
end

local lobbyPanel = Instance.new("Frame")
lobbyPanel.AnchorPoint = Vector2.new(0.5, 0.5)
lobbyPanel.Position = UDim2.fromScale(0.5, 0.55)
lobbyPanel.Size = UDim2.fromScale(0.42, 0.5)
lobbyPanel.BackgroundColor3 = Ui.PanelColor
lobbyPanel.Visible = false
lobbyPanel.Parent = crewGui
AddCorner(lobbyPanel)
AddStroke(lobbyPanel, Enum.ApplyStrokeMode.Border, palette.Purple, Ui.StrokeThickness + 2)
AddSizeLimit(lobbyPanel, Vector2.new(260, 220), Vector2.new(520, 420))
local lobbyTitle = MakeLabel(lobbyPanel, "", UDim2.fromScale(0.9, 0.16), UDim2.fromScale(0.05, 0.04), 40)
local lobbyNames = MakeLabel(lobbyPanel, "", UDim2.fromScale(0.9, 0.34), UDim2.fromScale(0.05, 0.22), 28)
local lobbyTimer = MakeLabel(lobbyPanel, "", UDim2.fromScale(0.9, 0.1), UDim2.fromScale(0.05, 0.58), 26)
lobbyTimer.TextColor3 = palette.Yellow
local goButton = MakeButton(lobbyPanel, "START NOW", UDim2.fromScale(0.43, 0.22), UDim2.fromScale(0.05, 0.73), palette.Green)
local lobbyLeave = MakeButton(lobbyPanel, "LEAVE", UDim2.fromScale(0.43, 0.22), UDim2.fromScale(0.52, 0.73), palette.Dark)

-- Right side, clear of the top-centre HUD and the bottom touch controls.
local banner, bannerLabel = MakeButton(crewGui, "", UDim2.fromScale(0.28, 0.12), UDim2.new(1, -12, 0.42, 0), palette.Purple)
banner.AnchorPoint = Vector2.new(1, 0.5)
banner.Visible = false
AddSizeLimit(banner, Vector2.new(200, 56), Vector2.new(360, 90))

---------------------------------------------------------------------------
-- Behaviour
---------------------------------------------------------------------------
local waiting = false -- a Start request is out
local waitToken = 0
local inRun = false
local lobbyEndsAt = 0
local offerLeaderId: number? = nil

local function SetWaiting(on: boolean)
	waiting = on
	waitToken += 1
	nightTitle.Text = on and "STARTING..." or "NIGHT RUN"
end

local function ShowMenu()
	message.Text = ""
	SetWaiting(false)
	backdrop.Visible = true
	modesButton.Visible = false
end

local function CloseMenu()
	backdrop.Visible = false
	modesButton.Visible = true
end

-- The menu shows at once, before the remote exists, so it never waits on the server.
ShowMenu()

lootCard.Activated:Connect(CloseMenu)
modesButton.Activated:Connect(ShowMenu)

local remote = ReplicatedStorage:WaitForChild("NightRun") :: RemoteEvent

nightCard.Activated:Connect(function()
	if waiting then
		return
	end
	message.Text = ""
	SetWaiting(true)
	local mine = waitToken
	remote:FireServer("Start")
	task.delay(START_TIMEOUT, function()
		if waiting and waitToken == mine then
			SetWaiting(false)
			message.Text = "No answer from the server. Try again."
		end
	end)
end)

goButton.Activated:Connect(function()
	remote:FireServer("Go")
end)
lobbyLeave.Activated:Connect(function()
	remote:FireServer("Leave")
end)
banner.Activated:Connect(function()
	if offerLeaderId then
		remote:FireServer("Join", offerLeaderId)
	end
end)

-- Every open lobby, sent to everyone on each change: show ours, or offer the first open one.
local function OnLobbies(list: any)
	local mine, offer
	for _, lobby in (typeof(list) == "table" and list or {}) do
		if typeof(lobby) == "table" and typeof(lobby.Members) == "table" and typeof(lobby.Names) == "table" then
			if table.find(lobby.Members, player.UserId) then
				mine = lobby
			elseif not offer and #lobby.Members < MAX_CREW then
				offer = lobby
			end
		end
	end

	if mine then
		SetWaiting(false)
		backdrop.Visible = false
		modesButton.Visible = false
		local leading = mine.LeaderId == player.UserId
		local owner = leading and "YOUR" or string.upper(tostring(mine.Leader)) .. "'S"
		lobbyTitle.Text = string.format("%s CREW %d/%d", owner, #mine.Members, MAX_CREW)
		local names = {}
		for _, name in mine.Names do
			table.insert(names, tostring(name))
		end
		lobbyNames.Text = table.concat(names, "\n")
		lobbyEndsAt = os.clock() + (tonumber(mine.TimeLeft) or 0)
		goButton.Visible = leading
		lobbyPanel.Visible = true
	elseif lobbyPanel.Visible then
		-- Our lobby closed: the run is starting (Started follows) or it was called off.
		lobbyPanel.Visible = false
		modesButton.Visible = not inRun
	end

	offerLeaderId = offer and tonumber(offer.LeaderId)
	banner.Visible = offer ~= nil and not mine and not inRun
	if offer then
		bannerLabel.Text = string.format("JOIN %s'S CREW %d/%d", string.upper(tostring(offer.Leader)), #offer.Members, MAX_CREW)
	end
end

RunService.Heartbeat:Connect(function()
	if lobbyPanel.Visible then
		lobbyTimer.Text = string.format("Leaving in %d", math.max(0, math.ceil(lobbyEndsAt - os.clock())))
	end
end)

remote.OnClientEvent:Connect(function(payload)
	if typeof(payload) ~= "table" then
		return
	end
	if payload.Type == "Lobbies" then
		OnLobbies(payload.List)
	elseif payload.Type == "Started" then
		inRun = true
		SetWaiting(false)
		backdrop.Visible = false
		modesButton.Visible = false -- hidden for the whole run
		lobbyPanel.Visible = false
		banner.Visible = false
	elseif payload.Type == "Error" then
		SetWaiting(false)
		-- During a run the Night Run HUD shows errors; before one, the menu does.
		if not inRun then
			backdrop.Visible = true
			modesButton.Visible = false
			message.Text = tostring(payload.Text)
		end
	elseif payload.Type == "Ended" then
		inRun = false
		modesButton.Visible = true
	end
end)
