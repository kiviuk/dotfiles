return function()
	vim.keymap.set("n", "<leader>u", vim.cmd.UndotreeToggle, { desc = "Toggle Undo Tree" })
	vim.keymap.set("n", "<leader>uo", vim.cmd.UndotreeShow, { desc = "Open Undo Tree" })
end
