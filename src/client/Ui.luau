-- Ui: the shared toy-garage look for the screens built in code (mode menu, HUD, shop).
-- Colours live here; tunable numbers in Config.Ui. Every panel and button gets the same
-- depth: a thick ink outline, a top-lit gradient over its colour, and for buttons a darker
-- "lip" under the face so it reads like a chunky plastic toy key. Display only.
--
-- Gradients are tonal (white to grey, multiplied over BackgroundColor3), so recolouring
-- a face is just setting BackgroundColor3 (Ui.SetColor for chunky buttons).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local C = Config.Ui

local Ui = {}

Ui.Colors = {
	Ink = Color3.fromRGB(32, 24, 44), -- every outline
	Cream = Color3.fromRGB(255, 246, 226),
	CreamSoft = Color3.fromRGB(226, 214, 196),
	Panel = Color3.fromRGB(64, 54, 92),
	PanelDeep = Color3.fromRGB(36, 30, 56),
	Gold = Color3.fromRGB(255, 196, 46),
	Orange = Color3.fromRGB(255, 138, 48),
	Tomato = Color3.fromRGB(246, 84, 64),
	Green = Color3.fromRGB(92, 206, 80),
	Teal = Color3.fromRGB(44, 196, 188),
	Blue = Color3.fromRGB(72, 138, 250),
	Night = Color3.fromRGB(96, 76, 206),
	NightDeep = Color3.fromRGB(26, 22, 70),
	Rust = Color3.fromRGB(196, 112, 62),
	Steel = Color3.fromRGB(176, 184, 198),
	Grey = Color3.fromRGB(128, 126, 142),
}
local INK = Ui.Colors.Ink
local WHITE = Color3.new(1, 1, 1)

-- amount > 0 blends towards white, < 0 towards ink.
function Ui.Shade(color: Color3, amount: number): Color3
	return if amount >= 0 then color:Lerp(WHITE, amount) else color:Lerp(INK, -amount)
end

function Ui.Corner(parent: Instance, radius: UDim?): UICorner
	local corner = Instance.new("UICorner")
	corner.CornerRadius = radius or UDim.new(0, C.CornerRadius)
	corner.Parent = parent
	return corner
end

function Ui.Round(parent: Instance): UICorner
	return Ui.Corner(parent, UDim.new(0.5, 0))
end

-- Border stroke by default; Contextual for text outlines.
function Ui.Stroke(parent: Instance, color: Color3?, thickness: number?, contextual: boolean?): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = if contextual then Enum.ApplyStrokeMode.Contextual else Enum.ApplyStrokeMode.Border
	stroke.Color = color or INK
	stroke.Thickness = thickness or C.Outline
	stroke.LineJoinMode = Enum.LineJoinMode.Round
	stroke.Parent = parent
	return stroke
end

-- Top-to-bottom gradient (Rotation 90 runs keypoint 0 at the top).
function Ui.Gradient(parent: Instance, top: Color3, bottom: Color3): UIGradient
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(top, bottom)
	gradient.Rotation = 90
	gradient.Parent = parent
	return gradient
end

-- Tonal top light: the face keeps its BackgroundColor3, brighter at the top.
function Ui.TopLit(parent: Instance): UIGradient
	return Ui.Gradient(parent, WHITE, Color3.fromRGB(196, 196, 204))
end

-- A soft white strip across the top of a face.
function Ui.Shine(parent: Instance): Frame
	local shine = Instance.new("Frame")
	shine.Name = "Shine"
	shine.AnchorPoint = Vector2.new(0.5, 0)
	shine.Position = UDim2.new(0.5, 0, 0, 3)
	shine.Size = UDim2.new(1, -12, 0.36, 0)
	shine.BackgroundColor3 = WHITE
	shine.BackgroundTransparency = 0.55
	shine.BorderSizePixel = 0
	shine.ZIndex = 0 -- under the labels and icons on the same face
	shine.Parent = parent
	Ui.Corner(shine, UDim.new(0, math.max(C.CornerRadius - 4, 4)))
	local fade = Instance.new("UIGradient")
	fade.Rotation = 90
	fade.Transparency = NumberSequence.new(0, 1)
	fade.Parent = shine
	return shine
end

type TextOptions = { Font: Enum.Font?, Color: Color3?, Stroke: number?, Align: Enum.TextXAlignment?, Min: number? }

-- Scaled text with an ink outline, capped at maxSize.
function Ui.Text(parent: Instance, text: string, size: UDim2, position: UDim2, maxSize: number, options: TextOptions?): TextLabel
	local o: TextOptions = options or {}
	local label = Instance.new("TextLabel")
	label.Size = size
	label.Position = position
	label.BackgroundTransparency = 1
	label.Font = o.Font or C.Font
	label.Text = text
	label.TextColor3 = o.Color or Ui.Colors.Cream
	label.TextScaled = true
	label.TextWrapped = true
	label.TextXAlignment = o.Align or Enum.TextXAlignment.Center
	label.Parent = parent
	local limit = Instance.new("UITextSizeConstraint")
	limit.MinTextSize = o.Min or 10
	limit.MaxTextSize = maxSize
	limit.Parent = label
	local stroke = o.Stroke or C.StrokeThickness
	if stroke > 0 then
		Ui.Stroke(label, INK, stroke, true)
	end
	return label
end

-- A gradient panel (window, pill, card art) with the ink outline.
function Ui.Panel(frame: GuiObject, top: Color3, bottom: Color3, radius: UDim?): UIStroke
	frame.BackgroundColor3 = WHITE
	frame.BackgroundTransparency = 0
	frame.BorderSizePixel = 0
	Ui.Gradient(frame, top, bottom)
	Ui.Corner(frame, radius)
	return Ui.Stroke(frame)
end

-- Turns a button (or a Frame drawn like one) into a chunky toy button: the instance itself is
-- the dark lip, its child "Face" is the lit top. Put labels and icons in the returned Face.
function Ui.Chunky(button: GuiObject, color: Color3, lip: number?, radius: UDim?): Frame
	local depth = lip or C.Lip
	button.BorderSizePixel = 0
	button.BackgroundTransparency = 0
	if button:IsA("TextButton") then
		button.AutoButtonColor = false
		button.Text = ""
	end
	Ui.Corner(button, radius)
	Ui.Stroke(button)
	local face = Instance.new("Frame")
	face.Name = "Face"
	face.Size = UDim2.new(1, 0, 1, -depth)
	face.BorderSizePixel = 0
	face.Parent = button
	Ui.Corner(face, radius)
	Ui.TopLit(face)
	Ui.Shine(face)
	Ui.SetColor(button, color)
	return face
end

function Ui.SetColor(button: GuiObject, color: Color3)
	button.BackgroundColor3 = Ui.Shade(color, -0.5)
	local face = button:FindFirstChild("Face")
	if face and face:IsA("GuiObject") then
		face.BackgroundColor3 = color
	end
end

local function Tween(instance: Instance, seconds: number, goal: { [string]: any }, style: Enum.EasingStyle?): Tween
	local tween = TweenService:Create(instance, TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out), goal)
	tween:Play()
	return tween
end
Ui.Tween = Tween

-- Hover or gamepad/keyboard selection grows target (default: the button) and tilts it by
-- tilt degrees; a press squeezes it. Returns a reset for when the button is hidden.
function Ui.Feedback(button: GuiButton, target: GuiObject?, tilt: number?): () -> ()
	local moved = target or button
	local scale = Instance.new("UIScale")
	scale.Parent = moved
	local hovered, pressed = false, false
	local function Update()
		local goal = if pressed then C.PressScale elseif hovered then C.HoverScale else 1
		Tween(scale, C.TweenSeconds, { Scale = goal }, Enum.EasingStyle.Back)
		if tilt then
			Tween(moved, C.TweenSeconds, { Rotation = if hovered and not pressed then tilt else 0 })
		end
	end
	local function Set(hover: boolean?, press: boolean?)
		if hover ~= nil then
			hovered = hover
		end
		if press ~= nil then
			pressed = press
		end
		Update()
	end
	button.MouseEnter:Connect(function()
		Set(true, nil)
	end)
	button.MouseLeave:Connect(function()
		Set(false, false)
	end)
	button.SelectionGained:Connect(function()
		Set(true, nil)
	end)
	button.SelectionLost:Connect(function()
		Set(false, false)
	end)
	button.InputBegan:Connect(function(input)
		local kind = input.UserInputType
		if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch or input.KeyCode == Enum.KeyCode.ButtonA then
			Set(nil, true)
		end
	end)
	button.InputEnded:Connect(function(input)
		local kind = input.UserInputType
		if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch or input.KeyCode == Enum.KeyCode.ButtonA then
			Set(nil, false)
		end
	end)
	local function Reset()
		hovered, pressed = false, false
		scale.Scale = 1
		if tilt then
			moved.Rotation = 0
		end
	end
	button:GetPropertyChangedSignal("Visible"):Connect(Reset)
	return Reset
end

-- Number bump: jump to PopScale and spring back.
function Ui.Pop(scale: UIScale, from: number?)
	scale.Scale = from or C.PopScale
	Tween(scale, C.PopSeconds, { Scale = 1 }, Enum.EasingStyle.Back)
end

---------------------------------------------------------------------------
-- Icons built from shapes (no images). Each fills a square parent frame.
---------------------------------------------------------------------------
local function Shape(parent: Instance, size: number, color: Color3, z: number, round: boolean?): Frame
	local f = Instance.new("Frame")
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale(0.5, 0.5)
	f.Size = UDim2.fromScale(size, size)
	f.BackgroundColor3 = color
	f.BorderSizePixel = 0
	f.ZIndex = z
	f.Parent = parent
	if round then
		Ui.Round(f)
	end
	return f
end

local ICON_STROKE = 2

local function Coin(icon: Frame)
	local gold = Ui.Colors.Gold
	local body = Shape(icon, 0.92, gold, 1, true)
	Ui.Gradient(body, Ui.Shade(gold, 0.45), Ui.Shade(gold, -0.15))
	Ui.Stroke(body, INK, ICON_STROKE)
	local ring = Shape(body, 0.7, gold, 2, true)
	ring.BackgroundTransparency = 1
	Ui.Stroke(ring, Ui.Shade(gold, -0.35), ICON_STROKE)
	Ui.Text(body, "$", UDim2.fromScale(0.6, 0.6), UDim2.fromScale(0.2, 0.2), 40, { Font = C.TitleFont, Color = Ui.Shade(gold, -0.45), Stroke = 0, Min = 6 }).ZIndex = 3
end

local function Gauge(icon: Frame)
	local dial = Shape(icon, 0.92, Ui.Colors.Cream, 1, true)
	Ui.Gradient(dial, WHITE, Ui.Colors.CreamSoft)
	Ui.Stroke(dial, INK, ICON_STROKE)
	-- Coloured ticks round the top half: slow to fast.
	for i, color in { Ui.Colors.Green, Ui.Colors.Gold, Ui.Colors.Tomato } do
		local tick = Instance.new("Frame")
		tick.AnchorPoint = Vector2.new(0.5, 1)
		tick.Position = UDim2.fromScale(0.5, 0.5)
		tick.Size = UDim2.fromScale(0.1, 0.42)
		tick.BackgroundTransparency = 1
		tick.Rotation = -70 + (i - 1) * 70
		tick.ZIndex = 2
		tick.Parent = dial
		local mark = Shape(tick, 1, color, 2, true)
		mark.AnchorPoint = Vector2.new(0.5, 0)
		mark.Position = UDim2.fromScale(0.5, 0.04)
		mark.Size = UDim2.fromScale(1, 0.32)
	end
	local needle = Instance.new("Frame")
	needle.AnchorPoint = Vector2.new(0.5, 1)
	needle.Position = UDim2.fromScale(0.5, 0.58)
	needle.Size = UDim2.fromScale(0.09, 0.4)
	needle.Rotation = 45
	needle.BackgroundColor3 = Ui.Colors.Tomato
	needle.BorderSizePixel = 0
	needle.ZIndex = 3
	needle.Parent = dial
	Ui.Round(needle)
	local hub = Shape(dial, 0.24, INK, 4, true)
	hub.Position = UDim2.fromScale(0.5, 0.58)
end

local function Gem(icon: Frame)
	local teal = Ui.Colors.Teal
	local stone = Shape(icon, 0.64, teal, 1)
	stone.Rotation = 45
	Ui.Corner(stone, UDim.new(0.18, 0))
	local fill = Instance.new("UIGradient")
	fill.Color = ColorSequence.new(Ui.Shade(teal, 0.7), Ui.Shade(teal, -0.2))
	fill.Rotation = 45 -- light from the top corner once the stone is turned
	fill.Parent = stone
	Ui.Stroke(stone, INK, ICON_STROKE)
	local glint = Shape(stone, 0.3, WHITE, 2, true)
	glint.Position = UDim2.fromScale(0.3, 0.3)
	glint.BackgroundTransparency = 0.15
end

local function Gear(icon: Frame)
	local steel = Ui.Colors.Steel
	-- Teeth: ink bars under steel bars, so the outline stays one clean line.
	for _, layer in { { INK, 0.3, 0.98, 1 }, { steel, 0.18, 0.9, 2 } } do
		for i = 0, 3 do
			local bar = Shape(icon, 1, layer[1] :: Color3, layer[4] :: number)
			bar.Size = UDim2.fromScale(layer[2] :: number, layer[3] :: number)
			bar.Rotation = i * 45
			Ui.Corner(bar, UDim.new(0.2, 0))
		end
	end
	local body = Shape(icon, 0.68, steel, 3, true)
	Ui.Gradient(body, Ui.Shade(steel, 0.5), Ui.Shade(steel, -0.15))
	Ui.Stroke(body, INK, ICON_STROKE)
	local hole = Shape(body, 0.4, Ui.Colors.Rust, 4, true)
	Ui.Stroke(hole, INK, ICON_STROKE)
end

local BUILDERS = { Coin = Coin, Gauge = Gauge, Gem = Gem, Gear = Gear }

-- A square icon frame (transparent, aspect-locked to its height).
function Ui.Icon(kind: "Coin" | "Gauge" | "Gem" | "Gear", parent: Instance, size: UDim2, position: UDim2): Frame
	local icon = Instance.new("Frame")
	icon.Name = kind .. "Icon"
	icon.BackgroundTransparency = 1
	icon.Size = size
	icon.Position = position
	icon.Parent = parent
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.DominantAxis = Enum.DominantAxis.Height
	aspect.Parent = icon
	BUILDERS[kind](icon)
	return icon
end

-- BEGIN PURE LAYOUT (no Roblox globals, so a standalone Luau check can run this block)
-- Mode menu: the canvas (landscape, or stacked for portrait) that gets the bigger UIScale
-- inside the safe area w x h, capped at menu.MaxScale.
function Ui.MenuLayout(w: number, h: number, menu: any)
	local land = math.min(w / menu.Landscape.X, h / menu.Landscape.Y)
	local port = math.min(w / menu.Portrait.X, h / menu.Portrait.Y)
	local stacked = port > land
	return {
		Stacked = stacked,
		Canvas = if stacked then menu.Portrait else menu.Landscape,
		Scale = math.min(if stacked then port else land, menu.MaxScale),
	}
end

local function Clamp(x: number, lo: number, hi: number): number
	return math.max(lo, math.min(hi, x))
end

-- Top-left MODES and SHOP buttons and the four stat pills, in the safe area w x h (pixels).
-- SHOP goes under MODES unless that would reach the Rack pill (Loot.client: left edge,
-- centred at 36% height, 40-64 px tall), then beside it. The pills try, in order: one row
-- centred, 2 x 2 centred (both mirror the button gap on the right), 2 x 2 right of the
-- buttons with narrower pills, and last 2 x 2 under the buttons.
function Ui.HudLayout(w: number, h: number, ui: any)
	local bw = Clamp(w * 0.14, ui.ButtonMin.X, ui.ButtonMax.X)
	local bh = Clamp(h * 0.1, ui.ButtonMin.Y, ui.ButtonMax.Y)
	local rackTop = h * 0.36 - Clamp(h * 0.07, 40, 64) / 2
	local gap = ui.StatGap
	local modes = { X = 12, Y = 8 }
	local shop = { X = 12, Y = 8 + bh + 8 }
	if shop.Y + bh + 8 > rackTop then
		shop = { X = 12 + bw + 8, Y = 8 }
	end
	local reserve = shop.X + bw + 12
	local buttonsBottom = shop.Y + bh

	local pillH = math.floor(Clamp(h * 0.1, ui.StatHeightMin, ui.StatHeightMax))
	local function Fit(width: number, perRow: number, minWidth: number): number?
		local pill = math.max(math.floor(math.min((width - (perRow - 1) * gap) / perRow, ui.StatMaxWidth)), 0)
		return if pill >= minWidth then pill else nil
	end
	local mirrored = w - 2 * reserve
	local perRow, pillW, x, y = 4, Fit(mirrored, 4, ui.StatMinWidth), nil, 8
	if not pillW then
		perRow, pillW = 2, Fit(mirrored, 2, ui.StatMinWidth)
	end
	local rowW
	if pillW then
		rowW = perRow * pillW + (perRow - 1) * gap
		x = math.floor((w - rowW) / 2)
	else
		perRow, pillW = 2, Fit(w - reserve - 8, 2, ui.StatNarrowMinWidth)
		if pillW then
			x = reserve
		else
			perRow, pillW = 2, Fit(w - 24, 2, 0)
			x, y = 12, buttonsBottom + 8
		end
		rowW = perRow * (pillW :: number) + (perRow - 1) * gap
	end
	local rows = 4 / perRow
	return {
		Button = { X = bw, Y = bh },
		Modes = modes,
		Shop = shop,
		PerRow = perRow,
		Pill = { X = pillW :: number, Y = pillH },
		Stats = { X = x :: number, Y = y },
		StatsSize = { X = rowW, Y = rows * pillH + (rows - 1) * gap },
		RackTop = rackTop,
	}
end
-- END PURE LAYOUT

-- Self-check on load (like Hud's groupDigits): a zero size (first frame) must not throw, and on
-- a desktop, a landscape phone and a portrait phone the menu fits and buttons stay touchable.
for _, screen in { { 0, 0 }, { 1920, 1022 }, { 844, 332 }, { 390, 705 } } do
	local w, h = screen[1], screen[2]
	local menu = Ui.MenuLayout(w, h, C.Menu)
	local hud = Ui.HudLayout(w, h, C)
	if w > 0 then
		assert(menu.Canvas.X * menu.Scale <= w + 0.5 and menu.Canvas.Y * menu.Scale <= h + 0.5, "menu fits")
		assert(menu.Stacked == (h > w), "menu stacks only on portrait")
		assert(hud.Button.Y >= 44 and hud.Button.X >= 44, "buttons touchable")
	end
end

return Ui
