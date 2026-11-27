--!strict
-- Loot HUD: the roof rack pill ("Rack 2/3" with a coloured square per slot), the towing
-- line and the balloon drop banner.
-- Also hides loot prompts that are not for this player (server/Loot.server.luau checks
-- every trigger itself). Display only: nothing here is ever sent to the server.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Ui = Config.Ui

local RACK_MAX = 8 -- squares drawn at most (server RACK_MAX)
local BANNER_SECONDS = 3
local DISPLAY_ORDER = 5

local player = Players.LocalPlayer
local events = ReplicatedStorage:WaitForChild("LootEvents") :: RemoteEvent

local gui = Instance.new("ScreenGui")
gui.Name = "NightThiefLoot"
gui.ResetOnSpawn = false
gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
gui.DisplayOrder = DISPLAY_ORDER
gui.Parent = player:WaitForChild("PlayerGui")

local function Label(parent: Instance, text: string): TextLabel
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Font = Ui.Font
	label.TextScaled = true
	label.TextColor3 = Ui.TextColor
	label.Text = text
	local stroke = Instance.new("UIStroke")
	stroke.Color = Ui.StrokeColor
	stroke.Thickness = 2
	stroke.Parent = label
	label.Parent = parent
	return label
end

local function Round(parent: Instance, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

-- Left edge, a third of the way down: clear of the top-centre HUD and the touch controls.
local pill = Instance.new("Frame")
pill.AnchorPoint = Vector2.new(0, 0.5)
pill.Position = UDim2.new(0, 8, 0.36, 0)
pill.Size = UDim2.fromScale(0.2, 0.07)
pill.Visible = false
pill.Parent = gui
local Style = require(script.Parent:WaitForChild("Ui"))
Style.Panel(pill, Style.Colors.Panel, Style.Colors.PanelDeep)
local pillSize = Instance.new("UISizeConstraint")
pillSize.MinSize = Vector2.new(150, 40)
pillSize.MaxSize = Vector2.new(260, 64)
pillSize.Parent = pill

local rackText = Label(pill, "Rack 0/3")
rackText.Size = UDim2.fromScale(0.4, 0.8)
rackText.Position = UDim2.fromScale(0.04, 0.1)

local squares = Instance.new("Frame")
squares.BackgroundTransparency = 1
squares.Position = UDim2.fromScale(0.46, 0.2)
squares.Size = UDim2.fromScale(0.5, 0.6)
squares.Parent = pill
local squareLayout = Instance.new("UIGridLayout")
squareLayout.CellSize = UDim2.fromScale(0.105, 0.46)
squareLayout.CellPadding = UDim2.fromScale(0.02, 0.08)
squareLayout.SortOrder = Enum.SortOrder.LayoutOrder
squareLayout.Parent = squares
local squareFrames: { Frame } = {}
for i = 1, RACK_MAX do
	local square = Instance.new("Frame")
	square.LayoutOrder = i
	square.BorderSizePixel = 0
	square.Parent = squares
	Round(square, 3)
	squareFrames[i] = square
end

local towText = Label(gui, "")
towText.AnchorPoint = Vector2.new(0, 0)
towText.Position = UDim2.new(0, 8, 0.36, 36)
towText.Size = UDim2.fromScale(0.32, 0.04)
towText.TextXAlignment = Enum.TextXAlignment.Left
towText.Visible = false
local towSize = Instance.new("UISizeConstraint")
towSize.MinSize = Vector2.new(200, 18)
towSize.MaxSize = Vector2.new(420, 30)
towSize.Parent = towText

local function UpdateRack()
	local capacity = player:GetAttribute("RackCapacity")
	pill.Visible = type(capacity) == "number"
	if type(capacity) ~= "number" then
		return
	end
	local cargo = {}
	local raw = player:GetAttribute("RackCargo")
	for index in string.gmatch(if type(raw) == "string" then raw else "", "%d+") do
		table.insert(cargo, tonumber(index))
	end
	rackText.Text = string.format("Rack %d/%d", #cargo, capacity)
	for i, square in squareFrames do
		local rarity = Config.Rarities[cargo[i] or 0]
		square.Visible = i <= math.max(capacity, #cargo)
		square.BackgroundColor3 = if rarity then rarity.Color else Config.Palette.Dark
	end
end

local function UpdateTow()
	local tier = player:GetAttribute("TowTier")
	local rarity = type(tier) == "number" and Config.Rarities[tier]
	towText.Visible = rarity ~= nil and rarity ~= false
	if rarity then
		towText.Text = "Towing a " .. rarity.Name .. " wreck — get it home!"
		towText.TextColor3 = rarity.Color
	end
end

player:GetAttributeChangedSignal("RackCapacity"):Connect(UpdateRack)
player:GetAttributeChangedSignal("RackCargo"):Connect(UpdateRack)
player:GetAttributeChangedSignal("TowTier"):Connect(UpdateTow)
UpdateRack()
UpdateTow()

---------------------------------------------------------------------------
-- Balloon drop: a banner while it is on its way. The pointer to the falling crate is drawn by
-- the Truck HUD from the "TrackedTarget" tag; its beam shows where it stopped.
---------------------------------------------------------------------------
local banner = Label(gui, "Junk balloon drop! Catch the crate!")
banner.AnchorPoint = Vector2.new(0.5, 0.5)
banner.Position = UDim2.fromScale(0.5, 0.24)
banner.Size = UDim2.fromScale(0.5, 0.07)
banner.TextColor3 = Config.Palette.Yellow
banner.Visible = false

local bannerToken = 0

events.OnClientEvent:Connect(function(message: any)
	if type(message) ~= "table" then
		return
	end
	if message.Type == "Drop" then
		bannerToken += 1
		local token = bannerToken
		banner.Visible = true
		task.delay(BANNER_SECONDS, function()
			if bannerToken == token then
				banner.Visible = false
			end
		end)
	elseif message.Type == "DropTaken" then
		banner.Visible = false
	end
end)

---------------------------------------------------------------------------
-- Loot prompts: DriverOnly ones show only while driving, TowOnly ones only while towing,
-- OwnerUserId ones only to that owner
---------------------------------------------------------------------------
local function Driving(): boolean
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local seat = humanoid and humanoid.SeatPart
	return seat ~= nil and seat.Name == "DriverSeat"
end

local function UpdatePrompt(prompt: Instance)
	if not prompt:IsA("ProximityPrompt") then
		return
	end
	local owner = prompt:GetAttribute("OwnerUserId")
	prompt.Enabled = (owner == nil or owner == player.UserId)
		and (not prompt:GetAttribute("DriverOnly") or Driving())
		and (not prompt:GetAttribute("TowOnly") or player:GetAttribute("TowTier") ~= nil)
end

local function UpdatePrompts()
	for _, prompt in CollectionService:GetTagged("LootPrompt") do
		UpdatePrompt(prompt)
	end
end

CollectionService:GetInstanceAddedSignal("LootPrompt"):Connect(UpdatePrompt)
local function OnCharacter(character: Model)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	humanoid.Seated:Connect(function()
		task.defer(UpdatePrompts) -- SeatPart is set after Seated fires
	end)
	UpdatePrompts()
end
player.CharacterAdded:Connect(OnCharacter)
player:GetAttributeChangedSignal("TowTier"):Connect(UpdatePrompts)
if player.Character then
	task.spawn(OnCharacter, player.Character)
end
UpdatePrompts()

---------------------------------------------------------------------------
-- Truck hint: while you drive near the delivery truck, say how to get its crates.
---------------------------------------------------------------------------
local hint = Label(gui, Config.Truck.HintText)
hint.AnchorPoint = Vector2.new(0.5, 0.5)
hint.Position = UDim2.fromScale(0.5, 0.18)
hint.Size = UDim2.fromScale(0.6, 0.05)
hint.Visible = false

task.spawn(function()
	while true do
		task.wait(0.5)
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		local near = false
		if root and Driving() then
			for _, target in CollectionService:GetTagged("TrackedTarget") do
				if target:IsA("BasePart") and target:GetAttribute("Label") == "Delivery truck"
					and (target.Position - root.Position).Magnitude < Config.Truck.HintRange then
					near = true
				end
			end
		end
		hint.Visible = near
	end
end)
