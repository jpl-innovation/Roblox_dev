-- Mode select: a full-screen menu on join with the two modes, plus a small MODES
-- button to reopen it while in Loot & Run. NIGHT RUN asks the server to open a crew
-- lobby ("Start"); this script also shows that lobby (START NOW / LEAVE) and a one-tap
-- JOIN banner for other players' open lobbies ("Join", leaderId). The server decides
-- everything. Nothing here depends on chat.
--
-- Look: the world behind the menu is blurred (effects on the camera, only while the menu is
-- open). Each mode is a chunky toy card with a live 3D picture (ViewportFrame): Loot & Run is
-- the player car in daylight with crates on its roof rack, Night Run the same car at night with
-- its headlights on under stars. The pictures turn slowly on one RenderStepped connection that
-- only exists while the menu is open. Real models come from ReplicatedStorage.Assets as they
-- load; until then simple block versions stand in. The whole menu is laid out on a fixed
-- canvas (side by side, or stacked on portrait) fitted with one UIScale (Ui.MenuLayout).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Assets = require(Shared:WaitForChild("Assets"))
local UiStyle = require(script.Parent:WaitForChild("Ui"))
local Ui = Config.Ui
local Menu = Ui.Menu
local colors = UiStyle.Colors

local START_TIMEOUT = 10 -- seconds before the Night Run card gives up waiting for the server

-- Canvas pieces, in canvas pixels (Config.Ui.Menu.Landscape / Portrait).
local CARD = Vector2.new(560, 500)
local CARD_LIP = 10
local SHADOW_DROP = 14
local TITLE_HEIGHT = 86

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local function MakeGui(name: string, displayOrder: number, insets: Enum.ScreenInsets): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.ScreenInsets = insets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = displayOrder
	gui.Parent = playerGui
	return gui
end

---------------------------------------------------------------------------
-- Full-screen menu. backdrop.Visible is the menu's one on/off switch: everything else
-- (content, blur, turntable, title bob) follows it in OnMenuVisible.
---------------------------------------------------------------------------
local menuGui = MakeGui("ModeSelect", 20, Enum.ScreenInsets.None) -- backdrop covers the whole screen

local backdrop = Instance.new("Frame")
backdrop.Size = UDim2.fromScale(1, 1)
backdrop.BackgroundColor3 = colors.Ink
backdrop.BorderSizePixel = 0
backdrop.Active = true -- swallow taps so nothing behind the menu is pressed
backdrop.Visible = false -- ShowMenu below turns it on
backdrop.Parent = menuGui
local vignette = Instance.new("UIGradient") -- darker top and bottom, clear middle
vignette.Rotation = 90
vignette.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, Menu.DimEdge),
	NumberSequenceKeypoint.new(0.5, Menu.DimMiddle),
	NumberSequenceKeypoint.new(1, Menu.DimEdge),
})
vignette.Parent = backdrop

-- Content in its own gui so it stays inside the safe area (top bar, notches).
local contentGui = MakeGui("ModeSelectContent", 21, Enum.ScreenInsets.CoreUISafeInsets)
contentGui.Enabled = false

local canvas = Instance.new("Frame")
canvas.AnchorPoint = Vector2.new(0.5, 0.5)
canvas.Position = UDim2.fromScale(0.5, 0.5)
canvas.BackgroundTransparency = 1
canvas.Parent = contentGui
local canvasScale = Instance.new("UIScale")
canvasScale.Parent = canvas

local TITLE_Y = 10
local menuTitle = UiStyle.Text(canvas, "CHOOSE A MODE", UDim2.new(1, -40, 0, TITLE_HEIGHT), UDim2.new(0.5, 0, 0, TITLE_Y), 80, { Font = Ui.TitleFont, Color = Color3.new(1, 1, 1), Stroke = 5 })
menuTitle.AnchorPoint = Vector2.new(0.5, 0)
UiStyle.Gradient(menuTitle, colors.Gold, colors.Orange)
local titleBob = TweenService:Create(
	menuTitle,
	TweenInfo.new(Menu.BobSeconds, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
	{ Position = UDim2.new(0.5, 0, 0, TITLE_Y + Menu.TitleBob) }
)

local message = UiStyle.Text(canvas, "", UDim2.new(1, -40, 0, 48), UDim2.new(), 30, { Color = colors.Gold })
message.AnchorPoint = Vector2.new(0.5, 0)

---------------------------------------------------------------------------
-- Mode cards
---------------------------------------------------------------------------
type Scene = { Viewport: ViewportFrame, Camera: Camera, Night: boolean, Paint: Color3, Focus: Vector3, Distance: number, Offset: number }

type CardStyle = {
	Title: string,
	Line: string,
	Chips: { string },
	Face: Color3,
	TitleTop: Color3,
	TitleBottom: Color3,
	SkyTop: Color3,
	SkyBottom: Color3,
	GroundTop: Color3,
	GroundBottom: Color3,
	Night: boolean,
	Paint: Color3, -- the car's Paint parts in the picture
	Tilt: number,
}

local function Dot(parent: Instance, x: number, y: number, size: number, color: Color3, transparency: number, z: number): Frame
	local dot = Instance.new("Frame")
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Position = UDim2.fromScale(x, y)
	dot.Size = UDim2.fromOffset(size, size)
	dot.BackgroundColor3 = color
	dot.BackgroundTransparency = transparency
	dot.BorderSizePixel = 0
	dot.ZIndex = z
	dot.Parent = parent
	UiStyle.Round(dot)
	return dot
end

-- Sun and clouds by day; moon and stars at night. Nothing here needs clipping, so the tilt
-- (rotated frames do not clip) never lets anything spill out.
local function Sky(art: Frame, night: boolean)
	if night then
		local rng = Random.new(11) -- the same sky every time
		for _ = 1, 34 do
			Dot(art, rng:NextNumber(0.04, 0.96), rng:NextNumber(0.05, 0.6), rng:NextInteger(2, 5), colors.Cream, rng:NextNumber(0, 0.5), 1)
		end
		Dot(art, 0.84, 0.27, 100, colors.Cream, 0.85, 1)
		local moon = Dot(art, 0.84, 0.27, 56, colors.Cream, 0, 2)
		Dot(moon, 0.35, 0.4, 12, colors.CreamSoft, 0, 2)
		Dot(moon, 0.62, 0.66, 9, colors.CreamSoft, 0, 2)
	else
		Dot(art, 0.84, 0.27, 110, colors.Cream, 0.6, 1)
		local sun = Dot(art, 0.84, 0.27, 64, colors.Gold, 0, 2)
		UiStyle.Stroke(sun, UiStyle.Shade(colors.Gold, 0.4), 3)
		for _, cloud in { { 0.16, 0.2, 96, 30 }, { 0.3, 0.32, 64, 22 }, { 0.6, 0.15, 74, 24 } } do
			local puff = Dot(art, cloud[1], cloud[2], 0, Color3.new(1, 1, 1), 0.05, 2)
			puff.Size = UDim2.fromOffset(cloud[3], cloud[4])
		end
	end
end

local function Chip(parent: Instance, text: string)
	local chip = Instance.new("Frame")
	chip.AutomaticSize = Enum.AutomaticSize.X
	chip.Size = UDim2.fromScale(0, 1)
	chip.BackgroundColor3 = colors.Ink
	chip.BackgroundTransparency = 0.35
	chip.BorderSizePixel = 0
	chip.Parent = parent
	UiStyle.Round(chip)
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 16)
	padding.PaddingRight = UDim.new(0, 16)
	padding.Parent = chip
	local label = Instance.new("TextLabel")
	label.AutomaticSize = Enum.AutomaticSize.X
	label.Size = UDim2.fromScale(0, 1)
	label.BackgroundTransparency = 1
	label.Font = Ui.Font
	label.TextSize = 24
	label.TextColor3 = colors.Cream
	label.Text = text
	label.Parent = chip
end

-- A whole card is one big tap target (the TextButton); PLAY is only drawn on it.
-- Holder (placed by the layout) > lift (hover scale and tilt) > drop shadow + card.
local function MakeCard(style: CardStyle)
	local holder = Instance.new("Frame")
	holder.Size = UDim2.fromOffset(CARD.X, CARD.Y + SHADOW_DROP)
	holder.BackgroundTransparency = 1
	holder.Parent = canvas

	local lift = Instance.new("Frame")
	lift.AnchorPoint = Vector2.new(0.5, 0.5)
	lift.Position = UDim2.fromScale(0.5, 0.5)
	lift.Size = UDim2.fromScale(1, 1)
	lift.BackgroundTransparency = 1
	lift.Parent = holder

	local shadow = Instance.new("Frame")
	shadow.Position = UDim2.fromOffset(0, SHADOW_DROP)
	shadow.Size = UDim2.fromOffset(CARD.X, CARD.Y)
	shadow.BackgroundColor3 = colors.Ink
	shadow.BackgroundTransparency = 0.55
	shadow.BorderSizePixel = 0
	shadow.Parent = lift
	UiStyle.Corner(shadow, UDim.new(0, 22))

	local card = Instance.new("TextButton")
	card.Size = UDim2.fromOffset(CARD.X, CARD.Y)
	card.Parent = lift
	local face = UiStyle.Chunky(card, style.Face, CARD_LIP, UDim.new(0, 22))

	-- Picture: sky panel, ground strip, then the 3D view on top.
	local art = Instance.new("Frame")
	art.Position = UDim2.fromOffset(16, 16)
	art.Size = UDim2.new(1, -32, 0, 236)
	art.Parent = face
	UiStyle.Panel(art, style.SkyTop, style.SkyBottom, UDim.new(0, 14))
	Sky(art, style.Night)
	local ground = Instance.new("Frame")
	ground.AnchorPoint = Vector2.new(0, 1)
	ground.Position = UDim2.fromScale(0, 1)
	ground.Size = UDim2.fromScale(1, 0.3)
	ground.BorderSizePixel = 0
	ground.BackgroundColor3 = Color3.new(1, 1, 1)
	ground.ZIndex = 2
	ground.Parent = art
	UiStyle.Gradient(ground, style.GroundTop, style.GroundBottom)
	UiStyle.Corner(ground, UDim.new(0, 14))

	local viewport = Instance.new("ViewportFrame")
	viewport.Size = UDim2.fromScale(1, 1)
	viewport.BackgroundTransparency = 1
	viewport.ZIndex = 3
	viewport.Parent = art
	if style.Night then
		viewport.Ambient = Color3.fromRGB(70, 72, 125)
		viewport.LightColor = Color3.fromRGB(130, 150, 255)
		viewport.LightDirection = Vector3.new(0.5, -1, 0.6)
	else
		viewport.Ambient = Color3.fromRGB(190, 180, 170)
		viewport.LightColor = Color3.fromRGB(255, 236, 205)
		viewport.LightDirection = Vector3.new(-0.6, -1, -0.4)
	end
	local camera = Instance.new("Camera")
	camera.FieldOfView = Menu.CameraFov
	camera.Parent = viewport
	viewport.CurrentCamera = camera

	local title = UiStyle.Text(face, style.Title, UDim2.new(1, -48, 0, 60), UDim2.fromOffset(24, 258), 58, { Font = Ui.TitleFont, Color = Color3.new(1, 1, 1), Stroke = 4 })
	UiStyle.Gradient(title, style.TitleTop, style.TitleBottom)
	UiStyle.Text(face, style.Line, UDim2.new(1, -48, 0, 28), UDim2.fromOffset(24, 318), 26, { Color = colors.Cream, Stroke = 2 })

	local chips = Instance.new("Frame")
	chips.Position = UDim2.fromOffset(24, 354)
	chips.Size = UDim2.new(1, -48, 0, 34)
	chips.BackgroundTransparency = 1
	chips.Parent = face
	local chipLayout = Instance.new("UIListLayout")
	chipLayout.FillDirection = Enum.FillDirection.Horizontal
	chipLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	chipLayout.Padding = UDim.new(0, 10)
	chipLayout.SortOrder = Enum.SortOrder.LayoutOrder
	chipLayout.Parent = chips
	for _, text in style.Chips do
		Chip(chips, text)
	end

	local play = Instance.new("Frame")
	play.AnchorPoint = Vector2.new(0.5, 0)
	play.Position = UDim2.new(0.5, 0, 0, 398)
	play.Size = UDim2.fromOffset(280, 74)
	play.Parent = face
	local playFace = UiStyle.Chunky(play, colors.Green, 6)
	local playLabel = UiStyle.Text(playFace, "PLAY", UDim2.fromScale(0.8, 0.72), UDim2.fromScale(0.1, 0.14), 44, { Font = Ui.TitleFont, Stroke = 4 })

	local reset = UiStyle.Feedback(card, lift, style.Tilt)
	local scene: Scene = { Viewport = viewport, Camera = camera, Night = style.Night, Paint = style.Paint, Focus = Vector3.zero, Distance = 20, Offset = if style.Night then 2.4 else 0 }
	return {
		Holder = holder,
		Card = card,
		Title = title,
		Play = play,
		PlayLabel = playLabel,
		Reset = reset,
		Scene = scene,
	}
end

local lootCard = MakeCard({
	Title = "LOOT & RUN",
	Line = "Drive out. Grab loot. Tow it home.",
	Chips = { "Your garage", "Up to 8 players" },
	Face = colors.Orange,
	TitleTop = colors.Cream,
	TitleBottom = colors.Gold,
	SkyTop = Color3.fromRGB(120, 200, 255),
	SkyBottom = Color3.fromRGB(255, 222, 168),
	GroundTop = Color3.fromRGB(150, 214, 104),
	GroundBottom = Color3.fromRGB(94, 166, 76),
	Night = false,
	Paint = colors.Tomato,
	Tilt = -Ui.HoverTilt,
})
local nightCard = MakeCard({
	Title = "NIGHT RUN",
	Line = "Road trip to the summit. Keep moving.",
	Chips = { "Crew of 1-4", "10 nights" },
	Face = colors.Night,
	TitleTop = Color3.new(1, 1, 1),
	TitleBottom = Color3.fromRGB(196, 176, 255),
	SkyTop = colors.NightDeep,
	SkyBottom = Color3.fromRGB(86, 58, 140),
	GroundTop = Color3.fromRGB(46, 42, 92),
	GroundBottom = Color3.fromRGB(26, 24, 58),
	Night = true,
	Paint = colors.Teal,
	Tilt = Ui.HoverTilt,
})
local nightTitle = nightCard.Title
local scenes = { lootCard.Scene, nightCard.Scene }

-- Side by side (landscape) or stacked (portrait), centred on the canvas.
local cardSpots: { [any]: UDim2 } = {}
local function ApplyLayout()
	local size = contentGui.AbsoluteSize
	if size.X <= 0 or size.Y <= 0 then
		return
	end
	local layout = UiStyle.MenuLayout(size.X, size.Y, Menu)
	canvas.Size = UDim2.fromOffset(layout.Canvas.X, layout.Canvas.Y)
	canvasScale.Scale = layout.Scale
	local top = TITLE_Y + TITLE_HEIGHT + 14
	local gap = 30
	if layout.Stacked then
		local x = (layout.Canvas.X - CARD.X) / 2
		cardSpots[lootCard] = UDim2.fromOffset(x, top)
		cardSpots[nightCard] = UDim2.fromOffset(x, top + CARD.Y + SHADOW_DROP + gap)
	else
		local x = (layout.Canvas.X - 2 * CARD.X - 48) / 2
		cardSpots[lootCard] = UDim2.fromOffset(x, top)
		cardSpots[nightCard] = UDim2.fromOffset(x + CARD.X + 48, top)
	end
	lootCard.Holder.Position = cardSpots[lootCard]
	nightCard.Holder.Position = cardSpots[nightCard]
	local cardsBottom = (cardSpots[nightCard] :: UDim2).Y.Offset + CARD.Y + SHADOW_DROP
	message.Position = UDim2.new(0.5, 0, 0, cardsBottom + 8)
end
ApplyLayout()
contentGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(ApplyLayout)

---------------------------------------------------------------------------
-- The 3D pictures
---------------------------------------------------------------------------
local function Block(parent: Instance, size: Vector3, cframe: CFrame, color: Color3, material: Enum.Material?, shape: Enum.PartType?): Part
	local part = Instance.new("Part")
	part.Anchored = true
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = material or Enum.Material.SmoothPlastic
	part.Shape = shape or Enum.PartType.Block
	part.Parent = parent
	return part
end

-- Block stand-in until the PlayerCar asset has loaded (front is -Z, as the artist's car).
local function BlockCar(model: Model, paint: Color3)
	local dark = Config.Palette.Dark
	Block(model, Vector3.new(6, 2, 11), CFrame.new(0, 2.2, 0), paint)
	Block(model, Vector3.new(5, 1.8, 5), CFrame.new(0, 4.1, 0.6), UiStyle.Shade(paint, 0.25))
	Block(model, Vector3.new(4.6, 1.2, 0.2), CFrame.new(0, 4.1, -1.95), Color3.fromRGB(170, 210, 235), Enum.Material.Glass)
	for _, x in { -3, 3 } do
		for _, z in { -3.6, 3.6 } do
			Block(model, Vector3.new(1.2, 2.4, 2.4), CFrame.new(x, 1.2, z), dark, nil, Enum.PartType.Cylinder)
		end
		local lamp = Block(model, Vector3.new(1.2, 0.6, 0.2), CFrame.new(x * 0.65, 2.5, -5.55), colors.Cream, Enum.Material.Neon)
		lamp.Name = if x < 0 then "HeadlightL_On" else "HeadlightR_On"
	end
	local mount = Block(model, Vector3.new(4, 0.2, 4), CFrame.new(0, 5.1, 0.6), dark)
	mount.Name = "RackMount"
	mount.Transparency = 1
end

local function Paint(model: Instance, color: Color3)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part:GetAttribute("Paint") then
			part.Color = color
		end
	end
end

-- Crates on the roof: the RoofRack asset on the car's RackMount with CargoBoxes on its
-- Cargo1-3 (as Loot.server draws a real rack), else plain boxes on the mount.
local CRATE_COLORS = { Config.Rarities[2].Color, Config.Rarities[3].Color, Config.Rarities[4].Color }
local CRATE_SIZE = Vector3.new(1.5, 1.1, 1.5)

local function Crates(model: Model)
	local mount = model:FindFirstChild("RackMount", true)
	if not (mount and mount:IsA("BasePart")) then
		return
	end
	local rack = Assets.Place("RoofRack", mount.CFrame, model)
	for i, color in CRATE_COLORS do
		local spot = rack and rack:FindFirstChild("Cargo" .. i, true)
		local box = if spot and spot:IsA("BasePart") then Assets.Place("CargoBox", spot.CFrame, model) else nil
		if box then
			Paint(box, color)
		else
			local k = i - 1
			local offset = CFrame.new((k % 2 - 0.5) * 1.7, CRATE_SIZE.Y / 2 + 0.1, ((k // 2) % 2 - 0.5) * 1.7)
			Block(model, CRATE_SIZE, mount.CFrame * offset, color, Enum.Material.WoodPlanks)
		end
	end
end

-- The car for one picture: the PlayerCar asset (or the block car), painted, crates on the roof
-- by day, lit headlights and tail lights at night. Hidden parts (markers, other tiers) stay
-- hidden and are left out of the framing (Bounds).
local function BuildCar(scene: Scene): Model
	local model = Instance.new("Model")
	local art = Assets.Get("PlayerCar")
	if art and art:IsA("Model") then
		art.Parent = model
	else
		if art then
			art:Destroy()
		end
		BlockCar(model, scene.Paint)
	end
	Paint(model, scene.Paint)
	if not scene.Night then
		Crates(model)
	end
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.Anchored = true
			local name = part.Name
			if string.match(name, "_On$") then
				local lit = scene.Night and (string.match(name, "^Headlight") or string.match(name, "^TailLight"))
				local shown = part:GetAttribute("ShowTransparency")
				part.Transparency = if lit then (if type(shown) == "number" then shown else 0) else 1
			elseif name == "BayFloor" then
				part.Transparency = 1 -- the garage floor plate; the picture has its own stage
			end
		end
	end
	return model
end

-- World-space box round every visible part (rotated parts counted by their full extent).
local function Bounds(model: Model): (Vector3, Vector3)
	local low = Vector3.one * math.huge
	local high = -low
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part.Transparency < 1 then
			local cf, half = part.CFrame, part.Size / 2
			local r, u, b = cf.RightVector, cf.UpVector, cf.LookVector
			local extent = Vector3.new(
				math.abs(r.X) * half.X + math.abs(u.X) * half.Y + math.abs(b.X) * half.Z,
				math.abs(r.Y) * half.X + math.abs(u.Y) * half.Y + math.abs(b.Y) * half.Z,
				math.abs(r.Z) * half.X + math.abs(u.Z) * half.Y + math.abs(b.Z) * half.Z
			)
			low = low:Min(cf.Position - extent)
			high = high:Max(cf.Position + extent)
		end
	end
	return low, high
end

-- Night: a soft beam ahead of each lit headlight (ViewportFrames draw no lights or glow).
local function Beams(model: Model, forward: Vector3)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and string.match(part.Name, "^Headlight.*_On$") then
			local start = part.Position
			local beam = Block(model, Vector3.new(1.8, 1.2, 7), CFrame.lookAt(start, start + forward) * CFrame.new(0, -0.2, -3.6), Color3.fromRGB(255, 238, 170), Enum.Material.Neon)
			beam.Transparency = 0.8
		end
	end
end

local function PlaceCamera(scene: Scene, angle: number)
	local a = angle + scene.Offset
	local pitch = math.rad(Menu.CameraPitch)
	local offset = Vector3.new(math.sin(a) * math.cos(pitch), math.sin(pitch), math.cos(a) * math.cos(pitch))
	scene.Camera.CFrame = CFrame.lookAt(scene.Focus + offset * scene.Distance, scene.Focus)
end

local turnAngle = math.pi + 0.6 -- start on the front three-quarter (the car faces -Z)

local function BuildScene(scene: Scene)
	for _, child in scene.Viewport:GetChildren() do
		if child ~= scene.Camera then
			child:Destroy()
		end
	end
	local model = BuildCar(scene)
	local root = model:FindFirstChild("PlayerCar")
	local primary = root and root:IsA("Model") and root.PrimaryPart
	local forward = if primary then primary.CFrame.LookVector else Vector3.new(0, 0, -1)
	local low, high = Bounds(model)
	if low.X == math.huge then
		return -- nothing visible
	end
	local radius = (high - low).Magnitude / 2
	scene.Focus = (low + high) / 2
	scene.Distance = radius / math.tan(math.rad(Menu.CameraFov / 2)) * Menu.CameraDistance
	if scene.Night then
		Beams(model, forward)
	end
	-- A round stage under the car.
	local stage = Block(model, Vector3.new(0.4, radius * 2.3, radius * 2.3), CFrame.new(scene.Focus.X, low.Y - 0.2, scene.Focus.Z) * CFrame.Angles(0, 0, math.rad(90)), if scene.Night then Color3.fromRGB(44, 42, 86) else Color3.fromRGB(120, 186, 92), nil, Enum.PartType.Cylinder)
	stage.Name = "Stage"
	model.Parent = scene.Viewport
	PlaceCamera(scene, turnAngle)
end

local function BuildScenes()
	for _, scene in scenes do
		BuildScene(scene)
	end
end
BuildScenes()

-- Swap in the real models as the server's asset loader brings them in: one rebuild shortly
-- after the last arrival (so their parts have replicated too), and again on every menu open.
local WATCHED = { PlayerCar = true, RoofRack = true, CargoBox = true }
local rebuildToken = 0
task.spawn(function()
	local folder = ReplicatedStorage:WaitForChild(Config.Assets.Folder, 60)
	if not folder then
		return
	end
	folder.ChildAdded:Connect(function(child)
		if WATCHED[child.Name] then
			rebuildToken += 1
			local mine = rebuildToken
			task.delay(1, function()
				if mine == rebuildToken then
					BuildScenes()
				end
			end)
		end
	end)
	BuildScenes()
end)

---------------------------------------------------------------------------
-- MODES button: top-left under the top bar, clear of the top-centre stats and
-- toast (Hud.client.luau) and of the bottom of the screen (jump, thumbstick).
-- Placed by Ui.HudLayout so it matches SHOP and the stat pills.
---------------------------------------------------------------------------
local buttonGui = MakeGui("ModesButton", 5, Enum.ScreenInsets.CoreUISafeInsets)

local modesButton = Instance.new("TextButton")
modesButton.Parent = buttonGui
local modesFace = UiStyle.Chunky(modesButton, colors.Teal)
UiStyle.Text(modesFace, "MODES", UDim2.fromScale(0.8, 0.7), UDim2.fromScale(0.1, 0.15), 28)
UiStyle.Feedback(modesButton)

local function PlaceModesButton()
	local layout = UiStyle.HudLayout(buttonGui.AbsoluteSize.X, buttonGui.AbsoluteSize.Y, Ui)
	modesButton.Position = UDim2.fromOffset(layout.Modes.X, layout.Modes.Y)
	modesButton.Size = UDim2.fromOffset(layout.Button.X, layout.Button.Y)
end
PlaceModesButton()
buttonGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(PlaceModesButton)

---------------------------------------------------------------------------
-- Night Run crew: the lobby panel (leader and members) and the one-tap JOIN banner
-- other players see while a lobby is open. Above the menu, so it is seen there too.
---------------------------------------------------------------------------
local MAX_CREW = Config.NightRun.MaxCrew

local crewGui = MakeGui("NightRunCrew", 25, Enum.ScreenInsets.CoreUISafeInsets)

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
	button.Parent = parent
	local face = UiStyle.Chunky(button, fill)
	local label = UiStyle.Text(face, text, UDim2.fromScale(0.86, 0.7), UDim2.fromScale(0.07, 0.15), 34)
	UiStyle.Feedback(button)
	return button, label
end

local lobbyPanel = Instance.new("Frame")
lobbyPanel.AnchorPoint = Vector2.new(0.5, 0.5)
lobbyPanel.Position = UDim2.fromScale(0.5, 0.55)
lobbyPanel.Size = UDim2.fromScale(0.42, 0.5)
lobbyPanel.Visible = false
lobbyPanel.Parent = crewGui
UiStyle.Panel(lobbyPanel, colors.Night, colors.NightDeep)
AddSizeLimit(lobbyPanel, Vector2.new(260, 220), Vector2.new(520, 420))
local lobbyTitle = UiStyle.Text(lobbyPanel, "", UDim2.fromScale(0.9, 0.16), UDim2.fromScale(0.05, 0.04), 40, { Font = Ui.TitleFont, Stroke = 4 })
local lobbyNames = UiStyle.Text(lobbyPanel, "", UDim2.fromScale(0.9, 0.34), UDim2.fromScale(0.05, 0.22), 28)
local lobbyTimer = UiStyle.Text(lobbyPanel, "", UDim2.fromScale(0.9, 0.1), UDim2.fromScale(0.05, 0.58), 26, { Color = colors.Gold })
local goButton = MakeButton(lobbyPanel, "START NOW", UDim2.fromScale(0.43, 0.22), UDim2.fromScale(0.05, 0.73), colors.Green)
local lobbyLeave = MakeButton(lobbyPanel, "LEAVE", UDim2.fromScale(0.43, 0.22), UDim2.fromScale(0.52, 0.73), colors.Grey)

-- Right side, clear of the top-centre HUD and the bottom touch controls.
local banner, bannerLabel = MakeButton(crewGui, "", UDim2.fromScale(0.28, 0.12), UDim2.new(1, -12, 0.42, 0), colors.Night)
banner.AnchorPoint = Vector2.new(1, 0.5)
banner.Visible = false
AddSizeLimit(banner, Vector2.new(200, 56), Vector2.new(360, 90))

---------------------------------------------------------------------------
-- Menu on/off: blur and tint on the camera, turntable, title bob, cards rising in.
---------------------------------------------------------------------------
local turnConnection: RBXScriptConnection? = nil
local menuEffects: { Instance } = {}

local function OnMenuVisible(visible: boolean)
	contentGui.Enabled = visible
	for _, effect in menuEffects do
		effect:Destroy()
	end
	table.clear(menuEffects)
	if turnConnection then
		turnConnection:Disconnect()
		turnConnection = nil
	end
	titleBob:Cancel()
	menuTitle.Position = UDim2.new(0.5, 0, 0, TITLE_Y)
	lootCard.Reset()
	nightCard.Reset()
	if not visible then
		return
	end
	ApplyLayout()
	BuildScenes()

	local camera = workspace.CurrentCamera
	local blur = Instance.new("BlurEffect")
	blur.Name = "ModeMenuBlur"
	blur.Size = 0
	blur.Parent = camera
	UiStyle.Tween(blur, Menu.BlurSeconds, { Size = Menu.BlurSize })
	local tint = Instance.new("ColorCorrectionEffect")
	tint.Name = "ModeMenuTint"
	tint.Saturation = Menu.Saturation
	tint.Brightness = Menu.Brightness
	tint.Parent = camera
	menuEffects = { blur, tint }

	titleBob:Play()
	for _, card in { lootCard, nightCard } do
		local spot = cardSpots[card]
		if spot then
			card.Holder.Position = spot + UDim2.fromOffset(0, 40)
			UiStyle.Tween(card.Holder, 0.35, { Position = spot }, Enum.EasingStyle.Back)
		end
	end
	turnConnection = RunService.RenderStepped:Connect(function(dt)
		turnAngle += dt * Menu.TurnSpeed
		for _, scene in scenes do
			PlaceCamera(scene, turnAngle)
		end
	end)
end
backdrop:GetPropertyChangedSignal("Visible"):Connect(function()
	OnMenuVisible(backdrop.Visible)
end)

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
	nightCard.PlayLabel.Text = on and "WAIT" or "PLAY"
	UiStyle.SetColor(nightCard.Play, on and colors.Grey or colors.Green)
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

lootCard.Card.Activated:Connect(CloseMenu)
modesButton.Activated:Connect(ShowMenu)

local remote = ReplicatedStorage:WaitForChild("NightRun") :: RemoteEvent

nightCard.Card.Activated:Connect(function()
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
