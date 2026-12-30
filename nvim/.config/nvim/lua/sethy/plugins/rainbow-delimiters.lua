return function()
	vim.g.rainbow_delimiters = {
		strategy = {
			[""] = "rainbow-delimiters.strategy.global",
		},
		query = {
			[""] = "rainbow-delimiters",
		},
		highlight = {
			"RainbowDelimiterYellow",
            "RainbowDelimiterRed",
			"RainbowDelimiterBlue",
			"RainbowDelimiterOrange",
			"RainbowDelimiterGreen",
			"RainbowDelimiterViolet",
			"RainbowDelimiterCyan",
		},
	}
end
