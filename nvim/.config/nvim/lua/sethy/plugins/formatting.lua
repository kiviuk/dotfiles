return function()
	local conform = require("conform")
	conform.setup({
		formatters = {
			["markdown-toc"] = {
				condition = function(_, ctx)
					for _, line in ipairs(vim.api.nvim_buf_get_lines(ctx.buf, 0, -1, false)) do
						if line:find("<!%-%- toc %-%->") then
							return true
						end
					end
				end,
			},
			["markdownlint-cli2"] = {
				condition = function(_, ctx)
					local diag = vim.tbl_filter(function(d)
						return d.source == "markdownlint"
					end, vim.diagnostic.get(ctx.buf))
					return #diag > 0
				end,
			},
		},
		formatters_by_ft = {
			javascript = { "biome-check" },
			typescript = { "biome-check" },
			javascriptreact = { "biome-check" },
			typescriptreact = { "biome-check" },
			css = { "biome-check" },
			html = { "prettier" },
			svelte = { "prettier" },
			json = { "biome-check" },
			yaml = { "prettier" },
			graphql = { "prettier" },
			liquid = { "prettier" },
			lua = { "stylua" },
			python = { "ruff_fix", "ruff_format" },
			markdown = { "mdformat", "markdownlint-cli2", "markdown-toc" },
		},
	})

	local function project_ruff(bufnr)
		local root = vim.fs.root(vim.api.nvim_buf_get_name(bufnr), "uv.lock")
		local config = root and vim.fs.joinpath(root, "ruff.toml")
		if not config or vim.fn.filereadable(config) ~= 1 then
			-- An empty override leaves Conform's built-in Ruff formatter settings intact.
			return {}
		end
		return {
			command = "uv",
			prepend_args = { "run", "--no-sync", "ruff", "--config", config },
			cwd = function()
				return root
			end,
			require_cwd = true,
		}
	end
	for _, name in ipairs({ "ruff_fix", "ruff_format", "ruff_organize_imports" }) do
		conform.formatters[name] = project_ruff
	end

	conform.formatters.prettier = {
		args = { "--stdin-filepath", "$FILENAME", "--tab-width", "4", "--use-tabs", "false" },
	}
	conform.formatters.shfmt = { prepend_args = { "-i", "4" } }

	vim.keymap.set({ "n", "v" }, "<leader>mp", function()
		conform.format({ lsp_fallback = true, async = false, timeout_ms = 1000 })
	end, { desc = "Format whole file or range in visual mode" })
	vim.keymap.set("n", "<leader>oi", function()
		conform.format({ formatters = { "ruff_organize_imports" }, async = false, timeout_ms = 1000 })
	end, { desc = "Organize Python imports with Ruff" })
end
