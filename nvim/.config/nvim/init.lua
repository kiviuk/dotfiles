vim.g.loaded_ruby_provider = 0
vim.g.loaded_perl_provider = 0
vim.g.loaded_python3_provider = 0
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1
vim.g.loaded_2html_plugin = 1
vim.g.loaded_tutor_mode_plugin = 1
vim.g.skip_ts_context_commentstring_module = true
-- tmux reports xterm-256color here, so tell Snacks the outer terminal is Ghostty.
vim.env.SNACKS_GHOSTTY = "true"

-- Sign in to Copilot through the corporate GitHub instance.
vim.g.copilot_auth_provider_url = "https://shs.ghe.com/"

vim.loader.enable()

-- UI2 disabled: command-line redraw caused multi-second input delays in the file-open probe.

require("sethy.core")
require("sethy.vimpack").setup()
require("current-theme")
