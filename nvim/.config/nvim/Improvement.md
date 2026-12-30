# Cold startup speed for Neovim

Cold startup (starting a new Neovim process from disk) is 5.5x to 13.5x faster. This improvement applies to an empty session and to real Python, Zsh, Bash, and Scala files.

## Measured cold startup times

These median startup times come from the test files that follow:

- Python: `/Users/mobe/Projects/llm-tools/analyze_ado.py` (1134 lines)
- Zsh: `/Users/mobe/.zshrc` (121 lines)
- Bash: `/Users/mobe/.config/nvim.new/bannerize.sh` (117 lines)
- Scala: `/Users/mobe/Projects/llm-tools/bin/gist-push.scala` (183 lines)

A bytecode cache stores compiled Lua files on disk for `vim.loader`. A warm cache has those files ready. A cold cache starts empty.

| Case | Warm cache before | Warm cache after | Cold `vim.loader` cache before | Cold `vim.loader` cache after |
|---|---:|---:|---:|---:|
| No file | 408.8 ms | 43.1 ms | 691.5 ms | 51.1 ms |
| Python | 568.1 ms | 76.4 ms | 871.5 ms | 97.3 ms |
| Zsh | 513.6 ms | 47.5 ms | 737.6 ms | 59.2 ms |
| Bash | 542.5 ms | 82.4 ms | 794.0 ms | 99.8 ms |
| Scala | 576.5 ms | 104.3 ms | 916.6 ms | 115.8 ms |

## Duplicate plugin loading and lazy loading

Lazy loading delays the load of a plugin until you use it. The changes in `lua/sethy/vimpack.lua` apply lazy loading to 43 of the 46 plugins.

`rtp` (`runtimepath`) is the list of directories where Neovim looks for runtime files and plugins. After `init.lua` finishes, Neovim automatically loads every `plugin/` script in `rtp` during the `loading rtp plugins` step. Before this change, `vim.pack.add(..., { load = true })` loaded the `plugin/` scripts of every plugin two times. Neovim loaded those scripts once inside `init.lua` and once during `loading rtp plugins`.

At startup, Neovim loads only `tokyodark.nvim`, `snacks.nvim`, and `nvim-treesitter` with `:packadd!`. All 46 packages stay active for `:packupdate` and `:VimPackUpdate`.

On-demand plugins load at first use through a keymap, a command, `InsertEnter`, `CmdlineEnter`, `WinNew`, `ColorSchemePre`, or a matching `FileType` event. Those plugins belong to these groups:

- Completion and AI: `blink.cmp`, `LuaSnip`, `friendly-snippets`, `copilot.lua`, and `agentic.nvim`
- Navigation and search: `telescope.nvim`, `nvim-tree.lua`, `oil.nvim`, `fff.nvim`, and `mini.nvim`
- Editing and formatting: `conform.nvim`, `nvim-lint`, `nvim-ts-autotag`, `Comment.nvim`, `mini.surround`, and `nvim-treesitter-textobjects`
- Tools, Git, and themes: `mason.nvim`, `trouble.nvim`, `undotree`, `zen-mode.nvim`, `vim-fugitive`, `render-markdown.nvim`, `colorful-winsep.nvim`, `solarized-osaka.nvim`, and `darkmodern.nvim`

Visual and buffer plugins wait until after the `VimEnter` event. Those plugins are `lualine.nvim`, `gitsigns.nvim`, `rainbow-delimiters.nvim`, `nvim-ufo`, `todo-comments.nvim`, and `which-key.nvim`.

## Filetype cold-open bottlenecks

An autocmd is a callback that Neovim triggers on an event. LSP (Language Server Protocol) provides code analysis and completion from external servers.

These changes remove slow startup tasks in `lua/sethy/plugins/snacks.lua`, `lua/sethy/plugins/treesitter.lua`, and `lua/sethy/plugins/lsp/lspconfig.lua`:

- The configuration disables `snacks.quickfile` (`quickfile.enabled = false`). Previously, it did a Treesitter start and `:redraw` during `BufReadPost`. That work added 35 ms for Python, 52 ms for Bash, and 72 ms for Scala. It also loaded `syntax/zsh.vim` two times for Zsh.
- The configuration changes `snacks.image` from a function (`enabled = function() ... end`) to `enabled = false`. A `FileType markdown` autocmd enables it for Markdown buffers only. This change removes `snacks.image` and `snacks.image.placement` from Python, Zsh, Bash, and Scala startup.
- `lua/sethy/plugins/treesitter.lua` no longer calls `nvim-treesitter.install(...)` at startup. You can use the `:TSInstallConfigured` command to install parsers when you need them.
- `lua/sethy/vimpack.lua` delays `nvim-lspconfig` with `vim.schedule` for configured LSP filetypes only. Python (`ty`, `ruff`) and Zsh or Bash (`shuck`) attach right after the first screen draw. Scala does not load LSP.
- `lua/sethy/plugins/lsp/lspconfig.lua` replaces `require("blink.cmp").get_lsp_capabilities()` with a static capabilities table. LSP attachment does not load `blink.cmp` or `LuaSnip` before `InsertEnter`.
- `lua/sethy/vimpack.lua` skips `rainbow-delimiters.nvim` on buffers without an active Treesitter parser, such as Zsh.
- `lua/sethy/vimpack.lua` limits `nvim-lint` to JavaScript and TypeScript filetypes so it does not trigger on `BufEnter` for every file.

## Cross-plugin hooks and startup globals

These changes move shared startup values out of lazy plugin files into core files and plugin configuration files:

- `init.lua` disables the built-in `netrw`, `netrwPlugin`, `2html`, `tutor`, and `ts_context_commentstring` autocmds at the top of the file.
- `lua/sethy/core/options.lua` puts `stdpath("data") .. "/mason/bin"` at the start of `PATH`. It also sets `laststatus = 3` and `foldlevelstart = 99`, and registers `.aliases` Zsh filetypes.
- `install_agentic_thought_end_marker()` moved from `lua/current-theme.lua` to `lua/sethy/plugins/agentic.lua`.
- `lua/sethy/plugins/nvim-tree.lua` and `lua/sethy/plugins/oil.lua` load `nvim-lsp-file-operations` only when `nvim-tree` or `oil` loads.
- `lua/sethy/plugins/gitstuff.lua` keeps only `gitsigns.nvim`, while `lua/sethy/vimpack.lua` lazy-loads `vim-fugitive` and `git-worktree.nvim`.
- `lua/sethy/core/keymaps.lua`, `lua/sethy/core/unsaved_hunks.lua`, and `lua/sethy/core/agentic_sessions.lua` call `vimpack.load(...)` before direct `telescope` and `agentic` calls.

## Tests and limits

All 9 headless tests passed. Those tests made sure that 46 `vim.pack` plugins stayed active and that Python, Zsh, Bash, Scala, and Markdown files opened and attached delayed plugins. The tests also made sure that colorscheme switches (`solarized-osaka`, `darkmodern`, `tokyodark`), lazy commands, `InsertEnter` triggers, and first-press keymaps (`gcc`, `ysiw"`, `daf`) operated without errors.

This benchmark did not measure interactive terminal drawing or Neovide GUI startup. Treesitter C query compilation in `vim.treesitter.start` (29 to 56 ms on Python, Bash, and Scala) and `main.shada` reads (11 to 14 ms) stay synchronous. Those two steps keep first-frame syntax highlighting and file history intact.

If a plugin update changes the default completion capabilities of Blink for LSP, update the static table in `lua/sethy/plugins/lsp/lspconfig.lua`. If you add a new LSP filetype outside `lsp_filetypes` in `lua/sethy/vimpack.lua`, add that filetype to `lsp_filetypes`.

Cold startup completes in 43 ms for an empty session and 48 ms for Zsh. It completes in 76 ms for Python, 82 ms for Bash, and 104 ms for Scala, while all 46 plugins and keymaps stay active.
