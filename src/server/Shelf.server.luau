--!strict
-- Shelf (Loot & Run): safe storage for loose parts. Nothing on it can be taken by anyone else.
-- Owner-only, server-handled ProximityPrompts:
--   Put on shelf (F): the carried part goes onto the shelf.
--   Grab (E): a shelf part goes into the owner's hands (carrying something puts it on the shelf instead).
--   Sell (R, short hold): a shelf part for Price * SellFraction * multiplier Cash.
-- Each shelf part wears a swing tag: "<Slot> · <Grade>" in its rarity colour, then its stat and
-- multiplier. While a garage owner carries a part, a green ▲ (better than the part in that slot, or
-- the slot is empty) or red ▼ floats above it.
-- Round 4 art (visual only, each optional): a TagSwing with the grade hangs on every shelf part;
-- a sale works StationScrapChute's Flap and Needle and lights its meter face (Glow_On) while the
-- needle is up (selling itself stays the Sell prompt on the part). A code-built "SELL" plate over
-- the chute's DropIn is bright while the shelf has something to sell, and each sale bursts coins at its
-- SellSpot (the emitter is enabled for Config.GarageArt.Accents.CoinSeconds: Emit would not replicate).
-- Garages holds the shelf data, PlayerData the money.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Parts = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Parts"))
local Garages = require(script.Parent.Garages)
local PlayerData = require(script.Parent.PlayerData)

local REACH = 12 -- studs from a prompt's part the server accepts a trigger
local PROMPT_DISTANCE = 10
local LABEL_DISTANCE = 40 -- studs the swing tags show from
local BOX_SIZE = 1.4
local PER_ROW = 4 -- boxes per shelf board; Main's shelf has 3 boards, 8 studs wide
local SHELF_DEPTH = 12.2 -- garage depth of Main's shelf ("Parts shelf" in Main)
local MODEL_ROW_RISE = 2.3 -- studs between the decade model's Shelf1-4 and Shelf5-8 rows
local SELL_HOLD = 0.5 -- seconds; a sale cannot be undone
local ACTION_COOLDOWN = 0.25 -- seconds between one player's shelf actions
local COMPARE_INTERVAL = 0.5 -- seconds between updates of the ▲/▼ above carried parts

local accents = Config.GarageArt.Accents

local boxes: { [Garages.Garage]: { BasePart } } = {}
local sellText: { [Garages.Garage]: { TextLabel } } = {}
local coins: { [Garages.Garage]: ParticleEmitter } = {}
local lastAction: { [Player]: number } = {}

local function Near(player: Player, part: BasePart): boolean
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	return root ~= nil and (root.Position - part.Position).Magnitude <= REACH
end

-- Owner, distance and rate checks shared by every shelf prompt.
local function Allowed(garage: Garages.Garage, player: Player, near: BasePart): boolean
	if garage.Owner ~= player then
		Garages.Notify(player, "This is not your shelf.")
		return false
	end
	local now = os.clock()
	if not Near(player, near) or now - (lastAction[player] or -math.huge) < ACTION_COOLDOWN then
		return false
	end
	lastAction[player] = now
	return true
end

local function NewPrompt(parent: Instance, action: string, object: string, hold: number): ProximityPrompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = action
	prompt.ObjectText = object
	prompt.HoldDuration = hold
	prompt.MaxActivationDistance = PROMPT_DISTANCE
	prompt.RequiresLineOfSight = false
	prompt.Parent = parent
	return prompt
end

local function NewText(parent: Instance, text: string, color: Color3, top: number, height: number): TextLabel
	local label = Instance.new("TextLabel")
	label.Position = UDim2.fromScale(0, top)
	label.Size = UDim2.fromScale(1, height)
	label.BackgroundTransparency = 1
	label.Font = Config.Ui.Font
	label.TextColor3 = color
	label.TextScaled = true
	label.Text = text
	local stroke = Instance.new("UIStroke")
	stroke.Color = Config.Ui.StrokeColor
	stroke.Thickness = Config.Ui.StrokeThickness
	stroke.Parent = label
	label.Parent = parent
	return label
end

-- A named marker of the garage's decade model (Shelf1-8 sit at the same place in all six sets), or nil.
local function Spot(garage: Garages.Garage, name: string): BasePart?
	local model = garage.Folder:FindFirstChild(Config.GarageArt.ModelName)
	local spot = model and model:FindFirstChild(name)
	return if spot and spot:IsA("BasePart") then spot else nil
end

local function PartName(part: Garages.Part): string
	return string.format("%s %s (%s)", Config.Rarities[part.Rarity].Name, part.Slot, Parts.Grade(part))
end

local function SellPrice(part: Garages.Part): number
	return math.round(Config.Rarities[part.Rarity].Price * Config.SellFraction * Parts.Multiplier(part))
end

---------------------------------------------------------------------------
-- Put, Grab, Sell
---------------------------------------------------------------------------
local function Shelve(player: Player)
	local carry = Garages.GetCarry(player)
	if not carry then
		Garages.Notify(player, "Bring a part to put on your shelf.")
		return
	end
	if not Garages.AddToShelf(player, carry) then
		Garages.Notify(player, if carry.Road then "Road parts go in your Pit, not on the shelf." else "Your shelf is full.")
		return
	end
	Garages.ClearCarry(player)
end

-- true when shelf[index] is still the part this box was drawn for.
local function StillThere(player: Player, index: number, part: Garages.Part): boolean
	local current = Garages.GetShelf(player)[index]
	return current ~= nil and current.Id == part.Id
end

local function Grab(garage: Garages.Garage, player: Player, box: BasePart, index: number, part: Garages.Part)
	if not Allowed(garage, player, box) then
		return
	end
	if Garages.GetCarry(player) then
		Shelve(player) -- whichever shelf prompt the phone shows, carrying means shelve
		return
	end
	if not StillThere(player, index, part) then
		return
	end
	local taken = Garages.TakeFromShelf(player, index)
	if taken and not Garages.GiveCarry(player, taken) then
		Garages.AddToShelf(player, taken)
	end
end

-- StationScrapChute (visual only; the sale itself is the prompt below): the Flap opens and the
-- Needle swings to the sale's size (log scale up to Config.GarageArt.ChuteFullSale), then both go back.
local function ChuteSale(garage: Garages.Garage, price: number)
	local chute = garage.Folder:FindFirstChild("StationScrapChute")
	local flap = chute and chute:FindFirstChild("Flap", true)
	local needle = chute and chute:FindFirstChild("Needle", true)
	if not chute or not flap or not needle or not flap:IsA("BasePart") or not needle:IsA("BasePart") then
		return
	end
	local art = Config.GarageArt
	local size = math.clamp(math.log(1 + price) / math.log(1 + art.ChuteFullSale), 0, 1)
	local function Pose(at: number)
		Garages.Pose(flap, math.min(1, at * art.ChuteNeedleTime / art.ChuteFlapTime))
		Garages.Pose(needle, at * size)
	end
	Garages.Light(chute, "Glow_On", true) -- the meter face lights only while it shows a sale
	Garages.Drive(chute, 1, art.ChuteNeedleTime, Pose)
	task.delay(art.ChuteNeedleTime + art.ChuteHoldTime, function()
		Garages.Light(chute, "Glow_On", false)
		Garages.Drive(chute, 0, art.ChuteNeedleTime, Pose)
	end)
end

-- The SELL plate over the chute (both faces) and the coin emitter on its SellSpot; each skipped
-- when the chute or its marker is missing.
local function ChuteAccents(garage: Garages.Garage)
	local chute = garage.Folder:FindFirstChild("StationScrapChute")
	local dropIn = chute and chute:FindFirstChild("DropIn", true)
	local sellSpot = chute and chute:FindFirstChild("SellSpot", true)
	if dropIn and dropIn:IsA("BasePart") then
		local at = dropIn.Position + Vector3.new(0, accents.SellSignRise, 0)
		-- Root -Z is the street, +X the bay (both garage sides): turned between them.
		local root = if chute and chute:IsA("Model") then chute.PrimaryPart else nil
		local turn = math.rad(accents.SellSignTurn)
		local facing = if root then root.CFrame:VectorToWorldSpace(Vector3.new(math.sin(turn), 0, -math.cos(turn))) else -Vector3.zAxis
		local plate = Instance.new("Part")
		plate.Name = "SellSign"
		plate.Size = accents.SellSignSize
		plate.CFrame = CFrame.lookAt(at, at + facing)
		plate.Color = accents.SignPlateColor
		plate.Material = Enum.Material.SmoothPlastic
		plate.Anchored = true
		plate.CanCollide, plate.CanQuery, plate.CanTouch, plate.CastShadow = false, false, false, false
		local labels = {}
		for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
			local gui = Instance.new("SurfaceGui")
			gui.Face = face
			gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
			gui.PixelsPerStud = 50
			gui.LightInfluence = 0
			local label = NewText(gui, "SELL", accents.SellOffColor, 0.1, 0.8)
			label.Font = Enum.Font.GothamBlack
			table.insert(labels, label)
			gui.Parent = plate
		end
		plate.Parent = garage.Folder
		sellText[garage] = labels
	end
	if sellSpot and sellSpot:IsA("BasePart") then
		local emitter = Instance.new("ParticleEmitter")
		emitter.Enabled = false
		emitter.Rate = accents.CoinRate
		emitter.Color = ColorSequence.new(Config.Palette.Yellow)
		emitter.LightInfluence = 0
		emitter.Size = NumberSequence.new(0.4)
		emitter.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(0.7, 0), NumberSequenceKeypoint.new(1, 1) })
		emitter.EmissionDirection = Enum.NormalId.Top
		emitter.Lifetime = NumberRange.new(0.8, 1.1)
		emitter.Speed = NumberRange.new(10, 16)
		emitter.SpreadAngle = Vector2.new(30, 30)
		emitter.Acceleration = Vector3.new(0, -35, 0)
		emitter.Rotation = NumberRange.new(0, 360)
		emitter.RotSpeed = NumberRange.new(-360, 360)
		emitter.Parent = sellSpot
		coins[garage] = emitter
	end
end

local function Sell(garage: Garages.Garage, player: Player, box: BasePart, index: number, part: Garages.Part)
	if not Allowed(garage, player, box) or not StillThere(player, index, part) then
		return
	end
	-- Take first, pay second, put back if paying fails: the part is never lost unpaid.
	local taken = Garages.TakeFromShelf(player, index)
	if not taken then
		return
	end
	local price = SellPrice(taken)
	if PlayerData.Earn(player, price) <= 0 and price > 0 then
		Garages.AddToShelf(player, taken)
		return
	end
	Garages.Notify(player, string.format("Sold %s for $%d.", PartName(taken), price))
	ChuteSale(garage, price)
	local emitter = coins[garage]
	if emitter then -- ponytail: a sale inside another's burst ends with it (a shorter burst, harmless)
		emitter.Enabled = true
		task.delay(accents.CoinSeconds, function()
			emitter.Enabled = false
		end)
	end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
local function SwingTag(box: BasePart, part: Garages.Part)
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "SwingTag"
	billboard.Size = UDim2.fromScale(3.2, 1.3) -- studs
	billboard.StudsOffset = Vector3.new(0, 1.4, 0)
	billboard.MaxDistance = LABEL_DISTANCE
	billboard.LightInfluence = 0
	NewText(billboard, string.format("%s · %s", part.Slot, Parts.Grade(part)), Config.Rarities[part.Rarity].Color, 0, 0.6)
	NewText(billboard, string.format("%s ×%.2f", Config.SlotStats[part.Slot] or part.Slot, Parts.Multiplier(part)), Config.Ui.TextColor, 0.62, 0.38)
	billboard.Parent = box
end

local function DrawShelf(garage: Garages.Garage)
	local list = boxes[garage]
	if not list then
		return
	end
	for _, box in list do
		box:Destroy()
	end
	table.clear(list)
	local owner = garage.Owner
	local shelf: { Garages.Part } = if owner then Garages.GetShelf(owner) else {}
	local labels: { TextLabel } = sellText[garage] or {}
	for _, label in labels do
		label.TextColor3 = if #shelf > 0 then accents.SellOnColor else accents.SellOffColor
	end
	-- ponytail: 4 per board on Main's two lower boards; a ninth+ slot would need a third row.
	for index, part in shelf do
		local rarity = Config.Rarities[part.Rarity]
		local row, column = (index - 1) // PER_ROW, (index - 1) % PER_ROW
		local box = Instance.new("Part")
		box.Name = "ShelfPart"
		box.Size = Vector3.one * BOX_SIZE
		-- On the model's Shelf1-8 (two rows of 4); BiggerShelf's 9-12 stack a third row above.
		local spot = Spot(garage, "Shelf" .. (index - 1) % 8 + 1)
		box.Position = if spot
			then spot.Position + Vector3.new(0, BOX_SIZE / 2 + MODEL_ROW_RISE * 2 * ((index - 1) // 8), 0)
			else garage.Origin + Vector3.new(garage.Side * SHELF_DEPTH, 2.05 + row * 2.4, -11 + column * 2)
		box.Color = rarity.Color
		box.Material = Enum.Material.SmoothPlastic
		box.Anchored = true
		box.CanCollide = false
		box.CastShadow = false
		box.Parent = garage.Folder
		SwingTag(box, part)
		-- The artist's swing tag hangs off the box's front top edge with the grade on it (the
		-- billboard above keeps the readable details). Parented to the box, so it goes with it.
		local tag = spot and Garages.PlaceArt("TagSwing", spot.CFrame, nil)
		local tie = tag and tag:FindFirstChild("TiePoint")
		if tag and spot and tie and tie:IsA("BasePart") then
			tag:ScaleTo(tag:GetScale() * Config.GarageArt.TagScale)
			local hook = box.Position + spot.CFrame.LookVector * (BOX_SIZE / 2 + 0.05) + Vector3.new(0, BOX_SIZE / 2, 0)
			tag:PivotTo(tag:GetPivot() + (hook - tie.Position))
			Garages.Label(tag, Parts.Grade(part), rarity.Color)
			tag.Parent = box
		elseif tag then
			tag:Destroy()
		end
		local grab = NewPrompt(box, "Grab", rarity.Name .. " " .. part.Slot, 0)
		grab.Triggered:Connect(function(player)
			Grab(garage, player, box, index, part)
		end)
		local sell = NewPrompt(box, "Sell", string.format("$%d", SellPrice(part)), SELL_HOLD)
		sell.KeyboardKeyCode = Enum.KeyCode.R
		sell.GamepadKeyCode = Enum.KeyCode.ButtonB
		sell.UIOffset = Vector2.new(0, 72) -- below Grab, which sits on the same box
		sell.Triggered:Connect(function(player)
			Sell(garage, player, box, index, part)
		end)
		table.insert(list, box)
	end
end

local function Setup(garage: Garages.Garage)
	if boxes[garage] then
		return
	end
	boxes[garage] = {}
	ChuteAccents(garage)
	local anchor = Instance.new("Part")
	anchor.Name = "ShelfPrompt"
	anchor.Size = Vector3.one
	local first, last = Spot(garage, "Shelf1"), Spot(garage, "Shelf8")
	anchor.Position = if first and last
		then (first.Position + last.Position) / 2 + first.CFrame.LookVector * 1.2 -- markers face into the workshop
		else garage.Origin + Vector3.new(garage.Side * 11, 3.5, -8)
	anchor.Transparency = 1
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanTouch = false
	anchor.Parent = garage.Folder
	local put = NewPrompt(anchor, "Put on shelf", "Shelf", 0)
	-- Own key, so it shows beside the nearest part's "Grab" prompt instead of hiding it.
	put.KeyboardKeyCode = Enum.KeyCode.F
	put.GamepadKeyCode = Enum.KeyCode.ButtonY
	put.Triggered:Connect(function(player)
		if Allowed(garage, player, anchor) then
			Shelve(player)
		end
	end)
end

local function OnOwnerChanged(garage: Garages.Garage)
	Setup(garage)
	DrawShelf(garage)
end

Garages.OwnerChanged:Connect(OnOwnerChanged)
Garages.ShelfChanged:Connect(DrawShelf)
for _, garage in Garages.List do
	OnOwnerChanged(garage)
end

Players.PlayerRemoving:Connect(function(player)
	lastAction[player] = nil
end)

---------------------------------------------------------------------------
-- ▲/▼ above a carried part: Garages has no carry signal, so poll owners.
---------------------------------------------------------------------------
local function Compare(garage: Garages.Garage, carry: Garages.Part): boolean
	local current: Garages.Part? = Garages.GetSlots(garage.Owner :: Player)[carry.Slot]
	local job = garage.Job
	if job and job.Part.Slot == carry.Slot then
		current = job.Part -- the part bolting on right now holds that slot
	end
	return current == nil or Parts.Income(carry) > Parts.Income(current)
end

task.spawn(function()
	while true do
		task.wait(COMPARE_INTERVAL)
		for _, player in Players:GetPlayers() do
			local garage = Garages.Of(player)
			local carry = Garages.GetCarry(player)
			local model = player.Character and player.Character:FindFirstChild("CarriedPart")
			if not garage or not carry or not model or not model:IsA("BasePart") then
				continue
			end
			local found = model:FindFirstChild("Compare", true)
			local label: TextLabel
			if found and found:IsA("TextLabel") then
				label = found
			else
				local billboard = Instance.new("BillboardGui")
				billboard.Size = UDim2.fromScale(1.6, 1.6) -- studs
				billboard.StudsOffset = Vector3.new(0, 2, 0)
				billboard.LightInfluence = 0
				label = NewText(billboard, "", Config.Ui.TextColor, 0, 1)
				label.Name = "Compare"
				billboard.Parent = model
			end
			local better = Compare(garage, carry)
			local text = if better then "▲" else "▼"
			if label.Text ~= text then
				label.Text = text
				label.TextColor3 = if better then Config.Palette.Green else Config.Palette.Red
			end
		end
	end
end)
