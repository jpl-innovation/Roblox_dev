-- Self-check for src/shared/TruckPath.luau. Run (Git Bash), it tests the real file:
--   S="C:/Users/JAYDEN~1/AppData/Local/Temp/claude/c8e2d9bf1ce5218b/69f80053-bc0c-4f10-bc6a-53ffe5113e1e/scratchpad/luau"
--   cp "D:/NightThief Roblox/src/shared/TruckPath.luau" "$S/TruckPath.luau" && cd "$S" && ./luau.exe truckpath_check.luau
-- Run from the project folder with the standalone luau interpreter:  luau tests/truckpath_check.luau
local Vector3 = { new = vector.create } -- Roblox Vector3 values are native vectors too

local TruckPath = require("../src/shared/TruckPath")

local tuning = { Speed = 40, SlowSpeed = 20, MinSpeed = 22, MaxSpeed = 58, GradeFactor = 1.2, Accel = 14 }

-- A winding downhill road: 300 points 8 studs apart, a hairpin (points 100-130) marked slow,
-- a climb (points 180-220) and a steep straight (points 240-290).
local points, slow = {}, {}
local x, y, z, yaw = 0, 300, 0, 0
for i = 1, 300 do
	points[i] = Vector3.new(x, y, z)
	slow[i] = i >= 100 and i <= 130
	if slow[i] then
		yaw += math.pi / 31
	else
		yaw += 0.01
	end
	local dy = if i >= 180 and i <= 220 then 0.8 elseif i >= 240 and i <= 290 then -1.6 else -0.4
	x += 8 * math.sin(yaw)
	z -= 8 * math.cos(yaw)
	y += dy
end

local path = TruckPath.New(points, slow, tuning)
local function Gap(a, b)
	local d = a - b
	return math.sqrt(d.X * d.X + d.Y * d.Y + d.Z * d.Z)
end

-- 1. Same time -> same point, and a decoded route gives the same answer.
local wire = TruckPath.Encode(points, slow)
local p2, s2 = TruckPath.Decode(wire)
assert(#p2 == #points, "decode length")
local path2 = TruckPath.New(p2, s2, tuning)
for _, t in { 0, 3.3, 17.25, 40, path.Duration * 0.7, path.Duration + 5 } do
	local a = TruckPath.At(path, TruckPath.DistanceAt(path, t))
	local b = TruckPath.At(path, TruckPath.DistanceAt(path, t))
	assert(a == b, "same time, same point")
	local c = TruckPath.At(path2, TruckPath.DistanceAt(path2, t))
	assert(Gap(a, c) < 0.05, "decoded route differs at t=" .. t)
end

-- 2. Monotonic progress and 3. no jumps: at 1/60 s steps the truck never goes back and never
-- moves further than MaxSpeed allows, including at the start and past the end.
local dt = 1 / 60
local lastD, lastP = TruckPath.DistanceAt(path, -1), nil
local maxStep = 0
for k = 0, math.ceil((path.Duration + 10) / dt) do
	local t = k * dt
	local d = TruckPath.DistanceAt(path, t)
	assert(d >= lastD - 1e-9, string.format("went backwards at t=%.3f", t))
	local p, look = TruckPath.At(path, d)
	assert(math.abs(math.sqrt(look.X ^ 2 + look.Y ^ 2 + look.Z ^ 2) - 1) < 1e-6, "heading not unit")
	if lastP then
		local step = Gap(p, lastP)
		maxStep = math.max(maxStep, step)
		assert(step <= tuning.MaxSpeed * dt * 1.05 + 1e-6, string.format("jump of %.2f studs at t=%.3f", step, t))
	end
	local v = TruckPath.SpeedAt(path, t)
	assert(v >= tuning.SlowSpeed - 1e-6 and v <= tuning.MaxSpeed + 1e-6, "speed out of range " .. v)
	lastD, lastP = d, p
end
-- carts behind the truck before it starts are on a straight line behind P1, no jump at P1
local before = TruckPath.At(path, -0.01)
assert(Gap(before, points[1]) < 0.02, "jump behind P1")
local after = TruckPath.At(path, path.Length + 0.01)
assert(Gap(after, points[#points]) < 0.02, "jump past PN")

-- 4. Slow zones are slower: the hairpin's middle runs at SlowSpeed; the average there is
-- below the average on the straight before it; the climb is slower than the steep downhill.
local function AverageSpeed(fromPoint, toPoint)
	return (path.Dist[toPoint] - path.Dist[fromPoint]) / (path.Time[toPoint] - path.Time[fromPoint])
end
local hairpin, straight = AverageSpeed(105, 125), AverageSpeed(40, 90)
local climb, downhill = AverageSpeed(185, 215), AverageSpeed(250, 285)
assert(math.abs(path.Speed[115] - tuning.SlowSpeed) < 1e-6, "hairpin not at SlowSpeed")
assert(hairpin < straight, "hairpin not slower than the straight")
assert(climb < straight and downhill > straight, "climb/downhill speeds wrong")
-- braking starts before the slow zone (speed ramps, no step)
assert(path.Speed[99] < path.Speed[80], "no braking before the hairpin")

-- Carts: slot 1 is behind the truck, slot 2 behind slot 1, by CartLength + CartGap.
local geo = { TruckLength = 16, CartLength = 9, CartGap = 3 }
local d0 = 500
assert(TruckPath.CartDistance(d0, 1, geo) == d0 - 12.5 - 3, "slot 1 offset")
assert(TruckPath.CartDistance(d0, 1, geo) - TruckPath.CartDistance(d0, 2, geo) == 12, "slot spacing")
-- Truck art (Truck.client's TruckPose): TowBar on cart 1's hitch point, which sits
-- TruckLength / 2 + CartGap / 2 behind the truck; the rear bumper must stay clear of cart 1's body.
-- { Config length, TowBar Z, rear bumper Z } from Raea's round 4 TruckPickup / TruckBox / TruckRoadTrain.
for _, art in { { 14, 3.6, 3.5 }, { 18, 4.0, 4.2 }, { 22, 4.0, 5.06 } } do
	local g = { TruckLength = art[1], CartLength = 9, CartGap = 3 }
	local hitch = TruckPath.CartDistance(d0, 1, g) + g.CartLength / 2 + g.CartGap / 2 -- HITCH is CartLength/2 + CartGap/2 ahead
	assert(math.abs(hitch - (d0 - g.TruckLength / 2 - g.CartGap / 2)) < 1e-9, "hitch point off")
	local bumper = hitch + art[2] - art[3] -- Root (rear axle) = hitch + TowBar Z
	assert(bumper - (TruckPath.CartDistance(d0, 1, g) + g.CartLength / 2) > 0.3, "truck " .. art[1] .. " overlaps cart 1")
end
local centre, look = TruckPath.Frame(path, 900, 9)
assert(Gap(centre, (TruckPath.At(path, 900))) < 1, "frame centre off the path")
assert(math.abs(math.sqrt(look.X ^ 2 + look.Y ^ 2 + look.Z ^ 2) - 1) < 1e-6, "frame heading not unit")

print(string.format(
	"TruckPath OK: %d points, %.0f studs, %.1f s; speeds straight %.1f, hairpin %.1f, climb %.1f, downhill %.1f studs/s; largest 1/60 s step %.2f studs",
	#points, path.Length, path.Duration, straight, hairpin, climb, downhill, maxStep
))
