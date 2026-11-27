--!strict
-- Markers: a pointer for every BasePart or Model tagged "TrackedTarget" (CollectionService),
-- with attributes Label (string) and Color (Color3). On screen it floats over the target with
-- its distance; off screen (or behind you) it sticks to the screen edge and points the way.
-- Truck.client tags the delivery truck; Loot tags the balloon crate. Hidden in Night Run
-- (player attribute InNightRun). Display only.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local TAG = "TrackedTarget"
local EDGE = 56 -- pixels from the screen edge
local LIFT = Vector3.new(0, 6, 0) -- studs above the target the marker points at
local HIDE_NEAR = 25 -- studs; closer than this the marker hides
local SIZE = Vector2.new(150, 26)

local player = Players.LocalPlayer
local gui = Instance.new("ScreenGui")
gui.Name = "Markers"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 4
gui.Parent = player:WaitForChild("PlayerGui")

type Marker = { Label: TextLabel, Arrow: TextLabel }
local markers: { [Instance]: Marker } = {}

local function Text(parent: Instance, size: UDim2): TextLabel
	local label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Size = size
	label.BackgroundTransparency = 1
	label.Font = Config.Ui.Font
	label.TextScaled = true
	label.TextColor3 = Config.Ui.TextColor
	label.TextStrokeColor3 = Config.Ui.StrokeColor
	label.TextStrokeTransparency = 0
	label.Visible = false
	label.Parent = parent
	return label
end

local function Added(target: Instance)
	if markers[target] then
		return
	end
	local marker = { Label = Text(gui, UDim2.fromOffset(SIZE.X, SIZE.Y)), Arrow = Text(gui, UDim2.fromOffset(30, 30)) }
	marker.Arrow.Text = ">"
	markers[target] = marker
end

local function Removed(target: Instance)
	local marker = markers[target]
	if marker then
		marker.Label:Destroy()
		marker.Arrow:Destroy()
		markers[target] = nil
	end
end

CollectionService:GetInstanceAddedSignal(TAG):Connect(Added)
CollectionService:GetInstanceRemovedSignal(TAG):Connect(Removed)
for _, target in CollectionService:GetTagged(TAG) do
	Added(target)
end

local function Hide(marker: Marker)
	marker.Label.Visible = false
	marker.Arrow.Visible = false
end

RunService.RenderStepped:Connect(function()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local hidden = player:GetAttribute("InNightRun") == true
	local viewport = camera.ViewportSize
	local centre = viewport / 2
	local eye = camera.CFrame.Position
	for target, marker in markers do
		local position: Vector3? = nil
		if target:IsA("BasePart") then
			position = target.Position
		elseif target:IsA("Model") then
			position = target:GetPivot().Position
		end
		if hidden or not position or not target:IsDescendantOf(workspace) then
			Hide(marker)
			continue
		end
		local distance = (position - eye).Magnitude
		if distance < HIDE_NEAR then
			Hide(marker)
			continue
		end
		local label = target:GetAttribute("Label")
		local color = target:GetAttribute("Color") -- read each frame: it may arrive after the tag
		marker.Arrow.TextColor3 = if typeof(color) == "Color3" then color else Config.Ui.TextColor
		marker.Label.Text = string.format("%s %dm", if type(label) == "string" then label else "", math.floor(distance * Config.NightRun.MetresPerStud))
		marker.Label.Visible = true
		marker.Arrow.Visible = true
		local screen = camera:WorldToViewportPoint(position + LIFT)
		local point = Vector2.new(screen.X, screen.Y)
		local inside = screen.Z > 0
			and point.X >= EDGE
			and point.X <= viewport.X - EDGE
			and point.Y >= EDGE
			and point.Y <= viewport.Y - EDGE
		if inside then
			marker.Label.Position = UDim2.fromOffset(point.X, point.Y - SIZE.Y)
			marker.Arrow.Position = UDim2.fromOffset(point.X, point.Y)
			marker.Arrow.Rotation = 90 -- points down at the target
		else
			local dir = point - centre
			if screen.Z <= 0 then
				dir = -dir -- behind the camera the projection is mirrored
			end
			if dir.Magnitude < 1e-3 then
				dir = Vector2.new(0, 1)
			end
			local reach = math.min(
				(centre.X - EDGE) / math.max(math.abs(dir.X), 1e-3),
				(centre.Y - EDGE) / math.max(math.abs(dir.Y), 1e-3)
			)
			local edge = centre + dir * reach
			local unit = dir.Unit
			marker.Arrow.Position = UDim2.fromOffset(edge.X, edge.Y)
			marker.Arrow.Rotation = math.deg(math.atan2(unit.Y, unit.X))
			local text = edge - unit * (SIZE.X / 2 + 8) * math.abs(unit.X) - unit * (SIZE.Y + 8) * math.abs(unit.Y)
			marker.Label.Position = UDim2.fromOffset(text.X, text.Y)
		end
	end
end)
