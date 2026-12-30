local function apply_command_picker_highlights(picker)
    local remap = {
        Normal = "NormalFloat",
        NormalNC = "NormalFloat",
        NormalFloat = "NormalFloat",
        FloatBorder = "FloatBorder",
        FloatTitle = "Title",
        FloatFooter = "NonText",
        SnacksPickerNormal = "NormalFloat",
        SnacksPickerBoxNormal = "NormalFloat",
        SnacksPickerInputNormal = "NormalFloat",
        SnacksPickerListNormal = "NormalFloat",
        SnacksPickerPreviewNormal = "NormalFloat",
        SnacksPickerBoxBorder = "FloatBorder",
        SnacksPickerInputBorder = "FloatBorder",
        SnacksPickerListBorder = "FloatBorder",
        SnacksPickerPreviewBorder = "FloatBorder",
        SnacksPickerBoxFooter = "NonText",
        SnacksPickerInputFooter = "NonText",
        SnacksPickerListFooter = "NonText",
        SnacksPickerPreviewFooter = "NonText",
        SnacksPickerBoxTitle = "Title",
        SnacksPickerInputTitle = "Title",
        SnacksPickerListTitle = "Title",
        SnacksPickerPreviewTitle = "Title",
        SnacksPickerPrompt = "Question",
    }
    local wins = {}
    for _, win in pairs(picker.layout.box_wins or {}) do
        if win.win then
            wins[#wins + 1] = win.win
        end
    end
    for _, pane in ipairs({ picker.input, picker.list, picker.preview }) do
        if pane and pane.win and pane.win.win then
            wins[#wins + 1] = pane.win.win
        end
    end

    local seen = {}
    for _, win in ipairs(wins) do
        if not seen[win] and vim.api.nvim_win_is_valid(win) then
            seen[win] = true
            local mappings = {}
            for entry in (vim.wo[win].winhighlight .. ","):gmatch("(.-),") do
                local from, to = entry:match("^([^:]+):(.+)$")
                if from then
                    mappings[from] = to
                end
            end
            for from, to in pairs(remap) do
                mappings[from] = to
            end
            local entries = {}
            for from, to in pairs(mappings) do
                entries[#entries + 1] = from .. ":" .. to
            end
            table.sort(entries)
            vim.wo[win].winhighlight = table.concat(entries, ",")
            vim.wo[win].winblend = 10
        end
    end
end

local function refresh_command_picker_highlights(picker)
    local function apply()
        if not picker.closed then
            apply_command_picker_highlights(picker)
        end
    end
    apply()
    vim.schedule(apply)
end

local function command_picker_opts(title, width, height)
    return {
        title = title,
        prompt = "🛸 ",
        layout = {
            preset = "full_split",
            layout = { width = width, height = height },
        },
        on_show = refresh_command_picker_highlights,
        on_change = refresh_command_picker_highlights,
        win = {
            preview = {
                wo = {
                    wrap = true,
                    linebreak = true,
                    number = true,
                    relativenumber = false,
                    signcolumn = "no",
                },
            },
        },
    }
end

local cached_dictionary_items

local function dictionary_picker()
    local orig_mode = vim.fn.mode()
    if not cached_dictionary_items then
        local ok, words = pcall(vim.fn.readfile, "/usr/share/dict/words")
        if not ok then
            vim.notify("Dictionary not found: /usr/share/dict/words", vim.log.levels.ERROR)
            return
        end
        cached_dictionary_items = {}
        for i, word in ipairs(words) do
            cached_dictionary_items[i] = {
                idx = i,
                score = 0,
                text = word,
                preview = { text = word, ft = "text", loc = false },
            }
        end
    end
    local items = cached_dictionary_items
    local opts = command_picker_opts("Dictionary", 0.6, 0.7)
    opts.items = items
    opts.format = "text"
    opts.preview = "preview"
    opts.confirm = function(picker, item)
        picker:close()
        vim.schedule(function()
            -- Insert at cursor (works in normal and insert mode)
            local row, col = unpack(vim.api.nvim_win_get_cursor(0))
            vim.api.nvim_buf_set_text(0, row - 1, col, row - 1, col, { item.text })
            vim.api.nvim_win_set_cursor(0, { row, col + #item.text })
            if orig_mode:sub(1, 1) == "i" then
                vim.cmd("startinsert")
            end
        end)
    end
    require("snacks").picker.pick(opts)
end

local function snippets_picker()
    local path = vim.fn.expand("~/.config/tmux/snippets.txt")
    local ok, lines = pcall(vim.fn.readfile, path)
    if not ok then
        vim.notify("Snippets file not found: " .. path, vim.log.levels.ERROR)
        return
    end

    local items = {}
    for i, line in ipairs(lines) do
        if line ~= "" then
            items[#items + 1] = {
                idx = i,
                score = 0,
                text = line,
                preview = { text = line, ft = "text", loc = false },
            }
        end
    end

    local opts = command_picker_opts("Snippets", 0.8, 0.6)
    opts.items = items
    opts.format = "text"
    opts.preview = "preview"
    opts.confirm = function(picker, item)
        picker:close()
        vim.schedule(function()
            vim.fn.setreg("+", item.text)
        end)
    end
    require("snacks").picker.pick(opts)
end

local function files_picker()
    require("snacks").picker.files(command_picker_opts("Files", 0.8, 0.8))
end

local function branches_picker()
    local opts = command_picker_opts("Branches", 0.6, 0.7)
    opts.cmd_args = { "--sort=-committerdate" }
    opts.sort = { fields = { "idx" } }
    opts.on_show = function(picker)
        refresh_command_picker_highlights(picker)
        if #picker:items() > 0 then
            picker.list:view(1)
        end
    end
    require("snacks").picker.git_branches(opts)
end

local function set_lazygit_background()
    vim.api.nvim_set_hl(0, "SnacksLazygitBackground", { fg = "#f0f0f0", bg = "#000000" })
end

set_lazygit_background()
vim.api.nvim_create_autocmd("ColorScheme", {
    group = vim.api.nvim_create_augroup("SnacksLazygitBackground", { clear = true }),
    callback = set_lazygit_background,
})

local options = {
            notify = { enabled = false },
            notifier = { enabled = true },
            styles = {
                -- Wrap long notification messages instead of clipping them.
                notification = {
                    wo = {
                        wrap = true,
                        linebreak = true,
                        -- Show raw message text instead of markdown-concealed links.
                        conceallevel = 0,
                    },
                },
                input = {
                    keys = {
                        n_esc = { "<C-c>", { "cmp_close", "cancel" }, mode = "n", expr = true },
                        i_esc = { "<C-c>", { "cmp_close", "stopinsert" }, mode = "i", expr = true },
                    },
                }
            },
            -- Keep LazyGit's base and selected-row backgrounds black across colorschemes.
            lazygit = {
                theme = {
                    defaultFgColor = { fg = "SnacksLazygitBackground" },
                    selectedLineBgColor = { bg = "SnacksLazygitBackground" },
                    selectedLineFgColor = { fg = "SnacksLazygitBackground", bold = true },
                    inactiveViewSelectedLineBgColor = { bg = "SnacksLazygitBackground" },
                    inactiveViewSelectedLineFgColor = { fg = "SnacksLazygitBackground", bold = true },
                },
                win = {
                    wo = {
                        winhighlight = "Normal:SnacksLazygitBackground,NormalNC:SnacksLazygitBackground,NormalFloat:SnacksLazygitBackground",
                    },
                },
            },
            -- Snacks Modules
            input = {
                enabled = true,
            },
            bigfile = {
                enabled = true,
            },
            scope = {
                enabled = true,
            },
            statuscolumn = {
                enabled = true,
            },
            words = {
                enabled = true,
            },
            quickfile = {
                enabled = false,
            },
            -- HACK: read picker docs @ https://github.com/folke/snacks.nvim/blob/main/docs/picker.md
            picker = {
                enabled = true,
                matchers = {
                    frecency = true,
                    cwd_bonus = false,
                },
                exclude = {
                    ".git",
                    "node_modules",
                    "dist",
                    "build",
                },
                formatters = {
                    file = {
                        filename_first = true,
                        filename_only = false,
                        icon_width = 2,
                    },
                },
                layout = {
                    -- presets options : "default" , "ivy" , "ivy-split" , "telescope" , "vscode", "select" , "sidebar"
                    -- override picker layout in keymaps function as a param below
                    preset = "telescope", -- defaults to this layout unless overidden
                    cycle = false,
                },
                layouts = {
                    select = {
                            preview = false,
                            layout = {
                                backdrop = false,
                                width = 0.6,
                                min_width = 80,
                                height = 0.4,
                                min_height = 10,
                                box = "vertical",
                                border = "rounded",
                                title = "{title}",
                                title_pos = "center",
                                { win = "input", height = 1, border = "bottom" },
                                { win = "list", border = "none" },
                                { win = "preview", title = "{preview}", width = 0.6, height = 0.4, border = "top" },
                        }
                    },
                    full_split = {
                        reverse = true,
                        layout = {
                            box = "horizontal",
                            backdrop = false,
                            width = 0.99,
                            height = 0.98,
                            border = "none",
                            {
                                box = "vertical",
                                border = "single",
                                title = "{title}",
                                title_pos = "left",
                                { win = "list", border = "none" },
                                { win = "input", height = 1, border = "top" },
                            },
                            {
                                win = "preview",
                                title = "Preview",
                                width = 0.5,
                                border = "single",
                                title_pos = "left",
                            },
                        },
                    },
                    telescope = {
                        reverse = true, -- set to false for search bar to be on top 
                        layout = {
                            box = "horizontal",
                            backdrop = false,
                            width = 0.8,
                            height = 0.9,
                            border = "none",
                            {
                                box = "vertical",
                                { win = "list", title = " Results ", title_pos = "center", border = "rounded" },
                                { win = "input", height = 1, border = "rounded", title = "{title} {live} {flags}", title_pos = "center" },
                            },
                            {
                                win = "preview",
                                title = "{preview:Preview}",
                                width = 0.50,
                                border = "rounded",
                                title_pos = "center",
                            },
                        },
                    },
                    ivy = {
                        layout = {
                            box = "vertical",
                            backdrop = false,
                            width = 0,
                            height = 0.4,
                            position = "bottom",
                            border = "top",
                            title = " {title} {live} {flags}",
                            title_pos = "left",
                            { win = "input", height = 1, border = "bottom" },
                            {
                                box = "horizontal",
                                { win = "list", border = "none" },
                                { win = "preview", title = "{preview}", width = 0.5, border = "left" },
                            },
                        },
                    },
                }
            },
            image = {
                enabled = false,
                math = {
                    enabled = false,
                },
                doc = {
                    float = false, -- show image on cursor hover
                    inline = false, -- show image inline
                    max_width = 50,
                    max_height = 30,
                    wo = {
                        wrap = false,
                    },
                },
                convert = {
                    notify = true,
                    command = "magick"
                },
                img_dirs = { "img", "images", "assets", "static", "public", "media", "attachments","Archives/All-Vault-Images/", "~/Library", "~/Downloads" },
            },
            dashboard = {
                enabled = true,
                preset = {
                    keys = {
                        { icon = " ", key = "f", desc = "Find File", action = ":lua Snacks.dashboard.pick('files')" },
                        { icon = " ", key = "n", desc = "New File", action = ":ene | startinsert" },
                        { icon = " ", key = "g", desc = "Find Text", action = ":lua Snacks.dashboard.pick('live_grep')" },
                        { icon = " ", key = "r", desc = "Recent Files", action = ":lua Snacks.dashboard.pick('oldfiles')" },
                        { icon = " ", key = "c", desc = "Config", action = ":lua Snacks.dashboard.pick('files', {cwd = vim.fn.stdpath('config')})" },
                        { icon = " ", key = "s", desc = "Restore Session", action = ":lua require('sethy.vimpack').load('mini-jump2d'); require('mini.sessions').read()" },
                        { icon = " ", key = "q", desc = "Quit", action = ":qa" },
                    },
                },
                sections = {
                    { section = "header" },
                    { section = "keys", gap = 1, padding = 1 },
                    -- {
                    --     section = "terminal",
                    --     cmd = "ascii-image-converter ~/Desktop/Others/profile.png -C -c",
                    --     random = 15,
                    --     pane = 2,
                    --     indent = 15,
                    --     height = 20,
                    -- },
                },
            },
}

local function map(lhs, rhs, desc, mode)
	vim.keymap.set(mode or "n", lhs, rhs, { desc = desc })
end

return function()
	require("snacks").setup(options)
	vim.api.nvim_create_autocmd("FileType", {
		group = vim.api.nvim_create_augroup("SethySnacksImageMarkdown", { clear = true }),
		pattern = "markdown",
		once = true,
		callback = function(ev)
			local image = require("snacks.image")
			image.config.enabled = true
			image.setup()
			if vim.api.nvim_buf_is_valid(ev.buf) and image.config.doc.enabled then
				vim.schedule(function()
					if vim.api.nvim_buf_is_valid(ev.buf) then
						image.doc.attach(ev.buf)
					end
				end)
			end
		end,
	})
	map("<leader>lg", function() require("snacks").lazygit() end, "Lazygit")
	map("<leader>gl", function() require("snacks").lazygit.log() end, "Lazygit Logs")
	map("<leader>rN", function() require("snacks").rename.rename_file() end, "Fast Rename Current File")
	map("<leader>dB", function() require("snacks").bufdelete() end, "Delete or Close Buffer (Confirm)")

            -- Snacks Picker
	map("<leader>pws", function() require("snacks").picker.grep_word() end, "Search Visual selection or Word", { "n", "x" })
	map("<leader>pk", function() require("snacks").picker.keymaps({ layout = "ivy" }) end, "Search Keymaps (Snacks Picker)")
	map("<leader>lw", function() require("snacks").toggle.words():toggle() end, "Toggle LSP word references")

            -- Git Stuff
	map("<leader>gbr", function() require("snacks").picker.git_branches({ layout = "select" }) end, "Pick and Switch Git Branches")

            -- Other Utils
	map("<leader>th", function()
		local pack = require("sethy.vimpack")
		pack.load("colorscheme")
		pack.load("darkmodern")
		require("snacks").picker.colorschemes({ layout = "ivy" })
	end, "Pick Color Schemes")
	map("<leader>vh", function() require("snacks").picker.help() end, "Help Pages")

            -- Spelling
	map("<leader>zs", function() require("snacks").picker.spelling() end, "Spelling suggestions", { "n", "x" })
	map("<leader>zg", dictionary_picker, "Dictionary word search (fuzzy)")
	map("<C-g>", dictionary_picker, "Dictionary word search (insert mode)", "i")
	map("<D-b>", branches_picker, "Pick and switch Git branches (Neovide)", { "n", "i" })
	map("<D-s>", snippets_picker, "Pick and copy a snippet (Neovide)", { "n", "i" })
	map("<D-e>", files_picker, "Open Neovide file picker")
	map("<D-g>", dictionary_picker, "Dictionary word search (Neovide)", { "n", "i" })
	map("<C-Space>s", snippets_picker, "Snippets picker forwarded by tmux", { "n", "i" })
	map("<C-Space>e", files_picker, "File picker forwarded by tmux")
	map("<C-Space>g", dictionary_picker, "Dictionary picker forwarded by tmux", { "n", "i" })
	map("<leader>pt", function()
		require("sethy.vimpack").load("todo-comments")
		require("snacks").picker.todo_comments()
	end, "All")
	map("<leader>pT", function()
		require("sethy.vimpack").load("todo-comments")
		require("snacks").picker.todo_comments({ keywords = { "TODO", "FORGETNOT", "FIXME" } })
	end, "mains")
end
