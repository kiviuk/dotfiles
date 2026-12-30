local M = {}

local active_win

local function close_active()
    if active_win and vim.api.nvim_win_is_valid(active_win) then
        vim.api.nvim_win_close(active_win, true)
    end
    active_win = nil
end

function M.show()
    close_active()

    local cursor = vim.api.nvim_win_get_cursor(0)
    local ok, details = pcall(vim.inspect_pos, 0, cursor[1] - 1, cursor[2])
    local text = ok and vim.inspect(details) or tostring(details)
    local lines = vim.split(text, "\n", { plain = true })

    local max_line_width = 1
    for _, line in ipairs(lines) do
        max_line_width = math.max(max_line_width, vim.fn.strdisplaywidth(line))
    end

    local width = math.min(math.max(1, vim.o.columns - 4), math.max(36, max_line_width + 2))
    local height = math.min(#lines, math.max(1, vim.o.lines - 4))
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_set_option_value("modifiable", false, { buf = buf })

    local win = vim.api.nvim_open_win(buf, true, {
        relative = "editor",
        row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
        col = math.max(0, math.floor((vim.o.columns - width) / 2)),
        width = width,
        height = height,
        style = "minimal",
        border = "rounded",
        title = " Inspect ",
        title_pos = "center",
        zindex = 80,
    })
    active_win = win

    vim.wo[win].wrap = true
    vim.wo[win].cursorline = true
    vim.wo[win].number = false
    vim.wo[win].relativenumber = false
    vim.wo[win].signcolumn = "no"

    local function close()
        close_active()
    end
    local opts = { buffer = buf, silent = true, nowait = true, desc = "Close Inspect window" }
    vim.keymap.set("n", "q", close, opts)
    vim.keymap.set("n", "<Esc>", close, opts)
    vim.keymap.set("n", "<C-c>", close, opts)

    return win
end

return M
