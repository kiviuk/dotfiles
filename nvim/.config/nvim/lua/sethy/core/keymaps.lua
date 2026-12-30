local opts = { noremap = true, silent = true }

vim.g.mapleader = " "

local agentic_escape_group = vim.api.nvim_create_augroup("SethyAgenticStopGeneration", { clear = true })
vim.api.nvim_create_autocmd("FileType", {
    group = agentic_escape_group,
    pattern = { "AgenticInput", "AgenticChat" },
    callback = function(args)
        vim.keymap.set({ "n", "i", "x" }, "<Esc>", function()
            local session = require("agentic.session_registry").current()
            if session and session.is_generating then
                require("agentic").stop_generation()
            end

            return vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
        end, {
            buffer = args.buf,
            expr = true,
            desc = "Stop Agentic generation",
            replace_keycodes = true,
        })
    end,
})

local unsaved_hunks = require("sethy.core.unsaved_hunks")
vim.keymap.set("n", "]u", unsaved_hunks.next_hunk, { desc = "Next unsaved hunk" })
vim.keymap.set("n", "[u", unsaved_hunks.prev_hunk, { desc = "Previous unsaved hunk" })
vim.keymap.set("n", "<leader>up", unsaved_hunks.preview_hunk, { desc = "Preview unsaved hunk" })
vim.keymap.set("n", "<leader>ur", unsaved_hunks.revert_hunk, { desc = "Revert unsaved hunk" })
vim.keymap.set("n", "<leader>uv", unsaved_hunks.open_diff, { desc = "View unsaved diff" })
vim.keymap.set("n", "<leader>da", unsaved_hunks.review_with_agent, { desc = "Ask Agentic to review unsaved diff" })

if vim.g.neovide then
    local function change_neovide_scale(factor)
        vim.g.neovide_scale_factor = (vim.g.neovide_scale_factor or 1.0) * factor
    end

    vim.keymap.set({ "n", "i", "x" }, "<D-=>", function()
        change_neovide_scale(1.1)
    end, { desc = "Increase Neovide font size" })
    vim.keymap.set({ "n", "i", "x" }, "<D-->", function()
        change_neovide_scale(1 / 1.1)
    end, { desc = "Decrease Neovide font size" })
    vim.keymap.set({ "n", "i", "x" }, "<D-0>", function()
        vim.g.neovide_scale_factor = 1.0
    end, { desc = "Reset Neovide font size" })

    vim.keymap.set("v", "<D-c>", function()
        vim.cmd([[normal! "+y]])
    end, { desc = "Copy selection to system clipboard" })

    local function neovide_paste()
        vim.api.nvim_paste(vim.fn.getreg("+"), true, -1)
    end
    vim.keymap.set({ "n", "i", "v", "c", "t" }, "<D-v>", neovide_paste,
        { desc = "Paste from system clipboard" })

    for _, mode in ipairs({ "n", "i", "x" }) do
        pcall(vim.keymap.del, mode, "<D-t>")
    end
end

local editor_schemes = { "solarized-osaka", "darkmodern", "tokyodark" }
local editor_theme_labels = {
    ["solarized-osaka"] = "Solarized Osaka",
    darkmodern = "Dark Modern",
    tokyodark = "Tokyodark",
}
local theme_notice_generation = 0

local function show_editor_theme_name()
    theme_notice_generation = theme_notice_generation + 1
    local generation = theme_notice_generation
    local scheme = vim.g.colors_name or "unknown"
    vim.g.sethy_theme_notice = editor_theme_labels[scheme] or scheme
    vim.cmd("redrawstatus")

    vim.defer_fn(function()
        if generation == theme_notice_generation then
            vim.g.sethy_theme_notice = nil
            vim.cmd("redrawstatus")
        end
    end, 2500)
end

local function cycle_editor_theme()
    local current_index = 0
    for index, scheme in ipairs(editor_schemes) do
        if vim.g.colors_name == scheme then
            current_index = index
            break
        end
    end

    local next_index = current_index % #editor_schemes + 1
    vim.cmd.colorscheme(editor_schemes[next_index])
    show_editor_theme_name()
end

-- Neovide sends Command+Shift+T as <D-T>; Ghostty/tmux sends it as <M-T>.
for _, key in ipairs({ "<D-S-t>", "<M-T>" }) do
    vim.keymap.set({ "n", "i", "x" }, key, cycle_editor_theme,
        { desc = "Cycle Solarized Osaka / Dark Modern / Tokyodark" })
end

vim.keymap.set({ "n", "i", "x" }, "<C-s>", "<Cmd>w<CR>", { desc = "Save file" })

vim.keymap.set("n", "<leader>R", "<Cmd>edit!<CR>", {
    desc = "Force reload current file, discard unsaved changes",
})

vim.api.nvim_create_user_command("InspectFloat", function()
    require("sethy.core.inspect_float").show()
end, { desc = "Show cursor highlight details in a persistent float", force = true })
vim.cmd([[anoremenu PopUp.Inspect <Cmd>InspectFloat<CR>]])

vim.keymap.set("n", "<leader>yd", function()
    local row = vim.api.nvim_win_get_cursor(0)[1] - 1
    local diagnostics = vim.diagnostic.get(0, { lnum = row })
    local messages = {}
    for _, diagnostic in ipairs(diagnostics) do
        if diagnostic.message and diagnostic.message ~= "" then
            messages[#messages + 1] = diagnostic.message
        end
    end
    if #messages == 0 then
        vim.notify("No diagnostics on the current line", vim.log.levels.WARN)
        return
    end

    local file_path = vim.fn.expand("%:p")
    if file_path == "" then
        file_path = "[No Name]"
    end
    local output = { string.format("%s:%d", file_path, row + 1), messages[1] }
    for i = 2, #messages do
        output[#output + 1] = ""
        output[#output + 1] = messages[i]
    end

    vim.fn.setreg("+", table.concat(output, "\n"))
    vim.notify("Copied " .. #messages .. " diagnostic message(s)", vim.log.levels.INFO)
end, { desc = "Copy diagnostic message(s) on current line" })

-- Keep mouse/touchpad scrolling vertical; use keyboard for horizontal movement.
for _, key in ipairs({ "<ScrollWheelLeft>", "<ScrollWheelRight>" }) do
    vim.keymap.set({ "n", "v", "i", "c", "t" }, key, "<Nop>", { desc = "Disable horizontal mouse scrolling" })
end

local active_word_preview

local function clear_word_preview()
    local preview = active_word_preview
    active_word_preview = nil
    if not preview or not vim.api.nvim_win_is_valid(preview.win) then
        return
    end

    pcall(vim.api.nvim_win_call, preview.win, function()
        vim.fn.matchdelete(preview.match_id)
    end)
end

local function preview_double_clicked_word()
    clear_word_preview()
    vim.cmd("nohlsearch")

    local word = vim.fn.expand("<cword>")
    if word == "" then
        return
    end

    vim.cmd("normal! viw")

    local win = vim.api.nvim_get_current_win()
    local bufnr = vim.api.nvim_win_get_buf(win)
    local pattern = "\\c\\V\\<" .. vim.fn.escape(word, "\\") .. "\\>"

    vim.schedule(function()
        if not vim.api.nvim_win_is_valid(win)
            or vim.api.nvim_get_current_win() ~= win
            or vim.api.nvim_win_get_buf(win) ~= bufnr then
            return
        end

        local ok, match_id = pcall(vim.api.nvim_win_call, win, function()
            return vim.fn.matchadd("Visual", pattern, 100)
        end)
        if ok and match_id and match_id > 0 then
            active_word_preview = { win = win, match_id = match_id }
        end
    end)
end

local word_preview_group = vim.api.nvim_create_augroup("SethyWordMatchPreview", { clear = true })
vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "WinLeave", "BufLeave", "TextChanged", "TextChangedI" }, {
    group = word_preview_group,
    callback = clear_word_preview,
})

vim.keymap.set("n", "<2-LeftMouse>", preview_double_clicked_word, {
    desc = "Select word and highlight matching words",
})

-- Toggle boolean literals with Ctrl-A/Ctrl-X; retain number increment/decrement otherwise.
local boolean_pairs = {
    ["true"] = "false",
    ["false"] = "true",
    ["True"] = "False",
    ["False"] = "True",
    ["TRUE"] = "FALSE",
    ["FALSE"] = "TRUE",
}

local function toggle_boolean_at_cursor()
    local current = vim.fn.expand("<cword>")
    local replacement = boolean_pairs[current]
    if not replacement then
        return false
    end

    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    local line = vim.api.nvim_get_current_line()
    local start_col = col
    while start_col > 0 and line:sub(start_col, start_col):match("[%w_]") do
        start_col = start_col - 1
    end

    local end_col = col + 1
    while end_col <= #line and line:sub(end_col, end_col):match("[%w_]") do
        end_col = end_col + 1
    end

    vim.api.nvim_buf_set_text(0, row - 1, start_col, row - 1, end_col - 1, { replacement })
    return true
end

local function toggle_boolean_or_number(key)
    if toggle_boolean_at_cursor() then
        return
    end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(key, true, false, true), "n", false)
end

vim.keymap.set("n", "<C-a>", function() toggle_boolean_or_number("<C-a>") end,
    { desc = "Toggle boolean / increment number" })
vim.keymap.set("n", "<C-x>", function() toggle_boolean_or_number("<C-x>") end,
    { desc = "Toggle boolean / decrement number" })

-- Disabled: holding Space can accidentally source the current buffer.
-- vim.keymap.set("n", "<leader><leader>", function() vim.cmd("so") end)

-- Jump back in the jumplist (same as Ctrl-O).
vim.keymap.set("n", "<M-D-Left>", "<C-o>", { desc = "Jump back (Option+Command+Left)" })

-- Exit insert mode
vim.keymap.set("i", "jk", "<ESC>", { desc = "Exit insert mode with jk" })

-- Swap 0/^ (0 = first non-whitespace, ^ = true column 0)
vim.keymap.set({ "n", "v" }, "0", "^", { noremap = true })
vim.keymap.set({ "n", "v" }, "^", "0", { noremap = true })

-- Increment / decrement numbers
vim.keymap.set("n", "<leader>=", "<C-a>", { desc = "Increment number" })
vim.keymap.set("n", "<leader>-", "<C-x>", { desc = "Decrement number" })

-- Bannerize current line with the external shell filter
local bannerizer_path = vim.fn.expand("~/.config/nvim/bannerize.sh")
vim.keymap.set("n", "<leader>b", function()
    vim.cmd(".! " .. vim.fn.shellescape(bannerizer_path))
end, { desc = "Bannerize current line" })

-- Move lines (J/K in visual, IntelliJ-style Shift+Alt+Arrow in normal & visual)
vim.keymap.set("v", "J", ":m '>+1<CR>gv=gv", { desc = "moves lines down in visual selection" })
vim.keymap.set("v", "K", ":m '<-2<CR>gv=gv", { desc = "moves lines up in visual selection" })
vim.keymap.set("v", "<S-A-Down>", ":m '>+1<CR>gv=gv", { noremap = true, silent = true, desc = "Move lines down (IntelliJ style)" })
vim.keymap.set("v", "<S-A-Up>",   ":m '<-2<CR>gv=gv", { noremap = true, silent = true, desc = "Move lines up (IntelliJ style)" })
vim.keymap.set("n", "<S-A-Down>", ":m .+1<CR>==",     { noremap = true, silent = true, desc = "Move line down (IntelliJ style)" })
vim.keymap.set("n", "<S-A-Up>",   ":m .-2<CR>==",     { noremap = true, silent = true, desc = "Move line up (IntelliJ style)" })

vim.keymap.set("n", "J", "mzJ`z")
vim.keymap.set("n", "<C-d>", "<C-d>zz", { desc = "move down in buffer with cursor centered" })
vim.keymap.set("n", "<C-u>", "<C-u>zz", { desc = "move up in buffer with cursor centered" })
vim.keymap.set("n", "n", "nzzzv")
vim.keymap.set("n", "N", "Nzzzv")

vim.keymap.set("v", "<", "<gv", opts)
vim.keymap.set("v", ">", ">gv", opts)

local open_to_close = { ["("] = ")", ["["] = "]", ["{"] = "}" }
local close_to_open = { [")"] = "(", ["]"] = "[", ["}"] = "{" }
local bracket_delimiters = { "(", ")", "[", "]", "{", "}" }

local function find_next_bracket()
    local bufnr = vim.api.nvim_get_current_buf()
    local cursor = vim.api.nvim_win_get_cursor(0)
    local lines = vim.api.nvim_buf_get_lines(bufnr, cursor[1] - 1, -1, false)

    for line_offset, line in ipairs(lines) do
        local first_column = line_offset == 1 and cursor[2] + 2 or 1
        local found_column, found_delimiter
        for _, delimiter in ipairs(bracket_delimiters) do
            local column = line:find(delimiter, first_column, true)
            if column and (not found_column or column < found_column) then
                found_column = column
                found_delimiter = delimiter
            end
        end
        if found_column then
            return cursor[1] + line_offset - 1, found_column - 1, found_delimiter
        end
    end
end

local function position_before(left, right)
    return left.row < right.row or (left.row == right.row and left.column < right.column)
end

local function is_non_code_position(bufnr, row, column)
    if vim.treesitter and vim.treesitter.get_node then
        local ok, node = pcall(vim.treesitter.get_node, {
            bufnr = bufnr,
            pos = { row, column },
        })
        if ok and node then
            while node do
                local node_type = node:type():lower()
                -- Embedded expressions are code even when their parent is a string.
                if node_type:find("interpolation", 1, true) or node_type:find("substitution", 1, true) then
                    return false
                end
                if node_type:find("string", 1, true) or node_type:find("comment", 1, true) then
                    return true
                end
                node = node:parent()
            end
        end
    end

    local ok, syntax_group = pcall(function()
        local syntax_id = vim.fn.synID(row + 1, column + 1, 1)
        return vim.fn.synIDattr(vim.fn.synIDtrans(syntax_id), "name"):lower()
    end)
    return ok and (syntax_group:find("string", 1, true) ~= nil or syntax_group:find("comment", 1, true) ~= nil)
end

local function find_parent_bracket(selection_start, selection_end)
    local bufnr = vim.api.nvim_get_current_buf()
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local stack, enclosing = {}, {}

    for row, line in ipairs(lines) do
        for column = 1, #line do
            local delimiter = line:sub(column, column)
            if (open_to_close[delimiter] or close_to_open[delimiter])
                and not is_non_code_position(bufnr, row - 1, column - 1)
            then
                if open_to_close[delimiter] then
                    stack[#stack + 1] = { delimiter = delimiter, row = row - 1, column = column - 1 }
                else
                    local opening = stack[#stack]
                    if opening and opening.delimiter == close_to_open[delimiter] then
                        stack[#stack] = nil
                        local closing = { row = row - 1, column = column - 1 }
                        if position_before(opening, selection_start) and position_before(selection_end, closing) then
                            enclosing[#enclosing + 1] = { opening = opening, closing = closing }
                        end
                    end
                end
            end
        end
    end

    table.sort(enclosing, function(left, right)
        return position_before(right.opening, left.opening)
    end)
    if #enclosing < 2 then
        return nil
    end
    return enclosing[2]
end

local function expand_bracket_selection()
    local anchor = vim.fn.getpos("v")
    local cursor = vim.fn.getpos(".")
    local first = { row = anchor[2] - 1, column = anchor[3] - 1 }
    local last = { row = cursor[2] - 1, column = cursor[3] - 1 }
    if position_before(last, first) then
        first, last = last, first
    end

    local parent = find_parent_bracket(first, last)
    if not parent then
        return
    end

    vim.cmd("normal! \27")
    vim.api.nvim_win_set_cursor(0, { parent.opening.row + 1, parent.opening.column })
    vim.cmd("normal! vi" .. parent.opening.delimiter)
end

vim.keymap.set({ "n", "x" }, "<leader>vp", function()
    if vim.api.nvim_get_mode().mode == "n" then
        local row, column, delimiter = find_next_bracket()
        if not delimiter then
            return
        end
        vim.api.nvim_win_set_cursor(0, { row, column })
        vim.cmd("normal! vi" .. delimiter)
        return
    end

    expand_bracket_selection()
end, { desc = "Select or expand bracket contents" })
vim.keymap.set("x", ".", expand_bracket_selection, { desc = "Expand bracket selection" })

-- paste over selection without loosing yanked
vim.keymap.set("x", "p", [["_dP]])

-- leader d delete wont remember as yanked/clipboard when delete pasting
vim.keymap.set({ "n", "v" }, "<leader>d", [["_d]])

vim.keymap.set("i", "<C-c>", "<Esc>")
local function clear_highlights()
    clear_word_preview()
    vim.cmd("nohlsearch")
end
vim.keymap.set("n", "<C-c>", clear_highlights, { desc = "Clear search and word highlights", silent = true })
vim.keymap.set("n", "<Esc>", clear_highlights, { desc = "Clear search and word highlights", silent = true })

-- format built in
vim.keymap.set("n", "<leader>fm", function() vim.lsp.buf.format() end, { desc = "Format file (LSP)" })

-- prevent x delete from registering when next paste
vim.keymap.set("n", "x", '"_x', opts)

-- Replace the word cursor is on globally
vim.keymap.set("n", "<leader>s", [[:%s/\<<C-r><C-w>\>/<C-r><C-w>/gI<Left><Left><Left>]], { desc = "Replace word cursor is on globally" })

-- Multicursor: add the next match of the word under the cursor as a cursor.
local mc_ns = vim.api.nvim_create_namespace("nvim.multicursor")
local function add_next_occurrence()
    local active = #vim.api.nvim_buf_get_extmarks(0, mc_ns, 0, -1, { limit = 1 }) > 0
    vim.cmd(active and "normal! 1Qn" or "normal! 1Q*")
    vim.cmd("nohlsearch")
    vim.opt.follow = true
end
vim.keymap.set("n", "<M-D>", add_next_occurrence, { desc = "Add next occurrence" })
-- Executes shell command from in here making file executable
vim.keymap.set("n", "<leader>X", "<cmd>!chmod +x %<CR>", { silent = true, desc = "makes file executable" })

-- tab stuff
vim.keymap.set("n", "<leader>to", "<cmd>tabnew<CR>")   --open new tab
vim.keymap.set("n", "<leader>tx", "<cmd>tabclose<CR>") --close current tab
vim.keymap.set("n", "<leader>tn", "<cmd>tabn<CR>")     --go to next
vim.keymap.set("n", "<leader>tp", "<cmd>tabp<CR>")     --go to pre
vim.keymap.set("n", "<leader>tf", "<cmd>tabnew %<CR>") --open current tab in new tab

-- Open a terminal in a bottom split
vim.keymap.set("n", "<leader>tt", function()
    vim.cmd("botright 14new")
    vim.cmd("terminal")
    vim.cmd("startinsert")
end, { desc = "Open terminal split" })

--split management
vim.keymap.set("n", "<leader>sv", "<C-w>v", { desc = "Split window vertically" })
-- split window vertically
vim.keymap.set("n", "<leader>sh", "<C-w>s", { desc = "Split window horizontally" })
-- split window horizontally
vim.keymap.set("n", "<leader>se", "<C-w>=", { desc = "Make splits equal size" }) -- make split windows equal width & height

local function resize_split_boundary(direction)
    local current = vim.api.nvim_get_current_win()
    local current_number = vim.fn.winnr()

    local function neighbor(key)
        local number = vim.fn.winnr(key)
        if number == current_number then
            return nil
        end
        return vim.fn.win_getid(number)
    end

    local left, right = neighbor("h"), neighbor("l")
    local above, below = neighbor("k"), neighbor("j")
    local target, dimension, delta

    if direction == "right" then
        target, dimension, delta = right and current or left, "width", 4
    elseif direction == "left" then
        target, dimension, delta = left or current, "width", -4
        if not left and not right then target = nil end
    elseif direction == "down" then
        target, dimension, delta = below and current or above, "height", 2
    else -- up
        target, dimension, delta = above or current, "height", -2
        if not above and not below then target = nil end
    end

    if not target then
        vim.notify("No split boundary in that direction", vim.log.levels.INFO)
        return
    end

    if dimension == "width" then
        local target_buf = vim.api.nvim_win_get_buf(target)
        if vim.bo[target_buf].filetype == "NvimTree" then
            require("nvim-tree.api").tree.resize({ relative = delta })
        else
            vim.api.nvim_win_set_width(target, vim.api.nvim_win_get_width(target) + delta)
        end
    else
        vim.api.nvim_win_set_height(target, vim.api.nvim_win_get_height(target) + delta)
    end
end

for _, direction in ipairs({ "Up", "Down", "Left", "Right" }) do
    local direction_name = direction:lower()
    vim.keymap.set({ "n", "i", "x" }, "<C-" .. direction .. ">", function()
        resize_split_boundary(direction_name)
    end, { desc = "Move split boundary " .. direction_name })
end
-- close current split window
vim.keymap.set("n", "<leader>sx", "<cmd>close<CR>", { desc = "Close current split" })

-- Copy absolute filepath to the clipboard
vim.keymap.set("n", "<leader>yp", function()
    local file_path = vim.fn.expand("%:p")
    if file_path == "" then
        vim.notify("Current buffer has no file path", vim.log.levels.WARN)
        return
    end
    vim.fn.setreg("+", file_path)
    vim.notify("Copied file path: " .. file_path, vim.log.levels.INFO)
end, { desc = "Copy absolute file path" })

vim.keymap.set("n", "<leader>yl", function()
    local file_path = vim.fn.expand("%:p")
    if file_path == "" then
        vim.notify("Current buffer has no file path", vim.log.levels.WARN)
        return
    end

    local location = string.format("%s:%d", file_path, vim.fn.line("."))
    vim.fn.setreg("+", location)
    vim.notify("Copied file location: " .. location, vim.log.levels.INFO)
end, { desc = "Copy absolute file path and current line" })

-- Copy the current line or selected source lines with original line numbers for AI chat.
vim.keymap.set({ "n", "x" }, "<leader>yy", function()
    local mode = vim.fn.mode()
    local first_line = vim.fn.line(".")
    local last_line = first_line
    if mode:match("[vV\22]") then
        local anchor_line = vim.fn.getpos("v")[2]
        first_line = math.min(anchor_line, first_line)
        last_line = math.max(anchor_line, last_line)
    end
    local lines = vim.api.nvim_buf_get_lines(0, first_line - 1, last_line, false)
    local file_path = vim.fn.expand("%:p")
    if file_path == "" then
        file_path = "[No Name]"
    end

    local payload = require("sethy.core.selection_payload").format(
        file_path,
        vim.bo.filetype,
        first_line,
        last_line,
        lines
    )
    vim.fn.setreg("+", payload)
    vim.notify(string.format("Copied numbered lines %d-%d", first_line, last_line), vim.log.levels.INFO)
end, { desc = "Copy current or selected lines with source line numbers" })

-- Copy the last Snacks notification and recent :messages to the clipboard.
vim.keymap.set("n", "<leader>k", function()
    local parts = {}
    local history = require("snacks.notifier").get_history({ reverse = true })
    local last = history[1]
    if last and last.msg and last.msg ~= "" then
        parts[#parts + 1] = last.msg
    end
    local messages = vim.fn.trim(vim.fn.execute("1messages"))
    if messages ~= "" then
        parts[#parts + 1] = messages
    end
    if #parts == 0 then
        vim.notify("Nothing to copy", vim.log.levels.WARN, { history = false })
        return
    end
    local text = table.concat(parts, "\n")
    vim.fn.setreg("+", text)
    vim.fn.setreg("*", text)
    vim.notify("copied", vim.log.levels.INFO, { history = false })
end, { desc = "Copy last notification and :messages to clipboard" })

local function pick_pytests_for_symbol()
    local bufnr = vim.api.nvim_get_current_buf()
    if vim.bo[bufnr].filetype ~= "python" then
        vim.notify("Test references are only supported in Python buffers", vim.log.levels.WARN)
        return
    end

    local clients = vim.lsp.get_clients({ bufnr = bufnr, method = "textDocument/references" })
    if #clients == 0 then
        vim.notify("No Python LSP with reference support is attached", vim.log.levels.WARN)
        return
    end

    local source = vim.api.nvim_buf_get_name(bufnr)
    local root = vim.fs.root(source, { "pyproject.toml" })
    if not root then
        vim.notify("Could not find pyproject.toml above this Python file", vim.log.levels.WARN)
        return
    end

    local root_path = vim.uv.fs_realpath(root) or vim.fs.normalize(root)
    local root_prefix = root_path:gsub("/+$", "") .. "/"
    local symbol = vim.fn.expand("<cword>")
    local params = function(client)
        local request = vim.lsp.util.make_position_params(0, client.offset_encoding)
        request.context = { includeDeclaration = false }
        return request
    end

    vim.lsp.buf_request_all(bufnr, "textDocument/references", params, function(responses)
        local tests, seen, parsed = {}, {}, {}

        local function tests_in_file(path)
            local filename = vim.fs.basename(path)
            local is_test_file = path:match("/tests?/") or filename:match("^test_.*%.py$")
                or filename:match(".*_test%.py$")
            if not is_test_file then return {} end

            local real_path = vim.uv.fs_realpath(path) or vim.fs.normalize(path)
            if real_path ~= root_path and real_path:sub(1, #root_prefix) ~= root_prefix then
                return {}
            end
            if parsed[real_path] then
                return parsed[real_path]
            end

            local test_bufnr = vim.fn.bufadd(real_path)
            vim.fn.bufload(test_bufnr)
            local ok, parser = pcall(vim.treesitter.get_parser, test_bufnr, "python")
            if not ok then
                parsed[real_path] = {}
                return parsed[real_path]
            end

            local functions = {}
            local parsed_ok, trees = pcall(parser.parse, parser)
            local function visit(node)
                if node:type() == "function_definition" then
                    local names = node:field("name")
                    local name = names and names[1] and vim.treesitter.get_node_text(names[1], test_bufnr)
                    if name and name:match("^test_") then
                        local start_row, _, end_row = node:range()
                        functions[#functions + 1] = {
                            name = name,
                            path = real_path,
                            line = start_row + 1,
                            start_row = start_row,
                            end_row = end_row,
                        }
                    end
                end
                for child in node:iter_children() do
                    visit(child)
                end
            end
            if parsed_ok and trees and trees[1] then
                visit(trees[1]:root())
            end

            parsed[real_path] = functions
            return functions
        end

        for _, response in pairs(responses) do
            for _, location in ipairs(response.result or {}) do
                if location.uri and location.range then
                    local path = vim.uri_to_fname(location.uri)
                    local row = location.range.start.line
                    for _, test in ipairs(tests_in_file(path)) do
                        if row >= test.start_row and row <= test.end_row then
                            local key = test.path .. ":" .. test.line
                            if not seen[key] then
                                seen[key] = true
                                tests[#tests + 1] = test
                            end
                        end
                    end
                end
            end
        end

        if #tests == 0 then
            vim.notify("No tests directly reference " .. symbol, vim.log.levels.INFO)
            return
        end

        table.sort(tests, function(a, b)
            if a.path == b.path then return a.line < b.line end
            return a.path < b.path
        end)

        require("sethy.vimpack").load("telescope")
        local actions = require("telescope.actions")
        local action_state = require("telescope.actions.state")
        local finders = require("telescope.finders")
        local pickers = require("telescope.pickers")
        local conf = require("telescope.config").values

        pickers.new({}, {
            prompt_title = "Tests referencing " .. symbol,
            finder = finders.new_table({
                results = tests,
                entry_maker = function(test)
                    local path = vim.fn.fnamemodify(test.path, ":~:.")
                    return {
                        value = test,
                        display = string.format("%s  %s:%d", test.name, path, test.line),
                        ordinal = test.name .. " " .. test.path,
                        filename = test.path,
                        lnum = test.line,
                    }
                end,
            }),
            sorter = conf.generic_sorter({}),
            previewer = conf.grep_previewer({}),
            attach_mappings = function(prompt_bufnr)
                actions.select_default:replace(function(prompt)
                    local selection = action_state.get_selected_entry()
                    if not selection then return end
                    actions.close(prompt)
                    vim.schedule(function()
                        vim.cmd.edit(vim.fn.fnameescape(selection.value.path))
                        vim.api.nvim_win_set_cursor(0, { selection.value.line, 0 })
                    end)
                end)
                return true
            end,
        }):find()
    end)
end

vim.keymap.set("n", "<leader>rt", pick_pytests_for_symbol, {
    desc = "Find pytest tests referencing symbol under cursor",
})

-- Keep the last selected pytest target available from any buffer/window.
local last_pytest

local function launch_pytest(command, cwd)
    vim.cmd("botright 14new")
    local job_id = vim.fn.termopen(command, { cwd = cwd })
    if job_id <= 0 then
        vim.notify("Could not start pytest", vim.log.levels.ERROR)
        return false
    end
    vim.cmd("startinsert")
    return true
end

local function run_last_pytest()
    if not last_pytest then
        vim.notify("No pytest run to repeat in this Neovim session", vim.log.levels.WARN)
        return
    end
    launch_pytest(last_pytest.command, last_pytest.cwd)
end

vim.api.nvim_create_user_command("RunLastPytest", run_last_pytest, {
    desc = "Rerun the most recently launched pytest target",
})

vim.keymap.set({ "n", "i", "x" }, "<M-r>", "<Cmd>RunLastPytest<CR>", {
    desc = "Rerun last pytest target",
})
vim.keymap.set("t", "<M-r>", "<C-\\><C-n><Cmd>RunLastPytest<CR>", {
    desc = "Rerun last pytest target",
})

-- Run the enclosing Python pytest function in a terminal split.
-- extra_args (optional) are appended to the pytest command, e.g. { "--runxfail" }.
local function run_current_pytest(extra_args)
    local file_path = vim.api.nvim_buf_get_name(0)
    if file_path == "" or vim.bo.filetype ~= "python" then
        vim.notify("Open a Python test file first", vim.log.levels.WARN)
        return
    end

    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    local cursor_row = vim.api.nvim_win_get_cursor(0)[1]
    local test_method

    for row = cursor_row, 1, -1 do
        local indentation, name = lines[row]:match("^([ \t]*)async%s+def%s+(test_[%w_]+)%s*%(")
        if not name then
            indentation, name = lines[row]:match("^([ \t]*)def%s+(test_[%w_]+)%s*%(")
        end
        if name then
            local method_indent = #indentation
            -- A wrapped def signature can dedent on its closing `) -> ...:` line.
            local signature_end_row = row
            if not lines[row]:match(":%s*$") then
                for signature_row = row + 1, #lines do
                    local signature_line = lines[signature_row]
                    if signature_line:match("^[ \t]*%)%s*.*:%s*$") then
                        signature_end_row = signature_row
                        break
                    end
                end
            end
            local end_row = #lines + 1
            for next_row = signature_end_row + 1, #lines do
                local candidate = lines[next_row]
                if candidate:match("%S") and not candidate:match("^%s*#") then
                    local candidate_indent = #(candidate:match("^[ \t]*") or "")
                    if candidate_indent <= method_indent then
                        end_row = next_row
                        break
                    end
                end
            end
            if cursor_row < end_row then
                test_method = { name = name, row = row, indent = method_indent }
                break
            end
        end
    end

    if not test_method then
        vim.notify("Cursor is outside a def test_* method", vim.log.levels.WARN)
        return
    end

    local class_name
    for row = test_method.row - 1, 1, -1 do
        local candidate = lines[row]
        if candidate:match("%S") and not candidate:match("^%s*#") then
            local candidate_indent = #(candidate:match("^[ \t]*") or "")
            if candidate_indent < test_method.indent then
                class_name = candidate:match("^[ \t]*class%s+([%w_]+)")
                break
            end
        end
    end

    local root = vim.fs.root(file_path, { "pyproject.toml" })
    if not root then
        vim.notify("Could not find pyproject.toml above this test file", vim.log.levels.ERROR)
        return
    end

    local root_prefix = root:gsub("/+$", "") .. "/"
    if file_path:sub(1, #root_prefix) ~= root_prefix then
        vim.notify("Test file is outside its pyproject root", vim.log.levels.ERROR)
        return
    end
    local relative_path = file_path:sub(#root_prefix + 1)
    local node_id = relative_path
    if class_name then
        node_id = node_id .. "::" .. class_name
    end
    node_id = node_id .. "::" .. test_method.name

    vim.cmd("update")
    local command = { "uv", "run", "--frozen", "pytest", node_id, "-q", "--tb=long" }
    vim.list_extend(command, extra_args or {})
    if launch_pytest(command, root) then
        last_pytest = { command = command, cwd = root }
    end
end

vim.keymap.set("n", "<leader>rr", function()
    run_current_pytest()
end, { desc = "Run current pytest method" })
vim.keymap.set("n", "<leader>rx", function()
    run_current_pytest({ "--runxfail" })
end, { desc = "Run current pytest method, showing expected failures (--runxfail)" })

-- restart 
vim.keymap.set("n", "<leader>re", "<cmd>restart<cr>", {
    desc = "Restart Neovim (:restart)",
})

vim.keymap.set("n", "<leader>lr", function()
    vim.cmd("lsp restart")
    vim.notify("LSP restarted", vim.log.levels.INFO)
end, { desc = "Restart LSP" })

-- Jump to next/prev function def (Python/Scala)
vim.keymap.set("n", "ff", '/^\\s*def<CR>:nohlsearch<CR>zz', { noremap = true, silent = true, desc = "Jump to next def" })
vim.keymap.set("n", "FF", '?^\\s*def<CR>:nohlsearch<CR>zz', { noremap = true, silent = true, desc = "Jump to prev def" })

-- Shift+Arrow: start/extend visual line selection
vim.keymap.set("n", "<S-Up>",   "V",  { desc = "Start visual line selection up" })
vim.keymap.set("n", "<S-Down>", "V",  { desc = "Start visual line selection down" })
vim.keymap.set("x", "<S-Up>",   "k",  { desc = "Extend visual selection up" })
vim.keymap.set("x", "<S-Down>", "j",  { desc = "Extend visual selection down" })

-- Copy entire file
vim.keymap.set("n", "~~", ":%yank<CR>", { noremap = true, silent = true, desc = "Yank entire file" })

-- Add empty line above/below without leaving normal mode
vim.keymap.set("n", "<leader><CR>", "m`O<Esc>``", { desc = "Add empty line above" })
vim.keymap.set("n", "<leader>O",  "o<Esc>",   { desc = "Add empty line below" })

-- Duplicate current line (Option+d)
vim.keymap.set("n", "<M-d>", ":t.<CR>", { noremap = true, silent = true, desc = "Duplicate current line" })

-- Duplicate selected lines in visual mode
vim.keymap.set("v", "<C-d>", function()
    vim.cmd("normal! y")
    vim.cmd("normal! `>p")
end, { noremap = true, silent = true, desc = "Duplicate selected lines" })

-- Quick word select
vim.keymap.set("n", "vv", "viW", { desc = "Select WORD visually" })
vim.keymap.set("n", "vw", "viW", { noremap = true })

-- File navigation shortcuts
vim.keymap.set("n", "11", "ggzz", { desc = "Jump to start of file and center" })
vim.keymap.set("n", "22", "Gzz",  { desc = "Jump to end of file and center" })
vim.keymap.set("n", "33", "*zz",  { desc = "Search word under cursor and center" })

-- Quit shortcuts
vim.keymap.set("n", "<leader>QQ", ":qa!<CR>", { desc = "Force quit all" })
vim.keymap.set("n", "<leader>QS", function()
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if vim.bo[bufnr].buftype == "terminal" then
            vim.api.nvim_buf_delete(bufnr, { force = true })
        end
    end
    vim.cmd("xa")
end, { desc = "Save all files and quit" })

-- LSP Telescope symbol search
vim.keymap.set("n", "<leader>ll", "<cmd>Telescope lsp_document_symbols<cr>",           { desc = "LSP Symbols (document)" })
vim.keymap.set("n", "<leader>lL", "<cmd>Telescope lsp_workspace_symbols<cr>",          { desc = "LSP Symbols (workspace)" })
vim.keymap.set("n", "<leader>lt", "<cmd>Telescope treesitter<cr>",                     { desc = "Treesitter symbols" })
vim.keymap.set("n", "<leader>lm", function()
    require("sethy.vimpack").load("telescope")
    require("telescope.builtin").lsp_document_symbols({ symbols = { "method" } })
end, { desc = "LSP Symbols: methods only" })
vim.keymap.set("n", "<leader>lf", function()
    require("sethy.vimpack").load("telescope")
    require("telescope.builtin").lsp_document_symbols({ symbols = { "method", "function" } })
end, { desc = "LSP Symbols: methods & functions" })
vim.keymap.set("n", "<leader>lv", function()
    require("sethy.vimpack").load("telescope")
    require("telescope.builtin").lsp_document_symbols({ symbols = { "variable" } })
end, { desc = "LSP Symbols: variables only" })
vim.keymap.set("n", "<leader>lc", function()
    require("sethy.vimpack").load("telescope")
    require("telescope.builtin").lsp_document_symbols({ symbols = { "class", "interface", "method" } })
end, { desc = "LSP Symbols: class/interface/method" })

-- Tab navigation: keep Shift+Tab available for Agentic's buffer-local mode keymap.
pcall(vim.keymap.del, "n", "<S-Tab>")
local function map_tabnext(bufnr)
    if not vim.api.nvim_buf_is_valid(bufnr) then return end
    local filetype = vim.bo[bufnr].filetype
    local buftype = vim.bo[bufnr].buftype
    if filetype:match("^Agentic")
        or (buftype ~= "" and buftype ~= "terminal")
        or (buftype == "" and filetype == "")
    then
        return
    end

    vim.keymap.set("n", "<S-Tab>", function()
        if vim.api.nvim_tabpage_get_number(vim.api.nvim_get_current_tabpage()) == #vim.api.nvim_list_tabpages() then
            vim.cmd("tabfirst")
        else
            vim.cmd("tabnext")
        end
    end, { buffer = bufnr, desc = "Next tab (wrap)" })
end

local tab_navigation_group = vim.api.nvim_create_augroup("SethyTabNavigation", { clear = true })
vim.api.nvim_create_autocmd({ "BufEnter", "FileType", "TermOpen" }, {
    group = tab_navigation_group,
    callback = function(event)
        map_tabnext(event.buf)
    end,
})
map_tabnext(vim.api.nvim_get_current_buf())

-- Terminal: Shift+Tab exits terminal mode and advances to the next tab.
vim.api.nvim_set_keymap("t", "<S-Tab>", [[<C-\><C-n>gt]], { noremap = true, silent = true, desc = "Next tab from terminal" })
-- Terminal: switch tabs with Ctrl+Arrow
vim.api.nvim_set_keymap("t", "<C-Left>",  [[<C-\><C-n>:tabprevious<CR>]], { noremap = true, silent = true, desc = "Prev tab from terminal" })
vim.api.nvim_set_keymap("t", "<C-Right>", [[<C-\><C-n>:tabnext<CR>]],     { noremap = true, silent = true, desc = "Next tab from terminal" })
-- Terminal: Esc Esc to exit terminal mode → next tab
vim.api.nvim_set_keymap("t", "<Esc><Esc>", [[<C-\><C-n>gt]], { noremap = true, silent = true, desc = "Exit terminal → next tab" })

-- Spell checking
vim.keymap.set("n", "<leader>zn", "]s",  { desc = "Next misspelled word" })
vim.keymap.set("n", "<leader>zp", "[s",  { desc = "Previous misspelled word" })
vim.keymap.set("n", "<leader>za", "zg",  { desc = "Add word to spell list" })
vim.keymap.set("n", "<leader>zt", function()
    vim.opt.spell = not vim.opt.spell:get()
    vim.notify("Spell checking " .. (vim.opt.spell:get() and "enabled" or "disabled"), vim.log.levels.INFO)
end, { desc = "Toggle spell checking" })

