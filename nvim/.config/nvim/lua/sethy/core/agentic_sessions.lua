local M = {}

local SESSION_GLOBAL = "SethyAgenticSession"
local pending_write
local nvimtree_sessions = require("sethy.core.nvimtree_sessions")

local function get_registry()
    return package.loaded["agentic.session_registry"]
end

-- Agentic's session buffer names start with Nerd Font icons and can be resolved to absolute paths.
local AGENTIC_BUFFER_MARKERS = {
    "󰻞 Agentic Chat",
    "󰦨 Prompt | submit:",
    "󰪸 Selected Code Snippets",
    " Referenced Files",
    " Diagnostics",
    " Tasks list",
}

local function is_agentic_buffer(bufnr)
    if not vim.api.nvim_buf_is_valid(bufnr) then
        return false
    end

    if vim.bo[bufnr].filetype:match("^Agentic") then
        return true
    end

    local name = vim.fs.basename(vim.api.nvim_buf_get_name(bufnr))
    for _, marker in ipairs(AGENTIC_BUFFER_MARKERS) do
        if name:find(marker, 1, true) then
            return true
        end
    end
    return false
end

local function find_normal_window(tabpage)
    for _, winid in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
        local bufnr = vim.api.nvim_win_get_buf(winid)
        if not is_agentic_buffer(bufnr) then
            return winid
        end
    end
end

local function restore_focus(tabpage, winid)
    if tabpage and vim.api.nvim_tabpage_is_valid(tabpage) then
        vim.api.nvim_set_current_tabpage(tabpage)
        if winid and vim.api.nvim_win_is_valid(winid) then
            local bufnr = vim.api.nvim_win_get_buf(winid)
            if not is_agentic_buffer(bufnr) then
                vim.api.nvim_set_current_win(winid)
                return
            end
        end

        local fallback = find_normal_window(tabpage)
        if fallback then
            vim.api.nvim_set_current_win(fallback)
        end
    end
end

local function capture_visible_sessions(registry)
    local sessions = {}
    if not registry then
        return sessions
    end

    local active = registry.visible_here()
    for _, session in ipairs(registry.list()) do
        local ok, tabpage = pcall(session.widget.get_visible_tab_id, session.widget)
        if ok and tabpage and session.session_id and session.provider_name then
            sessions[#sessions + 1] = {
                provider = session.provider_name,
                session_id = session.session_id,
                active = session == active,
            }
        end
    end

    table.sort(sessions, function(a, b)
        if a.active ~= b.active then
            return not a.active
        end
        return a.session_id < b.session_id
    end)
    return sessions
end

local function hide_visible_sessions(registry)
    local origin_tab = vim.api.nvim_get_current_tabpage()
    local origin_win = vim.api.nvim_get_current_win()
    local hidden = {}

    if registry then
        for _, session in ipairs(registry.list()) do
            local ok, tabpage = pcall(session.widget.get_visible_tab_id, session.widget)
            if ok and tabpage then
                local win = vim.api.nvim_tabpage_get_win(tabpage)
                local hide_ok = pcall(vim.api.nvim_win_call, win, function()
                    session.widget:hide()
                end)
                if hide_ok then
                    hidden[#hidden + 1] = {
                        session_key = session.session_key,
                        tabpage = tabpage,
                    }
                end
            end
        end
    end

    restore_focus(origin_tab, origin_win)
    return {
        hidden = hidden,
        origin_tab = origin_tab,
        origin_win = origin_win,
    }
end

local function append_session_metadata(path, sessions, nvim_tree)
    if type(path) ~= "string" or path == "" then
        return
    end

    local encoded = vim.json.encode({ version = 1, sessions = sessions, nvim_tree = nvim_tree })
    local line = string.format(
        "let g:%s = json_decode(%s)",
        SESSION_GLOBAL,
        vim.fn.string(encoded)
    )
    local ok, result = pcall(vim.fn.writefile, { line }, path, "a")
    if not ok or result ~= 0 then
        vim.notify(
            "Could not save Agentic session metadata with the Neovim session",
            vim.log.levels.WARN
        )
    end
end

local function show_hidden_sessions(state)
    local registry = get_registry()
    if registry then
        for _, item in ipairs(state.hidden) do
            if registry.get(item.session_key)
                and vim.api.nvim_tabpage_is_valid(item.tabpage)
            then
                local win = vim.api.nvim_tabpage_get_win(item.tabpage)
                pcall(vim.api.nvim_win_call, win, function()
                    registry.show_session(item.session_key, { focus_prompt = false })
                end)
            end
        end
    end

    restore_focus(state.origin_tab, state.origin_win)
end

local function remove_stale_agentic_buffers()
    local stale_buffers = {}
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if is_agentic_buffer(bufnr) then
            stale_buffers[bufnr] = true
        end
    end

    for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
        local agentic_wins = {}
        local has_normal_window = false

        for _, winid in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
            local bufnr = vim.api.nvim_win_get_buf(winid)
            if stale_buffers[bufnr] then
                agentic_wins[#agentic_wins + 1] = winid
            else
                has_normal_window = true
            end
        end

        if #agentic_wins > 0 then
            if not has_normal_window then
                local anchor = vim.api.nvim_create_buf(false, true)
                vim.api.nvim_win_set_buf(agentic_wins[1], anchor)
                table.remove(agentic_wins, 1)
            end

            for _, winid in ipairs(agentic_wins) do
                if vim.api.nvim_win_is_valid(winid) then
                    pcall(vim.api.nvim_win_close, winid, true)
                end
            end
        end
    end

    for bufnr in pairs(stale_buffers) do
        if
            vim.api.nvim_buf_is_valid(bufnr)
            and #vim.fn.win_findbuf(bufnr) == 0
        then
            pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
        end
    end
end

local function destroy_live_sessions()
    -- MiniSessions.read runs :%bwipeout!, so discard Agentic managers before their widget buffers are invalidated.
    local registry = get_registry()
    if not registry then
        return
    end

    local sessions = registry.list()
    local was_generating = false
    for _, session in ipairs(sessions) do
        was_generating = was_generating or session.is_generating == true
        registry.destroy(session.session_key)
    end

    if was_generating then
        vim.notify(
            "Loading a Neovim session stopped active Agentic generation; its conversation can be restored from the provider.",
            vim.log.levels.WARN
        )
    end
end

local function restore_saved_sessions(snapshot)
    local sessions = type(snapshot) == "table" and snapshot.sessions or nil
    if type(sessions) ~= "table" or #sessions == 0 then
        return
    end

    require("sethy.vimpack").load("agentic")
    local AgentInstance = require("agentic.acp.agent_instance")
    local SessionRegistry = require("agentic.session_registry")

    local function restore_next(index)
        local saved = sessions[index]
        if not saved then
            return
        end
        if type(saved.provider) ~= "string" or type(saved.session_id) ~= "string" then
            restore_next(index + 1)
            return
        end

        local agent = AgentInstance.get_instance(saved.provider)
        if not agent then
            vim.notify(
                "Could not restore Agentic session: provider " .. saved.provider .. " is unavailable",
                vim.log.levels.WARN
            )
            restore_next(index + 1)
            return
        end

        agent:when_ready(function()
            if not agent.agent_capabilities or not agent.agent_capabilities.loadSession then
                vim.notify(
                    "Provider " .. saved.provider .. " does not support session restore",
                    vim.log.levels.WARN
                )
                restore_next(index + 1)
                return
            end

            -- A source-less load restores the saved ACP session without opening a session-lifecycle picker.
            local target = SessionRegistry.replace(
                nil,
                saved.provider,
                { kind = "load", session_id = saved.session_id },
                { agent = agent }
            )
            if not target then
                restore_next(index + 1)
                return
            end

            target:on_session_ready(function()
                restore_next(index + 1)
            end, function()
                restore_next(index + 1)
            end)
        end, function(err)
            vim.notify(
                "Could not reconnect Agentic provider "
                    .. saved.provider
                    .. ": "
                    .. tostring(err and err.message or "provider unavailable"),
                vim.log.levels.WARN
            )
            restore_next(index + 1)
        end)
    end

    restore_next(1)
end

function M.hooks()
    return {
        pre = {
            write = function(data)
                local registry = get_registry()
                local sessions = capture_visible_sessions(registry)
                local state = {
                    path = data.path,
                    sessions = sessions,
                    nvim_tree = nvimtree_sessions.capture_and_close(),
                    ui = hide_visible_sessions(registry),
                }
                pending_write = state
                vim.schedule(function()
                    if pending_write == state then
                        pending_write = nil
                        show_hidden_sessions(state.ui)
                        vim.notify(
                            "Session writing did not complete; Agentic windows were reopened",
                            vim.log.levels.WARN
                        )
                    end
                end)
            end,
            read = function()
                vim.g[SESSION_GLOBAL] = nil
                destroy_live_sessions()
            end,
        },
        post = {
            write = function(data)
                local state = pending_write
                pending_write = nil
                if not state then
                    return
                end

                append_session_metadata(data.path or state.path, state.sessions, state.nvim_tree)
                show_hidden_sessions(state.ui)
                nvimtree_sessions.restore(state.nvim_tree)
            end,
            read = function()
                local snapshot = vim.g[SESSION_GLOBAL]
                vim.g[SESSION_GLOBAL] = nil
                remove_stale_agentic_buffers()
                local tree_state = snapshot and snapshot.nvim_tree
                if tree_state == nil then
                    tree_state = nvimtree_sessions.detect_restored_placeholder()
                end
                vim.schedule(function()
                    nvimtree_sessions.restore(tree_state)
                    restore_saved_sessions(snapshot)
                end)
            end,
        },
    }
end

return M
