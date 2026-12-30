return function()
    local options = {
        suggestion = {
            enabled = true,
            auto_trigger = true,
            debounce = 75,
            hide_during_completion = true,
            trigger_on_accept = false,
            keymap = {
                accept = false,
                accept_word = "<M-w>",
                accept_line = false,
                next = "<C-K>",
                prev = "<C-U>",
                dismiss = "<C-x>",
                toggle_auto_trigger = "<C-g>",
            },
        },
        panel = {
            enabled = false,
        },
        filetypes = {
            ["*"] = true,
            gitcommit = false,
            [".env"] = false,
        },
        server_opts_overrides = {
            settings = {
                telemetry = {
                    telemetryLevel = "off",
                },
            },
        },
    }

    local auth_provider_url = vim.g.copilot_auth_provider_url
    if type(auth_provider_url) == "string" and auth_provider_url ~= "" then
        options.auth_provider_url = auth_provider_url
    end

    require("copilot").setup(options)
end
