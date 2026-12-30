return function()
		local telescope = require("telescope")
		local actions = require("telescope.actions")
		local action_state = require("telescope.actions.state")
		local builtin = require("telescope.builtin")
		local finders = require("telescope.finders")
		local make_entry = require("telescope.make_entry")
		local pickers = require("telescope.pickers")
		local entry_display = require("telescope.pickers.entry_display")
		local devicons = require("nvim-web-devicons")
		local conf = require("telescope.config").values

		telescope.load_extension("fzf")
		telescope.load_extension("themes")

		telescope.setup({
			defaults = {
				path_display = { "smart" },
				mappings = {
					i = {
						["<C-k>"] = actions.move_selection_previous,
						["<C-j>"] = actions.move_selection_next,
					},
				},
			},
			extensions = {
				themes = {
					enable_previewer = true,
					enable_live_preview = true,
					persist = {
						enabled = true,
						path = vim.fn.stdpath("config") .. "/lua/colorscheme.lua",
					},
				},
			},
		})

		local function recent_files()
			local files, seen = {}, {}
			local current_file = vim.api.nvim_buf_get_name(0)
			if current_file ~= "" then
				current_file = vim.fs.normalize(vim.fn.fnamemodify(current_file, ":p"))
			end

			local function add_file(path)
				if #files >= 20 or not path or path == "" then
					return
				end

				local absolute = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
				if absolute == current_file or seen[absolute] then
					return
				end

				local stat = vim.uv.fs_stat(absolute)
				if stat and stat.type == "file" then
					seen[absolute] = true
					files[#files + 1] = absolute
				end
			end

			local buffers = vim.fn.getbufinfo({ bufloaded = 1 })
			table.sort(buffers, function(a, b)
				return a.lastused > b.lastused
			end)
			for _, buffer in ipairs(buffers) do
				add_file(buffer.name)
			end
			for _, path in ipairs(vim.v.oldfiles) do
				add_file(path)
			end

			pickers.new({}, {
				prompt_title = "Recent files (top 20)",
				finder = finders.new_table({
					results = files,
					entry_maker = make_entry.gen_from_file({}),
				}),
				sorter = conf.file_sorter({}),
				previewer = conf.grep_previewer({}),
			}):find()
		end

		local function project_root()
			local buffer_path = vim.api.nvim_buf_get_name(0)
			local cwd = buffer_path ~= "" and vim.fs.root(buffer_path, { ".git" }) or nil
			local scope_root = vim.g.sethy_project_root
			if not cwd and type(scope_root) == "string" and vim.fn.isdirectory(scope_root) == 1 then
				cwd = scope_root
			end
			return cwd or vim.fn.getcwd()
		end

		-- Search the whole Git project, not the current window's local directory.
		local function find_project_files()
			builtin.find_files({ cwd = project_root() })
		end

		-- Show staged, unstaged, and untracked files in the working tree.
		local function find_uncommitted_files()
			local cwd = project_root()
			local status = vim.system({
				"git", "status", "--porcelain=v1", "-z", "--untracked-files=all", "--",
			}, { cwd = cwd, text = true }):wait()
			if status.code ~= 0 then
				vim.notify("Current directory is not a Git working tree", vim.log.levels.ERROR)
				return
			end

			local fields = vim.split(status.stdout or "", "\0", { plain = true, trimempty = true })
			local files = {}
			local index = 1
			while index <= #fields do
				local field = fields[index]
				local status_code = field:sub(1, 2)
				local file = field:sub(4)
				if status_code:find("[RC]", 1, false) then
					index = index + 1
				end
				if not status_code:find("D", 1, true) then
					files[#files + 1] = { status = status_code, file = file }
				end
				index = index + 1
			end

			if #files == 0 then
				vim.notify("No uncommitted files", vim.log.levels.INFO)
				return
			end

			local displayer = entry_display.create({
				separator = " ",
				items = { { width = 2 }, { width = 2 }, { remaining = true } },
			})
			local function status_icon(code)
				if code == "??" then
					return "󰋗", "DiagnosticInfo"
				elseif code:find("U", 1, true) then
					return "󰀦", "DiagnosticError"
				elseif code:find("A", 1, true) then
					return "󰐕", "DiffAdd"
				elseif code:find("[RC]", 1, false) then
					return "󰁕", "DiffChange"
				else
					return "󰏫", "DiffChange"
				end
			end

			pickers.new({}, {
				prompt_title = "Uncommitted files",
				finder = finders.new_table({
					results = files,
					entry_maker = function(item)
						local path = vim.fs.joinpath(cwd, item.file)
						local file_icon, file_highlight = devicons.get_icon(item.file, nil, { default = true })
						local git_icon, git_highlight = status_icon(item.status)
						return {
							value = path,
							path = path,
							ordinal = item.file,
							status = item.status,
							display = function(entry)
								return displayer({
									{ entry.git_icon, entry.git_highlight },
									{ entry.file_icon, entry.file_highlight },
									entry.filename,
								})
							end,
							git_icon = git_icon,
							git_highlight = git_highlight,
							file_icon = file_icon,
							file_highlight = file_highlight,
							filename = item.file,
						}
					end,
				}),
				sorter = conf.file_sorter({}),
				previewer = conf.file_previewer({}),
			}):find()
		end

		-- Keymaps
		vim.keymap.set("n", "<leader>ff", find_project_files, { desc = "Fuzzy find files" })
		vim.keymap.set("n", "<leader>fu", find_uncommitted_files, { desc = "Uncommitted files" })
		vim.keymap.set("n", "<leader>fb", function() builtin.buffers({ sort_mru = true }) end, { desc = "List buffers by recency" })
		vim.keymap.set("n", "<leader>fr", "<cmd>Telescope oldfiles<CR>",    { desc = "Recent files" })
		vim.keymap.set("n", "<leader>fs", "<cmd>Telescope live_grep<CR>",   { desc = "Find string (live grep)" })
		vim.keymap.set("n", "<leader>fc", "<cmd>Telescope grep_string<CR>", { desc = "Find string under cursor" })
		vim.keymap.set("n", "<leader>,", "<cmd>Telescope current_buffer_fuzzy_find<CR>", { desc = "Fuzzy find in current buffer" })
		vim.keymap.set("n", "<leader>.", function()
			local help_path = vim.fs.joinpath(vim.fn.stdpath("config"), "README.md")
			if vim.fn.filereadable(help_path) ~= 1 then
				vim.notify("Neovim help README not found: " .. help_path, vim.log.levels.WARN)
				return
			end

			local help_bufnr = vim.fn.bufadd(help_path)
			vim.fn.bufload(help_bufnr)
			builtin.current_buffer_fuzzy_find({
				bufnr = help_bufnr,
				prompt_title = "Nvim Help",
				attach_mappings = function(prompt_bufnr)
					actions.select_default:replace(function()
						local selection = action_state.get_selected_entry()
						if not selection then
							return
						end

						local picker = action_state.get_current_picker(prompt_bufnr)
						local query = action_state.get_current_line()
						local matches = picker.sorter:highlighter(query, selection.ordinal) or {}
						matches = vim.tbl_map(function(match)
							if type(match) == "table" and match.start then
								return match.start
							elseif type(match) == "number" then
								return match
							end
							error("Invalid Telescope highlighter result")
						end, matches)

						local first_col = #matches > 0 and math.min(unpack(matches)) - 1 or 0
						actions.close(prompt_bufnr)
						vim.schedule(function()
							if not vim.api.nvim_buf_is_valid(help_bufnr) then
								return
							end
							vim.cmd("normal! m'")
							vim.api.nvim_set_current_buf(help_bufnr)
							vim.api.nvim_win_set_cursor(0, { selection.lnum, first_col })
						end)
					end)
					return true
				end,
			})
		end, { desc = "Fuzzy search Neovim README" })
		vim.keymap.set("n", "<leader>ft", "<cmd>TodoTelescope<CR>",         { desc = "Find todos" })
		vim.keymap.set("n", "<leader>pr", recent_files, { desc = "Recent files (top 20)" })
		vim.keymap.set("n", "<leader>pWs", function()
			local word = vim.fn.expand("<cWORD>")
			builtin.grep_string({ search = word })
		end, { desc = "Find Connected Words under cursor" })

		vim.keymap.set("n", "<leader>ths", "<cmd>Telescope themes<CR>", { noremap = true, silent = true, desc = "Theme Switcher" })
end
