local M = {}

local function valid_visual_mode(mode)
    return mode == "v" or mode == "V" or mode == "\22"
end

function M.capture_visual_selection(include_numbered_payload)
    local mode = vim.fn.mode()
    if not valid_visual_mode(mode) then
        return nil, "Start a Visual selection before adding exact code to Agentic"
    end

    local bufnr = vim.api.nvim_get_current_buf()
    local buf_name = vim.api.nvim_buf_get_name(bufnr)
    if buf_name == "" then
        return nil, "Save or name this buffer to attach an exact selection with a file path"
    end

    local anchor = vim.fn.getpos("v")
    local cursor = vim.fn.getpos(".")
    local region_opts = {
        type = mode,
        exclusive = vim.o.selection == "exclusive",
    }
    local lines = vim.fn.getregion(anchor, cursor, region_opts)
    local positions = vim.fn.getregionpos(
        anchor,
        cursor,
        vim.tbl_extend("force", region_opts, { eol = true })
    )
    if #lines == 0 or #positions == 0 then
        return nil, "The Visual selection is empty"
    end

    local first = positions[1][1]
    local last = positions[#positions][2]
    local FileSystem = require("agentic.utils.file_system")
    local Theme = require("agentic.theme")

    local selection_type = ({
        ["v"] = "characterwise",
        ["V"] = "linewise",
        ["\22"] = "blockwise",
    })[mode]

    local selection = {
        lines = lines,
        start_line = first[2],
        start_column = first[3],
        end_line = last[2],
        end_column = last[3],
        selection_type = selection_type,
        column_indexing = "1-based Neovim buffer byte columns from getregionpos",
        file_path = FileSystem.to_smart_path(buf_name),
        file_type = Theme.get_language_from_path(buf_name),
    }

    if include_numbered_payload then
        local first_line = math.min(first[2], last[2])
        local last_line = math.max(first[2], last[2])
        local source_lines = vim.api.nvim_buf_get_lines(bufnr, first_line - 1, last_line, false)
        selection.numbered_payload = require("sethy.core.selection_payload").format(
            vim.fn.expand("%:p"),
            vim.bo[bufnr].filetype,
            first_line,
            last_line,
            source_lines
        )
    end

    return selection
end

-- Agentic stores selected lines; the cropped lines and these tags preserve exact Visual ranges.
function M.attach_column_metadata(code_selection)
    if code_selection._sethy_exact_columns then
        return
    end

    local original_to_prompt = code_selection.to_prompt
    code_selection.to_prompt = function(self)
        local selections = self:get_selections()
        local display_lines, prompt = original_to_prompt(self)

        for index, selection in ipairs(selections) do
            local item = prompt[index]
            if item and selection.start_column and selection.end_column then
                local close_start, close_end = item.text:find("</line_end>", 1, true)
                if close_start then
                    local metadata = table.concat({
                        "<column_start>" .. selection.start_column .. "</column_start>",
                        "<column_end>" .. selection.end_column .. "</column_end>",
                        "<column_indexing>" .. selection.column_indexing .. "</column_indexing>",
                        "<selection_type>" .. selection.selection_type .. "</selection_type>",
                    }, "\n")
                    item.text = item.text:sub(1, close_end)
                        .. "\n"
                        .. metadata
                        .. item.text:sub(close_end + 1)
                end
            end
            if item and selection.numbered_payload then
                item.text = item.text .. "\n\nNumbered source context:\n" .. selection.numbered_payload
            end
        end

        return display_lines, prompt
    end
    code_selection._sethy_exact_columns = true
end

local function add_selection_to_context(selection)
    local Agentic = require("agentic")
    local SessionRegistry = require("agentic.session_registry")
    local callback_error
    local session = SessionRegistry.resolve_or_create(function(current_session)
        local ok, err = pcall(function()
            M.attach_column_metadata(current_session.code_selection)
            current_session.code_selection:add(selection)
        end)
        if not ok then
            callback_error = err
        end
    end)

    if callback_error then
        vim.notify("Could not add exact selection: " .. tostring(callback_error), vim.log.levels.ERROR, {
            title = "Agentic selection",
        })
        return nil
    end
    if not session then
        vim.notify("Could not resolve an Agentic session", vim.log.levels.ERROR, { title = "Agentic selection" })
        return nil
    end

    return Agentic, session
end

local function capture_and_add_selection(include_numbered_payload)
    local selection, selection_error = M.capture_visual_selection(include_numbered_payload)
    if not selection then
        vim.notify(selection_error, vim.log.levels.WARN, { title = "Agentic selection" })
        return nil
    end

    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
    local Agentic, session = add_selection_to_context(selection)
    if not Agentic then
        return nil
    end

    return selection, Agentic, session
end

local function find_agentic_input()
    local tabpage = vim.api.nvim_get_current_tabpage()
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
        local bufnr = vim.api.nvim_win_get_buf(win)
        if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].filetype == "AgenticInput" then
            return bufnr, win
        end
    end
end

local function open_agentic_with_prompt(Agentic, session, prompt)
    local opened, open_error = pcall(Agentic.open, {
        auto_add_to_context = false,
        focus_prompt = true,
    })
    if not opened then
        vim.notify("Selection was added, but Agentic could not open: " .. tostring(open_error),
            vim.log.levels.WARN, { title = "Agentic selection" })
        return
    end

    vim.schedule(function()
        local input_bufnr, input_win = find_agentic_input()
        if not input_bufnr or not input_win then
            vim.notify("Agentic's prompt buffer was not found", vim.log.levels.WARN, {
                title = "Agentic selection",
            })
            return
        end

        local current = table.concat(vim.api.nvim_buf_get_lines(input_bufnr, 0, -1, false), "\n")
        if current:match("%S") then
            vim.notify("Agentic has an unsent draft. It was preserved; clear or send it, then ask again.",
                vim.log.levels.WARN, { title = "Agentic selection" })
            return
        end

        vim.api.nvim_buf_set_lines(input_bufnr, 0, -1, false, vim.split(prompt, "\n", { plain = true }))
        vim.api.nvim_set_current_win(input_win)

        local function submit_when_ready()
            vim.api.nvim_set_current_win(input_win)

            local submit
            for _, key in ipairs({ "<C-s>", "<CR>" }) do
                local mapping = vim.fn.maparg(key, "n", false, true)
                if mapping.desc == "Agentic: Submit prompt" and type(mapping.callback) == "function" then
                    submit = mapping
                    break
                end
            end

            if not submit then
                vim.notify("Agentic's submit mapping was not found; the request remains in its prompt.",
                    vim.log.levels.ERROR, { title = "Agentic selection" })
                return
            end

            local submitted, submit_error = pcall(submit.callback)
            if not submitted then
                vim.notify("Could not submit the comment request: " .. tostring(submit_error),
                    vim.log.levels.ERROR, { title = "Agentic selection" })
                return
            end

            local remaining = table.concat(vim.api.nvim_buf_get_lines(input_bufnr, 0, -1, false), "\n")
            if remaining:match("%S") then
                vim.notify("Agentic did not accept the comment request; it remains in the prompt.",
                    vim.log.levels.ERROR, { title = "Agentic selection" })
            else
                vim.notify("Sent comment request to Pi with the exact selection", vim.log.levels.INFO, {
                    title = "Agentic selection",
                })
            end
        end

        if type(session.on_session_ready) == "function" then
            session:on_session_ready(function()
                vim.schedule(submit_when_ready)
            end, function()
                vim.notify("Agentic could not start a session; the comment request remains in its prompt.",
                    vim.log.levels.ERROR, { title = "Agentic selection" })
            end)
        else
            vim.schedule(submit_when_ready)
        end
    end)
end

function M.add_visual_selection()
    local selection, Agentic = capture_and_add_selection(true)
    if not selection then
        return
    end

    local opened, open_error = pcall(Agentic.open, { auto_add_to_context = false })
    if not opened then
        vim.notify("Exact selection was added, but Agentic could not open: " .. tostring(open_error),
            vim.log.levels.WARN, { title = "Agentic selection" })
        return
    end

    vim.notify("Added exact visual selection to Agentic context", vim.log.levels.INFO, {
        title = "Agentic selection",
    })
end

function M.ask_to_comment_above_selection()
    local selection, Agentic, session = capture_and_add_selection()
    if not selection then
        return
    end

    local prompt = table.concat({
        "Add a concise comment immediately above the selected code in `" .. selection.file_path .. "`.",
        "Use the attached exact selection as the reference and match the file's existing comment style.",
        "Keep the selected code unchanged and make no other edits.",
        "",
        "When writing or revising a code comment, first inspect enough surrounding code and project context to understand what the code does and why it exists.",
        "",
        "Write for a reader who hasn’t seen our conversation. Explain the non-obvious reason, rule, constraint, or effect that helps them understand the code. Use precise terms that match the code. Explain specialized terms when the reader needs that context.",
        "",
        "Use plain, natural English with clear subjects and verbs. Don’t repeat what the code already makes obvious, rely on unexplained shorthand, make assumptions, or cut necessary context just to be brief. Keep the comment as short as you can while keeping it clear.",
        "",
        "If the intent is unclear, inspect further or ask me instead of guessing. Match the file’s comment style, but don’t copy unclear wording. Before finishing, check that the comment is accurate, reads naturally, and makes sense to someone new to this code.",
        "",
        "If I asked you to edit a comment, change only the requested comment and leave the code unchanged.",
    }, "\n")
    open_agentic_with_prompt(Agentic, session, prompt)
end

return M
