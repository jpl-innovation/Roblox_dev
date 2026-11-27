--!strict
-- Cars client: local-only visuals for every nearby car in workspace.NightThiefCars (built by
-- server/Cars.luau). Nothing here touches the physics chassis or the network.
--   Wheels: each hangs on a "WheelWeld" at its axle; spin comes from the chassis velocity
--     along its nose, and wheels with a "SteerMax" attribute turn with the seat's steering.
--   Body: the "BodyWeld" C0 leans into turns, pitches on speeding up/braking and bobs over
--     bumps (Config.Cars.Body*).
--   Lamps: two SpotLights from HeadlightL/R (block car: "Headlamp") at night or in the Night
--     Run look (Config.Headlight); only your own car's lights cast shadows. Hidden
--     "<Lamp>_On" twins are shown with their ShowTransparency attribute: Headlight*_On with the
--     headlights, BrakeLight*_On while slowing or reversing, TailLight*_On for either,
--     Indicator*_On blinking on the side being steered. Headlight*_On is collected again when
--     the server bumps the model's "BoltVersion" (a bolted headlight brings its own lit lens).
--   Joints (PlayerCar): each "JointWeld" turns its part about JointAxis at the pivot:
--     SteeringWheel with the steering, SpeedoNeedle with speed (Config.CarArt.SpeedoFullSpeed),
--     FuelNeedle parked full (no fuel in this mode), DoorFL swings open and shut when the
--     driver seat's occupant changes. Hood, Trunk and DoorFR stay shut.
-- Cars beyond DRAW_DISTANCE from the camera are left still with their lights off.
-- Home arrow (HUD, bottom centre): while your car is more than
-- Config.CarHill.HomeArrowMinDistance from its "Home" attribute (the garage CarSpawn, set by
-- the server) an arrow points there with the distance; hidden in Night Run.
local Players = game:GetService("Players")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local C = Config.Cars
local H = Config.Headlight
local DRAW_DISTANCE = 250 -- studs from the camera
local MAX_STEER = math.rad(C.MaxSteerDegrees)
local ROLL_MAX = math.rad(C.BodyRollMax)
local PITCH_MAX = math.rad(C.BodyPitchMax)
local LAMP_AHEAD = 0.3 -- studs the light sits in front of its lamp, so the body does not block it
local ART = Config.CarArt

type Wheel = { weld: Weld, rest: CFrame, steers: boolean }
type Joint = { weld: Weld, rest: CFrame, axis: Vector3, min: number, max: number }
type Entry = {
	wheels: { Wheel },
	angle: number,
	body: Weld,
	roll: number,
	pitch: number,
	bob: number,
	bobVelocity: number,
	lastSpeed: number,
	lastVertical: number,
	accel: number,
	brakeUntil: number,
	lights: { SpotLight },
	head: { BasePart },
	boltVersion: any,
	steering: { Joint },
	speedo: { Joint },
	door: { Joint },
	occupant: Humanoid?,
	doorAt: number,
	brake: { BasePart },
	tail: { BasePart },
	left: { BasePart },
	right: { BasePart },
	-- what is shown now, so properties are only written on a change
	lit: boolean,
	braking: boolean,
	tailLit: boolean,
	blink: number, -- -1 left, 1 right, 0 none
}
local cache: { [Instance]: Entry } = {}

local localUserId = Players.LocalPlayer.UserId
local folder = workspace:WaitForChild("NightThiefCars")
folder.ChildRemoved:Connect(function(child)
	cache[child] = nil
end)

-- Home arrow: a "▲" turned toward home as seen from the camera (0 = straight ahead = up).
local homeGui = Instance.new("ScreenGui")
homeGui.Name = "NightThiefHome"
homeGui.ResetOnSpawn = false
homeGui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
homeGui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
local homeArrow = Instance.new("Frame")
homeArrow.AnchorPoint = Vector2.new(0.5, 1)
homeArrow.Position = UDim2.new(0.5, 0, 1, -8)
homeArrow.Size = UDim2.fromScale(0.09, 0.09)
homeArrow.SizeConstraint = Enum.SizeConstraint.RelativeYY
homeArrow.BackgroundTransparency = 1
homeArrow.Visible = false
homeArrow.Parent = homeGui
local function HomeLabel(text: string): TextLabel
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Font = Config.Ui.Font
	label.TextScaled = true
	label.TextColor3 = Config.Palette.Green
	label.Text = text
	local stroke = Instance.new("UIStroke")
	stroke.Color = Config.Ui.StrokeColor
	stroke.Thickness = 2
	stroke.Parent = label
	label.Parent = homeArrow
	return label
end
local homeHead = HomeLabel("▲")
homeHead.Size = UDim2.fromScale(1, 0.65)
local homeText = HomeLabel("")
homeText.Position = UDim2.fromScale(-0.5, 0.65)
homeText.Size = UDim2.fromScale(2, 0.35)

local function PointHome(camera: Camera)
	local model = folder:FindFirstChild("Car_" .. localUserId)
	local chassis = model and model:FindFirstChild("Chassis")
	local home = model and model:GetAttribute("Home")
	local away = if chassis and chassis:IsA("BasePart") and typeof(home) == "Vector3" then home - chassis.Position else nil
	local nightRun = Players.LocalPlayer:GetAttribute("InNightRun") or Lighting:GetAttribute("Look") == "NightRun"
	if not (away and typeof(home) == "Vector3") or nightRun or Vector3.new(away.X, 0, away.Z).Magnitude <= Config.CarHill.HomeArrowMinDistance then
		homeArrow.Visible = false
		return
	end
	local relative = camera.CFrame:PointToObjectSpace(home)
	homeHead.Rotation = math.deg(math.atan2(relative.X, -relative.Z))
	homeText.Text = string.format("Home %d m", math.floor(away.Magnitude * Config.NightRun.MetresPerStud))
	homeArrow.Visible = true
end

local function Show(parts: { BasePart }, on: boolean)
	for _, part in parts do
		local shown = part:GetAttribute("ShowTransparency")
		part.Transparency = if on then (if type(shown) == "number" then shown else 0) else 1
	end
end

local function Turn(joint: Joint, degrees: number)
	joint.weld.C0 = joint.rest * CFrame.fromAxisAngle(joint.axis, math.rad(math.clamp(degrees, joint.min, joint.max)))
end

-- Lit headlight twins, the car's own and any bolted headlight's.
local function HeadParts(model: Instance): { BasePart }
	local head: { BasePart } = {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and string.match(d.Name, "^Headlight.*_On$") then
			table.insert(head, d)
		end
	end
	return head
end

local function SetLit(entry: Entry, on: boolean)
	if entry.lit ~= on then
		entry.lit = on
		for _, light in entry.lights do
			light.Enabled = on
		end
		Show(entry.head, on)
	end
end

-- Nil until the car has replicated (wheels and body weld present).
local function Scan(model: Instance, chassis: BasePart): Entry?
	local wheels: { Wheel } = {}
	local body: Weld? = nil
	local lamps: { BasePart } = {}
	local headlamps: { BasePart } = {}
	local brake: { BasePart }, tail: { BasePart } = {}, {}
	local left: { BasePart }, right: { BasePart } = {}, {}
	local steering: { Joint }, speedo: { Joint }, door: { Joint }, fuel: { Joint } = {}, {}, {}, {}
	for _, d in model:GetDescendants() do
		if d:IsA("Weld") and d.Name == "WheelWeld" and d.Part1 then
			table.insert(wheels, { weld = d, rest = d.C0, steers = d.Part1:GetAttribute("SteerMax") ~= nil })
		elseif d:IsA("Weld") and d.Name == "JointWeld" and d.Part1 then
			local part = d.Part1
			local axis, min, max = part:GetAttribute("JointAxis"), part:GetAttribute("JointMin"), part:GetAttribute("JointMax")
			if typeof(axis) == "Vector3" and type(min) == "number" and type(max) == "number" then
				local joint: Joint = { weld = d, rest = d.C0, axis = axis, min = min, max = max }
				local follows = part:GetAttribute("Follows")
				local host = if type(follows) == "string" then follows else part.Name
				if host == "SteeringWheel" then
					table.insert(steering, joint)
				elseif host == "SpeedoNeedle" then
					table.insert(speedo, joint)
				elseif host == "DoorFL" then
					table.insert(door, joint)
				elseif host == "FuelNeedle" then
					table.insert(fuel, joint)
				end
			end
		elseif d:IsA("Weld") and d.Name == "BodyWeld" then
			body = d
		elseif d:IsA("BasePart") then
			local name = d.Name
			if name == "HeadlightL" or name == "HeadlightR" then
				table.insert(lamps, d)
			elseif name == "Headlamp" then
				table.insert(headlamps, d)
			elseif string.match(name, "^BrakeLight.*_On$") then
				table.insert(brake, d)
			elseif string.match(name, "^TailLight.*_On$") then
				table.insert(tail, d)
			elseif string.match(name, "^Indicator.*_On$") then
				-- Side by position, not by name: right is +X with the nose at -Z.
				local x = chassis.CFrame:PointToObjectSpace(d.Position).X
				table.insert(if x < 0 then left else right, d)
			end
		end
	end
	if #wheels == 0 or not body then
		return nil
	end
	for _, joint in fuel do
		Turn(joint, joint.max) -- full tank
	end
	if #lamps == 0 then
		lamps = headlamps
	end

	-- Aim along the chassis nose, not the lamp mesh's own axes (asset lamps may face backwards).
	local shadows = model:GetAttribute("OwnerUserId") == localUserId
	local turn = chassis.CFrame.Rotation
	local lights: { SpotLight } = {}
	for _, lamp in lamps do
		local attachment = Instance.new("Attachment")
		attachment.Name = "HeadlightAim"
		attachment.Parent = lamp
		attachment.WorldCFrame = CFrame.new(lamp.Position) * turn * CFrame.new(0, 0, -(lamp.Size.Magnitude / 2 + LAMP_AHEAD))
		local light = Instance.new("SpotLight")
		light.Face = Enum.NormalId.Front
		light.Range = H.Range
		light.Angle = H.Angle
		light.Brightness = H.Brightness
		light.Color = H.Color
		light.Shadows = shadows -- phone budget: only your own car's lights
		light.Enabled = false
		light.Parent = attachment
		table.insert(lights, light)
	end

	local speed = chassis.AssemblyLinearVelocity:Dot(chassis.CFrame.LookVector)
	local seat = model:FindFirstChild("DriverSeat")
	return {
		wheels = wheels,
		angle = 0,
		body = body,
		roll = 0,
		pitch = 0,
		bob = 0,
		bobVelocity = 0,
		lastSpeed = speed,
		lastVertical = chassis.AssemblyLinearVelocity.Y,
		accel = 0,
		brakeUntil = 0,
		lights = lights,
		head = HeadParts(model),
		boltVersion = model:GetAttribute("BoltVersion"),
		steering = steering,
		speedo = speedo,
		door = door,
		occupant = if seat and seat:IsA("VehicleSeat") then seat.Occupant else nil,
		doorAt = -math.huge,
		brake = brake,
		tail = tail,
		left = left,
		right = right,
		lit = false,
		braking = false,
		tailLit = false,
		blink = 0,
	}
end

RunService.RenderStepped:Connect(function(dt)
	local camera = workspace.CurrentCamera
	if not camera or dt <= 0 then
		return
	end
	PointHome(camera)
	local step = math.min(dt, 0.05) -- keep the springs stable through a frame spike
	local now = os.clock()
	local eye = camera.CFrame.Position
	local clock = Lighting.ClockTime
	local night = Lighting:GetAttribute("Look") == "NightRun" or clock < H.OnBefore or clock > H.OnAfter
	local blinkOn = now % (C.IndicatorBlink * 2) < C.IndicatorBlink

	for _, model in folder:GetChildren() do
		local chassis = model:FindFirstChild("Chassis")
		if not (chassis and chassis:IsA("BasePart")) then
			continue
		end
		local cached = cache[model]
		if (chassis.Position - eye).Magnitude > DRAW_DISTANCE then
			if cached then
				SetLit(cached, false)
				cached.lastSpeed = chassis.AssemblyLinearVelocity:Dot(chassis.CFrame.LookVector)
				cached.lastVertical = chassis.AssemblyLinearVelocity.Y
			end
			continue
		end
		local e = cached or Scan(model, chassis)
		if not e then
			continue -- not replicated yet; look again next frame
		end
		cache[model] = e

		local cf = chassis.CFrame
		local velocity = chassis.AssemblyLinearVelocity
		local speed = velocity:Dot(cf.LookVector)
		local seat = model:FindFirstChild("DriverSeat")
		local steer = 0
		if seat and seat:IsA("VehicleSeat") then
			steer = seat.SteerFloat
			if steer == 0 then
				steer = seat.Steer
			end
			if seat.Occupant ~= e.occupant then
				e.occupant = seat.Occupant
				e.doorAt = now
			end
		end

		-- Dashboard and driver door
		for _, joint in e.steering do
			Turn(joint, steer * joint.max)
		end
		for _, joint in e.speedo do
			Turn(joint, joint.min + (joint.max - joint.min) * math.clamp(math.abs(speed) / ART.SpeedoFullSpeed, 0, 1))
		end
		if e.doorAt > -math.huge then
			local doorT = math.min((now - e.doorAt) / ART.DoorOpenSeconds, 1)
			for _, joint in e.door do
				Turn(joint, joint.max * math.sin(math.pi * doorT)) -- open, then shut at doorT = 1
			end
			if doorT >= 1 then
				e.doorAt = -math.huge
			end
		end

		-- Wheels: the top of the wheel moves forward (-Z).
		e.angle = (e.angle - speed / C.WheelRadius * dt) % (2 * math.pi)
		local steerAngle = -steer * MAX_STEER
		for _, wheel in e.wheels do
			wheel.weld.C0 = wheel.rest * CFrame.Angles(0, if wheel.steers then steerAngle else 0, 0) * CFrame.Angles(e.angle, 0, 0)
		end

		-- Body: smoothed acceleration along the nose drives pitch and brake lights.
		e.accel += ((speed - e.lastSpeed) / dt - e.accel) * math.min(1, step * 10)
		e.lastSpeed = speed
		local yawRate = chassis.AssemblyAngularVelocity:Dot(cf.UpVector) -- > 0 turning left
		local rollTarget = ROLL_MAX * math.clamp(speed * yawRate / C.BodyRollAccel, -1, 1) -- lean into the turn
		local pitchTarget = PITCH_MAX * math.clamp(e.accel / C.BodyPitchAccel, -1, 1) -- nose up speeding up
		local follow = math.min(1, step * C.BodyLeanRate)
		e.roll += (rollTarget - e.roll) * follow
		e.pitch += (pitchTarget - e.pitch) * follow
		-- Bob: the body keeps its own vertical speed when the chassis jolts, then springs back.
		e.bobVelocity += -(velocity.Y - e.lastVertical) + (-C.BodyBobSpring * e.bob - C.BodyBobDamping * e.bobVelocity) * step
		e.lastVertical = velocity.Y
		e.bob += e.bobVelocity * step
		if math.abs(e.bob) > C.BodyBobMax then -- hit the stop: stay there, no stored speed
			e.bob = math.sign(e.bob) * C.BodyBobMax
			e.bobVelocity = 0
		end
		e.body.C0 = CFrame.new(0, e.bob, 0) * CFrame.Angles(e.pitch, 0, e.roll)

		-- Lamps
		local boltVersion = model:GetAttribute("BoltVersion")
		if boltVersion ~= e.boltVersion then
			e.boltVersion = boltVersion
			e.head = HeadParts(model)
			Show(e.head, e.lit)
		end
		SetLit(e, night)
		if speed < -1 or (math.abs(speed) > 1 and e.accel * math.sign(speed) < -C.BrakeLightDecel) then
			e.brakeUntil = now + C.BrakeLightHold
		end
		local braking = now < e.brakeUntil
		if braking ~= e.braking then
			e.braking = braking
			Show(e.brake, braking)
		end
		if (braking or e.lit) ~= e.tailLit then
			e.tailLit = braking or e.lit
			Show(e.tail, e.tailLit)
		end
		local blink = 0
		if math.abs(steer) > C.IndicatorSteer and math.abs(speed) > C.IndicatorMinSpeed and blinkOn then
			blink = math.sign(steer)
		end
		if blink ~= e.blink then
			e.blink = blink
			Show(e.left, blink < 0)
			Show(e.right, blink > 0)
		end
	end
end)
