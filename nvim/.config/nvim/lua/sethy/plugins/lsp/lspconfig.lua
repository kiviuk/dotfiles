return function()
        -- NOTE: LSP Custom Keybinds
        vim.api.nvim_create_autocmd("LspAttach", {
            group = vim.api.nvim_create_augroup("UserLspConfig", { clear = true }),
            callback = function(ev)
                -- Buffer local mappings
                local opts = { buffer = ev.buf, silent = true }

                -- Keymaps
                opts.desc = "Show LSP references"
                vim.keymap.set("n", "gR", "<cmd>Telescope lsp_references<CR>", opts)
                vim.keymap.set("n", "gr", "<cmd>Telescope lsp_references<CR>", opts)

                opts.desc = "Go to declaration"
                vim.keymap.set("n", "gD", vim.lsp.buf.declaration, opts)

                opts.desc = "Show LSP definitions"
                vim.keymap.set("n", "gd", "<cmd>Telescope lsp_definitions<CR>", opts)

                opts.desc = "Show LSP implementations"
                vim.keymap.set("n", "gi", "<cmd>Telescope lsp_implementations<CR>", opts)

                opts.desc = "Show LSP type definitions"
                vim.keymap.set("n", "gt", "<cmd>Telescope lsp_type_definitions<CR>", opts)

                opts.desc = "See available code actions"
                vim.keymap.set({ "n", "v" }, "<leader>vca", function() vim.lsp.buf.code_action() end, opts)

                local client = vim.lsp.get_client_by_id(ev.data.client_id)
                if client and client.name == "ty" then
                    local annotation_action = function()
                        require("sethy.core.python_annotations").add_inferred_type()
                    end
                    local annotation_opts = {
                        buffer = ev.buf,
                        silent = true,
                        desc = "Review inferred Python type annotation",
                    }
                    local repeat_target = "<Plug>(TyInferredType)"
                    vim.keymap.set("n", repeat_target, annotation_action, annotation_opts)
                    vim.keymap.set("n", "<leader>vct", repeat_target, vim.tbl_extend("force", annotation_opts, {
                        remap = true,
                    }))
                end

                opts.desc = "Smart rename"
                vim.keymap.set("n", "<leader>rn", vim.lsp.buf.rename, opts)

                opts.desc = "Show buffer diagnostics"
                -- vim.keymap.set("n", "<leader>D", "<cmd>Telescope diagnostics bufnr=0<CR>", opts)
                vim.keymap.set("n", "<leader>D", function() require("snacks").picker.diagnostics_buffer() end, opts)

                opts.desc = "Show line diagnostics, or LSP hover when none are present"
                vim.keymap.set("n", "K", function()
                    require("sethy.core.diagnostic_float").show_line_diagnostics_or_hover()
                end, opts)

                opts.desc = "Show signature help"
                vim.keymap.set("i", "<C-h>", function() vim.lsp.buf.signature_help() end, opts)
            end,
        })

        -- NOTE: Diagnostic Setup
        -- Define sign icons for each severity
        local signs = {
            [vim.diagnostic.severity.ERROR] = " ",
            [vim.diagnostic.severity.WARN] = " ",
            [vim.diagnostic.severity.HINT] = "󰠠 ",
            [vim.diagnostic.severity.INFO] = " ",
        }
        -- update diagnostic config function
        vim.diagnostic.config({
            signs = { text = signs },
            virtual_text = false,
            underline = true,
            update_in_insert = false,
            float = {
                focusable = false,
                style = "minimal",
                border = "rounded",
                source = true,
            },
        })

        -- toggle for virtual text
        vim.keymap.set("n", "<leader>lx", function()
            local current = vim.diagnostic.config().virtual_text
            vim.diagnostic.config({ virtual_text = not current })
        end, { desc = "Toggle LSP virtual text" })

        -- NOTE: Setup servers
        -- Keep blink.cmp lazy until InsertEnter by supplying its static LSP completion capabilities here.
        local capabilities = vim.tbl_deep_extend("force", vim.lsp.protocol.make_client_capabilities(), {
            textDocument = {
                completion = {
                    completionItem = {
                        commitCharactersSupport = false,
                        deprecatedSupport = true,
                        documentationFormat = { "markdown", "plaintext" },
                        insertReplaceSupport = true,
                        insertTextModeSupport = { valueSet = { 1 } },
                        labelDetailsSupport = true,
                        preselectSupport = false,
                        resolveSupport = {
                            properties = { "documentation", "detail", "additionalTextEdits", "command", "data" },
                        },
                        snippetSupport = true,
                        tagSupport = { valueSet = { 1 } },
                    },
                    completionList = {
                        itemDefaults = { "commitCharacters", "editRange", "insertTextFormat", "insertTextMode", "data" },
                    },
                    contextSupport = true,
                    insertTextMode = 1,
                },
            },
        })

        -- Global LSP settings (applied to all servers)
        vim.lsp.config('*', {
            capabilities = capabilities,
        })

        vim.lsp.config("ty", {
            cmd = { vim.fs.joinpath(vim.fn.stdpath("data"), "mason", "bin", "ty"), "server" },
            root_dir = function(bufnr, on_dir)
                local file = vim.api.nvim_buf_get_name(bufnr)
                local root = vim.fs.root(file, "uv.lock")
                    or vim.fs.root(file, {
                        "ty.toml",
                        "pyproject.toml",
                        "setup.py",
                        "setup.cfg",
                        "requirements.txt",
                        "Pipfile",
                        ".git",
                    }) or vim.fs.dirname(file)
                if root then
                    on_dir(root)
                end
            end,
            before_init = function(_, config)
                local root = config.root_dir
                local lib_path = root and vim.fs.joinpath(root, "lib")
                if not lib_path or vim.fn.isdirectory(vim.fs.joinpath(lib_path, "pvtg")) ~= 1 then
                    return
                end

                local extra_paths = { lib_path }
                vim.list_extend(extra_paths, vim.fn.globpath(root, ".venv/lib/python*/site-packages", false, true))
                for _, pattern in ipairs({ "gigalix/**/processing", "impact/**/processing" }) do
                    vim.list_extend(extra_paths, vim.fn.globpath(root, pattern, false, true))
                end
                config.settings = vim.tbl_deep_extend("force", config.settings or {}, {
                    ty = {
                        configuration = {
                            environment = {
                                ["extra-paths"] = extra_paths,
                            },
                        },
                    },
                })
            end,
            settings = {
                ty = {
                    diagnosticMode = "openFilesOnly",
                    completions = {
                        autoImport = true,
                    },
                    inlayHints = {
                        variableTypes = true,
                    },
                },
            },
        })

        local function project_ruff_root(path)
            local root = vim.fs.root(path, "uv.lock")
            local config = root and vim.fs.joinpath(root, "ruff.toml")
            return config and vim.fn.filereadable(config) == 1 and root or nil
        end

        vim.lsp.config("ruff", {
            root_dir = function(bufnr, on_dir)
                local file = vim.api.nvim_buf_get_name(bufnr)
                local root = project_ruff_root(file)
                    or vim.fs.root(file, { "pyproject.toml", "ruff.toml", ".ruff.toml" })
                    or vim.fs.root(file, ".git")
                    or vim.fs.dirname(file)
                if root then on_dir(root) end
            end,
            cmd = function(dispatchers, config)
                local root = project_ruff_root(config.root_dir)
                local command = root and {
                    "uv", "run", "--no-sync", "ruff", "--config", vim.fs.joinpath(root, "ruff.toml"), "server",
                } or { "ruff", "server" }
                return vim.lsp.rpc.start(command, dispatchers, {
                    cwd = config.cmd_cwd or config.root_dir,
                    env = config.cmd_env,
                    detached = config.detached,
                })
            end,
            before_init = function(params, config)
                local root = project_ruff_root(config.root_dir)
                if root then
                    params.initializationOptions = vim.tbl_deep_extend("force", params.initializationOptions or {}, {
                        settings = { configuration = { src = { root } }, configurationPreference = "editorFirst" },
                    })
                end
            end,
        })

        -- Configure and enable LSP servers
        -- lua_ls
        vim.lsp.config("lua_ls", {
            settings = {
                Lua = {
                    diagnostics = {
                        globals = { "vim" },
                    },
                    completion = {
                        callSnippet = "Replace",
                    },
                    workspace = {
                        library = {
                            [vim.fn.expand("$VIMRUNTIME/lua")] = true,
                            [vim.fn.stdpath("config") .. "/lua"] = true,
                        },
                    },
                },
            },
        })

        -- ts_ls (TypeScript/JavaScript)
        vim.lsp.config("ts_ls", {
            filetypes = {
                "javascript",
                "javascriptreact",
                "typescript",
                "typescriptreact",
            },
            single_file_support = true,
            init_options = {
                preferences = {
                    includeCompletionsForModuleExports = true,
                    includeCompletionsForImportStatements = true,
                },
            },
            settings = {
                typescript = {
                    inlayHints = {
                        includeInlayParameterNameHints = "all",
                        includeInlayVariableTypeHints = true,
                        includeInlayFunctionParameterTypeHints = true,
                    },
                },
                javascript = {
                    validate = {
                        enable = true,
                    },
                    inlayHints = {
                        includeInlayParameterNameHints = "all",
                        includeInlayVariableTypeHints = true,
                    },
                },
            },
        })

        -- css
        vim.lsp.config("cssls", {
          filetypes = { "css", "scss", "less" },
          init_options = { provideFormatter = true },
          single_file_support = true,
          settings = {
            css = {
              lint = {
                unknownAtRules = "ignore",
              },
              validate = true
            },
            scss = {
              lint = {
                unknownAtRules = "ignore"
              },
              validate = true
            },
            less = {
              lint = {
                unknownAtRules = "ignore"
              },
              validate = true
            },
          },
        })

        -- tailwind
        vim.lsp.config("tailwindcss", {
            filetypes = {
                "html",
                "css",
                "javascript",
                "typescript",
                "javascriptreact",
                "typescriptreact",
                "svelte",
                "vue",
            },
        })

        -- Instead of using mason enable all configured LSP via `automatic_enable=true`
        -- Prefer more control by enable manual server call below via vim.lsp.enable("")
        -- mason config: lua/sethy/plugins/lsp/mason.lua:22
        vim.lsp.config("shuck", {
            cmd = {
                vim.fs.joinpath(vim.fn.expand("~/Projects/shuck"), "target", "debug", "shuck"),
                "server",
            },
            root_dir = function(bufnr, on_dir)
                local file = vim.api.nvim_buf_get_name(bufnr)
                local root = vim.fs.root(file, { ".shuck.toml", ".git" }) or vim.fs.dirname(file)
                if root then on_dir(root) end
            end,
        })

        vim.lsp.enable({
            "shuck",
            "lua_ls",
            "html",
            "cssls",
            "ts_ls",
            "rust_analyzer",
            "tailwindcss",
            "marksman",
            "ty",
            "ruff",
            "clangd",
        })
end
