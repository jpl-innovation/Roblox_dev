--!strict
-- Assets: real models, skies and sounds from the artist, imported in Studio into
-- ReplicatedStorage.<Config.Assets.Folder>. Looked up by exact name at runtime. Every call
-- returns nil when the folder or the asset is missing (never yields, never errors), so the
-- caller keeps its block-built version.
--
-- Artist conventions: one Model per asset, named exactly; PrimaryPart at its base centre;
-- FRONT FACES -Z (the PrimaryPart's LookVector); all parts anchored; simple box colliders.
-- Parts named "Tint" carry the main colour, for code to recolour.
-- Models: DeliveryTruck, Cart, PartBox, Garage, ToyCar (children named as Config.Slots),
-- GetawayCar, RoadSegment, Wreck1-3, Roadblock1-2, Stalker. Skies: DaySky, NightSky.
-- Sounds: EngineIdle, EngineHigh, Wind, Heartbeat, StalkerDrone.
--
-- API (server and client; require(ReplicatedStorage.Shared.Assets)):
--   Assets.Has(name: string): boolean
--   Assets.Get(name: string): Instance?    a fresh unparented clone, or nil
--   Assets.Place(name: string, cframe: CFrame, parent: Instance?, footprint: Vector2?): Model?
--       Clones a Model asset and pivots it so its PrimaryPart's base centre sits at cframe,
--       front (-Z) along cframe.LookVector. Without a PrimaryPart the bottom centre of the
--       bounding box is used instead. footprint (studs, X = width, Y = length along Z):
--       first scales the model uniformly (Model:ScaleTo) so its extents fit inside it.
--       nil if missing, not a Model, or it fails to place (a warning is printed).
-- Skies and looped sounds go through Look (Look.Apply, Look.PlayLoop).
-- On the client, ReplicatedStorage may still be replicating early on; wait for
-- game:IsLoaded() before the first lookup.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(script.Parent.Config)

local Assets = {}

-- Every name asked for but not loaded, so the server can list the stand-in blocks still in use.
local missing: { [string]: boolean } = {}

local function Find(name: string): Instance?
	local folder = ReplicatedStorage:FindFirstChild(Config.Assets.Folder)
	local asset = folder and folder:FindFirstChild(name)
	if not asset then
		missing[name] = true
	end
	return asset
end

-- One Output line on the server once the world is built: which models fell back to blocks.
if game:GetService("RunService"):IsServer() then
	task.delay(Config.Assets.StandInReportSeconds, function()
		local names = {}
		for name in missing do
			table.insert(names, name)
		end
		table.sort(names)
		print(string.format("[NightThief] Stand-ins (asked for, no model): %d: %s", #names, table.concat(names, ", ")))
	end)
end

function Assets.Has(name: string): boolean
	return Find(name) ~= nil
end

function Assets.Get(name: string): Instance?
	local asset = Find(name)
	return asset and asset:Clone()
end

-- Returns the model so pcall(Fit, ...) has an error slot that type-checks.
local function Fit(model: Model, cframe: CFrame, footprint: Vector2?): Model
	-- footprint is ignored: the loader's Finish already scales every model to its true stud
	-- size, and measuring extents would count hidden upgrade tiers and helper parts.
	local _ = footprint
	local base: CFrame
	local primary = model.PrimaryPart
	if primary then
		base = primary.CFrame * CFrame.new(0, -primary.Size.Y / 2, 0)
	else
		local box, size = model:GetBoundingBox()
		base = box * CFrame.new(0, -size.Y / 2, 0)
	end
	model:PivotTo(cframe * base:ToObjectSpace(model:GetPivot()))
	return model
end

function Assets.Place(name: string, cframe: CFrame, parent: Instance?, footprint: Vector2?): Model?
	local clone = Assets.Get(name)
	if not clone then
		return nil
	end
	if not clone:IsA("Model") then
		warn(string.format("[NightThief] Asset %s is a %s, not a Model", name, clone.ClassName))
		clone:Destroy()
		return nil
	end
	local ok, err = pcall(Fit, clone, cframe, footprint)
	if not ok then
		warn(string.format("[NightThief] Asset %s failed to place: %s", name, tostring(err)))
		clone:Destroy()
		return nil
	end
	clone.Parent = parent
	return clone
end

return Assets
