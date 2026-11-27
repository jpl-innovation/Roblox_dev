# Runs the pure layout block of src/client/Ui.luau under standalone Luau with asserts.
import re, subprocess, sys
src = open(sys.argv[1], encoding="utf-8").read()
block = re.search(r"-- BEGIN PURE LAYOUT.*?\n(.*)-- END PURE LAYOUT", src, re.S).group(1)
test = """
local Ui = {}
""" + block + """
local V = function(x, y) return { X = x, Y = y } end
local ui = { ButtonMin = V(96, 44), ButtonMax = V(150, 56), StatMinWidth = 130, StatNarrowMinWidth = 120,
	StatMaxWidth = 200, StatGap = 8, StatHeightMin = 40, StatHeightMax = 64 }
local menu = { Landscape = V(1280, 720), Portrait = V(640, 1220), MaxScale = 1.25 }
local CARD = V(560, 500)
-- name, safe area (CoreUISafeInsets guesses: 58 px top bar; phones also notch/home bar)
local screens = {
	{ "1920x1080", 1920, 1022 }, { "1366x768", 1366, 710 },
	{ "844x390", 844, 332 }, { "844x390 notch", 750, 311 },
	{ "390x844", 390, 705 }, { "390x844 tall", 390, 760 },
}
local function overlap(a, b) -- rects {x,y,w,h}
	return a[1] < b[1] + b[3] and b[1] < a[1] + a[3] and a[2] < b[2] + b[4] and b[2] < a[2] + a[4]
end
for _, s in screens do
	local name, w, h = s[1], s[2], s[3]
	local m = Ui.MenuLayout(w, h, menu)
	assert(m.Canvas.X * m.Scale <= w + 0.5 and m.Canvas.Y * m.Scale <= h + 0.5, name .. " menu fits")
	assert(math.min(CARD.X, CARD.Y) * m.Scale >= 44, name .. " card touch target")
	assert(m.Stacked == (h > w), name .. " stacked only in portrait")
	local l = Ui.HudLayout(w, h, ui)
	assert(l.Button.Y >= 44 and l.Button.X >= 44, name .. " button touch target")
	local modes = { l.Modes.X, l.Modes.Y, l.Button.X, l.Button.Y }
	local shop = { l.Shop.X, l.Shop.Y, l.Button.X, l.Button.Y }
	local stats = { l.Stats.X, l.Stats.Y, l.StatsSize.X, l.StatsSize.Y }
	local rackH = math.max(40, math.min(64, h * 0.07))
	local rack = { 8, l.RackTop, math.max(150, math.min(260, w * 0.2)), rackH }
	assert(not overlap(modes, shop), name .. " modes/shop")
	assert(not overlap(stats, modes) and not overlap(stats, shop), name .. " stats/buttons")
	assert(not overlap(stats, rack) and not overlap(shop, rack), name .. " rack clear")
	assert(l.Stats.X >= 0 and l.Stats.X + l.StatsSize.X <= w, name .. " stats on screen")
	print(string.format("%-14s menu %s x%.2f (card %dx%d) | buttons %dx%d shop@(%d,%d) | pills %dx%d %d/row at (%d,%d) size %dx%d | rack top %d",
		name, m.Stacked and "stacked" or "side", m.Scale, CARD.X * m.Scale, CARD.Y * m.Scale, l.Button.X, l.Button.Y,
		l.Shop.X, l.Shop.Y, l.Pill.X, l.Pill.Y, l.PerRow, l.Stats.X, l.Stats.Y, l.StatsSize.X, l.StatsSize.Y, l.RackTop))
end
print("ui layout ok")
"""
out = sys.argv[3]
open(out, "w", encoding="utf-8").write(test)
sys.exit(subprocess.call([sys.argv[2], out]))
