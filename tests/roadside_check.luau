-- Self-check for src/shared/RoadsideRules.luau. Run from the project folder with the standalone
-- luau interpreter:  luau tests/roadside_check.luau
local R = require("../src/shared/RoadsideRules")

local slots = { "Engine", "Turbo", "Tyres" }
local function wanted(t)
	return (R.Wanted(t, 300, slots))
end

-- Same slot all through one period, the next slot in the next, back to the first after the last.
assert(wanted(0) == "Engine" and wanted(299.9) == "Engine")
assert(wanted(300) == "Turbo" and wanted(600) == "Tyres" and wanted(900) == "Engine")
-- Every slot comes round, none is skipped.
local seen = {}
for t = 0, 3000, 300 do
	seen[wanted(t)] = true
end
assert(seen.Engine and seen.Turbo and seen.Tyres)
-- Seconds until the change.
local _, left = R.Wanted(1210, 300, slots)
assert(left == 290)

-- Paint cycles 1..count, starting from 0 (never painted).
assert(R.NextPaint(0, 3) == 1 and R.NextPaint(1, 3) == 2 and R.NextPaint(3, 3) == 1)

print("ROADSIDE CHECK OK")
