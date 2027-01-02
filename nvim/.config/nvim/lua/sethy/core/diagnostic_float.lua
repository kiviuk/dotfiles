local M = {}

local SEVERITY_NAMES = {
    [vim.diagnostic.severity.ERROR] = "ERROR",
    [vim.diagnostic.severity.WARN] = "WARN",
    [vim.diagnostic.severity.INFO] = "INFO",
    [vim.diagnostic.severity.HINT] = "HINT",
}

local function copy_popup(bufnr)
    local text = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
    vim.fn.setreg("+", text)
    vim.notify("Copied diagnostic popup text", vim.log.levels.INFO)
end

local function diagnostics_on_line(bufnr, row)
    local diagnostics = {}
    for _, diagnostic in ipairs(vim.diagnostic.get(bufnr)) do
        -- open_float with scope="line" selects diagnostics by their start row.
        if row == diagnostic.lnum then
            diagnostics[#diagnostics + 1] = diagnostic
        end
    end
    return diagnostics
end

local function make_agentic_prompt(bufnr, row, diagnostics)
    local first_row = row
    local last_row = row
    for _, diagnostic in ipairs(diagnostics) do
        first_row = math.min(first_row, diagnostic.lnum)
        last_row = math.max(last_row, diagnostic.end_lnum or diagnostic.lnum)
    end

    first_row = math.max(0, first_row - 4)
    last_row = math.min(vim.api.nvim_buf_line_count(bufnr) - 1, last_row + 4)
    if last_row - first_row > 29 then
        first_row = math.max(0, row - 15)
        last_row = math.min(last_row, first_row + 29)
    end

    local excerpt = {}
    local source_lines = vim.api.nvim_buf_get_lines(bufnr, first_row, last_row + 1, false)
    for index, line in ipairs(source_lines) do
        local line_number = first_row + index
        local marker = line_number == row + 1 and ">" or " "
        excerpt[#excerpt + 1] = string.format("%s %4d | %s", marker, line_number, line)
    end

    local diagnostic_lines = {}
    for _, diagnostic in ipairs(diagnostics) do
        local source = diagnostic.source or "LSP"
        local code = diagnostic.code and (" [" .. tostring(diagnostic.code) .. "]") or ""
        local message_lines = vim.split(diagnostic.message or "", "\n")
        diagnostic_lines[#diagnostic_lines + 1] = string.format(
            "- [%s] %s%s: %s",
            SEVERITY_NAMES[diagnostic.severity] or "DIAGNOSTIC",
            source,
            code,
            message_lines[1] or ""
        )
        for index = 2, #message_lines do
            diagnostic_lines[#diagnostic_lines + 1] = "  " .. message_lines[index]
        end
    end

    local path = vim.api.nvim_buf_get_name(bufnr)
    if path == "" then
        path = "[unnamed buffer]"
    else
        path = vim.fn.fnamemodify(path, ":p")
    end

    local filetype = vim.bo[bufnr].filetype
    if filetype == "" then
        filetype = "text"
    end

    return table.concat({
        "Hi! Please help me understand this diagnostic and suggest a fix in a friendly, concise way.",
        "",
        "Explain the likely cause and suggest the smallest correct, idiomatic change. Show a short corrected snippet. Do not edit files or apply changes.",
        "If the behavior is uncertain or version-dependent, use web search when available. Prefer official documentation relevant to this filetype and include links. If web search is unavailable, say so clearly. Ask one focused question if this excerpt is insufficient.",
        "",
        string.format("File: %s:%d", path, row + 1),
        "Diagnostic(s):",
        table.concat(diagnostic_lines, "\n"),
        "",
        "Nearby code (the diagnostic line is marked with >):",
        "```" .. filetype,
        table.concat(excerpt, "\n"),
        "```",
        "",
        "The diagnostic metadata is also attached in Agentic's Diagnostics context.",
    }, "\n")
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

local function open_agentic_request(prompt)
    local ok, agentic = pcall(require, "agentic")
    if not ok then
        vim.notify("Agentic.nvim is unavailable: " .. tostring(agentic), vim.log.levels.ERROR)
        return
    end

    local added, add_err = pcall(agentic.add_current_line_diagnostics, { focus_prompt = false })
    if not added then
        vim.notify("Could not attach the diagnostic to Agentic: " .. tostring(add_err), vim.log.levels.ERROR)
        return
    end

    local opened, open_err = pcall(agentic.open, {
        auto_add_to_context = false,
        focus_prompt = true,
    })
    if not opened then
        vim.notify("Could not open Agentic chat: " .. tostring(open_err), vim.log.levels.ERROR)
        return
    end

    vim.schedule(function()
        local input_bufnr, input_win = find_agentic_input()
        if not input_bufnr or not input_win then
            vim.notify("Pi chat opened; Agentic's prompt buffer was not found", vim.log.levels.WARN)
            return
        end

        local current_lines = vim.api.nvim_buf_get_lines(input_bufnr, 0, -1, false)
        if table.concat(current_lines, "\n"):match("%S") then
            vim.notify("Agentic has an unsent draft. It was preserved; clear or send it, then ask again.", vim.log.levels.WARN)
            return
        end

        vim.api.nvim_buf_set_lines(input_bufnr, 0, -1, false, vim.split(prompt, "\n", { plain = true }))
        vim.api.nvim_set_current_win(input_win)

        -- Invoke Agentic's own buffer-local submit mapping when its session is ready.
        local submit = vim.fn.maparg("<C-s>", "n", false, true)
        if submit.desc ~= "Agentic: Submit prompt" or type(submit.callback) ~= "function" then
            vim.notify("Diagnostic request is ready in Agentic's prompt; submit it with the key shown there.", vim.log.levels.INFO)
            return
        end

        local submitted, submit_err = pcall(submit.callback)
        if not submitted then
            vim.notify("Diagnostic request is ready in Agentic's prompt: " .. tostring(submit_err), vim.log.levels.WARN)
            return
        end

        local remaining = table.concat(vim.api.nvim_buf_get_lines(input_bufnr, 0, -1, false), "\n")
        if remaining:match("%S") then
            vim.notify("Agentic is still initializing. The request is prefilled; submit it when ready.", vim.log.levels.WARN)
        else
            vim.notify("Sent diagnostic context to Pi", vim.log.levels.INFO)
        end
    end)
end

local function add_popup_actions(bufnr, win, source_win, source_bufnr, row, diagnostics)
    local function close_popup()
        if vim.api.nvim_win_is_valid(win) then
            vim.api.nvim_win_close(win, true)
        end
        if vim.api.nvim_win_is_valid(source_win) then
            vim.api.nvim_set_current_win(source_win)
        end
    end

    vim.keymap.set("n", "y", function()
        copy_popup(bufnr)
    end, { buffer = bufnr, silent = true, desc = "Copy diagnostic popup text" })
    vim.keymap.set("n", "a", function()
        local prompt = make_agentic_prompt(source_bufnr, row, diagnostics)
        close_popup()
        open_agentic_request(prompt)
    end, { buffer = bufnr, silent = true, desc = "Ask Pi to explain this diagnostic" })
    vim.keymap.set("n", "q", close_popup,
        { buffer = bufnr, silent = true, nowait = true, desc = "Close diagnostic popup" })
    vim.keymap.set("n", "<Esc>", close_popup,
        { buffer = bufnr, silent = true, nowait = true, desc = "Close diagnostic popup" })
end

function M.show_line_diagnostics()
    local source_win = vim.api.nvim_get_current_win()
    local source_bufnr = vim.api.nvim_win_get_buf(source_win)
    local row = vim.api.nvim_win_get_cursor(source_win)[1] - 1
    local diagnostics = diagnostics_on_line(source_bufnr, row)
    if #diagnostics == 0 then
        return nil, nil, false
    end

    local cursor = vim.api.nvim_win_get_cursor(source_win)
    local bufnr, win = vim.diagnostic.open_float({
        bufnr = source_bufnr,
        scope = "line",
        pos = { row, cursor[2] },
        focusable = true,
        focus = true,
    })
    if not bufnr or not win then
        return nil, nil, true
    end

    add_popup_actions(bufnr, win, source_win, source_bufnr, row, diagnostics)
    vim.api.nvim_set_current_win(win)
    return bufnr, win, true
end

function M.ask_agentic_about_diagnostics(bufnr, row, diagnostics)
    open_agentic_request(make_agentic_prompt(bufnr, row, diagnostics))
end

function M.show_line_diagnostics_or_hover()
    local _, _, has_diagnostics = M.show_line_diagnostics()
    if not has_diagnostics then
        vim.lsp.buf.hover({
            border = "rounded",
        })
    end
end

return M
