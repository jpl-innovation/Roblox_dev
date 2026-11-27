-- Studio only: press P to fly the camera through the plan's fixed screenshot angles (garage,
-- street, truck, Night Run), so every build is photographed the same way. Each stop prints
-- "[NightThief] Photo: <name>" so a screen grabber can time its shots. Angles: Config.PhotoTour.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

if not RunService:IsStudio() then
	return
end

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local P = Config.PhotoTour
local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
local running = false

-- Your garage's CarSpawn marker (-Z = out toward the street): the one nearest your car's Home
-- attribute. The car's own facing is useless once you've driven it.
local function Home(): CFrame?
	local home: Vector3?
	for _, model in workspace:GetDescendants() do
		if model:IsA("Model") and model:GetAttribute("OwnerUserId") == player.UserId and model:GetAttribute("Home") then
			home = model:GetAttribute("Home") :: Vector3
			break
		end
	end
	if not home then
		return nil
	end
	local best: BasePart?, bestDistance = nil, math.huge
	for _, part in workspace:GetDescendants() do
		if part.Name == "CarSpawn" and part:IsA("BasePart") then
			local distance = (part.Position - home).Magnitude
			if distance < bestDistance then
				best, bestDistance = part, distance
			end
		end
	end
	return best and best.CFrame
end

local function Truck(): BasePart?
	for _, root in CollectionService:GetTagged("TrackedTarget") do
		if root:IsA("BasePart") and root:GetAttribute("Label") == "Delivery truck" then
			return root
		end
	end
	return nil
end

-- Camera CFrame for one stop, or nil if its subject isn't there.
local function Shot(stop): CFrame?
	local base: CFrame?
	if stop.From == "Home" then
		base = Home()
	elseif stop.From == "Truck" then
		local root = Truck()
		base = root and root.CFrame
	elseif stop.From == "NightRun" then
		-- the road only exists while a crew is driving (NightRun.server builds it per run)
		local run = workspace:FindFirstChild("NightRun1", true)
		base = if run then CFrame.new(Config.NightRun.ZoneOrigin) else nil
	end
	if not base then
		return nil
	end
	return CFrame.lookAt(base:PointToWorldSpace(stop.Eye), base:PointToWorldSpace(stop.Target))
end

local function Tour()
	running = true
	local oldType = camera.CameraType
	camera.CameraType = Enum.CameraType.Scriptable
	for _, stop in P.Stops do
		-- between runs the truck is gone for a moment: wait up to TruckWaitSeconds for the next one
		local waitUntil = os.clock() + (if stop.From == "Truck" then P.TruckWaitSeconds else 0)
		while not Shot(stop) and os.clock() < waitUntil do
			RunService.RenderStepped:Wait()
		end
		local started = os.clock()
		while os.clock() - started < P.HoldSeconds do
			local cf = Shot(stop) -- re-aimed each frame so the moving truck stays in shot
			if not cf then
				print("[NightThief] Photo: " .. stop.Name .. " skipped (nothing to look at)")
				break
			end
			camera.CFrame = cf
			if os.clock() - started >= P.SettleSeconds and not stop.printed then
				stop.printed = true
				print("[NightThief] Photo: " .. stop.Name)
			end
			RunService.RenderStepped:Wait()
		end
		stop.printed = nil
	end
	camera.CameraType = oldType
	print("[NightThief] Photo: done")
	running = false
end

UserInputService.InputBegan:Connect(function(input, processed)
	if not processed and not running and input.KeyCode == P.Key then
		task.spawn(Tour)
	end
end)
