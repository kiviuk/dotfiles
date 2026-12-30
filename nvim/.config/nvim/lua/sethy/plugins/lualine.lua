return function()
		local lualine = require("lualine")

        local snippets_editor_theme = vim.env.NVIM_SNIPPETS_EDITOR == "1"
        local colors = snippets_editor_theme and {
            color0 = "#011423",
            color1 = "#0FC5ED",
            color2 = "#CBE0F0",
            color3 = "#0D263B",
            color4 = "#011423",
            color6 = "#7FAAC2",
            color7 = "#214969",
            color8 = "#24EAF7",
        } or {
            color0 = "#092236",
            color1 = "#ff5874",
            color2 = "#c3ccdc",
            color3 = "#1c1e26",
            color4 = "#11111B",
            color6 = "#a1aab8",
            color7 = "#828697",
            color8 = "#ae81ff",
        }
        local my_lualine_theme = {
            replace = {
                a = { fg = colors.color0, bg = colors.color1, gui = "bold" },
                b = { fg = colors.color2, bg = colors.color4 },
            },
            inactive = {
                a = { fg = colors.color6, bg = colors.color3, gui = "bold" },
                b = { fg = colors.color6, bg = colors.color4 },
                c = { fg = colors.color6, bg = colors.color4 },
            },
            normal = {
                a = { fg = colors.color0, bg = colors.color7, gui = "bold" },
                b = { fg = colors.color2, bg = colors.color4 },
                c = { fg = colors.color2, bg = colors.color4 },
            },
            visual = {
                a = { fg = colors.color0, bg = colors.color8, gui = "bold" },
                b = { fg = colors.color2, bg = colors.color4 },
            },
            insert = {
                a = { fg = colors.color0, bg = colors.color2, gui = "bold" },
                b = { fg = colors.color2, bg = colors.color4 },
            },
        }

        local statusline_bg = "#0D263B"
        local prompt_surface_bg = snippets_editor_theme and "#011423" or "#001419"
        local statusline_fg = snippets_editor_theme and "#CBE0F0" or "#C3CCDC"
        local function section(fg, bold)
            return {
                fg = fg or statusline_fg,
                bg = statusline_bg,
                gui = bold and "bold" or nil,
            }
        end
        local function flat_mode_theme()
            return {
                a = section(statusline_fg, true),
                b = section(statusline_fg),
                c = section(statusline_fg),
                x = section(statusline_fg),
                y = section(statusline_fg),
                z = section(statusline_fg),
            }
        end
        local darkmodern_lualine_theme = {
            normal = flat_mode_theme(),
            insert = flat_mode_theme(),
            visual = flat_mode_theme(),
            replace = flat_mode_theme(),
            command = flat_mode_theme(),
            terminal = flat_mode_theme(),
            inactive = {
                a = section(colors.color6, true),
                b = section(colors.color6),
                c = section(colors.color6),
                x = section(colors.color6),
                y = section(colors.color6),
                z = section(colors.color6),
            },
        }

        local mode = {
            'mode',
            fmt = function(str)
                return '' .. str
            end,
        }

        local diff = {
            'diff',
            colored = true,
            symbols = { added = ' ', modified = ' ', removed = ' ' }, -- changes diff symbols
            -- cond = hide_in_width,
        }

        local filename = {
            'filename',
            file_status = true,
            path = 0,
            padding = 1,
            color = { fg = snippets_editor_theme and "#0FC5ED" or "#b8d700", gui = "bold" },
        }

        local branch = {'branch', icon = {'', color={fg=snippets_editor_theme and '#24EAF7' or '#A6D4DE'}}, '|'}

        local position = {
            function()
                local line = math.max(1, vim.fn.line("."))
                local total = math.max(1, vim.api.nvim_buf_line_count(0))
                local column = math.max(1, vim.fn.col("."))
                local percent = math.floor(line / total * 100)
                return string.format("Pos: %03d/%d:%03d %3d%%%%", line, total, column, percent)
            end,
            cond = function()
                return vim.bo.buftype == ""
            end,
        }

        local theme_notice = {
            function()
                return "Theme: " .. tostring(vim.g.sethy_theme_notice)
            end,
            cond = function()
                return vim.g.sethy_theme_notice ~= nil
            end,
        }

        local function file_timestamp(label, field)
            return {
                function()
                    local path = vim.api.nvim_buf_get_name(0)
                    local stat = path ~= "" and vim.uv.fs_stat(path) or nil
                    local timestamp = stat and stat[field]
                    if not timestamp or type(timestamp.sec) ~= "number" then
                        return label .. "unavailable"
                    end
                    return label .. os.date("%Y-%m-%d %H:%M:%S", timestamp.sec)
                end,
                cond = function()
                    return vim.bo.buftype == ""
                end,
            }
        end

		lualine.setup({
            icons_enabled = true,
			options = {
                -- One status line for the whole screen, so Neovim draws divider lines between all splits.
                globalstatus = true,
                disabled_filetypes = {
                    statusline = { "AgenticChat", "AgenticInput", "AgenticCode", "AgenticFiles", "AgenticDiagnostics" },
                    winbar = { "AgenticChat", "AgenticInput", "AgenticCode", "AgenticFiles", "AgenticDiagnostics" },
                },
                theme = function()
                    return vim.g.colors_name == "darkmodern" and darkmodern_lualine_theme or my_lualine_theme
                end,
				component_separators = { left = "|", right = "|" },
				section_separators = { left = "|", right = "" },
			},
			sections = {
                lualine_a = { mode },
                lualine_b = { filename },
                lualine_c = { branch, diff },
				lualine_x = {
					-- { "encoding",},
					-- { "fileformat" },
					{ "filetype" },
                    {
                        function()
                            local path = vim.api.nvim_buf_get_name(0)
                            if path == "" or not vim.uv.fs_stat(path) then
                                return "Perm: ?"
                            end
                            return "Perm: " .. vim.fn.getfperm(path)
                        end,
                        cond = function()
                            return vim.bo.buftype == ""
                        end,
                    },
                    file_timestamp("DOB: ", "birthtime"),
                    file_timestamp("LM: ", "mtime"),
				},
                lualine_y = { theme_notice, position },
                lualine_z = {},
			},
		})

        local function set_darkmodern_bar_backgrounds()
            if vim.g.colors_name ~= "darkmodern" then
                return
            end

            for _, group in ipairs({ "StatusLine", "StatusLineNC" }) do
                local highlights = vim.api.nvim_get_hl(0, { name = group, link = false })
                highlights.fg = statusline_fg
                highlights.bg = statusline_bg
                vim.api.nvim_set_hl(0, group, highlights)
            end
            for _, group in ipairs({ "MsgArea", "MsgSeparator", "ModeMsg" }) do
                local highlights = vim.api.nvim_get_hl(0, { name = group, link = false })
                highlights.fg = statusline_fg
                highlights.bg = prompt_surface_bg
                vim.api.nvim_set_hl(0, group, highlights)
            end

            local transparent_statusline = vim.api.nvim_get_hl(0, { name = "lualine_transparent", link = false })
            transparent_statusline.bg = prompt_surface_bg
            vim.api.nvim_set_hl(0, "lualine_transparent", transparent_statusline)
        end
        local statusline_group = vim.api.nvim_create_augroup("SethyDarkModernStatusline", { clear = true })
        vim.api.nvim_create_autocmd("ColorScheme", {
            group = statusline_group,
            callback = function()
                vim.schedule(set_darkmodern_bar_backgrounds)
            end,
        })
        set_darkmodern_bar_backgrounds()
end
