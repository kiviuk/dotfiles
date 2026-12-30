return function()
        local nvimtree = require("nvim-tree")
        local nvimtree_api = require("nvim-tree.api")
        require("sethy.vimpack").load("lsp-file-operations")

        vim.g.loaded_netrw = 1
        vim.g.loaded_netrwPlugin = 1

        -- Increase CursorLine contrast without introducing a color outside the active theme.
        local function boosted_cursorline_background()
            local tree_normal = vim.api.nvim_get_hl(0, { name = "NvimTreeNormal", link = false })
            local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
            local editor_normal = vim.api.nvim_get_hl(0, { name = "SethyEditorOpaque", link = false })
            local cursorline = vim.api.nvim_get_hl(0, { name = "CursorLine", link = false })
            local base, selected = tree_normal.bg or normal.bg or editor_normal.bg, cursorline.bg
            if type(base) ~= "number" or type(selected) ~= "number" then
                return
            end

            local function boost_channel(shift)
                local base_channel = math.floor(base / shift) % 256
                local selected_channel = math.floor(selected / shift) % 256
                return math.max(0, math.min(255, math.floor(base_channel + (selected_channel - base_channel) * 1.35 + 0.5)))
            end

            return boost_channel(65536) * 65536 + boost_channel(256) * 256 + boost_channel(1)
        end

        local function set_tree_cursorline_highlight()
            local background = boosted_cursorline_background()
            if background then
                vim.api.nvim_set_hl(0, "NvimTreeCursorLine", { bg = background })
            end
        end

        nvimtree.setup({
            hijack_directories = {
                enable = false, -- Set this to false if you want to disable it
                auto_open = false, -- Automatically open the tree when switching to a directory
            },
            view = {
                width = 35,
                relativenumber = true,
                side = "left",
                preserve_window_proportions = true,
            },
            update_focused_file = {
                enable = true,
            },
            -- change folder arrow icons
            renderer = {
                indent_markers = {
                    enable = true,
                },
                icons = {
                    glyphs = {
                        folder = {
                            arrow_closed = "→", -- arrow when folder is closed
                            arrow_open = "↓", -- arrow when folder is open
                        },
                    },
                },
            },
            -- disable window_picker for
            -- explorer to work well with
            -- window splits
            actions = {
                change_dir = {
                    enable = false,
                },
                open_file = {
                    window_picker = {
                        enable = false,
                    },
                },
            },
            filters = {
                custom = { ".DS_Store" },
            },
            git = {
                ignore = false,
            },
        })

        local tree_highlight_group = vim.api.nvim_create_augroup("SethyNvimTreeCursorLine", { clear = true })
        vim.api.nvim_create_autocmd("ColorScheme", {
            group = tree_highlight_group,
            callback = function()
                vim.schedule(set_tree_cursorline_highlight)
            end,
        })
        vim.api.nvim_create_autocmd("FileType", {
            group = tree_highlight_group,
            pattern = "NvimTree",
            callback = function()
                vim.schedule(set_tree_cursorline_highlight)
            end,
        })
        set_tree_cursorline_highlight()

        -- ** Opens nvim file tree at start
        -- if vim.fn.argc(-1) == 0 then
        --     vim.cmd("NvimTreeFocus")
        -- end

        local function find_editor_window()
            local function is_editor(win)
                local buf = vim.api.nvim_win_get_buf(win)
                local filetype = vim.bo[buf].filetype
                local config = vim.api.nvim_win_get_config(win)
                return config.relative == ""
                    and vim.bo[buf].buftype == ""
                    and filetype ~= "NvimTree"
                    and not filetype:match("^Agentic")
            end

            local current = vim.api.nvim_get_current_win()
            if is_editor(current) then
                return current
            end
            for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
                if is_editor(win) then
                    return win
                end
            end
        end

        local function absolute_path(path)
            return vim.fs.normalize(vim.fn.fnamemodify(vim.fn.expand(path), ":p"))
        end

        local recent_files = {}
        local function remember_file(path)
            if not path or path == "" then
                return
            end
            local absolute = absolute_path(path)
            local stat = vim.uv.fs_stat(absolute)
            if not stat or stat.type ~= "file" then
                return
            end
            for i = #recent_files, 1, -1 do
                if recent_files[i] == absolute then
                    table.remove(recent_files, i)
                end
            end
            table.insert(recent_files, 1, absolute)
            if #recent_files > 500 then
                table.remove(recent_files)
            end
        end

        for i = #vim.v.oldfiles, 1, -1 do
            remember_file(vim.v.oldfiles[i])
        end
        local loaded_buffers = vim.fn.getbufinfo({ bufloaded = 1 })
        table.sort(loaded_buffers, function(a, b) return a.lastused < b.lastused end)
        for _, info in ipairs(loaded_buffers) do
            remember_file(info.name)
        end

        local history_group = vim.api.nvim_create_augroup("SethyNvimTreeScopeHistory", { clear = true })
        vim.api.nvim_create_autocmd("BufEnter", {
            group = history_group,
            callback = function(args)
                if vim.bo[args.buf].buftype == "" then
                    remember_file(vim.api.nvim_buf_get_name(args.buf))
                end
            end,
        })

        local function path_is_under(path, root)
            local absolute = absolute_path(path)
            return absolute == root or absolute:sub(1, #root + 1) == root .. "/", absolute
        end

        local function last_file_for_root(root, editor_win)
            local current_path = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(editor_win))
            if current_path ~= "" then
                local is_under, absolute = path_is_under(current_path, root)
                if is_under then
                    return absolute
                end
            end

            for _, recent_path in ipairs(recent_files) do
                local is_under, absolute = path_is_under(recent_path, root)
                if is_under then
                    return absolute
                end
            end

            for _, old_path in ipairs(vim.v.oldfiles) do
                local is_under, absolute = path_is_under(old_path, root)
                local stat = is_under and vim.uv.fs_stat(absolute) or nil
                if stat and stat.type == "file" then
                    return absolute
                end
            end
        end

        local function show_last_file_for_root(root)
            local editor_win = find_editor_window()
            if not editor_win then
                return
            end

            local path = last_file_for_root(root, editor_win)
            if path then
                local buf = vim.fn.bufadd(path)
                vim.fn.bufload(buf)
                vim.api.nvim_win_set_buf(editor_win, buf)
                vim.api.nvim_set_current_win(editor_win)
                return
            end

            local current_buf = vim.api.nvim_win_get_buf(editor_win)
            if vim.api.nvim_buf_get_name(current_buf) == ""
                and vim.bo[current_buf].buftype == ""
                and not vim.bo[current_buf].modified then
                return
            end
            vim.api.nvim_win_set_buf(editor_win, vim.api.nvim_create_buf(true, false))
        end

        -- Switch NvimTree to a root represented by a PyCharm scope.
        local function select_pycharm_scope()
            local function find_scopes_dir(start_dir)
                local dir = vim.fs.normalize(start_dir)
                while true do
                    local candidate = vim.fs.joinpath(dir, ".idea", "scopes")
                    if vim.fn.isdirectory(candidate) == 1 then
                        return dir, candidate
                    end
                    local parent = vim.fs.dirname(dir)
                    if parent == dir then
                        return nil, nil
                    end
                    dir = parent
                end
            end

            local start_dirs = {}
            local current_file = vim.api.nvim_buf_get_name(0)
            if current_file ~= "" and vim.bo.buftype == "" and vim.fn.isdirectory(current_file) ~= 1 then
                start_dirs[#start_dirs + 1] = vim.fs.dirname(current_file)
            end
            start_dirs[#start_dirs + 1] = vim.fn.getcwd()

            local project_dir, scopes_dir
            for _, start_dir in ipairs(start_dirs) do
                project_dir, scopes_dir = find_scopes_dir(start_dir)
                if scopes_dir then
                    break
                end
            end

            if not scopes_dir then
                vim.notify("No .idea/scopes directory found above the current file or working directory", vim.log.levels.WARN)
                return
            end

            local scope_definitions = {}
            local module_relative_paths = {}
            for _, scope_path in ipairs(vim.fn.globpath(scopes_dir, "*.xml", false, true)) do
                local xml = table.concat(vim.fn.readfile(scope_path), "\n")
                local scope_name = xml:match('<scope name="([^"]+)"')
                local pattern = xml:match('pattern="([^"]+)"')
                if scope_name and pattern then
                    scope_definitions[#scope_definitions + 1] = { name = scope_name, pattern = pattern }
                    for module_name, relative_path in pattern:gmatch("file%[([%w_%-]+)%]:([^|]+)") do
                        local paths = module_relative_paths[module_name] or {}
                        module_relative_paths[module_name] = paths
                        relative_path = vim.trim(relative_path)
                        relative_path = relative_path:gsub("/+%*+$", ""):gsub("/+$", "")
                        if relative_path ~= "" and relative_path ~= "*" then
                            paths[#paths + 1] = relative_path
                        end
                    end
                end
            end

            -- Scope paths are relative to their module. Match those paths against
            -- the project tree; module names help disambiguate generic patterns.
            local ignored_directories = {
                [".git"] = true,
                [".idea"] = true,
                [".mypy_cache"] = true,
                [".pytest_cache"] = true,
                [".ruff_cache"] = true,
                [".venv"] = true,
                ["__pycache__"] = true,
                ["artifacts"] = true,
                ["build"] = true,
                ["dist"] = true,
                ["node_modules"] = true,
                ["spark-warehouse"] = true,
                ["target"] = true,
                ["venv"] = true,
            }
            -- Keep this synchronous scan bounded so broad roots and large repositories
            -- cannot block the editor indefinitely.
            local max_directories = 500
            local max_depth = 8
            local directories = { { path = project_dir, depth = 0 } }
            local directory_index = 1
            while directory_index <= #directories and #directories < max_directories do
                local current = directories[directory_index]
                directory_index = directory_index + 1
                if current.depth < max_depth then
                    for name, entry_type in vim.fs.dir(current.path) do
                        if #directories >= max_directories then
                            break
                        end
                        if entry_type == "directory"
                            and not ignored_directories[name]
                            and not name:match("^%.")
                        then
                            directories[#directories + 1] = {
                                path = vim.fs.joinpath(current.path, name),
                                depth = current.depth + 1,
                            }
                        end
                    end
                end
            end

            local module_roots = {}
            for module_name, relative_paths in pairs(module_relative_paths) do
                local module_key = module_name:lower():gsub("[%W_]", "")
                -- Workflow IDs live under gigalix; impact/stg__emitter is a separate module.
                local module_prefix = module_name:match("^(%a+)%-")
                local gigalix_root = (module_prefix == "imp" or module_prefix == "stg")
                    and vim.fs.joinpath(project_dir, "gigalix") or nil
                local candidates, exact_candidates, named_candidates, preferred_candidates = {}, {}, {}, {}
                for _, directory_entry in ipairs(directories) do
                    local directory = directory_entry.path
                    local matches_paths = true
                    for _, relative_path in ipairs(relative_paths) do
                        if not vim.uv.fs_stat(vim.fs.joinpath(directory, relative_path)) then
                            matches_paths = false
                            break
                        end
                    end
                    if matches_paths then
                        candidates[#candidates + 1] = directory
                        local directory_key = vim.fn.fnamemodify(directory, ":t"):lower():gsub("[%W_]", "")
                        if directory_key == module_key then
                            exact_candidates[#exact_candidates + 1] = directory
                        end
                        if directory_key == module_key or directory_key:sub(1, #module_key) == module_key then
                            named_candidates[#named_candidates + 1] = directory
                            if gigalix_root and vim.fs.dirname(directory) == gigalix_root then
                                preferred_candidates[#preferred_candidates + 1] = directory
                            end
                        end
                    end
                end

                if #candidates == 1 then
                    module_roots[module_name] = vim.fs.normalize(candidates[1])
                elseif #preferred_candidates == 1 then
                    module_roots[module_name] = vim.fs.normalize(preferred_candidates[1])
                elseif #exact_candidates == 1 then
                    module_roots[module_name] = vim.fs.normalize(exact_candidates[1])
                elseif #named_candidates == 1 then
                    module_roots[module_name] = vim.fs.normalize(named_candidates[1])
                end
            end

            local roots_by_path = {}
            for _, scope in ipairs(scope_definitions) do
                local scope_name, pattern = scope.name, scope.pattern
                for module_name, relative_path in pattern:gmatch("file%[([%w_%-]+)%]:([^|]+)") do
                    local module_root = module_roots[module_name]
                    if module_root then
                        relative_path = vim.trim(relative_path)
                        local path
                        if relative_path == "*" or relative_path == "*/" then
                            path = module_root
                        else
                            relative_path = relative_path:gsub("/+%*+$", ""):gsub("/+$", "")
                            path = vim.fs.normalize(vim.fs.joinpath(module_root, relative_path))
                            local stat = vim.uv.fs_stat(path)
                            if stat and stat.type == "file" then
                                path = vim.fs.dirname(path)
                            end
                        end

                        if vim.fn.isdirectory(path) == 1 then
                            local relative_display = path == project_dir and "." or path:sub(#project_dir + 2)
                            local display_scope = scope_name == "PYPROJECT" and module_name:upper() or scope_name
                            local entry = {
                                label = display_scope .. "  ·  " .. relative_display,
                                path = path,
                                scope = scope_name,
                            }
                            local existing = roots_by_path[path]
                            if not existing or (existing.scope == "PYPROJECT" and scope_name ~= "PYPROJECT") then
                                roots_by_path[path] = entry
                            end
                        end
                    end
                end
            end

            local entries = {}
            for _, entry in pairs(roots_by_path) do
                entries[#entries + 1] = entry
            end
            local function replicator_path_rank(entry)
                if entry.scope ~= "REPLICATOR" then
                    return 0
                end
                local relative_path = entry.path:sub(#project_dir + 2)
                if relative_path:match("^lib/pvtg/") then
                    return 1
                elseif relative_path:match("^lib/tests/") then
                    return -1
                end
                return 0
            end

            table.sort(entries, function(a, b)
                local a_is_pipeline = a.scope == "PIPELINES"
                local b_is_pipeline = b.scope == "PIPELINES"
                if a_is_pipeline ~= b_is_pipeline then
                    return not a_is_pipeline
                end
                if a.scope == "REPLICATOR" and b.scope == "REPLICATOR" then
                    local a_rank, b_rank = replicator_path_rank(a), replicator_path_rank(b)
                    if a_rank ~= b_rank then
                        return a_rank > b_rank
                    end
                end
                return a.label < b.label
            end)
            if #entries == 0 then
                vim.notify("No NvimTree roots could be resolved from the PyCharm scopes", vim.log.levels.WARN)
                return
            end

            local picker_items = {}
            for i, entry in ipairs(entries) do
                local score_add = entry.scope == "REPLICATOR" and replicator_path_rank(entry) > 0 and 1000 or nil
                picker_items[i] = {
                    idx = i,
                    score = 0,
                    score_add = score_add,
                    text = entry.label,
                    path = entry.path,
                }
            end

            require("snacks").picker.pick({
                title = "PyCharm scopes → NvimTree root",
                items = picker_items,
                format = "text",
                preview = "none",
                layout = { preset = "ivy", preview = false },
                confirm = function(picker, item)
                    picker:close()
                    vim.schedule(function()
                        local api = require("nvim-tree.api")
                        vim.g.sethy_project_root = project_dir
                        api.tree.open({ path = item.path })
                        api.tree.change_root(item.path)
                        show_last_file_for_root(item.path)
                        vim.cmd("cd " .. vim.fn.fnameescape(project_dir))
                    end)
                end,
            })
        end

        vim.api.nvim_create_user_command("NvimTreeScope", select_pycharm_scope, {})

        -- keymaps
        local keymap = vim.keymap                                                                                         -- for conciseness

        keymap.set("n", "<leader>xe", select_pycharm_scope, { desc = "Choose PyCharm scope in NvimTree" })
        keymap.set("n", "<leader>xx", function()
            if nvimtree_api.tree.is_visible() then
                nvimtree_api.tree.close()
                return
            end
            nvimtree_api.tree.find_file({
                buf = vim.api.nvim_get_current_buf(),
                open = true,
                update_root = true,
                focus = false,
            })
        end, { desc = "Toggle NvimTree and reveal current file" })
        keymap.set("n", "<leader>eX", "<cmd>NvimTreeToggle<CR>", { desc = "Toggle file explorer" }) -- toggle file explorer
        keymap.set("n", "<leader>ec", "<cmd>NvimTreeCollapse<CR>", { desc = "Collapse file explorer" }) -- collapse file explorer
        keymap.set("n", "<leader>er", "<cmd>NvimTreeRefresh<CR>", { desc = "Refresh file explorer" })   -- refresh file explorer
end
