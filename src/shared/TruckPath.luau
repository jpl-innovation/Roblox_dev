--!strict
-- TruckPath: where the delivery truck and its carts are at a given server time. Pure maths, no
-- Roblox services, the same answer on the server and every client (and in the standalone
-- interpreter, for the self-check). Truck.server rams against it; Truck.client draws from it.
--
--   TruckPath.New(points: { Vector3 }, slow: { boolean }, tuning: Tuning): Path
--       points along the road centreline in driving order (about 8 studs apart). Each point
--       gets a target speed: tuning.SlowSpeed where slow[i], else tuning.Speed raised on
--       downhills and lowered on climbs by tuning.GradeFactor, kept in MinSpeed..MaxSpeed.
--       Speeds then ramp at most tuning.Accel studs/s^2 between points (both ways), so the
--       truck brakes before a slow point and speeds up after it.
--   TruckPath.DistanceAt(path, elapsed: number): number      studs driven after elapsed seconds
--       (0 before the start; past the end it keeps going at the last speed: it never stops)
--   TruckPath.SpeedAt(path, elapsed: number): number         studs/s
--   TruckPath.At(path, distance: number): (Vector3, Vector3) position and unit heading; before
--       P1 and past PN it carries on in a straight line
--   TruckPath.Frame(path, distance: number, length: number): (Vector3, Vector3)
--       centre and heading of a body `length` long whose middle is at distance (its front and
--       rear wheels on the path, so carts bend round corners)
--   TruckPath.CartDistance(truckDistance: number, slot: number, geometry): number
--       middle of the cart in slot 1..N behind the truck; geometry = Config.Truck
--   TruckPath.Encode(points, slow): string / TruckPath.Decode(text): (points, slow)
--       the wire format of a route ("x,y,z,s;" per point) in ReplicatedStorage.TruckRoutes
export type Tuning = {
	Speed: number,
	SlowSpeed: number,
	MinSpeed: number,
	MaxSpeed: number,
	GradeFactor: number,
	Accel: number,
}
export type Geometry = { TruckLength: number, CartLength: number, CartGap: number }
export type Path = {
	Points: { Vector3 },
	Dist: { number }, -- distance at each point
	Time: { number }, -- seconds at each point
	Speed: { number }, -- studs/s at each point
	Head: { Vector3 }, -- unit heading at each point
	Length: number,
	Duration: number,
}

local TruckPath = {}

-- Roblox Vector3 values are native vectors; the standalone interpreter has only vector.create.
local NewVector: (number, number, number) -> Vector3 = if (Vector3 :: any) ~= nil then Vector3.new else (vector :: any).create
local FORWARD = NewVector(0, 0, -1)

local function Len(v: Vector3): number
	return math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
end

local function Unit(v: Vector3, fallback: Vector3): Vector3
	local n = Len(v)
	return if n > 1e-6 then v * (1 / n) else fallback
end

function TruckPath.New(points: { Vector3 }, slow: { boolean }, tuning: Tuning): Path
	local n = #points
	assert(n >= 2, "TruckPath needs at least 2 points")
	local dist, speed, head = { 0 }, {}, {}
	for i = 2, n do
		dist[i] = dist[i - 1] + Len(points[i] - points[i - 1])
	end
	for i = 1, n do
		if slow[i] then
			speed[i] = tuning.SlowSpeed
		else
			local a, b = points[math.max(1, i - 1)], points[math.min(n, i + 1)]
			local flat = math.sqrt((b.X - a.X) ^ 2 + (b.Z - a.Z) ^ 2)
			local grade = if flat > 1e-3 then (b.Y - a.Y) / flat else 0 -- negative downhill
			speed[i] = math.clamp(tuning.Speed * (1 - grade * tuning.GradeFactor), tuning.MinSpeed, tuning.MaxSpeed)
		end
		-- heading: the average of the segments either side (the end points use their one segment)
		local fwd = Unit(points[math.min(n, i + 1)] - points[math.min(n - 1, i)], FORWARD)
		local back = if i == 1 then fwd else Unit(points[i] - points[i - 1], fwd)
		head[i] = if i == n then back else Unit(back + fwd, fwd)
	end
	-- Ramp: v^2 may change by at most 2 * Accel * d over d studs.
	for i = 2, n do
		speed[i] = math.min(speed[i], math.sqrt(speed[i - 1] ^ 2 + 2 * tuning.Accel * (dist[i] - dist[i - 1])))
	end
	for i = n - 1, 1, -1 do
		speed[i] = math.min(speed[i], math.sqrt(speed[i + 1] ^ 2 + 2 * tuning.Accel * (dist[i + 1] - dist[i])))
	end
	local time = { 0 }
	for i = 2, n do
		-- constant acceleration between points: the average of the two speeds
		time[i] = time[i - 1] + 2 * (dist[i] - dist[i - 1]) / (speed[i - 1] + speed[i])
	end
	return {
		Points = points,
		Dist = dist,
		Time = time,
		Speed = speed,
		Head = head,
		Length = dist[n],
		Duration = time[n],
	}
end

-- Largest i with list[i] <= value (1 when value is below list[1]).
local function Find(list: { number }, value: number): number
	local lo, hi = 1, #list
	while lo < hi do
		local mid = (lo + hi + 1) // 2
		if list[mid] <= value then
			lo = mid
		else
			hi = mid - 1
		end
	end
	return lo
end

-- Segment index, seconds into it and its acceleration, for elapsed inside the path.
local function Segment(path: Path, elapsed: number): (number, number, number)
	local i = math.min(Find(path.Time, elapsed), #path.Time - 1)
	local span = path.Time[i + 1] - path.Time[i]
	local accel = if span > 0 then (path.Speed[i + 1] - path.Speed[i]) / span else 0
	return i, elapsed - path.Time[i], accel
end

function TruckPath.DistanceAt(path: Path, elapsed: number): number
	if elapsed <= 0 then
		return 0
	elseif elapsed >= path.Duration then
		return path.Length + (elapsed - path.Duration) * path.Speed[#path.Speed]
	end
	local i, tau, accel = Segment(path, elapsed)
	return math.min(path.Dist[i] + path.Speed[i] * tau + 0.5 * accel * tau * tau, path.Dist[i + 1])
end

function TruckPath.SpeedAt(path: Path, elapsed: number): number
	if elapsed <= 0 then
		return path.Speed[1]
	elseif elapsed >= path.Duration then
		return path.Speed[#path.Speed]
	end
	local i, tau, accel = Segment(path, elapsed)
	return path.Speed[i] + accel * tau
end

function TruckPath.At(path: Path, distance: number): (Vector3, Vector3)
	local points, n = path.Points, #path.Points
	if distance <= 0 then
		local look = path.Head[1]
		return points[1] + look * distance, look
	elseif distance >= path.Length then
		local look = path.Head[n]
		return points[n] + look * (distance - path.Length), look
	end
	local i = math.min(Find(path.Dist, distance), n - 1)
	local span = path.Dist[i + 1] - path.Dist[i]
	local alpha = if span > 0 then (distance - path.Dist[i]) / span else 0
	local position = points[i] + (points[i + 1] - points[i]) * alpha
	local look = Unit(path.Head[i] * (1 - alpha) + path.Head[i + 1] * alpha, path.Head[i])
	return position, look
end

function TruckPath.Frame(path: Path, distance: number, length: number): (Vector3, Vector3)
	local front = TruckPath.At(path, distance + length / 2)
	local rear, look = TruckPath.At(path, distance - length / 2)
	return (front + rear) * 0.5, Unit(front - rear, look)
end

function TruckPath.CartDistance(truckDistance: number, slot: number, geometry: Geometry): number
	return truckDistance
		- (geometry.TruckLength + geometry.CartLength) / 2
		- geometry.CartGap
		- (slot - 1) * (geometry.CartLength + geometry.CartGap)
end

function TruckPath.Encode(points: { Vector3 }, slow: { boolean }): string
	local out = table.create(#points)
	for i, p in points do
		out[i] = string.format("%.2f,%.2f,%.2f,%d;", p.X, p.Y, p.Z, if slow[i] then 1 else 0)
	end
	return table.concat(out)
end

function TruckPath.Decode(text: string): ({ Vector3 }, { boolean })
	local points, slow = {}, {}
	for x, y, z, s in string.gmatch(text, "([%-%d%.]+),([%-%d%.]+),([%-%d%.]+),(%d);") do
		table.insert(points, NewVector(tonumber(x) :: number, tonumber(y) :: number, tonumber(z) :: number))
		table.insert(slow, s == "1")
	end
	return points, slow
end

return TruckPath
