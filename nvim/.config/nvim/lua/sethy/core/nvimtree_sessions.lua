local M = {}

local function is_tree_buffer(buf)
    if not vim.api.nvim_buf_is_valid(buf) then
        return false
    end
    local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":t")
    return name:match("^NvimTree_[0-9]+$") ~= nil or vim.bo[buf].filetype == "NvimTree"
end

local function is_agentic_buffer(buf)
    return vim.bo[buf].filetype:match("^Agentic") ~= nil
end

local function find_editor_window(preferred_file)
    local fallback
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        local buf = vim.api.nvim_win_get_buf(win)
        local config = vim.api.nvim_win_get_config(win)
        if not is_tree_buffer(buf)
            and not is_agentic_buffer(buf)
            and vim.bo[buf].buftype == ""
            and config.relative == ""
        then
            if preferred_file and vim.api.nvim_buf_get_name(buf) == preferred_file then
                return win
            end
            fallback = fallback or win
        end
    end
    return fallback
end

local function editor_file(preferred_file)
    local win = find_editor_window(preferred_file)
    return win and vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win)) or nil
end

function M.capture_and_close()
    local api = package.loaded["nvim-tree.api"]
    if not api or not api.tree.is_visible() then
        return nil
    end

    local state = { file = editor_file() }
    local tree_win = api.tree.winid()
    if tree_win then
        pcall(vim.api.nvim_win_call, tree_win, function()
            state.root = require("nvim-tree.core").get_cwd()
        end)
        api.tree.close_in_this_tab()
    end
    return state
end

function M.detect_restored_placeholder()
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if is_tree_buffer(vim.api.nvim_win_get_buf(win)) then
            return {
                root = vim.fn.getcwd(),
                file = editor_file(),
            }
        end
    end
end

local function close_stale_tree_windows(state)
    local windows = vim.api.nvim_tabpage_list_wins(0)
    for _, win in ipairs(windows) do
        if vim.api.nvim_win_is_valid(win) and is_tree_buffer(vim.api.nvim_win_get_buf(win)) then
            if #vim.api.nvim_tabpage_list_wins(0) > 1 then
                pcall(vim.api.nvim_win_close, win, true)
            else
                local replacement
                if state.file and vim.fn.filereadable(state.file) == 1 then
                    replacement = vim.fn.bufadd(state.file)
                    vim.fn.bufload(replacement)
                end
                vim.api.nvim_win_set_buf(win, replacement or vim.api.nvim_create_buf(true, false))
            end
        end
    end
end

function M.restore(state)
    if type(state) == "table" and type(state[1]) == "table" then
        state = state[1]
    end
    if type(state) ~= "table" then
        return
    end

    local api = package.loaded["nvim-tree.api"]
    if api and api.tree.is_visible() then
        api.tree.close_in_this_tab()
    end
    close_stale_tree_windows(state)

    local root = state.root
    if not root or vim.fn.isdirectory(root) ~= 1 then
        root = nil
    end
    api = package.loaded["nvim-tree.api"]
    if api then
        api.tree.open(root and { path = root } or {})
    else
        local command = "NvimTreeOpen"
        if root then
            command = command .. " " .. vim.fn.fnameescape(root)
        end
        local ok, err = pcall(vim.cmd, command)
        if not ok then
            vim.notify("Could not reopen NvimTree: " .. tostring(err), vim.log.levels.ERROR)
            return
        end
        api = require("nvim-tree.api")
    end
    local editor_win = find_editor_window(state.file)
    if state.file and vim.fn.filereadable(state.file) == 1 then
        local file_bufnr = vim.fn.bufadd(state.file)
        vim.fn.bufload(file_bufnr)
        api.tree.find_file({ buf = file_bufnr, open = true, update_root = false, focus = false })
    end
    if editor_win and vim.api.nvim_win_is_valid(editor_win) then
        vim.api.nvim_set_current_win(editor_win)
    end
end

return M
