-- Visible window borders: one global status line, muted divider lines between
-- all splits, a soft baby-blue frame around the active window (colorful-winsep),
-- and a small title line on editor and terminal windows.
local M = {}

local EDITOR_BACKGROUND = vim.env.NVIM_SNIPPETS_EDITOR == "1" and "#011423" or "#001419"

M.colors = {
    separator = "#2F4D63", -- muted slate blue, visible against the editor background
    active = "#7FA7C9", -- soft baby blue for the frame around the active window
    title = "#A9C7E0", -- active window title
    title_inactive = "#5A778C", -- other window titles
}

-- Neovim only draws horizontal divider lines when the status line is global.
vim.opt.laststatus = 3
vim.opt.fillchars:append({
    vert = "│",
    horiz = "─",
    horizup = "┴",
    horizdown = "┬",
    vertleft = "┤",
    vertright = "├",
    verthoriz = "┼",
})

function M.apply_highlights()
    local c = M.colors
    vim.api.nvim_set_hl(0, "WinSeparator", { fg = c.separator, bg = EDITOR_BACKGROUND })
    vim.api.nvim_set_hl(0, "VertSplit", { link = "WinSeparator" })
    vim.api.nvim_set_hl(0, "NvimTreeWinSeparator", { link = "WinSeparator" })
    vim.api.nvim_set_hl(0, "ColorfulWinSep", { fg = c.active, bg = EDITOR_BACKGROUND })
    vim.api.nvim_set_hl(0, "WinBar", { fg = c.title, bg = EDITOR_BACKGROUND, bold = true })
    vim.api.nvim_set_hl(0, "WinBarNC", { fg = c.title_inactive, bg = EDITOR_BACKGROUND })
end

-- Window titles. Only windows that show these exact strings are managed here,
-- so plugin windows (Agentic, NvimTree, pickers) keep their own winbar.
local FILE_WINBAR = " %f%m"
local TERMINAL_WINBAR = " Terminal  %{get(b:, 'term_title', '')}"

local function wanted_winbar(win)
    if vim.api.nvim_win_get_config(win).relative ~= "" then
        return nil
    end
    local buf = vim.api.nvim_win_get_buf(win)
    local buftype = vim.bo[buf].buftype
    local filetype = vim.bo[buf].filetype
    if buftype == "terminal" then
        return TERMINAL_WINBAR
    end
    if buftype == "" and filetype ~= "" and not filetype:match("^Agentic") and not filetype:match("^NvimTree") then
        return FILE_WINBAR
    end
    if buftype == "" and filetype == "" and vim.api.nvim_buf_get_name(buf) ~= "" then
        return FILE_WINBAR
    end
    return nil
end

local function is_ours(value)
    return value == FILE_WINBAR or value == TERMINAL_WINBAR
end

local function update_winbar(win)
    if not vim.api.nvim_win_is_valid(win) then
        return
    end
    local current = vim.wo[win].winbar
    local wanted = wanted_winbar(win)
    if wanted then
        if current == "" or is_ours(current) then
            vim.wo[win][0].winbar = wanted
        end
    elseif is_ours(current) then
        vim.wo[win][0].winbar = ""
    end
end

local group = vim.api.nvim_create_augroup("SethyWindowFrames", { clear = true })

-- New windows copy options from the window they were split from. Clear our title
-- right away so plugins that check for an empty winbar still draw their own.
vim.api.nvim_create_autocmd("WinNew", {
    group = group,
    callback = function()
        local win = vim.api.nvim_get_current_win()
        if is_ours(vim.wo[win].winbar) then
            vim.wo[win][0].winbar = ""
        end
        -- Splits of an already visible buffer get no BufWinEnter, so check once settled.
        vim.schedule(function()
            update_winbar(win)
        end)
    end,
})

vim.api.nvim_create_autocmd({ "BufWinEnter", "FileType", "TermOpen" }, {
    group = group,
    callback = function(args)
        for _, win in ipairs(vim.fn.win_findbuf(args.buf)) do
            update_winbar(win)
        end
    end,
})

vim.api.nvim_create_autocmd("VimEnter", {
    group = group,
    callback = function()
        for _, win in ipairs(vim.api.nvim_list_wins()) do
            update_winbar(win)
        end
    end,
})

return M
