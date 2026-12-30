local SNIPPETS_EDITOR = vim.env.NVIM_SNIPPETS_EDITOR == "1"
local EDITOR_BACKGROUND = SNIPPETS_EDITOR and "#011423" or "#001419"
local darkmodern_statusline_options

local function set_theme_statusline_height()
    if vim.g.colors_name == "darkmodern" then
        if not darkmodern_statusline_options then
            darkmodern_statusline_options = {
                showmode = vim.o.showmode,
                cmdheight = vim.o.cmdheight,
            }
        end
        vim.o.showmode = true
        vim.o.cmdheight = 1
    elseif darkmodern_statusline_options then
        if vim.o.showmode == true then
            vim.o.showmode = darkmodern_statusline_options.showmode
        end
        if vim.o.cmdheight == 1 then
            vim.o.cmdheight = darkmodern_statusline_options.cmdheight
        end
        darkmodern_statusline_options = nil
    end
end

local function set_custom_highlights()
    set_theme_statusline_height()

    -- Use theme-aware foregrounds for MiniJump2d labels, leaving their backgrounds untouched.
    local jump2d_colors = vim.o.background == "light" and {
        spot = "#007C91",
        unique = "#007C91",
        ahead = "#687800",
    } or {
        spot = "#24EAF7",
        unique = "#24EAF7",
        ahead = "#b8d700",
    }
    vim.api.nvim_set_hl(0, "MiniJump2dSpot", { fg = jump2d_colors.spot, bold = true, nocombine = true })
    vim.api.nvim_set_hl(0, "MiniJump2dSpotUnique", { fg = jump2d_colors.unique, bold = true, nocombine = true })
    vim.api.nvim_set_hl(0, "MiniJump2dSpotAhead", { fg = jump2d_colors.ahead, bold = true, nocombine = true })

    -- Match Telescope query tokens to the amber used by the picker preview's table headings.
    vim.api.nvim_set_hl(0, "TelescopeMatching", { fg = "#D7A65F", bold = true })
    -- Make the active Telescope result stand out clearly against the dark picker background.
    vim.api.nvim_set_hl(0, "TelescopeSelection", { fg = "#EAF6FF", bg = "#0E6173", bold = true })

    -- Keep normal editor windows opaque without changing Neovim's global Normal groups.
    for source, target in pairs({
        Normal = "SethyEditorOpaque",
        NormalNC = "SethyEditorOpaqueNC",
    }) do
        local hl = vim.api.nvim_get_hl(0, { name = source })
        hl.bg = EDITOR_BACKGROUND
        if SNIPPETS_EDITOR then
            hl.fg = "#CBE0F0"
        end
        vim.api.nvim_set_hl(0, target, hl)
    end

    if SNIPPETS_EDITOR then
        vim.api.nvim_set_hl(0, "EndOfBuffer", { fg = "#214969", bg = "#011423" })
        vim.api.nvim_set_hl(0, "LineNr", { fg = "#7FAAC2", bg = "#011423" })
        vim.api.nvim_set_hl(0, "CursorLineNr", { fg = "#0FC5ED", bg = "#011423", bold = true })
        vim.api.nvim_set_hl(0, "CursorLine", { bg = "#0D263B" })
        vim.api.nvim_set_hl(0, "Visual", { fg = "#EAF6FF", bg = "#15334B" })
        vim.api.nvim_set_hl(0, "Search", { fg = "#011423", bg = "#24EAF7" })
        vim.api.nvim_set_hl(0, "IncSearch", { fg = "#011423", bg = "#0FC5ED", bold = true })
        vim.api.nvim_set_hl(0, "WinSeparator", { fg = "#214969", bg = "#011423" })
        vim.api.nvim_set_hl(0, "FloatBorder", { fg = "#214969", bg = "#0D263B" })
        vim.api.nvim_set_hl(0, "Pmenu", { fg = "#CBE0F0", bg = "#0D263B" })
        vim.api.nvim_set_hl(0, "PmenuSel", { fg = "#EAF6FF", bg = "#15334B", bold = true })
    end

    -- Match the editable AI prompt surface to the editor windows on the left.
    vim.api.nvim_set_hl(0, "AgenticPromptBackground", { link = "SethyEditorOpaque" })
    if vim.g.colors_name == "darkmodern" then
        vim.api.nvim_set_hl(0, "AgenticPromptEndOfBuffer", { link = "AgenticPromptBackground" })
    else
        vim.api.nvim_set_hl(0, "AgenticPromptEndOfBuffer", {})
    end

    -- Preserve the title color while matching the chat divider background too.
    local agentic_divider = vim.api.nvim_get_hl(0, { name = "Title", link = false })
    agentic_divider.bg = EDITOR_BACKGROUND
    agentic_divider.bold = true
    vim.api.nvim_set_hl(0, "AgenticPromptDivider", agentic_divider)
    -- Visible divider lines in every theme, matching the Agentic chat borders too.
    require("sethy.core.window_frames").apply_highlights()
    vim.api.nvim_set_hl(0, "AgenticPromptBorder", { link = "WinSeparator" })
    if vim.g.colors_name == "tokyodark" then
        local visual = vim.api.nvim_get_hl(0, { name = "Visual", link = false })
        visual.bg = "#214969"
        vim.api.nvim_set_hl(0, "Visual", visual)
        local visual_nos = vim.api.nvim_get_hl(0, { name = "VisualNOS", link = false })
        visual_nos.bg = "#214969"
        vim.api.nvim_set_hl(0, "VisualNOS", visual_nos)
    end
    if vim.o.background == "light" then
        vim.api.nvim_set_hl(0, "AgenticThinking", { link = "Comment" })
    else
        vim.api.nvim_set_hl(0, "AgenticThinking", { fg = "#71828A", italic = true })
    end
    vim.api.nvim_set_hl(0, "AgenticTitle", { link = "Title" })
    vim.api.nvim_set_hl(0, "LspReferenceTarget", {
        bg = "#254b54",
        underline = false,
        undercurl = false,
    })
end

local function set_editor_window_background(win)
    if not vim.api.nvim_win_is_valid(win) then
        return
    end

    local buf = vim.api.nvim_win_get_buf(win)
    local filetype = vim.bo[buf].filetype
    local config = vim.api.nvim_win_get_config(win)
    local is_editor = config.relative == ""
        and vim.bo[buf].buftype == ""
        and not filetype:match("^Agentic")
        and not filetype:match("^NvimTree")

    local state = vim.w[win]
    local overrides = {
        Normal = "SethyEditorOpaque",
        NormalNC = "SethyEditorOpaqueNC",
    }
    if is_editor then
        local was_active = state.sethy_editor_opaque
        local original = state.sethy_editor_original_winhighlight or {}
        local current_original = {}
        local mappings = {}
        local seen_overrides = {}
        for mapping in (vim.wo[win].winhighlight .. ","):gmatch("(.-),") do
            local group, target = mapping:match("^([^:]+):(.*)$")
            if overrides[group] then
                seen_overrides[group] = true
                if not was_active or target ~= overrides[group] then
                    current_original[group] = current_original[group] or {}
                    table.insert(current_original[group], mapping)
                end
            elseif mapping ~= "" then
                mappings[#mappings + 1] = mapping
            end
        end
        if was_active then
            for group in pairs(overrides) do
                if current_original[group] then
                    original[group] = current_original[group]
                elseif not seen_overrides[group] then
                    original[group] = nil
                end
            end
        else
            original = current_original
        end
        mappings[#mappings + 1] = "Normal:" .. overrides.Normal
        mappings[#mappings + 1] = "NormalNC:" .. overrides.NormalNC
        state.sethy_editor_original_winhighlight = original
        state.sethy_editor_opaque = true
        vim.wo[win].winhighlight = table.concat(mappings, ",")
    elseif state.sethy_editor_opaque then
        local original = state.sethy_editor_original_winhighlight or {}
        local mappings = {}
        local restored = {}
        for mapping in (vim.wo[win].winhighlight .. ","):gmatch("(.-),") do
            local group, target = mapping:match("^([^:]+):(.*)$")
            if overrides[group] and target == overrides[group] then
                -- Restore the latest non-owned mapping below.
            else
                if overrides[group] then
                    restored[group] = true
                end
                if mapping ~= "" then
                    mappings[#mappings + 1] = mapping
                end
            end
        end
        for group, group_mappings in pairs(original) do
            if not restored[group] then
                for _, mapping in ipairs(group_mappings) do
                    mappings[#mappings + 1] = mapping
                end
            end
        end
        vim.wo[win].winhighlight = table.concat(mappings, ",")
        state.sethy_editor_original_winhighlight = nil
        state.sethy_editor_opaque = nil
    end
end

local function update_visible_editor_windows(buf)
    local wins = buf and vim.fn.win_findbuf(buf) or vim.api.nvim_list_wins()
    for _, win in ipairs(wins) do
        set_editor_window_background(win)
    end
end

local group = vim.api.nvim_create_augroup("SethyEditorOpaqueBackground", { clear = true })
vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = function()
        set_custom_highlights()
        update_visible_editor_windows()
    end,
})
vim.api.nvim_create_autocmd({ "BufWinEnter", "FileType" }, {
    group = group,
    callback = function(args)
        update_visible_editor_windows(args.buf)
    end,
})
vim.api.nvim_create_autocmd("WinEnter", {
    group = group,
    callback = function()
        set_editor_window_background(vim.api.nvim_get_current_win())
    end,
})
vim.api.nvim_create_autocmd("VimEnter", {
    group = group,
    callback = function()
        update_visible_editor_windows()
    end,
})

vim.cmd("colorscheme tokyodark")
