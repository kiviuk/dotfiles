local M = {}

local SEVERITY_NAMES = {
    [vim.diagnostic.severity.ERROR] = "ERROR",
    [vim.diagnostic.severity.WARN] = "WARN",
    [vim.diagnostic.severity.INFO] = "INFO",
    [vim.diagnostic.severity.HINT] = "HINT",
}

local function diagnostics_on_line(bufnr, row)
    local diagnostics = {}
    for _, diagnostic in ipairs(vim.diagnostic.get(bufnr)) do
        if diagnostic.lnum == row then
            diagnostics[#diagnostics + 1] = diagnostic
        end
    end
    return diagnostics
end

local function diagnostic_lines(diagnostics)
    local lines = {}
    for _, diagnostic in ipairs(diagnostics) do
        local source = diagnostic.source or "LSP"
        local code = diagnostic.code and (" [" .. tostring(diagnostic.code) .. "]") or ""
        local message = vim.split(diagnostic.message or "", "\n", { plain = true })
        lines[#lines + 1] = string.format(
            "[%s] %s%s: %s",
            SEVERITY_NAMES[diagnostic.severity] or "DIAGNOSTIC",
            source,
            code,
            message[1] or ""
        )
        for index = 2, #message do
            lines[#lines + 1] = "  " .. message[index]
        end
    end
    return lines
end

local function hover_lines(win, bufnr)
    local clients = vim.lsp.get_clients({ bufnr = bufnr, method = "textDocument/hover" })
    local lines = {}
    local seen = {}
    for _, client in ipairs(clients) do
        local params = vim.lsp.util.make_position_params(win, client.offset_encoding or "utf-16")
        local response = client:request_sync("textDocument/hover", params, 500, bufnr)
        local content = response and not response.err and response.result and response.result.contents
        if content then
            local ok, converted = pcall(vim.lsp.util.convert_input_to_markdown_lines, content)
            if ok and converted and #converted > 0 then
                local text = table.concat(converted, "\n")
                if text:match("%S") and not seen[text] then
                    seen[text] = true
                    if #lines > 0 then
                        lines[#lines + 1] = ""
                    end
                    if #clients > 1 then
                        lines[#lines + 1] = "[" .. client.name .. "]"
                    end
                    for _, line in ipairs(converted) do
                        lines[#lines + 1] = line
                    end
                end
            end
        end
    end
    return lines
end

local function notification_lines()
    local lines = {}
    local ok, notifier = pcall(require, "snacks.notifier")
    if not ok or not notifier or type(notifier.get_history) ~= "function" then
        return lines
    end
    local history_ok, history = pcall(notifier.get_history, { reverse = true })
    if not history_ok or type(history) ~= "table" then
        return lines
    end
    for _, notif in ipairs(history) do
        local msg = tostring(notif.msg or "")
        if msg ~= "" or (notif.title and notif.title ~= "") then
            local timestamp = "??:??:??"
            if type(notif.added) == "number" then
                timestamp = os.date("%H:%M:%S", math.floor(notif.added))
            end
            local header = timestamp .. " " .. tostring(notif.level or "info"):upper()
            if notif.title and notif.title ~= "" then
                header = header .. " " .. notif.title
            end
            lines[#lines + 1] = header
            for _, line in ipairs(vim.split(msg, "\n", { plain = true })) do
                lines[#lines + 1] = "  " .. line
            end
            lines[#lines + 1] = ""
        end
    end
    while #lines > 0 and lines[#lines] == "" do
        lines[#lines] = nil
    end
    return lines
end

local function message_lines()
    local output = vim.trim(vim.fn.execute("1messages"))
    if output == "" then
        return {}
    end
    return vim.split(output, "\n", { plain = true })
end

local function make_sections(win, bufnr, diagnostics)
    local sections = {}
    local function add(title, lines)
        while #lines > 0 and lines[#lines] == "" do
            lines[#lines] = nil
        end
        if #lines > 0 then
            sections[#sections + 1] = { title = title, lines = lines }
        end
    end
    add("Diagnostics", diagnostic_lines(diagnostics))
    add("LSP Hover", hover_lines(win, bufnr))
    add("Notifications", notification_lines())
    add("Messages", message_lines())
    return sections
end

local function render(sections)
    local lines = {}
    for index, section in ipairs(sections) do
        if index > 1 then
            lines[#lines + 1] = ""
        end
        lines[#lines + 1] = "── " .. section.title .. " ──"
        for _, line in ipairs(section.lines) do
            lines[#lines + 1] = line
        end
    end
    return lines
end

function M.show()
    local source_win = vim.api.nvim_get_current_win()
    local source_bufnr = vim.api.nvim_win_get_buf(source_win)
    local row = vim.api.nvim_win_get_cursor(source_win)[1] - 1
    local diagnostics = diagnostics_on_line(source_bufnr, row)
    local sections = make_sections(source_win, source_bufnr, diagnostics)
    if #sections == 0 then
        vim.notify("No messages", vim.log.levels.INFO, { history = false })
        return
    end

    local lines = render(sections)
    local bufnr = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
    vim.bo[bufnr].buftype = "nofile"
    vim.bo[bufnr].bufhidden = "wipe"
    vim.bo[bufnr].swapfile = false
    vim.bo[bufnr].modifiable = false
    vim.bo[bufnr].filetype = "markdown"

    local width = math.max(1, math.min(vim.o.columns - 2, math.max(48, math.floor(vim.o.columns * 0.8))))
    local max_height = math.max(1, vim.o.lines - 3)
    local height = math.max(1, math.min(max_height, math.max(8, math.min(#lines, math.floor(vim.o.lines * 0.6)))))
    local win = vim.api.nvim_open_win(bufnr, true, {
        relative = "editor",
        row = math.max(0, math.floor((vim.o.lines - height) / 2)),
        col = math.max(0, math.floor((vim.o.columns - width) / 2)),
        width = width,
        height = height,
        style = "minimal",
        border = "rounded",
        title = " Messages ",
        title_pos = "center",
        focusable = true,
        zindex = 80,
    })
    vim.wo[win].wrap = true
    vim.wo[win].linebreak = true
    vim.wo[win].number = false
    vim.wo[win].relativenumber = false
    vim.wo[win].signcolumn = "no"
    vim.wo[win].cursorline = true

    local function close()
        if vim.api.nvim_win_is_valid(win) then
            vim.api.nvim_win_close(win, true)
        end
        if vim.api.nvim_win_is_valid(source_win) then
            vim.api.nvim_set_current_win(source_win)
        end
    end

    vim.keymap.set("n", "q", close, { buffer = bufnr, silent = true, nowait = true, desc = "Close message popup" })
    vim.keymap.set("n", "<Esc>", close, { buffer = bufnr, silent = true, nowait = true, desc = "Close message popup" })
    vim.keymap.set("n", "K", close, { buffer = bufnr, silent = true, nowait = true, desc = "Close message popup" })
    vim.keymap.set("n", "y", function()
        local text = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
        vim.fn.setreg("+", text)
        vim.fn.setreg("*", text)
        vim.notify("Copied all messages", vim.log.levels.INFO, { history = false })
    end, { buffer = bufnr, silent = true, nowait = true, desc = "Copy all messages" })

    if #diagnostics > 0 then
        vim.keymap.set("n", "a", function()
            close()
            require("sethy.core.diagnostic_float").ask_agentic_about_diagnostics(source_bufnr, row, diagnostics)
        end, { buffer = bufnr, silent = true, nowait = true, desc = "Ask Agentic about this diagnostic" })
    end

    return win
end

return M
