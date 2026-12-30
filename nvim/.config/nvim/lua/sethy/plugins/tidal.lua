return function()
	require("tidal").setup({
		boot = {
			tidal = {
				cmd = "ghci",
				args = {
					"-v0",
					"-package", "tidal",
				},
				file = vim.fn.stdpath("config") .. "/bootfiles/BootTidal.hs",
				enabled = true,
				highlight = {
					type = "stdio",
					styles = {
						osc = { ip = "127.0.0.1", port = 3335 },
						custom = {
							["drums"] = { bg = "#e7b9ed", foreground = "#000000" },
							["2"] = { bg = "#b9edc7", foreground = "#000000" },
						},
						global = { baseName = "CodeHighlight", style = { bg = "#7eaefc", foreground = "#000000" } },
					},
					events = {
						osc = { ip = "127.0.0.1", port = 6013 },
					},
					fps = 30,
				},
			},
			sclang = {
				cmd = "sclang",
				args = {},
				file = vim.fn.stdpath("config") .. "/bootfiles/BootSuperDirt.scd",
				enabled = true,
			},
			split = "v",
		},
		mappings = {
			send_line = { mode = { "i", "n" }, key = "<S-CR>" },
			send_visual = { mode = { "x" }, key = "<S-CR>" },
			send_block = { mode = { "i", "n", "x" }, key = "<M-CR>" },
			send_node = { mode = "n", key = "<leader><CR>" },
			send_silence = { mode = "n", key = "<leader>d" },
			send_hush = { mode = "n", key = "<leader><Esc>" },
		},
		selection_highlight = {
			highlight = { link = "IncSearch" },
			timeout = 150,
		},
	})
end
