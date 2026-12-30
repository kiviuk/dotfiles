return function()
	require("ts_context_commentstring").setup({
		enable_autocmd = false,
	})

	require("Comment").setup({
		padding = true,
		sticky = true,
		ignore = "^$",
		pre_hook = function(ctx)
			local ts_pre_hook = require("ts_context_commentstring.integrations.comment_nvim").create_pre_hook()
			local commentstring = ts_pre_hook(ctx)
			if not commentstring then
				local buffer_commentstring = vim.bo.commentstring
				return buffer_commentstring ~= "" and buffer_commentstring or "# %s"
			end
			return commentstring
		end,
	})
end
