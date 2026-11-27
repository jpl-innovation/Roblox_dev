-- Only the nearest prompt shows (the server keeps prompts at Config.Tidy.PromptDistance and
-- in line of sight; see Main.server.luau).
game:GetService("ProximityPromptService").MaxPromptsVisible = 1

-- A seated player never sees their own car's "Get in" (Cars.luau names it GetIn). The prompt is
-- the server's, so this only changes it on this screen.
local player = game:GetService("Players").LocalPlayer
local hidden: { ProximityPrompt } = {}

local function Restore()
	for _, prompt in hidden do
		prompt.Enabled = true
	end
	table.clear(hidden)
end

local function Watch(character: Model)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	humanoid:GetPropertyChangedSignal("SeatPart"):Connect(function()
		Restore()
		local car = humanoid.SeatPart and humanoid.SeatPart:FindFirstAncestorWhichIsA("Model")
		if not car then
			return
		end
		for _, prompt in car:GetDescendants() do
			if prompt:IsA("ProximityPrompt") and prompt.Name == "GetIn" then
				prompt.Enabled = false
				table.insert(hidden, prompt)
			end
		end
	end)
end

player.CharacterAdded:Connect(function(character)
	Restore()
	Watch(character)
end)
if player.Character then
	Watch(player.Character)
end
