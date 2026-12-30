return function()
            require("blink.cmp").setup({
                enabled = function()
                    return vim.bo.filetype ~= "AgenticInput"
                end,
                fuzzy = {
                    implementation = "prefer_rust",
                },
                keymap = {
                    preset = "default",
                    ["<Tab>"] = {
                        function(cmp)
                            -- Keep LuaSnip and native LSP snippet stops ahead of Copilot.
                            if cmp.snippet_active({ direction = 1 }) then
                                return cmp.snippet_forward()
                            end
                            if vim.snippet and vim.snippet.active({ direction = 1 }) then
                                vim.snippet.jump(1)
                                return true
                            end
                            local copilot = package.loaded["copilot.suggestion"]
                            if copilot and copilot.is_visible() then
                                copilot.accept()
                                return true
                            end
                            return false
                        end,
                        "snippet_forward",
                        "fallback",
                    },
                    ["<C-space>"] = false, -- reserved as the tmux prefix
                    ["<C-a>"] = { "show", "show_documentation", "hide_documentation" },
                    ["<CR>"] = { "accept", "fallback" },
                    ["<char-160>"] = { "show", "fallback" },
                },
                completion = {
                    menu = {
                        auto_show = true,
                        border = "rounded",
                        draw = {
                            padding = 1,
                        },
                    },
                    documentation = {
                        auto_show = true,
                        window = {
                            border = "rounded",
                        },
                    },
                    ghost_text = {
                        enabled = true,
                        show_with_menu = true,
                    },
                    accept = {
                        auto_brackets = {
                            enabled = true,
                        },
                    },
                },
                cmdline = {
                    enabled = true,
                    keymap = { preset = "cmdline" },
                    completion = {
                        menu = { auto_show = false },
                    },
                },
                sources = {
                    default = { "lsp", "path", "buffer", "snippets" },
                    providers = {
                        lsp = {
                            opts = {
                                tailwind_color_icon = "󱓻"
                            }
                        },
                    }
                },
                appearance = {
                    use_nvim_cmp_as_default = false,
                    nerd_font_variant = "mono",
                },
                snippets = {
                    preset = "luasnip"
                },
            })
            -- Keep function-shaped auto-import completions as bare names in decorators.
            local bracket_config = require("blink.cmp.completion.brackets.config")
            local default_python_exception = bracket_config.exceptions.by_filetype.python
            bracket_config.exceptions.by_filetype.python = function(ctx)
                if ctx.line:match("^%s*@[%w_%.]*%s*$") then
                    return false
                end
                if type(default_python_exception) == "function" then
                    return default_python_exception(ctx)
                end
                return nil
            end

            require("luasnip.loaders.from_vscode").lazy_load()
end
