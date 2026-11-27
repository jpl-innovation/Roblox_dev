-- Lighting and post effects from Config.Looks (blended, not snapped), plus Night Run headlights.
-- Lighting changed on a client is local to that player, so Night Run calls these from
-- NightRun.client.luau while Loot & Run players keep the server's LootAndRun look.
-- Lighting.Technology is not scriptable: it is set in default.project.json (Future).
-- Skies: Apply uses the DaySky / NightSky asset (see Assets) when it exists; without it the
-- default sky shows. Look.PlayLoop starts a looped Sound asset (EngineIdle, Wind, ...).
local Lighting = game:GetService("Lighting")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Assets = require(script.Parent.Assets)

local Look = {}

-- Fixed names so repeated Apply calls reuse the same instances.
local COLOR_NAME = "LookColorCorrection"
local BLOOM_NAME = "LookBloom"
local ATMOSPHERE_NAME = "LookAtmosphere"
local DOF_NAME = "LookDepthOfField"
local SUN_RAYS_NAME = "LookSunRays"
local SKY_NAME = "LookSky" -- only this Sky is ever replaced; others are left alone

local SKY_ASSETS = { LootAndRun = "DaySky", NightRun = "NightSky" }

-- Tweens still playing. Apply cancels both lists; Sunrise/Dusk cancel only the sky list
-- (ClockTime, TintColor), so a Dusk right after Apply does not freeze the blend half-way,
-- and a run that ends mid-sunrise does not keep moving ClockTime after Loot & Run's look is back.
local skyTweens: { Tween } = {}
local lookTweens: { Tween } = {}

local function GetOrCreate(className: string, name: string): Instance
	local existing = Lighting:FindFirstChild(name)
	if existing and existing:IsA(className) then
		return existing
	end
	local inst = Instance.new(className)
	inst.Name = name
	inst.Parent = Lighting
	return inst
end

local function RemoveIfPresent(name: string)
	local existing = Lighting:FindFirstChild(name)
	if existing then
		existing:Destroy()
	end
end

-- Replaces Look's sky with a clone of the asset's Sky (the asset itself, or a Sky inside
-- it). Without one, Look's sky is removed so the default sky shows, as before assets.
local function SetSky(assetName: string?)
	RemoveIfPresent(SKY_NAME)
	local asset = assetName and Assets.Get(assetName)
	if not asset then
		return
	end
	local sky = if asset:IsA("Sky") then asset else asset:FindFirstChildWhichIsA("Sky", true)
	if sky then
		sky.Name = SKY_NAME
		sky.Parent = Lighting
	end
	if sky ~= asset then
		asset:Destroy()
	end
end

local function CancelTweens(list: { Tween })
	for _, tween in list do
		tween:Cancel()
	end
	table.clear(list)
end

local function Play(list: { Tween }, instance: Instance, info: TweenInfo, goal: { [string]: any })
	local tween = TweenService:Create(instance, info, goal)
	table.insert(list, tween)
	tween:Play()
end

-- Tweens ClockTime and the colour tint over the Night Run sunrise time.
local function TweenSky(clockTime: number, tint: Color3)
	CancelTweens(skyTweens)
	local info = TweenInfo.new(Config.Looks.NightRun.SunriseTime, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
	Play(skyTweens, Lighting, info, { ClockTime = clockTime })
	Play(skyTweens, GetOrCreate("ColorCorrectionEffect", COLOR_NAME), info, { TintColor = tint })
end

-- Blends to a look over Config.Looks.BlendSeconds. Sets Lighting attribute "Look" to name
-- (replicates when called on the server) so clients can tell which look is on.
function Look.Apply(name: string)
	local profile = Config.Looks[name]
	assert(type(profile) == "table", "Unknown look: " .. tostring(name))

	CancelTweens(skyTweens)
	CancelTweens(lookTweens)
	Lighting:SetAttribute("Look", name)
	SetSky(SKY_ASSETS[name])
	local info = TweenInfo.new(Config.Looks.BlendSeconds, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)

	Play(skyTweens, Lighting, info, { ClockTime = profile.ClockTime })
	Play(lookTweens, Lighting, info, {
		Brightness = profile.Brightness,
		Ambient = profile.Ambient,
		OutdoorAmbient = profile.OutdoorAmbient,
		ColorShift_Top = profile.SunColor or Color3.new(0, 0, 0), -- tints the sun's light
		EnvironmentSpecularScale = profile.EnvironmentSpecularScale or 1, -- sky reflections on paint and glass
		EnvironmentDiffuseScale = profile.EnvironmentDiffuseScale or 0.4,
	})
	Lighting.GlobalShadows = true
	Lighting.ShadowSoftness = profile.ShadowSoftness or 0.2

	local color = GetOrCreate("ColorCorrectionEffect", COLOR_NAME)
	Play(skyTweens, color, info, { TintColor = profile.TintColor })
	Play(lookTweens, color, info, { Saturation = profile.Saturation, Contrast = profile.Contrast })

	Play(lookTweens, GetOrCreate("BloomEffect", BLOOM_NAME), info, {
		Intensity = profile.BloomIntensity,
		Size = profile.BloomSize,
		Threshold = profile.BloomThreshold,
	})

	if profile.AtmosphereDensity then
		Play(lookTweens, GetOrCreate("Atmosphere", ATMOSPHERE_NAME), info, {
			Density = profile.AtmosphereDensity,
			Color = profile.AtmosphereColor,
			Decay = profile.AtmosphereDecay or profile.AtmosphereColor,
			Haze = profile.AtmosphereHaze or 2,
			Glare = profile.AtmosphereGlare or 0,
			Offset = profile.AtmosphereOffset or 0,
		})
	else
		RemoveIfPresent(ATMOSPHERE_NAME)
	end

	if profile.SunRaysIntensity then
		Play(lookTweens, GetOrCreate("SunRaysEffect", SUN_RAYS_NAME), info, {
			Intensity = profile.SunRaysIntensity,
			Spread = profile.SunRaysSpread or 0.6,
		})
	else
		RemoveIfPresent(SUN_RAYS_NAME)
	end

	if profile.DepthOfFieldFarIntensity then
		local dof = GetOrCreate("DepthOfFieldEffect", DOF_NAME) :: DepthOfFieldEffect
		dof.NearIntensity = 0
		Play(lookTweens, dof, info, {
			FarIntensity = profile.DepthOfFieldFarIntensity,
			FocusDistance = profile.DepthOfFieldFocusDistance,
			InFocusRadius = profile.DepthOfFieldInFocusRadius,
		})
	else
		RemoveIfPresent(DOF_NAME)
	end
end

-- Night Run morning: tween to the sunrise sky and warm tint.
function Look.Sunrise()
	local profile = Config.Looks.NightRun
	TweenSky(profile.SunriseClockTime, profile.SunriseTint)
end

-- Night Run evening: tween back to the night sky and cool tint.
function Look.Dusk()
	local profile = Config.Looks.NightRun
	TweenSky(profile.ClockTime, profile.TintColor)
end

-- Clones the Sound asset, loops and plays it under parent (SoundService by default, which
-- plays it flat for this player on a client). nil when the asset is missing or not a Sound.
function Look.PlayLoop(name: string, parent: Instance?): Sound?
	local sound = Assets.Get(name)
	if not sound then
		return nil
	end
	if not sound:IsA("Sound") then
		sound:Destroy()
		return nil
	end
	sound.Looped = true
	sound.Parent = parent or SoundService
	sound:Play()
	return sound
end

function Look.AddHeadlights(part: BasePart)
	local headlight = Config.Headlight
	local halfX = part.Size.X * 0.35
	local frontZ = -part.Size.Z / 2 -- -Z is the part's front (LookVector)
	for _, side in { -1, 1 } do
		-- Attachment keeps the part's orientation, so Face = Front shines along the part's LookVector.
		local attachment = Instance.new("Attachment")
		attachment.Name = side < 0 and "HeadlightLeft" or "HeadlightRight"
		attachment.Position = Vector3.new(side * halfX, 0, frontZ)
		attachment.Parent = part

		local light = Instance.new("SpotLight")
		light.Face = Enum.NormalId.Front
		light.Range = headlight.Range
		light.Angle = headlight.Angle
		light.Brightness = headlight.Brightness
		light.Color = headlight.Color
		light.Shadows = true
		light.Parent = attachment
	end
end

return Look
