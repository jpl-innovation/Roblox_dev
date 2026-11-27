--!strict
-- RoadsideRules: pure maths for the roadside shops (Roadside.server). No Roblox types, so
-- tests/roadside_check.luau runs it with the standalone Luau interpreter.
--
--   RoadsideRules.Wanted(now, period, slots): (string, number)
--       the slot Nuts N Bolts buys at time now (seconds, the same clock on every server): slots
--       in order, each for period seconds; and the seconds until it changes
--   RoadsideRules.NextPaint(index, count): number   the palette index after index (0 = none yet)
local RoadsideRules = {}

function RoadsideRules.Wanted(now: number, period: number, slots: { string }): (string, number)
	return slots[math.floor(now / period) % #slots + 1], period - now % period
end

function RoadsideRules.NextPaint(index: number, count: number): number
	return index % count + 1
end

return RoadsideRules
