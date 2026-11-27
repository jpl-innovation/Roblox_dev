--!strict
-- Workbench (Loot & Run): turns scraps into a Common part, and Rebuilds three shelf parts of the
-- same slot and rarity into one part of that slot at the next rarity. A Rebuild always succeeds:
-- the new part's Roll is the average of the three Rolls (no chance). Never above Config.TopTruckRarity.
-- Scraps come from scrap heaps in town (another script calls PlayerData.AddScraps) and crushed Lot cars.
-- Depends on Main naming: a "BenchTop" part in each garage's Folder.
-- Sparks fly off the bench top for Config.GarageArt.Accents.SparkSeconds after each Build and Rebuild.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local PlayerData = require(script.Parent.PlayerData)
local Garages = require(script.Parent.Garages)

local BENCH_REACH = 12 -- studs from the bench a build or rebuild is accepted
local BENCH_PROMPT_DISTANCE = 8
local REBUILD_HOLD = 1 -- seconds; a Rebuild uses up three parts, so no instant taps
local BENCH_COOLDOWN = 0.5 -- seconds between one player's bench actions

local scraps = Config.Scraps
local perRebuild = scraps.PartsPerFuse -- config key name only; players see "Rebuild"
local topRarity = Config.TopTruckRarity -- Rebuild never makes a Midnight part
local accents = Config.GarageArt.Accents

local function RootOf(player: Player): BasePart?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return nil
	end
	return (character :: Model):FindFirstChild("HumanoidRootPart") :: BasePart?
end

---------------------------------------------------------------------------
-- Workbench choices (pure: plain tables in, answer out)
---------------------------------------------------------------------------
-- First slot in Config.Slots order that is not covered; if all are, the next slot
-- after lastCycle. Returns the slot and the new cycle index (unchanged if not used).
local function PickBuildSlot(covered: { [string]: boolean }, lastCycle: number): (string, number)
	for _, slot in Config.Slots do
		if not covered[slot] then
			return slot, lastCycle
		end
	end
	local nextCycle = lastCycle % #Config.Slots + 1
	return Config.Slots[nextCycle], nextCycle
end

-- Lowest rarity below the top with perRebuild parts of one slot on the shelf (slots in
-- Config.Slots order). Returns the shelf indices of the oldest such parts (ascending), or nil.
-- ponytail: takes the oldest three, not the best; let the player pick when shelves get big.
local function FindRebuildSet(shelf: { Garages.Part }): { number }?
	for rarity = 1, topRarity - 1 do
		for _, slot in Config.Slots do
			local indices = {}
			for i, part in shelf do
				if part.Rarity == rarity and part.Slot == slot then
					table.insert(indices, i)
					if #indices == perRebuild then
						return indices
					end
				end
			end
		end
	end
	return nil
end

do
	local function P(slot: string, rarity: number): Garages.Part
		return { Id = "", Slot = slot, Rarity = rarity, Roll = 0.5 }
	end
	local a, b = Config.Slots[1], Config.Slots[2]
	local shelf, top = {}, {}
	for _ = 1, perRebuild - 1 do
		table.insert(shelf, P(a, 1))
		table.insert(shelf, P(b, 1))
	end
	assert(FindRebuildSet(shelf) == nil, "slots must match")
	table.insert(shelf, P(b, 2))
	assert(FindRebuildSet(shelf) == nil, "rarities must match")
	table.insert(shelf, P(b, 1))
	local set = FindRebuildSet(shelf)
	assert(set and #set == perRebuild and shelf[set[1]].Slot == b and shelf[set[#set]].Rarity == 1, "finds the set")
	for _ = 1, perRebuild do
		table.insert(top, P(a, topRarity))
	end
	assert(FindRebuildSet(top) == nil, "never past the top rarity")
end

---------------------------------------------------------------------------
-- Workbench actions
---------------------------------------------------------------------------
local buildCycle: { [Player]: number } = {}
local sparks: { [Garages.Garage]: ParticleEmitter } = {}
local sparkUntil: { [Garages.Garage]: number } = {}

-- Server-side Enabled replicates (Emit would not); the latest job decides when they stop.
local function Spark(player: Player)
	local garage = Garages.Of(player)
	local emitter = garage and sparks[garage]
	if not garage or not emitter then
		return
	end
	local untilAt = os.clock() + accents.SparkSeconds
	sparkUntil[garage] = untilAt
	emitter.Enabled = true
	task.delay(accents.SparkSeconds, function()
		if sparkUntil[garage] == untilAt then
			emitter.Enabled = false
		end
	end)
end

local function Build(player: Player)
	local profile = PlayerData.Get(player)
	if not profile then
		return
	end
	if profile.Scraps < scraps.PerPart then
		Garages.Notify(player, string.format("Need %d scraps, you have %d. Smash scrap heaps around town!", scraps.PerPart, profile.Scraps))
		return
	end
	local shelf = Garages.GetShelf(player)
	if #shelf >= Garages.ShelfCapacity(player) then
		Garages.Notify(player, "Your shelf is full. Bolt, sell or Rebuild some parts first.")
		return
	end
	-- A part on the lift right now counts as bolted.
	local covered: { [string]: boolean } = {}
	for slot in Garages.GetSlots(player) do
		covered[slot] = true
	end
	for _, part in shelf do
		covered[part.Slot] = true
	end
	local garage = Garages.Of(player)
	local job = garage and garage.Job
	if job then
		covered[job.Part.Slot] = true
	end
	local slot, nextCycle = PickBuildSlot(covered, buildCycle[player] or 0)

	-- Spend first, refund if the shelf refuses: scraps are never lost.
	if not PlayerData.AddScraps(player, -scraps.PerPart) then
		return
	end
	if not Garages.AddToShelf(player, PlayerData.NewPart(slot, 1)) then
		PlayerData.AddScraps(player, scraps.PerPart)
		Garages.Notify(player, "Could not put the part on your shelf.")
		return
	end
	buildCycle[player] = nextCycle
	Spark(player)
	Garages.Notify(player, string.format("Built a %s %s. It is on your shelf.", Config.Rarities[1].Name, slot))
end

-- Puts back parts taken during a failed Rebuild. They fit: they were just on the shelf.
local function Restore(player: Player, taken: { Garages.Part })
	for _, part in taken do
		if not Garages.AddToShelf(player, part) then
			warn(string.format("[NightThief] Rebuild restore failed for %s: %s %d", player.Name, part.Slot, part.Rarity))
		end
	end
end

local function Rebuild(player: Player)
	local shelf = Garages.GetShelf(player)
	local indices = FindRebuildSet(shelf)
	if not indices then
		Garages.Notify(player, string.format("Rebuild needs %d shelf parts of the same slot and rarity, below %s.", perRebuild, Config.Rarities[topRarity].Name))
		return
	end
	local first = shelf[indices[1]]
	local slot, rarity = first.Slot, first.Rarity

	-- Highest index first so the lower indices stay valid. No yields until the add.
	local taken: { Garages.Part } = {}
	local rollSum = 0
	for k = #indices, 1, -1 do
		local part = Garages.TakeFromShelf(player, indices[k])
		if not part then
			Restore(player, taken)
			return
		end
		table.insert(taken, part)
		if part.Rarity ~= rarity or part.Slot ~= slot then
			Restore(player, taken)
			return
		end
		rollSum += part.Roll
	end
	if not Garages.AddToShelf(player, PlayerData.NewPart(slot, rarity + 1, rollSum / #taken)) then
		Restore(player, taken)
		Garages.Notify(player, "Could not Rebuild those parts.")
		return
	end
	Spark(player)
	Garages.Notify(player, string.format("Rebuilt %d %s %s parts into a %s %s!", perRebuild, Config.Rarities[rarity].Name, slot, Config.Rarities[rarity + 1].Name, slot))
end

---------------------------------------------------------------------------
-- Workbench prompts, one pair per garage, owner only
---------------------------------------------------------------------------
local benchReady: { [Garages.Garage]: boolean } = {}
local lastAction: { [Player]: number } = {}

local function MakePrompt(bench: BasePart, offsetZ: number, action: string, key: Enum.KeyCode, pad: Enum.KeyCode, hold: number, garage: Garages.Garage, handler: (Player) -> ())
	local attachment = Instance.new("Attachment")
	attachment.Position = Vector3.new(0, 1, offsetZ)
	attachment.Parent = bench
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = action
	prompt.ObjectText = "Workbench"
	prompt.KeyboardKeyCode = key
	prompt.GamepadKeyCode = pad
	prompt.HoldDuration = hold
	prompt.MaxActivationDistance = BENCH_PROMPT_DISTANCE
	prompt.RequiresLineOfSight = false
	-- The lift prompt is close by; show both bench prompts regardless of it.
	prompt.Exclusivity = Enum.ProximityPromptExclusivity.AlwaysShow
	prompt.Parent = attachment
	prompt.Triggered:Connect(function(player)
		if Garages.Of(player) ~= garage then
			Garages.Notify(player, "This is not your garage.")
			return
		end
		local root = RootOf(player)
		local now = os.clock()
		if not root or (root.Position - bench.Position).Magnitude > BENCH_REACH or now - (lastAction[player] or -math.huge) < BENCH_COOLDOWN then
			return
		end
		lastAction[player] = now
		handler(player)
	end)
end

local function SetUpBench(garage: Garages.Garage)
	if benchReady[garage] then
		return
	end
	benchReady[garage] = true
	local bench = garage.Folder:FindFirstChild("BenchTop")
	if not bench or not bench:IsA("BasePart") then
		warn("[NightThief] No BenchTop in " .. garage.Folder.Name .. "; no workbench prompts there.")
		return
	end
	-- Weld sparks: small, short-lived, bright, off until a job runs.
	local attachment = Instance.new("Attachment")
	attachment.Name = "SparkPoint"
	attachment.Position = Vector3.new(0, bench.Size.Y / 2 + 0.2, 0)
	attachment.Parent = bench
	local emitter = Instance.new("ParticleEmitter")
	emitter.Enabled = false
	emitter.Rate = accents.SparkRate
	emitter.Color = ColorSequence.new(accents.SparkColor)
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	emitter.Size = NumberSequence.new(0.15, 0)
	emitter.Lifetime = NumberRange.new(0.2, 0.45)
	emitter.Speed = NumberRange.new(6, 12)
	emitter.SpreadAngle = Vector2.new(70, 70)
	emitter.Acceleration = Vector3.new(0, -40, 0)
	emitter.Drag = 2
	emitter.Parent = attachment
	sparks[garage] = emitter
	MakePrompt(bench, -1.5, string.format("Build part (%d scraps)", scraps.PerPart), Enum.KeyCode.F, Enum.KeyCode.ButtonY, 0, garage, Build)
	MakePrompt(bench, 1.5, string.format("Rebuild %d into 1", perRebuild), Enum.KeyCode.G, Enum.KeyCode.ButtonB, REBUILD_HOLD, garage, Rebuild)
end

-- Main registers garages at runtime; a garage is set up at the latest when it gets an owner.
for _, garage in Garages.List do
	SetUpBench(garage)
end
Garages.OwnerChanged:Connect(SetUpBench)

-- StationBench's Glow_On: lit while the owner could Build or Rebuild. Scraps change from other
-- scripts with no signal, so poll (8 garages, a shelf of at most a dozen parts).
task.spawn(function()
	while true do
		task.wait(1)
		for _, garage in Garages.List do
			local bench = garage.Folder:FindFirstChild("StationBench")
			local owner = garage.Owner
			local profile = owner and PlayerData.Get(owner)
			local ready = false
			if bench and owner and profile then
				local shelf = Garages.GetShelf(owner)
				ready = (profile.Scraps >= scraps.PerPart and #shelf < Garages.ShelfCapacity(owner)) or FindRebuildSet(shelf) ~= nil
			end
			Garages.Light(bench, "Glow_On", ready)
		end
	end
end)

Players.PlayerRemoving:Connect(function(player)
	buildCycle[player] = nil
	lastAction[player] = nil
end)
