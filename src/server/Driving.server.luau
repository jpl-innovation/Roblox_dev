--!strict
-- Driving: gives every garage owner their car (server/Cars.luau). The car spawns on the
-- garage's "CarSpawn" marker (built by Main) in the garage wall colour, and its stats come
-- from the bolted parts: Engine -> TopSpeed, Turbo -> Acceleration, Suspension -> TurnSpeed
-- (square root of the multiplier, so handling grows gently). An empty slot counts as 1.
-- Stats and the bolted parts shown on the car update live when a bolt finishes; the car goes
-- when the owner loses the garage.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Parts = require(Shared:WaitForChild("Parts"))
local Cars = require(script.Parent.Cars)
local Garages = require(script.Parent.Garages)

local SPAWN_WAIT = 30 -- seconds to wait for Main's CarSpawn marker

local spawnedFor: { [any]: Player } = {} -- garage -> player whose car we spawned

local function Stats(player: Player): Cars.Stats
	local slots = Garages.GetSlots(player)
	local function multiplier(slot: string): number
		local part = slots[slot]
		return if part then Parts.Multiplier(part) else 1
	end
	return {
		TopSpeed = Config.Cars.TopSpeed * multiplier("Engine"),
		Acceleration = Config.Cars.Acceleration * multiplier("Turbo"),
		TurnSpeed = Config.Cars.TurnSpeed * multiplier("Suspension") ^ 0.5,
	}
end

local function OnOwnerChanged(garage: Garages.Garage)
	local previous = spawnedFor[garage]
	if previous and previous ~= garage.Owner then
		spawnedFor[garage] = nil
		Cars.Despawn(previous)
	end
	local owner = garage.Owner
	if not owner or spawnedFor[garage] == owner then
		return
	end
	local marker = garage.Folder:WaitForChild("CarSpawn", SPAWN_WAIT)
	if not (marker and marker:IsA("BasePart")) then
		warn("Driving: garage " .. garage.Index .. " has no CarSpawn part; no car")
		return
	end
	if garage.Owner ~= owner or owner.Parent ~= Players or spawnedFor[garage] then
		return -- changed while waiting
	end
	spawnedFor[garage] = owner
	local colorName = Config.GarageColors[garage.Index]
	local color = colorName and (Config.Palette :: any)[colorName]
	Cars.SetSpawn(owner, marker.CFrame)
	Cars.SetParts(owner, Garages.GetSlots(owner))
	Cars.Spawn(owner, marker.CFrame, Stats(owner), color)
end

Garages.OwnerChanged:Connect(OnOwnerChanged)
Garages.SlotsChanged:Connect(function(garage: Garages.Garage)
	local owner = garage.Owner
	if owner then
		Cars.SetStats(owner, Stats(owner))
		Cars.SetParts(owner, Garages.GetSlots(owner))
	end
end)

for _, garage in Garages.List do
	if garage.Owner then
		task.spawn(OnOwnerChanged, garage)
	end
end
