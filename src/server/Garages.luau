--!strict
-- Garages: who owns which garage, what each player carries, bolting, the shelf, the Lot of signed
-- cars, the Pit of road parts, Garage Decades and income. Main builds the garages and registers
-- each one here. Part shape: src/shared/Parts.luau. New parts come from PlayerData.NewPart.
--
-- Public API (server only; require(script.Parent.Garages)):
--   Garages.List: { Garage }                                  index 1..8, in build order
--   Garages.Of(player: Player): Garage?
--   Garages.Notify(player: Player, text: string)              toast via ReplicatedStorage.Notify
--   Garages.GiveCarry(player: Player, part: Part): boolean    false if hands full, dead or bad part
--   Garages.GetCarry(player: Player): Part?                   copy
--   Garages.ClearCarry(player: Player)                        drops (destroys) the carried part
--   Garages.GetSlots(player: Player): { [string]: Part }      copy of bolted parts
--   Garages.ShelfCapacity(player: Player): number
--   Garages.GetShelf(player: Player): { Part }                copy, index 1 is the oldest
--   Garages.AddToShelf(player: Player, part: Part): boolean   false if full, bad part or a Road part
--   Garages.TakeFromShelf(ownerPlayer: Player, index: number): Part?
--   Garages.GetPit(player: Player): { Part }                  copy; road parts, never stealable
--   Garages.AddToPit(player: Player, part: Part): boolean     false if full, bad part or not a Road part
--   Garages.TakeFromPit(player: Player, index: number): Part?
--   Garages.GetLot(player: Player): { LotCar }                copy of signed cars
--   Garages.GiveParts(player: Player, list: { Part })         rewards: shelf (Road parts: Pit) first; what does
--                                                             not fit is sold for Price * SellFraction (AddCash,
--                                                             not doubled); one notify says what went where
--   Garages.SignCar(player: Player, name: string?): (boolean, string?)   yields (name filter). Needs all slots
--       bolted, no bolt job and a free Lot space; moves the car to the Lot. false + reason text if refused
--   Garages.CrushCar(player: Player, lotIndex: number): boolean   removes a Lot car for Config.Lot.CrushScrapsPerRarity
--   Garages.AdvanceDecade(player: Player): (boolean, string?)  needs the next decade's SignedCars and Cash (spent)
--   Garages.OwnerChanged:Connect(fn(garage))   garage got or lost its Owner (redraw everything)
--   Garages.ShelfChanged:Connect(fn(garage))   owner's shelf changed
--   Garages.SlotsChanged:Connect(fn(garage))   a bolt job finished, a swap took the old part off, or the car was signed (Level/Income updated)
--   Garages.LotChanged:Connect(fn(garage))     a car was signed or crushed
--   Garages.PitChanged:Connect(fn(garage))     owner's Pit changed
--   Garages.DecadeChanged:Connect(fn(garage))  owner moved to the next decade
--   Main only: Garages.Register(parts): Garage, Garages.Claim(player): Garage?
--
-- Station art helpers (round 4; Main, Lot, Shelf and Scraps share them; all visual):
--   Garages.PlaceArt(name, cframe, parent): Model?   Assets.Place with nothing colliding, queryable,
--                                                    touchable or casting shadows (no blocked prompts,
--                                                    nothing changes a car's ride height)
--   Garages.Light(model?, name, on)                  shows/hides a hidden twin such as Glow_On (and
--                                                    turns any Light inside it on/off)
--   Garages.Label(model?, text, color)               text on both flat faces of the model's TextArea
--   Garages.Pose(part, a, b?)                        a jointed part at fraction a of its travel, its
--                                                    Swing joint (if any) at fraction b
--   Garages.Drive(key, goal, seconds, pose)          eases a 0..1 value toward goal, calling pose(value)
--   Garages.HideCovered(garage)                      hides decade-model parts a station replaces
--                                                    (Config.GarageArt.Covers); again after each swap
-- The StationLift (Config.GarageArt) rises with its arms swung in while a bolt job runs.
--
-- Bolting onto a filled slot swaps: the old part goes to the shelf (a Road part to the Pit) when
-- the bolt starts. If there is no room the bolt is refused and the part stays in the player's hands.
--
-- Garage fields (read-only outside this module):
--   Index: number, Origin: Vector3 (floor centre, y = 0), Side: number (-1 left of road, 1 right),
--   Folder: Folder, Owner: Player?, Level: number (bolted parts only),
--   Income: number (value score of bolted parts plus Lot cars; no Cash is paid from it),
--   Markers: { [slot]: BasePart }, Label: TextLabel, LiftPrompt: ProximityPrompt,
--   Job: { Part: Part, EndsAt: number, Timer: BillboardGui, Text: TextLabel }?
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Parts = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Parts"))
local Assets = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Assets"))
local PlayerData = require(script.Parent.PlayerData)

local EMPTY_COLOR = Config.Palette.Dark
local EMPTY_TRANSPARENCY = 0.8
local BOLTING_TRANSPARENCY = 0.5
local LIFT_REACH = 20 -- studs from the lift a bolt is accepted

export type Part = Parts.Part
export type LotCar = PlayerData.LotCar
export type Job = { Part: Part, EndsAt: number, Timer: BillboardGui, Text: TextLabel }
export type Garage = {
	Index: number,
	Origin: Vector3,
	Side: number,
	Folder: Folder,
	Owner: Player?,
	Level: number,
	Income: number,
	Markers: { [string]: BasePart },
	Label: TextLabel,
	LiftPrompt: ProximityPrompt,
	Job: Job?,
}

-- ponytail: no Disconnect; add one when a listener needs to stop listening.
local function NewSignal()
	local handlers = {}
	return {
		Connect = function(_, handler: (any) -> ())
			table.insert(handlers, handler)
		end,
		Fire = function(_, garage: Garage)
			for _, handler in handlers do
				task.spawn(handler, garage)
			end
		end,
	}
end

local Garages = {
	List = {} :: { Garage },
	OwnerChanged = NewSignal(),
	ShelfChanged = NewSignal(),
	SlotsChanged = NewSignal(),
	LotChanged = NewSignal(),
	PitChanged = NewSignal(),
	DecadeChanged = NewSignal(),
}

local notify = Instance.new("RemoteEvent")
notify.Name = "Notify"
notify.Parent = ReplicatedStorage

local garageOf: { [Player]: Garage } = {}
local carried: { [Player]: { Part: Part, Model: BasePart } } = {}

function Garages.Notify(player: Player, text: string)
	notify:FireClient(player, text)
end

function Garages.Of(player: Player): Garage?
	return garageOf[player]
end

local function CopyList(list: { Part }): { Part }
	local copy = {}
	for i, part in list do
		copy[i] = table.clone(part)
	end
	return copy
end

local function CopySlots(slots: { [string]: Part }): { [string]: Part }
	local copy = {}
	for slot, part in slots do
		copy[slot] = table.clone(part)
	end
	return copy
end

local function Recompute(garage: Garage)
	local level, income = 0, 0
	local profile = garage.Owner and PlayerData.Get(garage.Owner)
	if profile then
		for _, part in profile.Slots do
			level += Config.Rarities[part.Rarity].Level
			income += Parts.Income(part)
		end
		for _, car in profile.Lot do
			for _, part in car.Parts do
				income += Parts.Income(part)
			end
		end
	end
	garage.Level = level
	garage.Income = income
	local name = garage.Owner and garage.Owner.DisplayName or "Empty garage"
	garage.Label.Text = string.format("%s\nCar Level %d", name, level)
	local tag = garage.Label:FindFirstAncestorWhichIsA("BillboardGui")
	if tag then
		tag.Enabled = garage.Owner ~= nil -- no floating "Empty garage" tags
	end
end

local function Paint(garage: Garage, slot: string, rarityIndex: number?, transparency: number)
	local marker = garage.Markers[slot]
	marker.Color = rarityIndex and Config.Rarities[rarityIndex].Color or EMPTY_COLOR
	marker.Transparency = transparency
end

local function Fire(signal, player: Player)
	local garage = garageOf[player]
	if garage then
		signal:Fire(garage)
	end
end

---------------------------------------------------------------------------
-- Station art (visual only; every model may be missing: then nothing happens)
---------------------------------------------------------------------------
function Garages.PlaceArt(name: string, cframe: CFrame, parent: Instance?): Model?
	local model = Assets.Place(name, cframe, nil)
	if not model then
		return nil
	end
	local move = Config.GarageArt.ArtMoves[name]
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			if move and table.find(move.Parts, part.Name) then
				part.CFrame += cframe:VectorToWorldSpace(move.Shift) -- cframe is the model's Root
			end
			part.Anchored = true
			part.CanCollide, part.CanQuery, part.CanTouch = false, false, false
			part.CastShadow = false -- phone budget: dressing casts no shadow
		end
	end
	model.Parent = parent
	return model
end

function Garages.Light(model: Instance?, name: string, on: boolean)
	local twin = model and model:FindFirstChild(name, true)
	if twin and twin:IsA("BasePart") then
		local shown = twin:GetAttribute("ShowTransparency")
		twin.Transparency = if on then (if type(shown) == "number" then shown else 0) else 1
		for _, light in twin:GetChildren() do -- a light inside the twin goes with it (StationPit's)
			if light:IsA("Light") then
				light.Enabled = on
			end
		end
	end
end

-- Which face carries the text is not known before Studio, so both faces of the thinnest axis do.
local THIN_FACES = {
	X = { Enum.NormalId.Right, Enum.NormalId.Left },
	Y = { Enum.NormalId.Top, Enum.NormalId.Bottom },
	Z = { Enum.NormalId.Front, Enum.NormalId.Back },
}
function Garages.Label(model: Instance?, text: string, color: Color3)
	local area = model and model:FindFirstChild("TextArea", true)
	if not area or not area:IsA("BasePart") then
		return
	end
	local size = area.Size
	local axis = if size.X <= size.Y and size.X <= size.Z then "X" elseif size.Y <= size.Z then "Y" else "Z"
	for _, face in THIN_FACES[axis] do
		local name = "Text" .. face.Name
		local gui = area:FindFirstChild(name) :: SurfaceGui?
		local label: TextLabel
		if gui then
			label = gui:FindFirstChildOfClass("TextLabel") :: TextLabel
		else
			local newGui = Instance.new("SurfaceGui")
			newGui.Name = name
			newGui.Face = face
			newGui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
			newGui.PixelsPerStud = 50
			newGui.LightInfluence = 0
			label = Instance.new("TextLabel")
			label.Size = UDim2.fromScale(0.9, 0.8)
			label.Position = UDim2.fromScale(0.05, 0.1)
			label.BackgroundTransparency = 1
			label.Font = Config.Ui.Font
			label.TextScaled = true
			local stroke = Instance.new("UIStroke")
			stroke.Color = Config.Ui.StrokeColor
			stroke.Thickness = Config.Ui.StrokeThickness
			stroke.Parent = label
			label.Parent = newGui
			newGui.Parent = area
		end
		label.Text = text
		label.TextColor3 = color
	end
end

-- Rest pivots (travel 0), taken the first time a part is posed. The pivot is in Root's
-- orientation, so the Root-space JointAxis applies on the right (as Lot's crusher does).
local rests: { [BasePart]: CFrame } = setmetatable({}, { __mode = "k" }) :: any
function Garages.Pose(part: BasePart, a: number, b: number?)
	local kind, axis = part:GetAttribute("JointKind"), part:GetAttribute("JointAxis")
	local min, max = part:GetAttribute("JointMin"), part:GetAttribute("JointMax")
	if typeof(axis) ~= "Vector3" or type(min) ~= "number" or type(max) ~= "number" then
		return
	end
	local rest = rests[part] or part:GetPivot()
	rests[part] = rest
	local amount = min + (max - min) * a
	local move = if kind == "slide" then CFrame.new(axis * amount) else CFrame.fromAxisAngle(axis, math.rad(amount))
	local swingAxis, swingMin, swingMax = part:GetAttribute("SwingAxis"), part:GetAttribute("SwingMin"), part:GetAttribute("SwingMax")
	if b and typeof(swingAxis) == "Vector3" and type(swingMin) == "number" and type(swingMax) == "number" then
		move *= CFrame.fromAxisAngle(swingAxis, math.rad(swingMin + (swingMax - swingMin) * b))
	end
	part:PivotTo(rest * move)
end

-- One loop per key: a new goal while it runs just turns it round (a bolt can end mid-rise).
type Drive = { Goal: number, Seconds: number, Pose: (number) -> () }
local driveAt: { [Instance]: number } = setmetatable({}, { __mode = "k" }) :: any
local drives: { [Instance]: Drive } = {}
function Garages.Drive(key: Instance, goal: number, seconds: number, pose: (number) -> ())
	local running = drives[key]
	if running then
		running.Goal, running.Seconds, running.Pose = goal, seconds, pose
		return
	end
	if (driveAt[key] or 0) == goal then
		return
	end
	local drive: Drive = { Goal = goal, Seconds = seconds, Pose = pose }
	drives[key] = drive
	task.spawn(function()
		local at = driveAt[key] or 0
		while at ~= drive.Goal and key.Parent do
			local step = RunService.Heartbeat:Wait() / math.max(drive.Seconds, 0.05)
			at = if drive.Goal > at then math.min(at + step, drive.Goal) else math.max(at - step, drive.Goal)
			drive.Pose(at)
		end
		driveAt[key] = at
		drives[key] = nil
	end)
end

function Garages.HideCovered(garage: Garage)
	local building = garage.Folder:FindFirstChild(Config.GarageArt.ModelName)
	if not building then
		return
	end
	for key, names in Config.GarageArt.Covers do
		local by = garage.Folder:FindFirstChild(key)
		local covered = by ~= nil and #by:GetChildren() > 0
		for _, part in building:GetDescendants() do
			if part:IsA("BasePart") and table.find(names, part.Name) then
				local shown = part:GetAttribute("ShowTransparency")
				part.Transparency = if covered then 1 elseif type(shown) == "number" then shown else 0
			end
		end
	end
end

-- StationLift: Platform and arms slide up (InOut) with the arms swinging in over the first
-- LiftSwingTime; down again in reverse. Nothing carries the car (Main removes PlatformCollider).
local function LiftArt(garage: Garage, up: boolean)
	local lift = garage.Folder:FindFirstChild("StationLift")
	if not lift then
		return
	end
	local art = Config.GarageArt
	Garages.Light(lift, "Glow_On", up)
	Garages.Drive(lift, if up then 1 else 0, art.LiftRiseTime, function(at)
		local rise = TweenService:GetValue(at, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
		local swing = math.min(1, at * art.LiftRiseTime / art.LiftSwingTime)
		for _, part in lift:GetDescendants() do
			if part:IsA("BasePart") and part:GetAttribute("JointKind") then
				Garages.Pose(part, rise, swing)
			end
		end
	end)
end

---------------------------------------------------------------------------
-- Carrying
---------------------------------------------------------------------------
function Garages.GetCarry(player: Player): Part?
	local carry = carried[player]
	return carry and table.clone(carry.Part)
end

function Garages.ClearCarry(player: Player)
	local carry = carried[player]
	if not carry then
		return
	end
	carried[player] = nil
	carry.Model:Destroy()
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.WalkSpeed = Config.WalkSpeed
	end
end

function Garages.GiveCarry(player: Player, part: Part): boolean
	if carried[player] or not Parts.IsPart(part) then
		return false
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not root or not humanoid or humanoid.Health <= 0 then
		return false
	end
	local model = Instance.new("Part")
	model.Name = "CarriedPart"
	model.Size = Vector3.new(2, 2, 2)
	model.Color = Config.Rarities[part.Rarity].Color
	model.Material = Enum.Material.SmoothPlastic
	model.CanCollide = false
	model.Massless = true
	model.CFrame = root.CFrame * CFrame.new(0, 0.5, -2.5)
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = root
	weld.Part1 = model
	weld.Parent = model
	model.Parent = character
	humanoid.WalkSpeed = Config.CarrySpeed
	carried[player] = { Part = table.clone(part), Model = model }
	return true
end

---------------------------------------------------------------------------
-- Bolted parts, shelf and Pit
---------------------------------------------------------------------------
function Garages.GetSlots(player: Player): { [string]: Part }
	local profile = PlayerData.Get(player)
	return profile and CopySlots(profile.Slots) or {}
end

function Garages.ShelfCapacity(player: Player): number
	local extra = PlayerData.HasPerk(player, "BiggerShelf") and Config.Shop.BiggerShelfSlots or 0
	return Config.Garage.ShelfSlots + extra
end

function Garages.GetShelf(player: Player): { Part }
	local profile = PlayerData.Get(player)
	return profile and CopyList(profile.Shelf) or {}
end

function Garages.AddToShelf(player: Player, part: Part): boolean
	local profile = PlayerData.Get(player)
	if not profile or not Parts.IsPart(part) or part.Road or #profile.Shelf >= Garages.ShelfCapacity(player) then
		return false
	end
	table.insert(profile.Shelf, table.clone(part))
	Fire(Garages.ShelfChanged, player)
	return true
end

function Garages.TakeFromShelf(ownerPlayer: Player, index: number): Part?
	local profile = PlayerData.Get(ownerPlayer)
	if not profile or type(index) ~= "number" or not profile.Shelf[index] then
		return nil
	end
	local part = table.remove(profile.Shelf, index)
	Fire(Garages.ShelfChanged, ownerPlayer)
	return part
end

function Garages.GetPit(player: Player): { Part }
	local profile = PlayerData.Get(player)
	return profile and CopyList(profile.Pit) or {}
end

function Garages.AddToPit(player: Player, part: Part): boolean
	local profile = PlayerData.Get(player)
	if not profile or not Parts.IsPart(part) or not part.Road or #profile.Pit >= Config.Decades[profile.Decade].PitSlots then
		return false
	end
	table.insert(profile.Pit, table.clone(part))
	Fire(Garages.PitChanged, player)
	return true
end

function Garages.TakeFromPit(player: Player, index: number): Part?
	local profile = PlayerData.Get(player)
	if not profile or type(index) ~= "number" or not profile.Pit[index] then
		return nil
	end
	local part = table.remove(profile.Pit, index)
	Fire(Garages.PitChanged, player)
	return part
end

-- Road parts go to the Pit, the rest to the shelf; what does not fit is sold.
function Garages.GiveParts(player: Player, list: { Part })
	local shelved, pitted, sold, cash = 0, 0, 0, 0
	for _, part in list do
		if part.Road and Garages.AddToPit(player, part) then
			pitted += 1
		elseif part.Road and Parts.IsPart(part) and PlayerData.Get(player) then
			-- A road part is never sold or lost: past the Pit's size it still goes in (up to
			-- PIT_OVERFLOW_MAX, also kept on load); AddToPit refuses more until there is room.
			local profile = PlayerData.Get(player) :: any
			if #profile.Pit < Config.Lot.PitOverflowMax then
				table.insert(profile.Pit, table.clone(part))
				Fire(Garages.PitChanged, player)
				pitted += 1
			end
		elseif not part.Road and Garages.AddToShelf(player, part) then
			shelved += 1
		elseif Parts.IsPart(part) then
			local price = math.floor(Config.Rarities[part.Rarity].Price * Config.SellFraction)
			if PlayerData.AddCash(player, price) then
				sold += 1
				cash += price
			end
		end
	end
	local lines = {}
	if shelved > 0 then
		table.insert(lines, string.format("%d part%s put on your shelf.", shelved, shelved == 1 and "" or "s"))
	end
	if pitted > 0 then
		table.insert(lines, string.format("%d road part%s put in your Pit.", pitted, pitted == 1 and "" or "s"))
	end
	if sold > 0 then
		table.insert(lines, string.format("No room: sold %d for $%d.", sold, cash))
	end
	if #lines > 0 then
		Garages.Notify(player, table.concat(lines, " "))
	end
end

---------------------------------------------------------------------------
-- Bolting: the part leaves the player's hands and bolts on after Config.BoltTimes[rarity]
---------------------------------------------------------------------------
-- Moves a running job into the owner's Slots. Safe when the owner's profile is already gone
-- (it was saved with the job counted as bolted).
local function FinishJob(garage: Garage): Job?
	local job = garage.Job
	if not job then
		return nil
	end
	garage.Job = nil
	job.Timer:Destroy()
	LiftArt(garage, false)
	local owner = garage.Owner
	local profile = owner and PlayerData.Get(owner)
	if owner and profile then
		PlayerData.SetSlot(owner, job.Part.Slot, job.Part)
		profile.Bolting = nil
	end
	Paint(garage, job.Part.Slot, job.Part.Rarity, 0)
	Recompute(garage)
	Garages.SlotsChanged:Fire(garage)
	return job
end

local function StartJob(garage: Garage, player: Player, profile: PlayerData.Profile, part: Part)
	local seconds = Config.BoltTimes[part.Rarity]
	if PlayerData.HasPerk(player, "FastHands") then
		seconds /= 2
	end
	local timer = Instance.new("BillboardGui")
	timer.Name = "BoltTimer"
	timer.Size = UDim2.fromOffset(90, 40)
	timer.StudsOffset = Vector3.new(0, 2, 0)
	timer.AlwaysOnTop = true
	local text = Instance.new("TextLabel")
	text.Size = UDim2.fromScale(1, 1)
	text.BackgroundTransparency = 1
	text.Font = Config.Ui.Font
	text.TextColor3 = Config.Ui.TextColor
	text.TextScaled = true
	text.Text = string.format("%ds", math.ceil(seconds))
	text.Parent = timer
	local stroke = Instance.new("UIStroke")
	stroke.Color = Config.Ui.StrokeColor
	stroke.Thickness = Config.Ui.StrokeThickness
	stroke.Parent = text
	timer.Parent = garage.Markers[part.Slot]

	local job = { Part = part, EndsAt = os.clock() + seconds, Timer = timer, Text = text }
	garage.Job = job
	profile.Bolting = job
	Paint(garage, part.Slot, part.Rarity, BOLTING_TRANSPARENCY)
	LiftArt(garage, true)
end

local function Bolt(player: Player, garage: Garage)
	if garage.Owner ~= player then
		Garages.Notify(player, "This is not your garage.")
		return
	end
	local carry = carried[player]
	local profile = PlayerData.Get(player)
	if not carry or not profile then
		Garages.Notify(player, "Grab a part from your shelf first.")
		return
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	local lift = garage.LiftPrompt.Parent :: BasePart
	if not root or (root.Position - lift.Position).Magnitude > LIFT_REACH then
		return
	end
	if garage.Job then
		Garages.Notify(player, "The lift is busy. Wait for the part on it to finish.")
		return
	end

	-- Swap: the old part leaves the slot first; nothing is ever deleted or sold here.
	local part = carry.Part
	local old = profile.Slots[part.Slot]
	if old then
		if old.Road then
			if not Garages.AddToPit(player, old) then
				Garages.Notify(player, "Pit full: make room before swapping")
				return
			end
		elseif not Garages.AddToShelf(player, old) then
			Garages.Notify(player, "Shelf full: make room before swapping")
			return
		end
		PlayerData.SetSlot(player, part.Slot, nil)
	end
	Garages.ClearCarry(player)
	StartJob(garage, player, profile, part)
	Recompute(garage)
	if old then
		Garages.SlotsChanged:Fire(garage) -- the old part leaves the car now, not when the new bolt ends
	end
	local name = Config.Rarities[part.Rarity].Name .. " " .. part.Slot
	if old then
		Garages.Notify(player, string.format("Bolting %s... The old one went to your %s.", name, old.Road and "Pit" or "shelf"))
	else
		Garages.Notify(player, string.format("Bolting %s...", name))
	end
end

---------------------------------------------------------------------------
-- Signing cars, the Lot and Decades
---------------------------------------------------------------------------
-- Trimmed, shortened and text-filtered for everyone to see; nil if empty or the filter fails.
local function FilterName(player: Player, name: string?): string?
	if type(name) ~= "string" then
		return nil
	end
	local trimmed = PlayerData.ShortName(string.match(name, "^%s*(.-)%s*$"))
	if not trimmed or trimmed == "" then
		return nil
	end
	local ok, filtered = pcall(function()
		local result = TextService:FilterStringAsync(trimmed, player.UserId, Enum.TextFilterContext.PublicChat)
		return result:GetNonChatStringForBroadcastAsync()
	end)
	return if ok then filtered else nil
end

function Garages.SignCar(player: Player, name: string?): (boolean, string?)
	local filtered = FilterName(player, name) -- yields: everything below is checked after it
	local profile = PlayerData.Get(player)
	local garage = garageOf[player]
	if not profile or not garage then
		return false, "You need a garage first"
	end
	if garage.Job then
		return false, "Wait for the part on the lift to finish"
	end
	for _, slot in Config.Slots do
		if not profile.Slots[slot] then
			return false, string.format("Fill all %d slots first", #Config.Slots)
		end
	end
	if #profile.Lot >= Config.Decades[profile.Decade].LotSpaces then
		return false, "Your Lot is full"
	end

	local carParts = table.clone(profile.Slots)
	for _, slot in Config.Slots do
		PlayerData.SetSlot(player, slot, nil)
		Paint(garage, slot, nil, EMPTY_TRANSPARENCY)
	end
	table.insert(profile.Lot, {
		Name = filtered or string.format("Car #%d", profile.SignedTotal + 1),
		Parts = carParts,
		SignedAt = os.time(),
	})
	profile.SignedTotal += 1
	-- One-time signing bonus: a share of what the car's parts are worth.
	local worth = 0
	for _, part in carParts do
		worth += Config.Rarities[part.Rarity].Price * Parts.Multiplier(part)
	end
	local bonus = PlayerData.Earn(player, math.floor(worth * Config.Lot.SignBonusFraction))
	Garages.Notify(player, string.format("Signing bonus: +$%d", bonus))
	PlayerData.Refresh(player)
	Recompute(garage)
	Garages.SlotsChanged:Fire(garage)
	Garages.LotChanged:Fire(garage)
	return true
end

function Garages.CrushCar(player: Player, lotIndex: number): boolean
	local profile = PlayerData.Get(player)
	if not profile or type(lotIndex) ~= "number" or not profile.Lot[lotIndex] then
		return false
	end
	local car = table.remove(profile.Lot, lotIndex) :: LotCar
	local scraps = 0
	for _, part in car.Parts do
		scraps += Config.Lot.CrushScrapsPerRarity[part.Rarity] or 0
	end
	PlayerData.AddScraps(player, scraps)
	local garage = garageOf[player]
	if garage then
		Recompute(garage)
		Garages.LotChanged:Fire(garage)
	end
	return true
end

function Garages.GetLot(player: Player): { LotCar }
	local profile = PlayerData.Get(player)
	local copy = {}
	if profile then
		for i, car in profile.Lot do
			copy[i] = { Name = car.Name, Parts = CopySlots(car.Parts), SignedAt = car.SignedAt }
		end
	end
	return copy
end

function Garages.AdvanceDecade(player: Player): (boolean, string?)
	local profile = PlayerData.Get(player)
	if not profile then
		return false, "Still loading"
	end
	local nextDecade = Config.Decades[profile.Decade + 1]
	if not nextDecade then
		return false, "You are in the last decade"
	end
	if profile.SignedTotal < nextDecade.SignedCars then
		return false, string.format("Sign %d cars first (%d so far)", nextDecade.SignedCars, profile.SignedTotal)
	end
	if not PlayerData.AddCash(player, -nextDecade.Cash) then
		return false, string.format("You need $%d", nextDecade.Cash)
	end
	profile.Decade += 1
	PlayerData.Refresh(player)
	Fire(Garages.DecadeChanged, player)
	return true
end

---------------------------------------------------------------------------
-- Ownership
---------------------------------------------------------------------------
function Garages.Register(parts: {
	Index: number,
	Origin: Vector3,
	Side: number,
	Folder: Folder,
	Markers: { [string]: BasePart },
	Label: TextLabel,
	LiftPrompt: ProximityPrompt,
}): Garage
	local garage: Garage = {
		Index = parts.Index,
		Origin = parts.Origin,
		Side = parts.Side,
		Folder = parts.Folder,
		Owner = nil,
		Level = 0,
		Income = 0,
		Markers = parts.Markers,
		Label = parts.Label,
		LiftPrompt = parts.LiftPrompt,
		Job = nil,
	}
	Garages.List[parts.Index] = garage
	for slot in garage.Markers do
		Paint(garage, slot, nil, EMPTY_TRANSPARENCY)
	end
	Recompute(garage)
	garage.LiftPrompt.Triggered:Connect(function(player)
		Bolt(player, garage)
	end)
	return garage
end

-- Gives a loaded player the first free garage, showing their saved bolted parts.
function Garages.Claim(player: Player): Garage?
	local profile = PlayerData.Get(player)
	if not profile or garageOf[player] then
		return garageOf[player]
	end
	for _, garage in Garages.List do
		if not garage.Owner then
			garage.Owner = player
			garageOf[player] = garage
			for slot, part in profile.Slots do
				Paint(garage, slot, part.Rarity, 0)
			end
			Recompute(garage)
			Garages.OwnerChanged:Fire(garage)
			return garage
		end
	end
	Garages.Notify(player, "Server is full: no free garage.")
	return nil
end

Players.PlayerRemoving:Connect(function(player)
	Garages.ClearCarry(player)
	local garage = garageOf[player]
	if not garage then
		return
	end
	FinishJob(garage)
	garageOf[player] = nil
	garage.Owner = nil
	for slot in garage.Markers do
		Paint(garage, slot, nil, EMPTY_TRANSPARENCY)
	end
	Recompute(garage)
	Garages.OwnerChanged:Fire(garage)
end)

---------------------------------------------------------------------------
-- Income and bolt countdowns, once a second
---------------------------------------------------------------------------
task.spawn(function()
	while true do
		task.wait(1)
		local now = os.clock()
		for _, garage in Garages.List do
			local owner = garage.Owner
			if not owner then
				continue
			end
			-- No Cash ticks in while players sit at home: Cash comes from trips, sales and signing.
			local job = garage.Job
			if job and now >= job.EndsAt then
				FinishJob(garage)
				local part = job.Part
				Garages.Notify(owner, string.format("%s %s (%s) bolted on! %s ×%.2f", Config.Rarities[part.Rarity].Name, part.Slot, Parts.Grade(part), Config.SlotStats[part.Slot], Parts.Multiplier(part)))
			elseif job then
				job.Text.Text = string.format("%ds", math.ceil(job.EndsAt - now))
			end
		end
	end
end)

return Garages
