return function()
    local active_zen_win

    local function get_opaque_highlight()
        local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
        local normal_float = vim.api.nvim_get_hl(0, { name = "NormalFloat", link = false })
        local background = normal.bg or normal_float.bg

        if background == nil and vim.g.colors_name == "tokyodark" then
            local ok, palette = pcall(require, "tokyodark.palette")
            if ok then
                background = palette.bg0
            end
        end

        if background == nil then
            background = vim.o.background == "light" and "#ffffff" or "#1c1c1c"
        end

        return { fg = normal.fg, bg = background }
    end

    local function apply_zen_background(win)
        if not win or not vim.api.nvim_win_is_valid(win) then
            return
        end

        vim.api.nvim_set_hl(0, "SethyZenOpaque", get_opaque_highlight())
        vim.wo[win].winhighlight = table.concat({
            "NormalFloat:SethyZenOpaque",
            "EndOfBuffer:SethyZenOpaque",
            "FloatBorder:ZenBorder",
        }, ",")
        vim.wo[win].winblend = 0
    end

    local theme_group = vim.api.nvim_create_augroup("SethyZenModeTheme", { clear = true })
    vim.api.nvim_create_autocmd({ "ColorScheme", "BufWinEnter" }, {
        group = theme_group,
        callback = function()
            local win = active_zen_win
            if not win then
                return
            end

            -- Zen Mode resets winhighlight during BufWinEnter; apply after its own callbacks.
            vim.schedule(function()
                if active_zen_win == win and vim.api.nvim_win_is_valid(win) then
                    apply_zen_background(win)
                end
            end)
        end,
    })

    require("zen-mode").setup({
        window = {
            width = 0.85,
        },
        on_open = function(win)
            active_zen_win = win
            apply_zen_background(win)
        end,
        on_close = function()
            active_zen_win = nil
        end,
    })

    vim.keymap.set("n", "<leader>zz", "<cmd>ZenMode<cr>", { desc = "Toggle Zen mode" })
end
