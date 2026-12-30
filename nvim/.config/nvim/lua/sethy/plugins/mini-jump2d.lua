return function()
	local jump2d = require("mini.jump2d")
	jump2d.setup()
	require("mini.sessions").setup({
		hooks = require("sethy.core.agentic_sessions").hooks(),
	})

	vim.keymap.set("n", "<leader>qs", function()
		local sessions = require("mini.sessions")
		if vim.v.this_session ~= "" then
			sessions.write()
			return
		end

		vim.ui.input({ prompt = "Session name: " }, function(name)
			name = name and vim.trim(name) or ""
			if name ~= "" then
				sessions.write(name)
			end
		end)
	end, { desc = "Save current session" })
	vim.keymap.set("n", "<leader>ql", function()
		require("mini.sessions").select("read")
	end, { desc = "Pick and load a Neovim session" })
	vim.keymap.set("n", "<CR>", function()
		jump2d.start()
	end, { desc = "Jump to text in visible window" })
	vim.keymap.set("n", "\\", function()
		jump2d.start(jump2d.builtin_opts.query)
	end, { desc = "Search and jump to text" })
end
