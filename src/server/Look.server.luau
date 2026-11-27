-- Applies the Loot & Run lighting once. Lighting set on the server replicates to clients.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Look = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Look"))

require(script.Parent.AssetLoader) -- the DaySky asset
Look.Apply("LootAndRun")
