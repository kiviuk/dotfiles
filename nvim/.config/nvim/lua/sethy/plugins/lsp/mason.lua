return function()
	local mason = require("mason")
	local mason_lspconfig = require("mason-lspconfig")
	local mason_tool_installer = require("mason-tool-installer")

	mason.setup({
		ui = {
			icons = {
				package_installed = "✓",
				package_pending = "➜",
				package_uninstalled = "✗",
			},
		},
	})

	mason_lspconfig.setup({
		automatic_enable = false,
		ensure_installed = {
			"lua_ls", "ts_ls", "html", "cssls", "tailwindcss", "gopls", "marksman", "ty", "ruff", "rust_analyzer",
		},
	})

	mason_tool_installer.setup({
		run_on_start = false,
		ensure_installed = { "biome", "prettier", "stylua", "isort", "clangd", "denols" },
	})
end
