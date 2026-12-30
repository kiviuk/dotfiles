local M = {}

local github = function(repo)
	return "https://github.com/" .. repo .. ".git"
end

local plugins = {
	{ src = github("numToStr/Comment.nvim"), name = "Comment.nvim", version = "master" },
	{ src = github("L3MON4D3/LuaSnip"), name = "LuaSnip", version = "master" },
	{ src = github("carlos-algms/agentic.nvim"), name = "agentic.nvim", version = "main" },
	{ src = github("saghen/blink.cmp"), name = "blink.cmp", version = vim.version.range("1.*") },
	{ src = github("nvim-zh/colorful-winsep.nvim"), name = "colorful-winsep.nvim", version = "main" },
	{ src = github("stevearc/conform.nvim"), name = "conform.nvim", version = "master" },
	{ src = github("zbirenbaum/copilot.lua"), name = "copilot.lua", version = "master" },
	{ src = github("MarcusSanchez/crease.nvim"), name = "crease.nvim", version = "main" },
	{ src = github("andots/darkmodern.nvim"), name = "darkmodern.nvim", version = "main" },
	{ src = github("dmtrKovalenko/fff.nvim"), name = "fff.nvim", version = "main" },
	{ src = github("rafamadriz/friendly-snippets"), name = "friendly-snippets", version = "main" },
	{ src = github("ThePrimeagen/git-worktree.nvim"), name = "git-worktree.nvim", version = "master" },
	{ src = "https://codeberg.org/MrReason/tidal.nvim.git", name = "tidal.nvim", version = "develop" },
	{ src = github("lewis6991/gitsigns.nvim"), name = "gitsigns.nvim", version = "main" },
	{ src = github("nvim-lualine/lualine.nvim"), name = "lualine.nvim", version = "master" },
	{ src = github("mason-org/mason-lspconfig.nvim"), name = "mason-lspconfig.nvim", version = "main" },
	{ src = github("WhoIsSethDaniel/mason-tool-installer.nvim"), name = "mason-tool-installer.nvim", version = "main" },
	{ src = github("mason-org/mason.nvim"), name = "mason.nvim", version = "main" },
	{ src = github("echasnovski/mini.nvim"), name = "mini.nvim", version = "main" },
	{ src = github("echasnovski/mini.surround"), name = "mini.surround", version = "main" },
	{ src = github("mfussenegger/nvim-lint"), name = "nvim-lint", version = "master" },
	{ src = github("antosha417/nvim-lsp-file-operations"), name = "nvim-lsp-file-operations", version = "master" },
	{ src = github("neovim/nvim-lspconfig"), name = "nvim-lspconfig", version = "master" },
	{ src = github("nvim-tree/nvim-tree.lua"), name = "nvim-tree.lua", version = "master" },
	{ src = github("nvim-treesitter/nvim-treesitter"), name = "nvim-treesitter", version = "main" },
	{ src = github("HiPhish/rainbow-delimiters.nvim"), name = "rainbow-delimiters.nvim", version = "master" },
	{ src = github("nvim-treesitter/nvim-treesitter-textobjects"), name = "nvim-treesitter-textobjects", version = "main" },
	{ src = github("windwp/nvim-ts-autotag"), name = "nvim-ts-autotag", version = "main" },
	{ src = github("JoosepAlviste/nvim-ts-context-commentstring"), name = "nvim-ts-context-commentstring", version = "main" },
	{ src = github("nvim-tree/nvim-web-devicons"), name = "nvim-web-devicons", version = "master" },
	{ src = github("stevearc/oil.nvim"), name = "oil.nvim", version = "master" },
	{ src = github("nvim-lua/plenary.nvim"), name = "plenary.nvim", version = "master" },
	{ src = github("MeanderingProgrammer/render-markdown.nvim"), name = "render-markdown.nvim", version = "main" },
	{ src = github("folke/snacks.nvim"), name = "snacks.nvim", version = "main" },
	{ src = github("craftzdog/solarized-osaka.nvim"), name = "solarized-osaka.nvim", version = "main" },
	{ src = github("nvim-telescope/telescope-fzf-native.nvim"), name = "telescope-fzf-native.nvim", version = "main" },
	{ src = github("andrew-george/telescope-themes"), name = "telescope-themes", version = "main" },
	{ src = github("nvim-telescope/telescope.nvim"), name = "telescope.nvim", version = "master" },
	{ src = github("folke/todo-comments.nvim"), name = "todo-comments.nvim", version = "main" },
	{ src = github("tiagovla/tokyodark.nvim"), name = "tokyodark.nvim", version = "master" },
	{ src = github("folke/trouble.nvim"), name = "trouble.nvim", version = "main" },
	{ src = github("mbbill/undotree"), name = "undotree", version = "master" },
	{ src = github("tpope/vim-fugitive"), name = "vim-fugitive", version = "master" },
	{ src = github("tpope/vim-repeat"), name = "vim-repeat", version = "master" },
	{ src = github("folke/which-key.nvim"), name = "which-key.nvim", version = "main" },
	{ src = github("folke/zen-mode.nvim"), name = "zen-mode.nvim", version = "main" },
}

local build_steps = {
	["nvim-treesitter"] = function()
		vim.cmd("TSUpdate")
	end,
	["telescope-fzf-native.nvim"] = function(data)
		local result = vim.system({ "make" }, { cwd = data.path, text = true }):wait()
		if result.code ~= 0 then
			error(("telescope-fzf-native make failed: %s"):format(result.stderr or result.stdout or ""))
		end
	end,
	["fff.nvim"] = function()
		require("fff.download").download_or_build_binary()
	end,
}

-- Only plugins required for the first rendered frame stay on startup rtp.
local eager_packs = {
	["tokyodark.nvim"] = true,
	["snacks.nvim"] = true,
	["nvim-treesitter"] = true,
	["tidal.nvim"] = true,
}

local eager_modules = {
	"sethy.plugins.tokyodark",
	"sethy.plugins.snacks",
	"sethy.plugins.treesitter",
	"sethy.plugins.tidal",
}

local lsp_filetypes = {
	"python",
	"bash",
	"sh",
	"zsh",
	"lua",
	"html",
	"css",
	"scss",
	"less",
	"javascript",
	"javascriptreact",
	"typescript",
	"typescriptreact",
	"rust",
	"svelte",
	"vue",
	"markdown",
	"c",
	"cpp",
	"objc",
	"objcpp",
	"cuda",
	"proto",
}

local autotag_filetypes = {
	"html",
	"javascript",
	"typescript",
	"javascriptreact",
	"typescriptreact",
	"svelte",
	"vue",
	"xml",
	"markdown",
	"php",
	"astro",
	"glimmer",
	"handlebars",
	"hbs",
	"templ",
}

local markdown_filetypes = { "markdown", "md", "norg", "rmd", "org", "AgenticChat" }
local lint_filetypes = { "javascript", "typescript", "javascriptreact", "typescriptreact" }

local packed = {}
local loaded = {}
local stub_cmds = {}
local stub_keys = {}

local function packadd_once(name)
	if packed[name] then
		return
	end
	packed[name] = true
	vim.cmd.packadd({ vim.fn.escape(name, " "), magic = { file = false } })
end

local function clear_stubs(id)
	for _, cmd in ipairs(stub_cmds[id] or {}) do
		pcall(vim.api.nvim_del_user_command, cmd)
	end
	stub_cmds[id] = nil

	for _, entry in ipairs(stub_keys[id] or {}) do
		local modes = type(entry[1]) == "table" and entry[1] or { entry[1] }
		for _, mode in ipairs(modes) do
			pcall(vim.keymap.del, mode, entry[2])
		end
	end
	stub_keys[id] = nil
end

local features = {
	lualine = {
		packs = { "nvim-web-devicons", "lualine.nvim" },
		module = "sethy.plugins.lualine",
	},
	colorscheme = {
		packs = { "solarized-osaka.nvim" },
		module = "sethy.plugins.colorscheme",
	},
	darkmodern = {
		packs = { "darkmodern.nvim" },
		module = "sethy.plugins.darkmodern",
	},
	telescope = {
		packs = {
			"plenary.nvim",
			"nvim-web-devicons",
			"telescope-fzf-native.nvim",
			"telescope-themes",
			"telescope.nvim",
		},
		module = "sethy.plugins.telescope",
	},
	["git-worktree"] = {
		packs = { "plenary.nvim", "git-worktree.nvim" },
		setup = function()
			M.load("telescope")
			require("git-worktree").setup()
			require("telescope").load_extension("git_worktree")
			vim.keymap.set("n", "<leader>wl", function()
				require("telescope").extensions.git_worktree.git_worktrees()
			end, { desc = "list Git Worktree" })
			vim.keymap.set("n", "<leader>wc", function()
				require("telescope").extensions.git_worktree.create_git_worktree()
			end, { desc = "Create Git Worktree Branches" })
		end,
	},
	fugitive = {
		packs = { "vim-fugitive" },
		setup = function()
			vim.keymap.set("n", "<leader>gg", "<cmd>tabnew | Git | only<cr>", { desc = "Fugitive fullscreen tab" })
			local fugitive_group = vim.api.nvim_create_augroup("myFugitive", { clear = true })
			vim.api.nvim_create_autocmd("BufWinEnter", {
				group = fugitive_group,
				pattern = "*",
				callback = function()
					if vim.bo.ft ~= "fugitive" then
						return
					end

					local bufnr = vim.api.nvim_get_current_buf()
					local opts = { buffer = bufnr, remap = false }
					vim.keymap.set("n", "<leader>P", function()
						vim.cmd.Git("push")
					end, opts)
					vim.keymap.set("n", "<leader>p", function()
						vim.cmd.Git({ args = { "pull", "--rebase" } })
					end, opts)
					vim.keymap.set("n", "<leader>t", ":Git push -u origin ", opts)
				end,
			})
		end,
	},
	gitsigns = {
		packs = { "gitsigns.nvim" },
		module = "sethy.plugins.gitstuff",
		after = function()
			local gs = require("gitsigns")
			for _, buf in ipairs(vim.api.nvim_list_bufs()) do
				if vim.api.nvim_buf_is_loaded(buf)
					and vim.bo[buf].buftype == ""
					and vim.api.nvim_buf_get_name(buf) ~= ""
				then
					pcall(gs.attach, buf)
				end
			end
		end,
	},
	["nvim-tree"] = {
		packs = { "nvim-web-devicons", "nvim-tree.lua" },
		module = "sethy.plugins.nvim-tree",
	},
	oil = {
		packs = { "nvim-web-devicons", "oil.nvim" },
		module = "sethy.plugins.oil",
	},
	["lsp-file-operations"] = {
		packs = { "plenary.nvim", "nvim-lsp-file-operations" },
		setup = function()
			require("lsp-file-operations").setup()
		end,
	},
	lspconfig = {
		packs = { "vim-repeat", "nvim-lspconfig" },
		module = "sethy.plugins.lsp.lspconfig",
	},
	mason = {
		packs = { "mason.nvim", "mason-lspconfig.nvim", "mason-tool-installer.nvim" },
		module = "sethy.plugins.lsp.mason",
	},
	["blink-cmp"] = {
		packs = { "friendly-snippets", "LuaSnip", "blink.cmp" },
		module = "sethy.plugins.blink-cmp",
	},
	copilot = {
		packs = { "copilot.lua" },
		module = "sethy.plugins.copilot",
	},
	agentic = {
		packs = { "agentic.nvim" },
		module = "sethy.plugins.agentic",
	},
	fff = {
		packs = { "fff.nvim" },
		module = "sethy.plugins.fff",
	},
	trouble = {
		packs = { "nvim-web-devicons", "trouble.nvim" },
		module = "sethy.plugins.trouble",
	},
	undotree = {
		packs = { "undotree" },
		module = "sethy.plugins.undotree",
	},
	["zen-mode"] = {
		packs = { "zen-mode.nvim" },
		module = "sethy.plugins.zen-mode",
	},
	formatting = {
		packs = { "conform.nvim" },
		module = "sethy.plugins.formatting",
	},
	linting = {
		packs = { "nvim-lint" },
		module = "sethy.plugins.linting",
		after = function()
			require("lint").try_lint()
		end,
	},
	["render-markdown"] = {
		packs = { "nvim-web-devicons", "render-markdown.nvim" },
		module = "sethy.plugins.render-markdown",
	},
	["ts-autotag"] = {
		packs = { "nvim-ts-autotag" },
		setup = function()
			require("nvim-ts-autotag").setup({
				opts = {
					enable_close = true,
					enable_rename = true,
					enable_close_on_slash = false,
				},
				per_filetype = {
					html = { enable_close = true },
					typescriptreact = { enable_close = true },
				},
			})
		end,
	},
	comment = {
		packs = { "nvim-ts-context-commentstring", "Comment.nvim" },
		module = "sethy.plugins.comment",
	},
	["mini-surround"] = {
		packs = { "vim-repeat", "mini.surround" },
		module = "sethy.plugins.mini-surround",
	},
	["mini-jump2d"] = {
		packs = { "mini.nvim" },
		module = "sethy.plugins.mini-jump2d",
	},
	["treesitter-textobjects"] = {
		packs = { "nvim-treesitter-textobjects" },
		module = "sethy.plugins.treesitter-textobjects",
	},
	["todo-comments"] = {
		packs = { "plenary.nvim", "todo-comments.nvim" },
		module = "sethy.plugins.todo-comments",
	},
	crease = {
		packs = { "crease.nvim" },
		module = "sethy.plugins.crease",
	},
	["rainbow-delimiters"] = {
		packs = { "rainbow-delimiters.nvim" },
		module = "sethy.plugins.rainbow-delimiters",
		after = function()
			local config = require("rainbow-delimiters.config")
			local lib = require("rainbow-delimiters.lib")
			for _, buf in ipairs(vim.api.nvim_list_bufs()) do
				if vim.api.nvim_buf_is_loaded(buf) and vim.treesitter.highlighter.active[buf] then
					local lang = vim.treesitter.language.get_lang(vim.bo[buf].filetype)
					if lang and config.enabled_for(lang) and config.enabled_when(buf) then
						pcall(lib.attach, buf)
					end
				end
			end
		end,
	},
	["colorful-winsep"] = {
		packs = { "colorful-winsep.nvim" },
		module = "sethy.plugins.colorful-winsep",
	},
	["which-key"] = {
		packs = { "which-key.nvim" },
		module = "sethy.plugins.which-key",
	},
}

function M.load(id)
	if loaded[id] then
		return
	end
	local spec = assert(features[id], ("unknown lazy plugin feature: %s"):format(tostring(id)))
	loaded[id] = true
	clear_stubs(id)

	for _, name in ipairs(spec.packs or {}) do
		packadd_once(name)
	end

	if spec.module then
		local setup = require(spec.module)
		assert(type(setup) == "function", ("plugin config %s must return a setup function"):format(spec.module))
		setup()
	elseif spec.setup then
		spec.setup()
	end

	if spec.after then
		spec.after()
	end
end

local function on_cmd(cmds, id, before)
	stub_cmds[id] = stub_cmds[id] or {}
	for _, name in ipairs(cmds) do
		table.insert(stub_cmds[id], name)
		vim.api.nvim_create_user_command(name, function(ctx)
			if before then
				before(ctx)
			end
			M.load(id)
			local cmd = {
				cmd = name,
				args = ctx.fargs,
				bang = ctx.bang,
				mods = ctx.smods,
			}
			if ctx.range == 1 then
				cmd.range = { ctx.line1 }
			elseif ctx.range == 2 then
				cmd.range = { ctx.line1, ctx.line2 }
			elseif ctx.count ~= -1 then
				cmd.count = ctx.count
			end
			vim.cmd(cmd)
		end, { nargs = "*", range = true, bang = true })
	end
end

local function on_keys(entries, id, before)
	stub_keys[id] = stub_keys[id] or {}
	for _, entry in ipairs(entries) do
		local mode, lhs, desc = entry[1], entry[2], entry[3]
		table.insert(stub_keys[id], { mode, lhs })
		vim.keymap.set(mode, lhs, function()
			if before then
				before()
			end
			M.load(id)
			local keys = vim.api.nvim_replace_termcodes(lhs, true, false, true)
			vim.api.nvim_feedkeys(keys, "mi", false)
		end, { desc = desc })
	end
end

local function has_real_file_buf()
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_loaded(buf)
			and vim.bo[buf].buftype == ""
			and vim.api.nvim_buf_get_name(buf) ~= ""
		then
			return true
		end
	end
	return false
end

local function has_treesitter_buf()
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_loaded(buf) and vim.treesitter.highlighter.active[buf] then
			return true
		end
	end
	return false
end

local function register_lazy_triggers()
	local group = vim.api.nvim_create_augroup("SethyLazyPacks", { clear = true })

	-- Colorschemes loaded only when switched to or previewed.
	vim.api.nvim_create_autocmd("ColorSchemePre", {
		group = group,
		pattern = "solarized-osaka",
		once = true,
		callback = function()
			M.load("colorscheme")
		end,
	})
	vim.api.nvim_create_autocmd("ColorSchemePre", {
		group = group,
		pattern = "darkmodern",
		once = true,
		callback = function()
			M.load("darkmodern")
		end,
	})

	local function load_extra_themes()
		M.load("colorscheme")
		M.load("darkmodern")
	end

	on_cmd({ "Telescope" }, "telescope", function(ctx)
		if ctx.fargs[1] == "themes" then
			load_extra_themes()
		end
	end)
	on_keys({
		{ "n", "<leader>ff", "Fuzzy find files" },
		{ "n", "<leader>fu", "Uncommitted files" },
		{ "n", "<leader>fb", "List buffers by recency" },
		{ "n", "<leader>fr", "Recent files" },
		{ "n", "<leader>fs", "Find string (live grep)" },
		{ "n", "<leader>fc", "Find string under cursor" },
		{ "n", "<leader>,", "Fuzzy find in current buffer" },
		{ "n", "<leader>.", "Fuzzy search Neovim README" },
		{ "n", "<leader>pr", "Recent files (top 20)" },
		{ "n", "<leader>pWs", "Find Connected Words under cursor" },
	}, "telescope")
	on_keys({ { "n", "<leader>ft", "Find todos" } }, "telescope", function()
		M.load("todo-comments")
	end)
	on_keys({ { "n", "<leader>ths", "Theme Switcher" } }, "telescope", load_extra_themes)

	on_keys({
		{ "n", "<leader>wl", "list Git Worktree" },
		{ "n", "<leader>wc", "Create Git Worktree Branches" },
	}, "git-worktree")

	on_cmd({
		"Git", "G", "Gdiffsplit", "Gvdiffsplit", "Gread", "Gwrite",
		"Ggrep", "GMove", "GDelete", "GBrowse", "Gclog", "Gllog",
	}, "fugitive")
	on_keys({ { "n", "<leader>gg", "Fugitive fullscreen tab" } }, "fugitive")
	vim.api.nvim_create_autocmd("BufReadCmd", {
		group = group,
		pattern = "fugitive://*",
		once = true,
		callback = function()
			M.load("fugitive")
		end,
	})

	on_cmd({ "Gitsigns" }, "gitsigns")

	on_cmd({
		"NvimTreeToggle", "NvimTreeOpen", "NvimTreeClose", "NvimTreeFocus",
		"NvimTreeFindFile", "NvimTreeFindFileToggle", "NvimTreeCollapse",
		"NvimTreeRefresh", "NvimTreeScope",
	}, "nvim-tree")
	on_keys({
		{ "n", "<leader>xe", "Choose PyCharm scope in NvimTree" },
		{ "n", "<leader>xx", "Toggle NvimTree and reveal current file" },
		{ "n", "<leader>eX", "Toggle file explorer" },
		{ "n", "<leader>ec", "Collapse file explorer" },
		{ "n", "<leader>er", "Refresh file explorer" },
	}, "nvim-tree")

	on_cmd({ "Oil" }, "oil")
	on_keys({
		{ "n", "-", "Open parent directory" },
		{ "n", "<leader>-", "Toggle Oil float" },
	}, "oil")

	on_cmd({
		"Mason", "MasonInstall", "MasonUpdate", "MasonUninstall",
		"MasonUninstallAll", "MasonLog", "MasonToolsInstall",
		"MasonToolsUpdate", "MasonToolsClean",
	}, "mason")

	on_cmd({ "BlinkCmp" }, "blink-cmp")
	vim.api.nvim_create_autocmd({ "InsertEnter", "CmdlineEnter" }, {
		group = group,
		once = true,
		callback = function()
			M.load("blink-cmp")
		end,
	})

	on_cmd({ "Copilot" }, "copilot")
	vim.api.nvim_create_autocmd("InsertEnter", {
		group = group,
		once = true,
		callback = function()
			M.load("copilot")
		end,
	})

	on_keys({
		{ "n", "<leader>pp", "Toggle Pi ACP chat" },
		{ "n", "<leader>pq", "Restore a Pi ACP session" },
		{ "v", "<leader>ax", "Add exact visual selection to Pi chat context" },
		{ "v", "<leader>ak", "Ask Pi to add a comment above the selection" },
		{ { "n", "v" }, "<leader>af", "Add current file to Pi chat context" },
	}, "agentic")

	on_cmd({ "FFFind", "FFFScan", "FFFRefreshGit", "FFFDebug", "FFFLiveGrep" }, "fff")
	on_keys({
		{ "n", "<leader>pf", "Open file picker" },
		{ "n", "<leader>ps", "Live fffuzy grep word" },
		{ "n", "<leader>pgf", "Find files in git root" },
		{ "n", "<leader>pcf", "Find files in specified path" },
	}, "fff")

	on_cmd({ "Trouble" }, "trouble")
	on_keys({
		{ "n", "<leader>xw", "Open trouble workspace diagnostics" },
		{ "n", "<leader>xd", "Open trouble document diagnostics" },
		{ "n", "<leader>xq", "Open trouble quickfix list" },
		{ "n", "<leader>xl", "Open trouble location list" },
		{ "n", "<leader>xt", "Open todos in trouble" },
	}, "trouble", function()
		M.load("todo-comments")
	end)

	on_cmd({ "UndotreeToggle", "UndotreeShow", "UndotreeHide", "UndotreeFocus", "UndotreePersistUndo" }, "undotree")
	on_keys({
		{ "n", "<leader>u", "Toggle Undo Tree" },
		{ "n", "<leader>uo", "Open Undo Tree" },
	}, "undotree")

	on_cmd({ "ZenMode" }, "zen-mode")
	on_keys({ { "n", "<leader>zz", "Toggle Zen mode" } }, "zen-mode")

	on_cmd({ "ConformInfo" }, "formatting")
	on_keys({
		{ { "n", "v" }, "<leader>mp", "Format whole file or range in visual mode" },
		{ "n", "<leader>oi", "Organize Python imports with Ruff" },
	}, "formatting")

	on_keys({ { "n", "<leader>l", "Trigger linting for current file" } }, "linting")
	vim.api.nvim_create_autocmd("FileType", {
		group = group,
		pattern = lint_filetypes,
		once = true,
		callback = function()
			vim.schedule(function()
				M.load("linting")
			end)
		end,
	})

	on_cmd({ "RenderMarkdown" }, "render-markdown")
	vim.api.nvim_create_autocmd("FileType", {
		group = group,
		pattern = markdown_filetypes,
		once = true,
		callback = function()
			M.load("render-markdown")
		end,
	})

	vim.api.nvim_create_autocmd("FileType", {
		group = group,
		pattern = autotag_filetypes,
		once = true,
		callback = function()
			vim.schedule(function()
				M.load("ts-autotag")
			end)
		end,
	})

	on_keys({
		{ "n", "gcc", "Comment toggle current line" },
		{ "n", "gbc", "Comment toggle current block" },
		{ { "n", "x" }, "gc", "Comment toggle linewise" },
		{ { "n", "x" }, "gb", "Comment toggle blockwise" },
		{ "n", "gcO", "Comment insert above" },
		{ "n", "gco", "Comment insert below" },
		{ "n", "gcA", "Comment insert end of line" },
	}, "comment")

	on_keys({
		{ { "n", "x" }, "sa", "Add surrounding" },
		{ "n", "ds", "Delete surrounding" },
		{ "n", "sf", "Find surrounding (right)" },
		{ "n", "sF", "Find surrounding (left)" },
		{ "n", "sh", "Highlight surrounding" },
		{ "n", "ca", "Replace surrounding" },
		{ "n", "sn", "Update surrounding lines" },
		{ "n", "ys", "Surround (vim-surround style)" },
		{ "n", "yss", "Surround line (vim-surround style)" },
		{ "x", "S", "Surround selection (vim-surround style)" },
	}, "mini-surround")

	on_keys({
		{ "n", "<CR>", "Jump to text in visible window" },
		{ "n", "\\", "Search and jump to text" },
		{ "n", "<leader>qs", "Save current session" },
		{ "n", "<leader>ql", "Pick and load a Neovim session" },
	}, "mini-jump2d")

	-- Operator-pending textobjects must run synchronously without exiting o-mode via feedkeys.
	local ts_select_keys = {
		{ "af", "@function.outer", "Select around function" },
		{ "if", "@function.inner", "Select inside function" },
		{ "ar", "@return.outer", "Select around return statement" },
		{ "aC", "@call.outer", "Select around call" },
		{ "iC", "@call.inner", "Select inside call arguments" },
		{ "ac", "@class.outer", "Select around class, including decorators" },
		{ "ic", "@class.inner", "Select inside class" },
		{ "a=", "@assignment.outer", "Select around assignment" },
		{ "i=", "@assignment.rhs", "Select assignment value" },
		{ "aa", "@parameter.outer", "Select around parameter or initializer entry" },
		{ "ia", "@parameter.inner", "Select inside parameter or initializer entry" },
	}
	for _, entry in ipairs(ts_select_keys) do
		local lhs, query, desc = entry[1], entry[2], entry[3]
		vim.keymap.set({ "x", "o" }, lhs, function()
			M.load("treesitter-textobjects")
			require("nvim-treesitter-textobjects.select").select_textobject(query, "textobjects")
		end, { desc = desc })
	end
	on_keys({
		{ "n", "vl", "Select assignment left-hand side" },
		{ "n", "vr", "Select assignment right-hand side" },
		{ "n", "cl", "Change assignment left-hand side" },
		{ "n", "cr", "Change assignment right-hand side" },
	}, "treesitter-textobjects")

	on_cmd({ "TodoQuickFix", "TodoLocList", "TodoFzfLua" }, "todo-comments")
	on_cmd({ "TodoTelescope" }, "todo-comments", function()
		M.load("telescope")
	end)
	on_cmd({ "TodoTrouble" }, "todo-comments", function()
		M.load("trouble")
	end)
	on_keys({ { "n", "<leader>lx", "Toggle LSP virtual text" } }, "lspconfig")
	vim.api.nvim_create_autocmd("FileType", {
		group = group,
		pattern = lsp_filetypes,
		once = true,
		callback = function()
			vim.schedule(function()
				M.load("lspconfig")
			end)
		end,
	})

	vim.api.nvim_create_autocmd("WinNew", {
		group = group,
		once = true,
		callback = function()
			M.load("colorful-winsep")
		end,
	})

	-- Defer non-critical UI and file-attached plugins until after the first frame.
	local function ensure_rainbow_on_ts()
		if has_treesitter_buf() then
			M.load("rainbow-delimiters")
			return
		end
		local rb_id
		rb_id = vim.api.nvim_create_autocmd("FileType", {
			group = group,
			callback = function(ev)
				if vim.treesitter.highlighter.active[ev.buf] then
					pcall(vim.api.nvim_del_autocmd, rb_id)
					vim.schedule(function()
						M.load("rainbow-delimiters")
					end)
				end
			end,
		})
	end

	local function load_file_plugins()
		if has_real_file_buf() then
			M.load("gitsigns")
			ensure_rainbow_on_ts()
			M.load("crease")
			vim.defer_fn(function()
				M.load("todo-comments")
			end, 60)
		else
			vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
				group = group,
				once = true,
				callback = function()
					vim.schedule(load_file_plugins)
				end,
			})
		end
	end

	vim.api.nvim_create_autocmd("VimEnter", {
		group = group,
		once = true,
		callback = function()
			if vim.fn.argc() > 0 and vim.fn.isdirectory(vim.fn.argv(0)) == 1 then
				M.load("oil")
			end
			vim.schedule(function()
				M.load("lualine")
				load_file_plugins()
				vim.defer_fn(function()
					M.load("which-key")
				end, 80)
			end)
		end,
	})
end

local function install_build_hooks()
	vim.api.nvim_create_autocmd("PackChanged", {
		group = vim.api.nvim_create_augroup("SethyVimPackBuilds", { clear = true }),
		callback = function(event)
			local data = event.data
			if data.kind ~= "install" and data.kind ~= "update" then
				return
			end

			local build = build_steps[data.spec.name]
			if not build then
				return
			end

			local ok, err = pcall(function()
				packadd_once(data.spec.name)
				build(data)
			end)
			if not ok then
				vim.notify(("vim.pack build failed for %s: %s"):format(data.spec.name, err), vim.log.levels.ERROR)
				error(err)
			end
		end,
	})
end

function M.setup()
	assert(type(vim.pack) == "table" and type(vim.pack.add) == "function", "Neovim 0.12+ with vim.pack is required")
	install_build_hooks()
	vim.pack.add(plugins, {
		confirm = false,
		load = function(plug)
			local name = plug.spec.name
			if eager_packs[name] then
				packed[name] = true
				-- bang = true lets Neovim source plugin/ once during startup instead of twice.
				vim.cmd.packadd({ vim.fn.escape(name, " "), bang = true, magic = { file = false } })
			end
		end,
	})

	for _, module in ipairs(eager_modules) do
		local setup = require(module)
		assert(type(setup) == "function", ("plugin config %s must return a setup function"):format(module))
		setup()
	end

	register_lazy_triggers()

	vim.api.nvim_create_user_command("VimPackUpdate", function()
		vim.pack.update()
	end, { desc = "Review and apply vim.pack plugin updates" })
end

return M
