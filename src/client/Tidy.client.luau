-- Only the nearest prompt shows (the server keeps prompts at Config.Tidy.PromptDistance and
-- in line of sight; see Main.server.luau).
game:GetService("ProximityPromptService").MaxPromptsVisible = 1
