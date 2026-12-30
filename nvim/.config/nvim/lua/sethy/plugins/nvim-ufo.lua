return function()
	require("ufo").setup({
		provider_selector = function()
			return { "treesitter", "indent" }
		end,
		open_fold_hl_timeout = 0,
	})

	vim.o.foldenable = true
	vim.o.foldcolumn = "0"
	vim.o.foldlevel = 99
	vim.o.foldlevelstart = 99
	vim.keymap.set("n", "zR", require("ufo").openAllFolds)
	vim.keymap.set("n", "zM", require("ufo").closeAllFolds)
end
