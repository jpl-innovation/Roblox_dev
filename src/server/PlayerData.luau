--!strict
-- PlayerData: the one place that loads, saves and changes a player's money and owned parts.
--
-- Public API (server only; require(script.Parent.PlayerData)):
--   PlayerData.Load(player: Player)                          yields; once per player (Main calls it on join)
--   PlayerData.Get(player: Player): Profile?                 READ-ONLY outside this module and Garages
--   PlayerData.AddCash(player: Player, amount: number): boolean     negative spends; false (no change) if it would go below 0
--   PlayerData.Earn(player: Player, amount: number): number         income/rewards, doubled by perk DoubleMoney; returns Cash added
--   PlayerData.AddChrome(player: Player, amount: number): boolean   same rules as AddCash
--   PlayerData.PayRunChrome(player: Player, amount: number): number   Night Run end: half after Config.Chrome.FullPayRunsPerDay runs today; returns Chrome added
--   PlayerData.AddScraps(player: Player, amount: number): boolean   same rules as AddCash
--   PlayerData.HasPerk(player: Player, id: string): boolean
--   PlayerData.GrantPerk(player: Player, id: string): boolean       false if id is not in Config.Shop.Perks
--   PlayerData.NewPart(slot: string, rarity: number, roll: number?): Part   new part, random Roll unless given;
--                                                            set part.Road = true for a road part
--   PlayerData.SetSlot(player: Player, slot: string, part: Part?)   Garages only: bolts a part into (nil: clears) a slot
--   PlayerData.SetPaint(player: Player, index: number)       Roadside only: car colour, Config.Roadside.Paint.Colors index
--   PlayerData.ShortName(text: any): string?                 valid UTF-8 cut to Config.Lot.NameLength characters, else nil
--   PlayerData.Refresh(player: Player)                       Garages only: after writing Lot, Pit, Decade or SignedTotal
--   PlayerData.Save(player: Player): boolean                 yields; also runs on leave, every Config.Data.AutoSaveSeconds and on shutdown
--
-- Profile fields (amounts are whole numbers >= 0; Part shape is in src/shared/Parts.luau):
--   Cash, Chrome, Scraps: number
--   Slots: { [slot]: Part }                      bolted parts
--   Shelf: { Part }                              loose parts, never Road (Garages writes this)
--   Lot: { LotCar }                              signed cars, at most Config.Decades[Decade].LotSpaces (Garages writes this)
--   Pit: { Part }                                Road parts only, at most Config.Decades[Decade].PitSlots (Garages writes this)
--   Decade: number                               1..#Config.Decades (Garages writes this)
--   SignedTotal: number                          lifetime signed cars (Garages writes this)
--   FirstPlayed: number                          os.time() of the first session (0 for older saves)
--   Perks: { [perkId]: true }                    ids from Config.Shop.Perks
--   NightRunUnlocked: boolean                    set once Car Level reaches Config.NightRun.MinCarLevel
--   ChromeRuns: { Day: number, Count: number }   Night Run Chrome payouts on day Day (os.time() // 86400)
--   Bolting: { Part: Part, ... }?                Garages' running bolt job; saved as if already bolted
--   Paint: number                                car colour, index into Config.Roadside.Paint.Colors (0: the garage colour)
--
-- Saves from before rolls (a slot holding a bare rarity number, parts without Roll or Id) load as
-- full Parts with Roll = Config.OldPartRoll and a new Id.
-- leaderstats Cash, CarLevel, Chrome and the player attributes Scraps, Decade and SignedTotal
-- only mirror the profile. Nothing else may write them.
local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Parts = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Parts"))

local LOAD_ATTEMPTS = 3
local MAX_AMOUNT = 1e12 -- clamp for every saved number

export type Part = Parts.Part
export type LotCar = { Name: string, Parts: { [string]: Part }, SignedAt: number }
export type Profile = {
	Cash: number,
	Chrome: number,
	Scraps: number,
	Slots: { [string]: Part },
	Shelf: { Part },
	Lot: { LotCar },
	Pit: { Part },
	Decade: number,
	SignedTotal: number,
	FirstPlayed: number,
	Perks: { [string]: boolean },
	NightRunUnlocked: boolean,
	ChromeRuns: { Day: number, Count: number },
	Bolting: any,
	Paint: number,
}

local PlayerData = {}

local profiles: { [Player]: Profile } = {}
local canSave: { [Player]: boolean } = {}
local mirrors: { [Player]: { Cash: IntValue, Chrome: IntValue, CarLevel: IntValue } } = {}
local rng = Random.new()

-- Studio without API access errors on the first request; then everything stays in memory.
local store: DataStore? = nil
do
	local ok, err = pcall(function()
		local candidate = DataStoreService:GetDataStore(Config.Data.StoreName)
		if RunService:IsStudio() then
			candidate:GetAsync("Probe")
		end
		store = candidate
	end)
	if not ok then
		warn("[NightThief] DataStores unavailable, progress is kept in memory only: " .. tostring(err))
	end
end

local function Amount(value: any, default: number): number
	if type(value) ~= "number" or value ~= value then
		return default
	end
	return math.clamp(math.floor(value), 0, MAX_AMOUNT)
end

local function HasPerkId(id: string): boolean
	for _, perk in Config.Shop.Perks do
		if perk.Id == id then
			return true
		end
	end
	return false
end

function PlayerData.ShortName(text: any): string?
	if type(text) ~= "string" or not utf8.len(text) then
		return nil
	end
	local cut = utf8.offset(text, Config.Lot.NameLength + 1)
	return if cut then string.sub(text, 1, cut - 1) else text
end

-- A saved part (a bare rarity number from before rolls, or a table) as a valid Part, or nil.
-- slot, when given, is the key it was saved under and must match the part's Slot.
local function CleanPart(raw: any, slot: any): Part?
	if type(raw) == "number" then
		raw = { Slot = slot, Rarity = raw }
	end
	if type(raw) ~= "table" or (slot ~= nil and raw.Slot ~= slot) then
		return nil
	end
	local roll = raw.Roll
	if type(roll) ~= "number" or roll ~= roll then
		roll = Config.OldPartRoll
	end
	local part = {
		Id = if type(raw.Id) == "string" and raw.Id ~= "" then raw.Id else HttpService:GenerateGUID(false),
		Slot = raw.Slot,
		Rarity = raw.Rarity,
		Roll = math.clamp(roll, 0, 1),
		Road = if raw.Road == true then true else nil,
	}
	return if Parts.IsPart(part) then part else nil
end

-- Turns whatever the DataStore returned (nil for a new player) into a valid profile.
local function Sanitize(data: any): Profile
	data = type(data) == "table" and data or {}
	local decade = math.clamp(Amount(data.Decade, 1), 1, #Config.Decades)
	local slots: { [string]: Part } = {}
	if type(data.Slots) == "table" then
		for slot, raw in data.Slots do
			local part = CleanPart(raw, slot)
			if part then
				slots[slot] = part
			end
		end
	end
	local perks = {}
	if type(data.Perks) == "table" then
		for id, owned in data.Perks do
			if owned == true and type(id) == "string" and HasPerkId(id) then
				perks[id] = true
			end
		end
	end
	local shelf = {}
	local capacity = Config.Garage.ShelfSlots + (perks.BiggerShelf and Config.Shop.BiggerShelfSlots or 0)
	if type(data.Shelf) == "table" then
		for _, raw in data.Shelf do
			local part = CleanPart(raw)
			if #shelf < capacity and part and not part.Road then
				table.insert(shelf, part)
			end
		end
	end
	local pit = {}
	if type(data.Pit) == "table" then
		for _, raw in data.Pit do
			local part = CleanPart(raw)
			if #pit < Config.Lot.PitOverflowMax and part and part.Road then -- over-full Pits are kept, never trimmed
				table.insert(pit, part)
			end
		end
	end
	local lot = {}
	if type(data.Lot) == "table" then
		for _, car in data.Lot do
			if #lot >= Config.Decades[decade].LotSpaces or type(car) ~= "table" or type(car.Parts) ~= "table" then
				continue
			end
			local carParts: { [string]: Part } = {}
			for slot, raw in car.Parts do
				local part = CleanPart(raw, slot)
				if part then
					carParts[slot] = part
				end
			end
			if next(carParts) then
				table.insert(lot, { Name = PlayerData.ShortName(car.Name) or "Signed car", Parts = carParts, SignedAt = Amount(car.SignedAt, 0) })
			end
		end
	end
	local runs = type(data.ChromeRuns) == "table" and data.ChromeRuns or {}
	return {
		Cash = Amount(data.Cash, Config.StartCash),
		Chrome = Amount(data.Chrome, 0),
		Scraps = Amount(data.Scraps, 0),
		Slots = slots,
		Shelf = shelf,
		Lot = lot,
		Pit = pit,
		Decade = decade,
		SignedTotal = Amount(data.SignedTotal, 0),
		-- os.time() of the first session ever; saves from before this field are not new players.
		FirstPlayed = Amount(data.FirstPlayed, if data.Cash == nil then os.time() else 0),
		Perks = perks,
		NightRunUnlocked = data.NightRunUnlocked == true,
		ChromeRuns = { Day = Amount(runs.Day, 0), Count = Amount(runs.Count, 0) },
		Bolting = nil,
		Paint = math.min(Amount(data.Paint, 0), #Config.Roadside.Paint.Colors),
	}
end

do
	local wide = utf8.char(0x1EA0) -- one character, three bytes
	local bad = Sanitize({
		Cash = -5.5,
		Chrome = 0 / 0,
		Decade = 99,
		Slots = { Engine = 9, Wings = 1, Turbo = 2, Tyres = { Id = "x", Slot = "Tyres", Rarity = 1, Roll = 7 }, Armour = { Slot = "Engine", Rarity = 1 } },
		Shelf = { { Slot = "Engine", Rarity = 1.5 }, { Slot = "Armour", Rarity = 3 }, { Slot = "Armour", Rarity = 3, Roll = 0.2, Road = true } },
		Pit = { { Slot = "Engine", Rarity = 4 }, { Slot = "Engine", Rarity = 6, Roll = 0 / 0, Road = true } },
		Lot = { { Name = 5, Parts = { Engine = 4, Wings = 2 } } :: any, { Name = string.rep(wide, Config.Lot.NameLength + 3), Parts = { Turbo = 1 } } },
	})
	assert(bad.Cash == 0 and bad.Chrome == 0 and bad.Decade == #Config.Decades)
	-- Old save: a bare rarity number becomes a Part with the old roll and a new Id.
	local turbo = bad.Slots.Turbo
	assert(turbo and turbo.Slot == "Turbo" and turbo.Rarity == 2 and turbo.Roll == Config.OldPartRoll and #turbo.Id > 0)
	assert(bad.Slots.Engine == nil and bad.Slots.Wings == nil and bad.Slots.Armour == nil)
	assert(bad.Slots.Tyres and bad.Slots.Tyres.Roll == 1 and bad.Slots.Tyres.Id == "x") -- bad Roll clamped
	assert(#bad.Shelf == 1 and bad.Shelf[1].Rarity == 3 and bad.Shelf[1].Roll == Config.OldPartRoll)
	assert(#bad.Pit == 1 and bad.Pit[1].Rarity == 6 and bad.Pit[1].Roll == Config.OldPartRoll)
	assert(#bad.Lot == 2 and bad.Lot[1].Name == "Signed car" and bad.Lot[1].Parts.Engine.Rarity == 4 and bad.Lot[1].Parts.Wings == nil)
	assert(bad.Lot[2].Name == string.rep(wide, Config.Lot.NameLength)) -- cut by characters, not bytes
	assert(PlayerData.ShortName(string.sub(wide, 2)) == nil) -- starts mid-character
	local fresh = Sanitize(nil)
	assert(fresh.Cash == Config.StartCash and fresh.Decade == 1 and next(fresh.Slots) == nil)
	assert(fresh.FirstPlayed > 0 and bad.FirstPlayed == 0) -- new save starts its clock; old saves are not new players
	assert(fresh.Paint == 0 and Sanitize({ Paint = 999 }).Paint == #Config.Roadside.Paint.Colors)

	local function near(a: number, b: number): boolean
		return math.abs(a - b) < 1e-9
	end
	local mid = (Config.RollRanges[2].Min + Config.RollRanges[2].Max) / 2
	assert(near(Parts.Multiplier(turbo), mid) and near(Parts.Income(turbo), Config.Rarities[2].Income * mid))
	local function grade(roll: number): string
		return Parts.Grade({ Id = "", Slot = "Engine", Rarity = 1, Roll = roll })
	end
	for i, row in Config.Grades do
		assert(grade(row.From) == row.Letter)
		if i > 1 then
			assert(grade(Config.Grades[i - 1].From - 1e-6) == row.Letter)
		end
	end
	assert(grade(1) == "S" and grade(0) == "C")
end

-- A running bolt job is saved as bolted, so leaving or a server save mid-job never loses it.
local function Serialize(profile: Profile)
	local slots = table.clone(profile.Slots)
	local job = profile.Bolting
	if job then
		slots[job.Part.Slot] = job.Part -- Garages emptied this slot when the job started
	end
	return {
		Cash = profile.Cash,
		Chrome = profile.Chrome,
		Scraps = profile.Scraps,
		Slots = slots,
		Shelf = profile.Shelf,
		Lot = profile.Lot,
		Pit = profile.Pit,
		Decade = profile.Decade,
		SignedTotal = profile.SignedTotal,
		FirstPlayed = profile.FirstPlayed,
		Perks = profile.Perks,
		NightRunUnlocked = profile.NightRunUnlocked,
		ChromeRuns = profile.ChromeRuns,
		Paint = profile.Paint,
	}
end

do -- FirstPlayed and Paint survive a save and load
	local fresh = Sanitize(nil)
	fresh.Paint = 2
	local back = Sanitize(Serialize(fresh))
	assert(back.FirstPlayed == fresh.FirstPlayed and back.Paint == 2)
end

local function Refresh(player: Player, profile: Profile)
	local level = 0
	for _, part in profile.Slots do
		level += Config.Rarities[part.Rarity].Level
	end
	if level >= Config.NightRun.MinCarLevel then
		profile.NightRunUnlocked = true
	end
	local mirror = mirrors[player]
	if mirror then
		mirror.Cash.Value = profile.Cash
		mirror.Chrome.Value = profile.Chrome
		mirror.CarLevel.Value = level
	end
	player:SetAttribute("Scraps", profile.Scraps)
	player:SetAttribute("Decade", profile.Decade)
	player:SetAttribute("SignedTotal", profile.SignedTotal)
end

local function Add(player: Player, key: string, amount: number): boolean
	local profile = profiles[player]
	if not profile or type(amount) ~= "number" or amount ~= amount then
		return false
	end
	local value = (profile :: any)[key] + math.floor(amount)
	if value < 0 then
		return false
	end
	(profile :: any)[key] = math.min(value, MAX_AMOUNT)
	Refresh(player, profile)
	return true
end

function PlayerData.Load(player: Player)
	if profiles[player] then
		return
	end
	local key = "Player_" .. player.UserId
	local data, loaded = nil, store == nil
	if store then
		for attempt = 1, LOAD_ATTEMPTS do
			local ok, result = pcall(store.GetAsync, store, key)
			if ok then
				data, loaded = result, true
				break
			end
			warn(string.format("[NightThief] Load %s failed (try %d): %s", key, attempt, tostring(result)))
			if attempt < LOAD_ATTEMPTS then
				task.wait(1)
			end
		end
	end
	if player.Parent ~= Players then
		return -- left while loading
	end

	local profile = Sanitize(data)
	profiles[player] = profile
	-- A failed load must never overwrite the real save, so this session is not saved.
	canSave[player] = store ~= nil and loaded

	local stats = Instance.new("Folder")
	stats.Name = "leaderstats"
	local function stat(name: string): IntValue
		local value = Instance.new("IntValue")
		value.Name = name
		value.Parent = stats
		return value
	end
	mirrors[player] = { Cash = stat("Cash"), CarLevel = stat("CarLevel"), Chrome = stat("Chrome") }
	stats.Parent = player
	Refresh(player, profile)

	if not loaded then
		ReplicatedStorage:WaitForChild("Notify"):FireClient(player, "Could not load your save. Progress this visit will not be saved.")
	end
end

function PlayerData.Get(player: Player): Profile?
	return profiles[player]
end

function PlayerData.AddCash(player: Player, amount: number): boolean
	return Add(player, "Cash", amount)
end

function PlayerData.Earn(player: Player, amount: number): number
	if type(amount) ~= "number" or not (amount > 0) then
		return 0
	end
	amount = math.floor(amount * (PlayerData.HasPerk(player, "DoubleMoney") and 2 or 1))
	return Add(player, "Cash", amount) and amount or 0
end

function PlayerData.AddChrome(player: Player, amount: number): boolean
	return Add(player, "Chrome", amount)
end

-- Night Run Chrome: full pay for the first Config.Chrome.FullPayRunsPerDay paying runs
-- of a day (os.time() // 86400), half after. A run that earns nothing uses no slot.
function PlayerData.PayRunChrome(player: Player, amount: number): number
	local profile = profiles[player]
	if not profile or type(amount) ~= "number" or not (amount > 0) then
		return 0
	end
	local day = os.time() // 86400
	local chromeRuns = profile.ChromeRuns
	if chromeRuns.Day ~= day then
		chromeRuns.Day, chromeRuns.Count = day, 0
	end
	chromeRuns.Count += 1
	if chromeRuns.Count > Config.Chrome.FullPayRunsPerDay then
		amount /= 2
	end
	amount = math.floor(amount)
	return Add(player, "Chrome", amount) and amount or 0
end

function PlayerData.AddScraps(player: Player, amount: number): boolean
	return Add(player, "Scraps", amount)
end

function PlayerData.HasPerk(player: Player, id: string): boolean
	local profile = profiles[player]
	return profile ~= nil and profile.Perks[id] == true
end

function PlayerData.GrantPerk(player: Player, id: string): boolean
	local profile = profiles[player]
	if not profile or not HasPerkId(id) then
		return false
	end
	profile.Perks[id] = true
	return true
end

function PlayerData.NewPart(slot: string, rarity: number, roll: number?): Part
	return { Id = HttpService:GenerateGUID(false), Slot = slot, Rarity = rarity, Roll = roll or rng:NextNumber() }
end

function PlayerData.SetSlot(player: Player, slot: string, part: Part?)
	local profile = profiles[player]
	if profile and table.find(Config.Slots, slot) and (part == nil or (Parts.IsPart(part) and part.Slot == slot)) then
		(profile.Slots :: any)[slot] = part -- nil clears
		Refresh(player, profile)
	end
end

function PlayerData.SetPaint(player: Player, index: number)
	local profile = profiles[player]
	if profile and Config.Roadside.Paint.Colors[index] then
		profile.Paint = index
	end
end

function PlayerData.Refresh(player: Player)
	local profile = profiles[player]
	if profile then
		Refresh(player, profile)
	end
end


-- ponytail: plain SetAsync with no session lock; a rejoin into another server within
-- seconds can load the save before this one lands. Add UpdateAsync session locking if that bites.
function PlayerData.Save(player: Player): boolean
	local profile = profiles[player]
	if not profile or not canSave[player] or not store then
		return false
	end
	local data = Serialize(profile)
	local ok, err = pcall(store.SetAsync, store, "Player_" .. player.UserId, data, { player.UserId })
	if not ok then
		warn(string.format("[NightThief] Save %d failed: %s", player.UserId, tostring(err)))
	end
	return ok
end

Players.PlayerRemoving:Connect(function(player)
	task.wait() -- let other leave handlers (Night Run payout, bolt job) write the profile first
	PlayerData.Save(player)
	profiles[player] = nil
	canSave[player] = nil
	mirrors[player] = nil
end)

task.spawn(function()
	while true do
		task.wait(Config.Data.AutoSaveSeconds)
		for player in profiles do
			task.spawn(PlayerData.Save, player)
		end
	end
end)

game:BindToClose(function()
	local pending = 0
	for player in profiles do
		pending += 1
		task.spawn(function()
			PlayerData.Save(player)
			pending -= 1
		end)
	end
	while pending > 0 do
		task.wait()
	end
end)

return PlayerData
