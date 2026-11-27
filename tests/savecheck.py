"""Runs PlayerData's built-in save self-test outside Studio.

Stitches src/shared/Config.luau, src/shared/Parts.luau and PlayerData.luau (up to Refresh, which
covers Sanitize, Serialize and their asserts) behind tiny Roblox stubs, then runs it with the
standalone Luau interpreter. Usage, from the project folder:
    python tests/savecheck.py path/to/luau.exe
Prints SELF-CHECK OK on success.
"""
import pathlib
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
STUBS = r'''
local mods = {}
local function node(name) return setmetatable({ __name = name }, { __index = function(t, k)
	if k == "WaitForChild" then return function(_, n) return node(n) end end
	return node(k)
end }) end
local require = function(n) return mods[n.__name] end
local guid = 0
local services = {
	ReplicatedStorage = node("RS"),
	HttpService = { GenerateGUID = function() guid += 1 return "guid" .. guid end },
	DataStoreService = { GetDataStore = function() error("no datastores") end },
	RunService = { IsStudio = function() return true end },
	Players = {},
}
game = { GetService = function(_, n) return services[n] end }
Color3 = { fromRGB = function() return {} end, new = function() return {} end }
-- Any other Roblox value type Config builds (Vector2, UDim2, ColorSequence...): constructors return {}.
local function valueType() return setmetatable({}, { __index = function() return function() return {} end end }) end
Vector3 = { new = function() return {} end }
Vector2 = valueType()
UDim = valueType()
UDim2 = valueType()
ColorSequence = valueType()
ColorSequenceKeypoint = valueType()
NumberSequence = valueType()
NumberSequenceKeypoint = valueType()
NumberRange = valueType()
CFrame = valueType()
Rect = valueType()
BrickColor = valueType()
TweenInfo = valueType()
Font = valueType()
Enum = setmetatable({}, { __index = function() return setmetatable({}, { __index = function() return {} end }) end })
warn = function() end
Random = { new = function() return { NextNumber = function() return math.random() end } end }
'''


def module(name: str, path: pathlib.Path) -> str:
    return f"mods.{name} = (function()\n{path.read_text(encoding='utf-8')}\nend)()\n"


def main() -> None:
    luau = sys.argv[1] if len(sys.argv) > 1 else "luau"
    data = (ROOT / "src/server/PlayerData.luau").read_text(encoding="utf-8").replace("--!strict", "", 1)
    data = data[: data.index("local function Refresh(")]
    source = STUBS + module("Config", ROOT / "src/shared/Config.luau") + module("Parts", ROOT / "src/shared/Parts.luau")
    source += "do\n" + data + '\nend\nprint("SELF-CHECK OK")\n'
    with tempfile.TemporaryDirectory() as tmp:
        script = pathlib.Path(tmp) / "savecheck.luau"
        script.write_text(source, encoding="utf-8")
        sys.exit(subprocess.run([luau, str(script)]).returncode)


if __name__ == "__main__":
    main()
