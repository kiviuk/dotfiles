return function()
	require("solarized-osaka").setup({
		transparent = true,
		terminal_colors = true,
		styles = {
			comments = { italic = true },
			keywords = { italic = false },
			functions = {},
			variables = {},
			sidebars = "dark",
			floats = "dark",
		},
		sidebars = { "qf", "help" },
		day_brightness = 0.3,
		hide_inactive_statusline = false,
		dim_inactive = false,
		lualine_bold = false,
		on_highlights = function(hl, c)
			local prompt = "#2d3149"
			hl.DiagnosticVirtualTextError = { fg = c.red500, bg = c.none }
			hl.DiagnosticVirtualTextWarn = { fg = c.yellow500, bg = c.none }
			hl.TelescopeNormal = { bg = c.bg_dark, fg = c.fg_dark }
			hl.TelescopeBorder = { bg = c.bg_dark, fg = c.bg_dark }
			hl.TelescopePromptNormal = { bg = c.bg_dark }
			hl.TelescopePromptBorder = { bg = c.bg_dark, fg = c.bg_dark }
			hl.TelescopePromptTitle = { bg = prompt, fg = "#2C94DD" }
			hl.TelescopePreviewTitle = { bg = c.bg_dark, fg = c.bg_dark }
			hl.TelescopeResultsTitle = { bg = c.bg_dark, fg = c.bg_dark }
		end,
	})
end
