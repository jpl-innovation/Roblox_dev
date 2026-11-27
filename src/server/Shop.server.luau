--!strict
-- Shop: perks bought with Chrome, plus Robux hooks that stay inert while every id is 0.
--
-- Remote ReplicatedStorage.Shop (RemoteEvent):
--   client -> server  ("Buy", perkId: string)
--   server -> client  { Type = "Perks", Owned = { [perkId]: true } }   after every request and once after join
-- Answers to the player go out as toasts through Garages.Notify.
-- Perk effects live elsewhere (PlayerData.Earn, bolting, Garages.ShelfCapacity).
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Garages = require(script.Parent.Garages)
local PlayerData = require(script.Parent.PlayerData)

local REQUEST_COOLDOWN = 0.5 -- seconds between shop requests from one player
local PROFILE_WAIT = 30 -- seconds to wait for a profile after join
local PROFILE_POLL = 0.5

type Perk = { Id: string, Name: string, Chrome: number, PassId: number, Text: string }
type Pack = { ProductId: number, Chrome: number }

local perksById: { [string]: Perk } = {}
for _, perk: Perk in Config.Shop.Perks do
	assert(type(perk.Id) == "string" and perk.Chrome > 0, "bad shop perk")
	perksById[perk.Id] = perk
end

local packsById: { [number]: Pack } = {}
for _, pack: Pack in Config.Shop.ChromePacks :: { Pack } do
	if pack.ProductId ~= 0 then
		assert(pack.Chrome > 0, "bad Chrome pack")
		packsById[pack.ProductId] = pack
	end
end

local remote = Instance.new("RemoteEvent")
remote.Name = "Shop"
remote.Parent = ReplicatedStorage

local function SendPerks(player: Player)
	local profile = PlayerData.Get(player)
	if profile then
		remote:FireClient(player, { Type = "Perks", Owned = table.clone(profile.Perks) })
	end
end

-- The one way a perk is given, whatever paid for it.
local function Grant(player: Player, perk: Perk): boolean
	if not PlayerData.GrantPerk(player, perk.Id) then
		return false
	end
	if perk.Id == "BiggerShelf" then
		local garage = Garages.Of(player)
		if garage then
			Garages.ShelfChanged:Fire(garage)
		end
	end
	SendPerks(player)
	return true
end

local lastRequest: { [Player]: number } = {}

remote.OnServerEvent:Connect(function(player: Player, action: any, perkId: any)
	local now = os.clock()
	if now - (lastRequest[player] or -math.huge) < REQUEST_COOLDOWN then
		return
	end
	lastRequest[player] = now
	if action ~= "Buy" or type(perkId) ~= "string" then
		return
	end
	local perk = perksById[perkId]
	if not perk or not PlayerData.Get(player) then
		return
	end
	-- No yields from here to the grant, so two requests can never both spend.
	if PlayerData.HasPerk(player, perk.Id) then
		Garages.Notify(player, "You already own " .. perk.Name .. ".")
	elseif not PlayerData.AddChrome(player, -perk.Chrome) then
		Garages.Notify(player, string.format("%s costs %d Chrome.", perk.Name, perk.Chrome))
	elseif Grant(player, perk) then
		Garages.Notify(player, "Bought " .. perk.Name .. "!")
		return -- Grant already sent the perks
	else
		PlayerData.AddChrome(player, perk.Chrome) -- refund
	end
	SendPerks(player)
end)

---------------------------------------------------------------------------
-- Robux: game passes give the same perks. Nothing runs while PassId is 0.
---------------------------------------------------------------------------
local function CheckPasses(player: Player)
	for _, perk in perksById do
		if perk.PassId ~= 0 and not PlayerData.HasPerk(player, perk.Id) then
			local ok, owns = pcall(MarketplaceService.UserOwnsGamePassAsync, MarketplaceService, player.UserId, perk.PassId)
			if ok and owns and player.Parent == Players then
				Grant(player, perk)
			end
		end
	end
end

local function OnJoin(player: Player)
	local waited = 0
	while not PlayerData.Get(player) do
		if waited >= PROFILE_WAIT or player.Parent ~= Players then
			return
		end
		waited += task.wait(PROFILE_POLL)
	end
	CheckPasses(player)
	SendPerks(player)
end

Players.PlayerAdded:Connect(OnJoin)
for _, player in Players:GetPlayers() do
	task.spawn(OnJoin, player)
end

Players.PlayerRemoving:Connect(function(player)
	lastRequest[player] = nil
end)

MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player: Player, passId: number, purchased: boolean)
	if not purchased or passId == 0 then
		return
	end
	for _, perk in perksById do
		if perk.PassId == passId and Grant(player, perk) then
			Garages.Notify(player, "Unlocked " .. perk.Name .. "!")
		end
	end
end)

-- ponytail: no purchase-id de-duplication and no save before PurchaseGranted; a crash
-- between the grant and the next save loses the Chrome. Record receipt.PurchaseId in the
-- profile and save (PlayerData.Save) before granting once packs go on sale.
MarketplaceService.ProcessReceipt = function(receipt)
	local pack = packsById[receipt.ProductId]
	local player = Players:GetPlayerByUserId(receipt.PlayerId)
	if pack and player and PlayerData.AddChrome(player, pack.Chrome) then
		Garages.Notify(player, string.format("+%d Chrome!", pack.Chrome))
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end
	return Enum.ProductPurchaseDecision.NotProcessedYet
end
