-- Focus follows mouse: in normal mode, the window under the mouse becomes the
-- active one after the pointer rests there briefly. Insert and terminal mode
-- never switch, so typing is not interrupted. Toggle with :FocusFollowsMouse.
local M = {}

local timer = vim.uv.new_timer()
M.enabled = true
M.delay_ms = 80 -- short pause so passing over a window on the way does not focus it

local function is_float(win)
    return vim.api.nvim_win_get_config(win).relative ~= ""
end

local function focus_window_under_mouse()
    if not M.enabled or vim.api.nvim_get_mode().mode ~= "n" or vim.fn.getcmdwintype() ~= "" then
        return
    end
    local target = vim.fn.getmousepos().winid
    local current = vim.api.nvim_get_current_win()
    if target == 0 or target == current or not vim.api.nvim_win_is_valid(target) then
        return
    end
    -- Leave pickers, popups and hover windows alone, and never jump into them.
    if is_float(current) or is_float(target) then
        return
    end
    vim.api.nvim_set_current_win(target)
end

vim.o.mousemoveevent = true
vim.keymap.set("n", "<MouseMove>", function()
    timer:stop()
    timer:start(M.delay_ms, 0, vim.schedule_wrap(focus_window_under_mouse))
end, { silent = true, desc = "Focus the window under the mouse" })

vim.api.nvim_create_user_command("FocusFollowsMouse", function()
    M.enabled = not M.enabled
    vim.o.mousemoveevent = M.enabled
    vim.notify("Focus follows mouse " .. (M.enabled and "on" or "off"))
end, { desc = "Toggle focus follows mouse" })

-- :FocusFollowsMouseDelay shows the delay; :FocusFollowsMouseDelay 150 sets it (milliseconds).
vim.api.nvim_create_user_command("FocusFollowsMouseDelay", function(opts)
    local value = tonumber(opts.args)
    if opts.args ~= "" and (not value or value < 0) then
        vim.notify("Delay must be a number of milliseconds", vim.log.levels.ERROR)
        return
    end
    if value then
        M.delay_ms = math.floor(value)
    end
    vim.notify("Focus follows mouse delay: " .. M.delay_ms .. " ms")
end, { nargs = "?", desc = "Show or set the focus follows mouse delay" })

return M
