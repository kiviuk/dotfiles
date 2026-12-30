local M = {}

local namespace = vim.api.nvim_create_namespace("sethy.unsaved_hunks")
local buffer_states = {}
local refresh_signs
local endofline_by_undo_sequence = {}
local endofline_last_undo_sequence = {}
local endofline_undo_mappings = {}
local setup_complete = false
local debounce_ms = 80
local index_context = 0
local preview_context = 3

local function copy_lines(lines)
    local copy = {}
    for index, line in ipairs(lines) do
        copy[index] = line
    end
    return copy
end

local function buffer_lines(bufnr)
    return vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
end

local function serialize(lines, endofline)
    local text = table.concat(lines, "\n")
    return endofline and (text .. "\n") or text
end

local function current_undo_sequence(bufnr)
    return vim.api.nvim_buf_call(bufnr, function()
        return vim.fn.undotree().seq_cur
    end)
end

local function sync_endofline_to_undo_sequence(bufnr)
    local states = endofline_by_undo_sequence[bufnr]
    if not states or not vim.api.nvim_buf_is_valid(bufnr) then
        return
    end

    local sequence = current_undo_sequence(bufnr)
    if sequence == endofline_last_undo_sequence[bufnr] then
        return
    end
    local endofline = states[sequence]
    if endofline ~= nil then
        vim.bo[bufnr].endofline = endofline
    end
    endofline_last_undo_sequence[bufnr] = sequence
end

-- Neovim does not put the buffer-local 'endofline' option in text undo entries.
-- Track its value by undo sequence and sync it around normal undo/redo in affected buffers.
local function run_undo_command(bufnr, command)
    for _ = 1, vim.v.count1 do
        vim.api.nvim_buf_call(bufnr, function()
            vim.cmd(command)
        end)
        sync_endofline_to_undo_sequence(bufnr)
        if refresh_signs and buffer_states[bufnr] then
            refresh_signs(bufnr)
        end
    end
end

local function has_normal_mode_mapping(bufnr, lhs)
    local mapping = vim.api.nvim_buf_call(bufnr, function()
        return vim.fn.maparg(lhs, "n", false, true)
    end)
    return type(mapping) == "table" and next(mapping) ~= nil
end

local function ensure_endofline_undo_mappings(bufnr)
    local installed = endofline_undo_mappings[bufnr]
    if installed and not installed.skipped then
        return
    end
    if has_normal_mode_mapping(bufnr, "u") or has_normal_mode_mapping(bufnr, "<C-r>") then
        if not (installed and installed.skipped) then
            vim.notify(
                "Existing u or <C-r> mapping preserved; final-newline undo will not be synchronized in this buffer.",
                vim.log.levels.WARN,
                { title = "Unsaved changes" }
            )
        end
        endofline_undo_mappings[bufnr] = { skipped = true }
        return
    end

    local undo_callback = function()
        run_undo_command(bufnr, "undo")
    end
    local redo_callback = function()
        run_undo_command(bufnr, "redo")
    end
    vim.keymap.set("n", "u", undo_callback, { buffer = bufnr, desc = "Undo (including final newline)" })
    vim.keymap.set("n", "<C-r>", redo_callback, { buffer = bufnr, desc = "Redo (including final newline)" })
    endofline_undo_mappings[bufnr] = { undo = undo_callback, redo = redo_callback }
end

local function clear_endofline_undo_state(bufnr)
    local installed = endofline_undo_mappings[bufnr]
    if installed and vim.api.nvim_buf_is_valid(bufnr) then
        for _, mapping in ipairs(vim.api.nvim_buf_get_keymap(bufnr, "n")) do
            if (installed.undo and mapping.callback == installed.undo)
                or (installed.redo and mapping.callback == installed.redo)
            then
                vim.keymap.del("n", mapping.lhs, { buffer = bufnr })
            end
        end
    end
    endofline_undo_mappings[bufnr] = nil
    endofline_by_undo_sequence[bufnr] = nil
    endofline_last_undo_sequence[bufnr] = nil
end

local function create_noop_undo_entry(bufnr)
    local row = vim.api.nvim_buf_line_count(bufnr) - 1
    local line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
    local column = #line
    vim.api.nvim_buf_set_text(bufnr, row, column, row, column, { "x" })
    vim.api.nvim_buf_call(bufnr, function()
        vim.cmd("undojoin")
    end)
    vim.api.nvim_buf_set_text(bufnr, row, column, row, column + 1, {})
end

local function is_trackable(bufnr)
    return vim.api.nvim_buf_is_valid(bufnr)
        and vim.api.nvim_buf_is_loaded(bufnr)
        and vim.bo[bufnr].buftype == ""
        and not vim.bo[bufnr].binary
        and vim.api.nvim_buf_get_name(bufnr) ~= ""
end

local function set_highlights()
    vim.api.nvim_set_hl(0, "SethyUnsavedChangeSign", {
        fg = "#7FAAC2",
        bold = true,
    })
end

local function get_diff(bufnr, include_unified)
    bufnr = bufnr or vim.api.nvim_get_current_buf()
    if include_unified == nil then
        include_unified = true
    end
    local state = buffer_states[bufnr]
    if not state or not is_trackable(bufnr) then
        return nil, "No on-disk baseline is available for this buffer"
    end

    local current = buffer_lines(bufnr)
    local disk = copy_lines(state.disk_lines)
    local disk_endofline = state.disk_endofline
    local buffer_endofline = vim.bo[bufnr].endofline
    local disk_text = serialize(disk, disk_endofline)
    local buffer_text = serialize(current, buffer_endofline)
    local hunks = vim.text.diff(disk_text, buffer_text, {
        result_type = "indices",
        ctxlen = index_context,
    }) or {}
    local unified
    if include_unified then
        unified = vim.text.diff(disk_text, buffer_text, {
            result_type = "unified",
            ctxlen = preview_context,
        }) or ""
    end

    return {
        bufnr = bufnr,
        path = vim.api.nvim_buf_get_name(bufnr),
        disk_lines = disk,
        buffer_lines = current,
        disk_endofline = disk_endofline,
        buffer_endofline = buffer_endofline,
        hunks = hunks,
        unified = unified,
    }
end

M.get_diff = get_diff

local function clear_signs(bufnr)
    if vim.api.nvim_buf_is_valid(bufnr) then
        vim.api.nvim_buf_clear_namespace(bufnr, namespace, 0, -1)
    end
end

local function hunk_buffer_range(hunk, line_count)
    local new_start, new_count = hunk[3], hunk[4]
    if new_count > 0 then
        return new_start, new_start + new_count - 1
    end

    if line_count < 1 then
        return nil, nil
    end
    local anchor = math.min(math.max(new_start, 1), line_count)
    return anchor, anchor
end

local function place_sign(bufnr, line, seen)
    if line < 1 or seen[line] then
        return
    end
    seen[line] = true
    vim.api.nvim_buf_set_extmark(bufnr, namespace, line - 1, 0, {
        sign_text = "~",
        sign_hl_group = "SethyUnsavedChangeSign",
        priority = 100,
    })
end

refresh_signs = function(bufnr)
    if not is_trackable(bufnr) then
        clear_signs(bufnr)
        return
    end

    local diff = get_diff(bufnr, false)
    clear_signs(bufnr)
    if not diff then
        return
    end

    local line_count = #diff.buffer_lines
    local seen = {}
    for _, hunk in ipairs(diff.hunks) do
        local _, old_count, _, new_count = unpack(hunk)
        if new_count > 0 then
            for line = hunk[3], hunk[3] + new_count - 1 do
                place_sign(bufnr, line, seen)
            end
        elseif old_count > 0 then
            local anchor = hunk_buffer_range(hunk, line_count)
            place_sign(bufnr, anchor, seen)
        end
    end
end

local function stop_timer(state, close)
    if not state.timer then
        return
    end
    state.timer:stop()
    if close then
        state.timer:close()
        state.timer = nil
    end
end

local function schedule_refresh(bufnr)
    local state = buffer_states[bufnr]
    if not state or not is_trackable(bufnr) then
        return
    end

    if not state.timer then
        state.timer = vim.uv.new_timer()
    end
    state.timer:stop()
    state.timer:start(debounce_ms, 0, function()
        vim.schedule(function()
            if buffer_states[bufnr] == state then
                refresh_signs(bufnr)
            end
        end)
    end)
end

local function attach_buffer(bufnr, baseline_lines, baseline_endofline)
    if not is_trackable(bufnr) then
        return
    end

    local state = buffer_states[bufnr]
    if not state then
        state = { disk_lines = {}, disk_endofline = true, timer = nil }
        buffer_states[bufnr] = state
        vim.api.nvim_buf_attach(bufnr, false, {
            on_lines = function(_, changed_bufnr)
                schedule_refresh(changed_bufnr)
                if endofline_by_undo_sequence[changed_bufnr] then
                    vim.schedule(function()
                        sync_endofline_to_undo_sequence(changed_bufnr)
                        if buffer_states[changed_bufnr] then
                            refresh_signs(changed_bufnr)
                        end
                    end)
                end
            end,
            on_detach = function(_, detached_bufnr)
                clear_endofline_undo_state(detached_bufnr)
                local detached_state = buffer_states[detached_bufnr]
                if detached_state then
                    stop_timer(detached_state, true)
                    buffer_states[detached_bufnr] = nil
                end
            end,
        })
    end

    if baseline_lines then
        stop_timer(state, false)
        state.disk_lines = copy_lines(baseline_lines)
        state.disk_endofline = baseline_endofline
        if state.disk_endofline == nil then
            state.disk_endofline = vim.bo[bufnr].endofline
        end
    end
    refresh_signs(bufnr)
end

local function reset_baseline(bufnr, disk_lines, disk_endofline)
    if not is_trackable(bufnr) then
        return
    end
    attach_buffer(bufnr, disk_lines or buffer_lines(bufnr), disk_endofline)
end

local function path_key(path)
    local absolute = vim.fn.fnamemodify(path, ":p")
    return vim.uv.fs_realpath(absolute) or absolute
end

local function read_disk_snapshot(path, fileformat)
    local fd = vim.uv.fs_open(path, "r", 438)
    if not fd then
        return nil
    end

    local stat = vim.uv.fs_fstat(fd)
    local data
    if stat then
        data = stat.size == 0 and "" or vim.uv.fs_read(fd, stat.size, 0)
    end
    vim.uv.fs_close(fd)
    if not data then
        return nil
    end
    if data == "" then
        -- Neovim represents an empty file as one empty line with &endofline set.
        return { "" }, true
    end

    local separator = fileformat == "mac" and "\r" or "\n"
    local terminator = fileformat == "mac" and "\r" or "\n"
    local endofline = #data >= #terminator and data:sub(-#terminator) == terminator
    local lines = {}
    if #data > 0 then
        local start = 1
        while true do
            local separator_start = data:find(separator, start, true)
            if not separator_start then
                lines[#lines + 1] = data:sub(start)
                break
            end

            local line = data:sub(start, separator_start - 1)
            if fileformat == "dos" and line:sub(-1) == "\r" then
                line = line:sub(1, -2)
            end
            lines[#lines + 1] = line
            start = separator_start + #separator
            if start > #data then
                break
            end
        end
    end

    return lines, endofline
end

local function state_for_current_buffer(include_unified)
    local bufnr = vim.api.nvim_get_current_buf()
    local diff, err = get_diff(bufnr, include_unified)
    if not diff then
        vim.notify(err, vim.log.levels.INFO, { title = "Unsaved changes" })
        return nil
    end
    if #diff.hunks == 0 then
        vim.notify("No unsaved line changes", vim.log.levels.INFO, { title = "Unsaved changes" })
        return nil
    end
    return diff
end

local function hunk_range_label(start, count)
    if count == 0 then
        if start == 0 then
            return "before line 1"
        end
        return "after line " .. start
    end
    if count == 1 then
        return "line " .. start
    end
    return string.format("lines %d-%d", start, start + count - 1)
end

local function get_slice(lines, start, count)
    local start_index = count == 0 and start or start - 1
    local result = {}
    for index = start_index + 1, start_index + count do
        result[#result + 1] = lines[index]
    end
    return result
end

local function start_new_undo_block()
    -- Keep reverting a hunk in its own undo step, separate from nearby edits.
    local keys = vim.api.nvim_replace_termcodes("i<C-G>u<Esc>", true, false, true)
    vim.api.nvim_feedkeys(keys, "nx", false)
end

local function find_hunk(diff, line)
    for index, hunk in ipairs(diff.hunks) do
        local first, last = hunk_buffer_range(hunk, #diff.buffer_lines)
        if first and line >= first and line <= last then
            return index, hunk
        end
    end
end

local function open_popup(lines, filetype, initial_cursor)
    local bufnr = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
    vim.bo[bufnr].buftype = "nofile"
    vim.bo[bufnr].bufhidden = "wipe"
    vim.bo[bufnr].swapfile = false
    vim.bo[bufnr].modifiable = false
    vim.bo[bufnr].filetype = filetype or "diff"

    local width = math.max(1, math.min(vim.o.columns - 2, math.floor(vim.o.columns * 0.86)))
    local max_height = math.max(1, vim.o.lines - 3)
    local height = math.max(1, math.min(max_height, math.max(8, #lines)))
    local winid = vim.api.nvim_open_win(bufnr, true, {
        relative = "editor",
        row = math.max(0, math.floor((vim.o.lines - height) / 2)),
        col = math.max(0, math.floor((vim.o.columns - width) / 2)),
        width = width,
        height = height,
        style = "minimal",
        border = "rounded",
        focusable = true,
    })

    vim.wo[winid].wrap = true
    vim.wo[winid].number = false
    vim.wo[winid].relativenumber = false
    vim.wo[winid].signcolumn = "no"
    vim.wo[winid].cursorline = true

    local function close_popup()
        if vim.api.nvim_win_is_valid(winid) then
            vim.api.nvim_win_close(winid, true)
        end
    end
    for _, key in ipairs({ "q", "<Esc>" }) do
        vim.keymap.set("n", key, close_popup, {
            buffer = bufnr,
            silent = true,
            nowait = true,
            desc = "Close unsaved diff preview",
        })
    end

    if initial_cursor and vim.api.nvim_win_is_valid(winid) then
        pcall(vim.api.nvim_win_set_cursor, winid, { math.min(initial_cursor, height), 0 })
    end
    return bufnr, winid
end

local function format_path(path)
    if path == "" then
        return "[No Name]"
    end
    return vim.fn.fnamemodify(path, ":~:.")
end

function M.next_hunk()
    local diff = state_for_current_buffer(false)
    if not diff then
        return
    end

    local current_line = vim.api.nvim_win_get_cursor(0)[1]
    local line_count = #diff.buffer_lines
    for _, hunk in ipairs(diff.hunks) do
        local anchor = hunk_buffer_range(hunk, line_count)
        if anchor and anchor > current_line then
            vim.api.nvim_win_set_cursor(0, { anchor, 0 })
            return
        end
    end

    local anchor = hunk_buffer_range(diff.hunks[1], line_count)
    vim.api.nvim_win_set_cursor(0, { anchor, 0 })
end

function M.prev_hunk()
    local diff = state_for_current_buffer(false)
    if not diff then
        return
    end

    local current_line = vim.api.nvim_win_get_cursor(0)[1]
    local line_count = #diff.buffer_lines
    for index = #diff.hunks, 1, -1 do
        local anchor = hunk_buffer_range(diff.hunks[index], line_count)
        if anchor and anchor < current_line then
            vim.api.nvim_win_set_cursor(0, { anchor, 0 })
            return
        end
    end

    local anchor = hunk_buffer_range(diff.hunks[#diff.hunks], line_count)
    vim.api.nvim_win_set_cursor(0, { anchor, 0 })
end

function M.preview_hunk()
    local diff = state_for_current_buffer(false)
    if not diff then
        return
    end

    local current_line = vim.api.nvim_win_get_cursor(0)[1]
    local index, hunk = find_hunk(diff, current_line)
    if not hunk then
        vim.notify("Place the cursor on an unsaved-change marker first", vim.log.levels.INFO, {
            title = "Unsaved changes",
        })
        return
    end

    local old_start, old_count, new_start, new_count = unpack(hunk)
    local old_lines = get_slice(diff.disk_lines, old_start, old_count)
    local new_lines = get_slice(diff.buffer_lines, new_start, new_count)
    local lines = {
        string.format("Unsaved hunk %d/%d · %s", index, #diff.hunks, format_path(diff.path)),
        "Disk snapshot → in-memory buffer",
        "",
        string.format("Disk (%s):", hunk_range_label(old_start, old_count)),
    }
    if #old_lines == 0 then
        lines[#lines + 1] = "  (no lines; this is an insertion point)"
    else
        for _, line in ipairs(old_lines) do
            lines[#lines + 1] = "- " .. line
        end
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = string.format("Buffer (%s):", hunk_range_label(new_start, new_count))
    if #new_lines == 0 then
        lines[#lines + 1] = "  (no lines; these lines were deleted)"
    else
        for _, line in ipairs(new_lines) do
            lines[#lines + 1] = "+ " .. line
        end
    end
    if index == #diff.hunks and diff.disk_endofline ~= diff.buffer_endofline then
        local disk_eol = diff.disk_endofline and "present" or "absent"
        local buffer_eol = diff.buffer_endofline and "present" or "absent"
        lines[#lines + 1] = ""
        lines[#lines + 1] = string.format("Final newline: disk %s → buffer %s", disk_eol, buffer_eol)
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "q / Esc: close"

    open_popup(lines, "diff", 4)
end

function M.revert_hunk()
    local bufnr = vim.api.nvim_get_current_buf()
    local diff = state_for_current_buffer(false)
    if not diff then
        return
    end

    local current_line = vim.api.nvim_win_get_cursor(0)[1]
    local hunk_index, hunk = find_hunk(diff, current_line)
    if not hunk then
        vim.notify("Place the cursor on an unsaved-change marker first", vim.log.levels.INFO, {
            title = "Unsaved changes",
        })
        return
    end
    if not vim.bo[bufnr].modifiable then
        vim.notify("The current buffer is not modifiable", vim.log.levels.WARN, {
            title = "Unsaved changes",
        })
        return
    end

    local old_start, old_count, new_start, new_count = unpack(hunk)
    local disk_lines = get_slice(diff.disk_lines, old_start, old_count)
    local new_start_index = new_count == 0 and new_start or new_start - 1
    local changes_endofline = hunk_index == #diff.hunks and diff.disk_endofline ~= diff.buffer_endofline
    start_new_undo_block()
    local sequence_before = changes_endofline and current_undo_sequence(bufnr) or nil
    vim.api.nvim_buf_set_lines(bufnr, new_start_index, new_start_index + new_count, false, disk_lines)
    if changes_endofline then
        local sequence_after = current_undo_sequence(bufnr)
        if sequence_after == sequence_before then
            -- EOF-only hunks have no line delta; make an invisible text change so
            -- the EOL option can follow a real undo/redo sequence.
            create_noop_undo_entry(bufnr)
            sequence_after = current_undo_sequence(bufnr)
        end

        local states = endofline_by_undo_sequence[bufnr] or {}
        endofline_by_undo_sequence[bufnr] = states
        states[sequence_before] = diff.buffer_endofline
        states[sequence_after] = diff.disk_endofline
        endofline_last_undo_sequence[bufnr] = sequence_after
        ensure_endofline_undo_mappings(bufnr)
        vim.bo[bufnr].endofline = diff.disk_endofline
    end

    local state = buffer_states[bufnr]
    if state then
        stop_timer(state, false)
        refresh_signs(bufnr)
    end
    vim.notify("Reverted this hunk to the disk snapshot; press u to undo", vim.log.levels.INFO, {
        title = "Unsaved changes",
    })
end

function M.open_diff()
    local diff = state_for_current_buffer(true)
    if not diff then
        return
    end

    local lines = {
        "Unsaved diff · " .. format_path(diff.path),
        "Disk snapshot → in-memory buffer",
        "",
        "--- on disk",
        "+++ in-memory buffer",
        "",
    }
    vim.list_extend(lines, vim.split(diff.unified, "\n", { plain = true }))
    open_popup(lines, "diff", 7)
end

local function find_agentic_input()
    local tabpage = vim.api.nvim_get_current_tabpage()
    for _, winid in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
        local bufnr = vim.api.nvim_win_get_buf(winid)
        if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].filetype == "AgenticInput" then
            return bufnr, winid
        end
    end
end

function M.review_with_agent()
    local diff = state_for_current_buffer(true)
    if not diff then
        return
    end

    local file_diff = table.concat({
        "--- " .. diff.path .. " (on disk)",
        "+++ " .. diff.path .. " (current in-memory buffer)",
        diff.unified,
    }, "\n")
    local prompt = table.concat({
        "Review the unsaved changes in `" .. diff.path .. "`.",
        "The diff compares the current on-disk file with the in-memory Neovim buffer.",
        "Summarize each hunk, cite current-buffer line numbers, and include concise before/after snippets.",
        "Flag changes that look accidental, risky, or incomplete. Do not edit or save any files.",
        "",
        file_diff,
    }, "\n")

    local copied, copy_err = pcall(vim.fn.setreg, "+", file_diff)
    if not copied then
        vim.notify("Could not copy the diff to the clipboard: " .. tostring(copy_err), vim.log.levels.WARN, {
            title = "Unsaved changes",
        })
    end

    require("sethy.vimpack").load("agentic")
    local ok, agentic = pcall(require, "agentic")
    if not ok then
        vim.notify("Agentic.nvim is unavailable: " .. tostring(agentic), vim.log.levels.ERROR, {
            title = "Unsaved changes",
        })
        return
    end

    local opened, open_err = pcall(agentic.open, {
        auto_add_to_context = false,
        focus_prompt = true,
    })
    if not opened then
        vim.notify("Could not open Agentic chat: " .. tostring(open_err), vim.log.levels.ERROR, {
            title = "Unsaved changes",
        })
        return
    end

    vim.schedule(function()
        local input_bufnr, input_win = find_agentic_input()
        if not input_bufnr or not input_win then
            vim.notify("Agentic's prompt buffer was not found", vim.log.levels.WARN, {
                title = "Unsaved changes",
            })
            return
        end

        local current = table.concat(vim.api.nvim_buf_get_lines(input_bufnr, 0, -1, false), "\n")
        if current:match("%S") then
            vim.notify("Agentic has an unsent draft. It was preserved; clear or send it, then review again.",
                vim.log.levels.WARN, { title = "Unsaved changes" })
            return
        end

        vim.api.nvim_buf_set_lines(input_bufnr, 0, -1, false, vim.split(prompt, "\n", { plain = true }))
        vim.api.nvim_set_current_win(input_win)

        local submit = vim.fn.maparg("<C-s>", "n", false, true)
        if submit.desc ~= "Agentic: Submit prompt" or type(submit.callback) ~= "function" then
            vim.notify("Diff review is ready in Agentic's prompt; submit it with the key shown there.",
                vim.log.levels.INFO, { title = "Unsaved changes" })
            return
        end

        local submitted, submit_err = pcall(submit.callback)
        if not submitted then
            vim.notify("Diff review is ready in Agentic's prompt: " .. tostring(submit_err), vim.log.levels.WARN, {
                title = "Unsaved changes",
            })
            return
        end

        local remaining = table.concat(vim.api.nvim_buf_get_lines(input_bufnr, 0, -1, false), "\n")
        if remaining:match("%S") then
            vim.notify("Agentic is still initializing. The diff review is prefilled; submit it when ready.",
                vim.log.levels.WARN, { title = "Unsaved changes" })
        else
            vim.notify("Sent unsaved diff to Agentic", vim.log.levels.INFO, { title = "Unsaved changes" })
        end
    end)
end

local function reset_buffer(bufnr)
    clear_endofline_undo_state(bufnr)
    local state = buffer_states[bufnr]
    if not state then
        return
    end
    stop_timer(state, true)
    buffer_states[bufnr] = nil
    clear_signs(bufnr)
end

function M.setup()
    if setup_complete then
        return
    end
    setup_complete = true

    local group = vim.api.nvim_create_augroup("SethyUnsavedHunks", { clear = true })
    vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
        group = group,
        callback = function(args)
            clear_endofline_undo_state(args.buf)
            attach_buffer(args.buf, buffer_lines(args.buf), vim.bo[args.buf].endofline)
        end,
    })
    vim.api.nvim_create_autocmd("TextChanged", {
        group = group,
        callback = function(args)
            sync_endofline_to_undo_sequence(args.buf)
        end,
    })
    vim.api.nvim_create_autocmd("BufWritePost", {
        group = group,
        callback = function(args)
            local bufnr = args.buf
            if not is_trackable(bufnr) then
                return
            end

            local buffer_path = vim.api.nvim_buf_get_name(bufnr)
            local written_path = args.file or args.match
            if written_path and path_key(written_path) ~= path_key(buffer_path) then
                return
            end
            local disk_lines, disk_endofline = read_disk_snapshot(buffer_path, vim.bo[bufnr].fileformat)
            reset_baseline(bufnr, disk_lines, disk_endofline)
        end,
    })
    vim.api.nvim_create_autocmd("FileChangedShellPost", {
        group = group,
        callback = function(args)
            local bufnr = args.buf
            if is_trackable(bufnr) then
                local path = vim.api.nvim_buf_get_name(bufnr)
                local disk_lines, disk_endofline = read_disk_snapshot(path, vim.bo[bufnr].fileformat)
                if disk_lines then
                    reset_baseline(bufnr, disk_lines, disk_endofline)
                end
            end
        end,
    })
    vim.api.nvim_create_autocmd("BufFilePost", {
        group = group,
        callback = function(args)
            local bufnr = args.buf
            local path = vim.api.nvim_buf_get_name(bufnr)
            local stat = path ~= "" and vim.uv.fs_stat(path) or nil
            if not is_trackable(bufnr) or not stat or stat.type ~= "file" then
                reset_buffer(bufnr)
                return
            end

            local disk_lines, disk_endofline = read_disk_snapshot(path, vim.bo[bufnr].fileformat)
            if disk_lines then
                reset_baseline(bufnr, disk_lines, disk_endofline)
            else
                reset_buffer(bufnr)
            end
        end,
    })
    vim.api.nvim_create_autocmd("BufWipeout", {
        group = group,
        callback = function(args)
            reset_buffer(args.buf)
        end,
    })
    vim.api.nvim_create_autocmd("ColorScheme", {
        group = group,
        callback = set_highlights,
    })
    set_highlights()

    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if is_trackable(bufnr) then
            local path = vim.api.nvim_buf_get_name(bufnr)
            local stat = vim.uv.fs_stat(path)
            local baseline = { "" }
            local baseline_endofline = vim.bo[bufnr].endofline
            if stat and stat.type == "file" then
                local disk_lines, disk_endofline = read_disk_snapshot(path, vim.bo[bufnr].fileformat)
                baseline = disk_lines or buffer_lines(bufnr)
                baseline_endofline = disk_endofline
            end
            attach_buffer(bufnr, baseline, baseline_endofline)
        end
    end
end

return M
