--!strict
-- Parts: the shape of a car part and its stats. Pure functions, safe on client and server.
-- Parts are created only on the server (PlayerData.NewPart).
--
--   Parts.IsPart(value: any): boolean        a well-formed Part (valid slot, rarity, Roll 0..1, Id)
--   Parts.Multiplier(part: Part): number     RollRanges[Rarity].Min + Roll * (Max - Min)
--   Parts.Income(part: Part): number         Rarities[Rarity].Income * Multiplier (Cash per second)
--   Parts.Grade(part: Part): string          "S"/"A"/"B"/"C" from Config.Grades
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

-- Road = true: found on a Night Run road; never goes on the shelf (Pit instead).
export type Part = { Id: string, Slot: string, Rarity: number, Roll: number, Road: boolean? }

local Parts = {}

function Parts.IsPart(value: any): boolean
	if type(value) ~= "table" then
		return false
	end
	local roll = value.Roll
	return type(value.Id) == "string"
		and type(value.Slot) == "string"
		and table.find(Config.Slots, value.Slot) ~= nil
		and Config.Rarities[value.Rarity] ~= nil
		and type(roll) == "number"
		and roll >= 0
		and roll <= 1
		and (value.Road == nil or type(value.Road) == "boolean")
end

function Parts.Multiplier(part: Part): number
	local range = Config.RollRanges[part.Rarity]
	return range.Min + part.Roll * (range.Max - range.Min)
end

function Parts.Income(part: Part): number
	return Config.Rarities[part.Rarity].Income * Parts.Multiplier(part)
end

function Parts.Grade(part: Part): string
	for _, grade in Config.Grades do
		if part.Roll >= grade.From then
			return grade.Letter
		end
	end
	return Config.Grades[#Config.Grades].Letter
end

return Parts
