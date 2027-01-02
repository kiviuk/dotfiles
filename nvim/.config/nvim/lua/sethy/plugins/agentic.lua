return function()
    local pi_command = vim.fn.exepath("~/.local/bin/piagent")
    local provider_env = {}
    if pi_command ~= "" then
        provider_env.PI_ACP_PI_COMMAND = pi_command
        provider_env.PI_CODING_AGENT_DIR = "/srv/piagent/piagent-config"
    end

    -- Use the pi-bolt binary from PATH and the shared configuration in
    -- /srv/piagent/piagent-config for pi-acp.
    require("agentic").setup({
       provider = "pi-acp",
       acp_providers = {
           ["pi-acp"] = {
               env = provider_env,
           },
        },
        -- Keep focus in the prompt after submitting. Moving to chat closes
        -- the picker opened by /new.
        settings = {
            move_cursor_to_chat_on_submit = false,
        },
        windows = {
            -- Keep Agentic as a right-hand split, with the FFF picker’s transparent surface.
            position = "right",
            width = "40%",
            files = {
                win_opts = {
                    winhighlight = "EndOfBuffer:AgenticPromptEndOfBuffer",
                },
            },
            code = {
                win_opts = {
                    winhighlight = "EndOfBuffer:AgenticPromptEndOfBuffer",
                },
            },
            diagnostics = {
                win_opts = {
                    winhighlight = "EndOfBuffer:AgenticPromptEndOfBuffer",
                },
            },
            chat = {
                win_opts = {
                    winhighlight = table.concat({
                        "EndOfBuffer:AgenticPromptEndOfBuffer",
                        "LineNr:Normal",
                        "CursorLineNr:Normal",
                        "SignColumn:Normal",
                        "CursorLineSign:Normal",
                        "FoldColumn:Normal",
                        "CursorLineFold:Normal",
                        "WinBar:Normal",
                        "WinBarNC:Normal",
                        "StatusLine:AgenticPromptDivider",
                        "StatusLineNC:AgenticPromptDivider",
                        "WinSeparator:AgenticPromptBorder",
                        "VertSplit:AgenticPromptBorder",
                    }, ","),
                    statusline = "%#AgenticPromptDivider#%{repeat('━', winwidth(0))}",
                },
            },
            input = {
                win_opts = {
                    winhighlight = table.concat({
                        "EndOfBuffer:AgenticPromptEndOfBuffer",
                        "Normal:AgenticPromptBackground",
                        "NormalNC:AgenticPromptBackground",
                        "WinBar:AgenticPromptBackground",
                        "WinBarNC:AgenticPromptBackground",
                        "StatusLine:AgenticPromptBackground",
                        "StatusLineNC:AgenticPromptBackground",
                        "WinSeparator:AgenticPromptBorder",
                        "VertSplit:AgenticPromptBorder",
                    }, ","),
                },
            },
        },
    })

    local function install_agentic_thought_end_marker()
        local config = require("agentic.config")
        local sessions = require("agentic.session_registry")
        local namespace = vim.api.nvim_create_namespace("SethyAgenticThoughtEnd")
        local previous_update = config.hooks.on_session_update
        local previous_complete = config.hooks.on_response_complete

        local function add_marker(session_key)
            local session = sessions.get(session_key)
            local thinking_namespace = vim.api.nvim_get_namespaces().agentic_thinking
            if not session or not thinking_namespace then
                return
            end

            local has_thought = false
            local messages = session.chat_history and session.chat_history.messages or {}
            for index = #messages, 1, -1 do
                local message = messages[index]
                if message.type == "user" then
                    break
                end
                if message.type == "thought" then
                    has_thought = true
                    break
                end
            end
            if not has_thought then
                return
            end

            local bufnr = session.widget and session.widget.buf_nrs.chat
            if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
                return
            end

            local marks = vim.api.nvim_buf_get_extmarks(bufnr, thinking_namespace, 0, -1, { details = true })
            local thought_mark = marks[#marks]
            if not thought_mark then
                return
            end

            local details = thought_mark[4]
            local row, col = details.end_row, details.end_col
            local state = session._sethy_agentic_thought_end
            if state and state.bufnr == bufnr then
                local position = vim.api.nvim_buf_get_extmark_by_id(bufnr, namespace, state.id, {})
                if position[1] == row and position[2] == col then
                    return
                end
            end

            local id = vim.api.nvim_buf_set_extmark(bufnr, namespace, row, col, {
                right_gravity = false,
                virt_text = { { " 💬", "AgenticThinking" } },
                virt_text_pos = "inline",
            })
            session._sethy_agentic_thought_end = { bufnr = bufnr, id = id }
        end

        config.hooks.on_session_update = function(data)
            if previous_update then
                previous_update(data)
            end
            if data.update.sessionUpdate == "agent_message_chunk" then
                add_marker(data.session_key)
            end
        end

        config.hooks.on_response_complete = function(data)
            if previous_complete then
                previous_complete(data)
            end
            add_marker(data.session_key)
        end
    end

    -- shortcut: uses Agentic's thought-range namespace;
    -- update this hook if that namespace changes.
    install_agentic_thought_end_marker()

    vim.keymap.set("n", "<leader>pp", function()
        require("agentic").toggle()
    end, { desc = "Toggle Pi ACP chat" })
    vim.keymap.set("n", "<leader>pq", function()
        require("agentic").restore_session()
    end, { desc = "Restore a Pi ACP session" })
    vim.keymap.set("v", "<leader>ax", function()
        require("sethy.core.agentic_exact_selection").add_visual_selection()
    end, { desc = "Add exact visual selection to Pi chat context" })
    vim.keymap.set("v", "<leader>ak", function() 
        require("sethy.core.agentic_exact_selection").ask_to_comment_above_selection()
    end, { desc = "Ask Pi to add a comment above the selection" })
    vim.keymap.set({ "n", "v" }, "<leader>af", function()
        require("agentic").add_file()
    end, { desc = "Add current file to Pi chat context" })
end
