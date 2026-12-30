-- Draw a soft baby-blue frame around the active window. Colors live in
-- sethy.core.window_frames so they survive colorscheme switches.
return function()
    require("colorful-winsep").setup({
        border = "single",
        excluded_ft = { "packer", "TelescopePrompt", "mason" },
        highlight = function()
            require("sethy.core.window_frames").apply_highlights()
        end,
        animate = { enabled = false },
        indicator_for_2wins = { position = false },
    })
end
