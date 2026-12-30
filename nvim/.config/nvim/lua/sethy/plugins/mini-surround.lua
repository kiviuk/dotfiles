return function()
    require("mini.surround").setup({
        custom_surroundings = nil,
        mappings = {
            add = "sa",
            delete = "ds",
            find = "sf",
            find_left = "sF",
            highlight = "sh",
            replace = "ca",
            update_n_lines = "sn",
            suffix_last = "l",
            suffix_next = "n",
        },
    })

    vim.keymap.set("n", "ys", "sa", { remap = true, desc = "Surround (vim-surround style)" })
    vim.keymap.set("n", "yss", "sa_", { remap = true, desc = "Surround line (vim-surround style)" })
    vim.keymap.set("x", "S", "sa", { remap = true, desc = "Surround selection (vim-surround style)" })
end
