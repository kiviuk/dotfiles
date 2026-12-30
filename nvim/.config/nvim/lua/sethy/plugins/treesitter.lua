local configured_parsers = {
	"json", "javascript", "typescript", "tsx", "go", "yaml", "html", "css", "python",
	"http", "prisma", "svelte", "graphql", "bash", "vim", "dockerfile",
	"gitignore", "query", "vimdoc", "c", "java", "rust", "ron", "scala", "tlaplus",
}

return function()
	vim.api.nvim_create_user_command("TSInstallConfigured", function()
		require("nvim-treesitter").install(configured_parsers)
	end, { desc = "Install configured Treesitter parsers" })

	vim.api.nvim_create_autocmd("FileType", {
		pattern = "*",
		callback = function(args)
			local buf = args.buf
			local ft = vim.bo[buf].filetype
			local lang = vim.treesitter.language.get_lang(ft)
			if not lang then
				return
			end

			local parser_started = pcall(vim.treesitter.start, buf, lang)
			if parser_started and ft ~= "yaml" and ft ~= "markdown" and ft ~= "scala" then
				vim.bo[buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
				vim.bo[buf].smartindent = false
				vim.bo[buf].cindent = false
			end
		end,
	})
end
