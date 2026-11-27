-- Fills ReplicatedStorage.<Config.Assets.Folder> with the artist's uploaded models, skies,
-- sounds and animations, so nothing has to be imported in Studio. Loading happens inside
-- require: server scripts that place assets at startup require this first and continue once
-- everything has loaded or failed (or DEADLINE passed; late models still arrive). Anything
-- that fails just stays missing, and the game keeps its block-built version.
--
-- AssetIds.json and FinishAssets.luau are copies of the artist's asset-ids.json and
-- FinishAssets.module.luau; copy them again after each new delivery, do not edit them.
-- InsertService:LoadAsset only works when the place's owner also owns the models.
local InsertService = game:GetService("InsertService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Ids = require(script.Parent.AssetIds) :: any
local Finish = require(script.Parent.FinishAssets) :: any

local DEADLINE = 20 -- seconds the server waits for models before starting without them

-- From the artist's Sounds/sounds.json ("suggested").
local VOLUMES = {
	EngineIdle = 0.6, EngineHigh = 0.6, Wind = 0.35, Heartbeat = 0.7, StalkerDrone = 0.5,
	DoorOpen = 1, DoorClose = 1, Horn = 0.45, TyreBurst = 0.9, Refuel = 0.5, Repair = 0.6,
	CashPickup = 0.3, BoxDrop = 1, BoltLoop = 0.4, BoltDone = 0.4, LockClunk = 1,
	LowFuelChime = 0.3, ButtonClick = 0.6, Revive = 0.35, IndicatorTick = 0.6,
}

local function Url(id: number): string
	return "rbxassetid://" .. string.format("%.0f", id)
end

local folder = Instance.new("Folder")
folder.Name = Config.Assets.Folder

for name, faces in Ids.skies do
	local sky = Instance.new("Sky")
	sky.Name = name
	for face, id in faces do
		(sky :: any)[face] = Url(id)
	end
	sky.Parent = folder
end
for name, id in Ids.sounds do
	local sound = Instance.new("Sound")
	sound.Name = name
	sound.SoundId = Url(id)
	sound.Volume = VOLUMES[name] or 0.5
	sound.Parent = folder
end
for name, id in Ids.animations do
	local animation = Instance.new("Animation")
	animation.Name = name
	animation.AnimationId = Url(id)
	animation.Parent = folder
end
folder.Parent = ReplicatedStorage

local pending, loaded = 0, 0
local failures: { string } = {}
local report: { string } = {}

for name, id in Ids.models do
	pending += 1
	task.spawn(function()
		local ok, result = pcall(function()
			return Finish(name, InsertService:LoadAsset(id))
		end)
		if ok and typeof(result) == "Instance" then
			local meshes, pbr = 0, 0
			for _, d in result:GetDescendants() do
				if d:IsA("MeshPart") then
					meshes += 1
				elseif d:IsA("SurfaceAppearance") then
					pbr += 1
				end
			end
			table.insert(report, string.format("%s %d meshes %d pbr", name, meshes, pbr))
			result.Parent = folder
			loaded += 1
		else
			table.insert(failures, string.format("%s (%.0f): %s", name, id, tostring(result)))
		end
		pending -= 1
	end)
end

local start = os.clock()
while pending > 0 and os.clock() - start < DEADLINE do
	task.wait(0.1)
end

-- First-run check, to paste back to the artist: what loaded, whether PBR came through,
-- and which way the car faces (its headlights must be at -Z of Root).
print(string.format("[NightThief] Assets: %d models loaded, %d failed, %d still loading", loaded, #failures, pending))
for _, line in failures do
	warn("[NightThief] Asset failed: " .. line)
end
table.sort(report)
print("[NightThief] Asset parts: " .. table.concat(report, "; "))
for _, name in { "GetawayCar", "PlayerCar" } do
	local car = folder:FindFirstChild(name)
	local lamp = car and car:FindFirstChild("HeadlightL", true)
	if car and car:IsA("Model") and car.PrimaryPart and lamp and lamp:IsA("BasePart") then
		local z = car.PrimaryPart.CFrame:PointToObjectSpace(lamp.Position).Z
		print(string.format("[NightThief] %s HeadlightL z = %.1f (%s)", name, z, if z < 0 then "front is -Z, good" else "REVERSED: flip FLIP_FRONT"))
	elseif car then
		warn("[NightThief] " .. name .. " has no HeadlightL part: part names did not survive the upload")
	end
end

return true
