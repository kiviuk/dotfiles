# Neovim Config

> This is the `nvim.new` config, now linked as `~/.config/nvim` by the user. The original source was renamed to `~/.config/nvim.old` and remains untouched as the rollback copy.

### Isolated migration status

- The new setup is in `lua/sethy/vimpack.lua`; `init.lua` loads it before the theme. It uses Neovim 0.12.6's built-in `vim.pack` API and its native `nvim-pack-lock.json`.
- All 46 active packages are installed with the native lock revisions. Isolated tests used `~/.local/share/nvim.new`; startup through the user's default `nvim` symlink installed the same 46 revisions under `~/.local/share/nvim`. Six disabled color themes were left out.
- The native setup eagerly loads packages to keep the manager simple. The original headless smoke check found 45 active packages, confirmed Telescope/Mason/Undotree/Oil commands and the FFF file-picker mapping, and saw the `tokyodark` theme. Rainbow Delimiters was added later and passed a headless startup check.
- `:checkhealth vim.pack` passed. The 25 configured Treesitter parsers are installed. Three post-cleanup headless samples using `NVIM_APPNAME=nvim.new` ranged from about 462 to 612 ms. Startup timing under the default symlink path has not been measured; interactive feature testing is still incomplete.
- Removed Snacks' optional dashboard `startup` section because it calls `require("lazy.stats")`. Its `s` key now calls `MiniSessions.read()` directly, so it restores the local or latest global session without Lazy.nvim's plugin-detection helper.
- The plugin manager is a static native `vim.pack` manifest; plugin configuration modules are direct setup functions. The new config has no Lazy.nvim adapter or legacy lockfile. `nvim-pack-lock.json` is its only package lock. Use `:VimPackUpdate` to open vim.pack's review/update flow. See [`VIM-PACK-TRANSITION.md`](VIM-PACK-TRANSITION.md) for the full migration history and test details.

## Plugin inventory and migration baseline

This table documents the original source config's plugin baseline, captured from `/Users/mobe/.config/nvim/lazy-lock.json` before the new copy was refactored. Each row records a source package directory name, repository, branch, and commit. The `lazy.nvim` row identifies the former source manager; it is absent from `nvim.new`.

| Package | Purpose / source config | Repository | Locked branch @ commit | Source baseline status |
|---|---|---|---|---|
| `Comment.nvim` | Comment mappings — `lua/sethy/plugins/comment.lua` | [numToStr/Comment.nvim](https://github.com/numToStr/Comment.nvim) | `master` @ `e30b7f2008e52442154b66f7c519bfd2f1e32acb` | present |
| `LuaSnip` | Snippet engine — dependency in `lua/sethy/plugins/blink-cmp.lua` | [L3MON4D3/LuaSnip](https://github.com/L3MON4D3/LuaSnip) | `master` @ `0abc8f390b278c3b4aabc4c004ac8a088b65cf24` | present |
| `agentic.nvim` | Agentic chat — `lua/sethy/plugins/agentic.lua` | [carlos-algms/agentic.nvim](https://github.com/carlos-algms/agentic.nvim) | `main` @ `f0bef086b3ed6121d9a18a5a820d071c69f2f0f5` | present |
| `blink.cmp` | Completion — `lua/sethy/plugins/blink-cmp.lua` | [saghen/blink.cmp](https://github.com/saghen/blink.cmp) | `main` @ `78336bc89ee5365633bcf754d93df01678b5c08f` | present |
| `catppuccin-nvim` | Optional colorscheme, disabled — `lua/sethy/plugins/colorscheme.lua` | [catppuccin/nvim](https://github.com/catppuccin/nvim) | `main` @ `edefef779ab08ce1a4a404713e3012b0d202bd35` | absent (disabled) |
| `colorful-winsep.nvim` | Window separators — `lua/sethy/plugins/colorful-winsep.lua` | [nvim-zh/colorful-winsep.nvim](https://github.com/nvim-zh/colorful-winsep.nvim) | `main` @ `7a8664fb8e91bd3435b3128c18dc814b3ddb11f5` | present |
| `conform.nvim` | Formatting — `lua/sethy/plugins/formatting.lua` | [stevearc/conform.nvim](https://github.com/stevearc/conform.nvim) | `master` @ `016802de402556da54c36bd7359b441266b01cdd` | present |
| `copilot.lua` | Copilot integration — `lua/sethy/plugins/copilot.lua` | [zbirenbaum/copilot.lua](https://github.com/zbirenbaum/copilot.lua) | `master` @ `20ffcd5f1c902ad4efddfbe694f4261607fa6dcb` | present |
| `darkmodern.nvim` | Colorscheme — `lua/sethy/plugins/darkmodern.lua` | [andots/darkmodern.nvim](https://github.com/andots/darkmodern.nvim) | `main` @ `00e8a8a1f1c35a6db483a48cf4168b766ab03e6a` | present |
| `fff.nvim` | File finder — `lua/sethy/plugins/fff.lua` | [dmtrKovalenko/fff.nvim](https://github.com/dmtrKovalenko/fff.nvim) | `main` @ `d1c7dd47130ca670ab71e7466a1a3b4a57d5348d` | present |
| `folkeTokyonight` | Optional colorscheme, disabled — `lua/sethy/plugins/colorscheme.lua` | [folke/tokyonight.nvim](https://github.com/folke/tokyonight.nvim) | `main` @ `cdc07ac78467a233fd62c493de29a17e0cf2b2b6` | absent (disabled) |
| `friendly-snippets` | Snippet collection — dependency in `lua/sethy/plugins/blink-cmp.lua` | [rafamadriz/friendly-snippets](https://github.com/rafamadriz/friendly-snippets) | `main` @ `b2ea5c41a150ba72fb656eedb4ed0a86d138d945` | present |
| `git-worktree.nvim` | Git worktree commands — `lua/sethy/plugins/gitstuff.lua` | [ThePrimeagen/git-worktree.nvim](https://github.com/ThePrimeagen/git-worktree.nvim) | `master` @ `f247308e68dab9f1133759b05d944569ad054546` | present |
| `gitsigns.nvim` | Git signs and hunk actions — `lua/sethy/plugins/gitstuff.lua` | [lewis6991/gitsigns.nvim](https://github.com/lewis6991/gitsigns.nvim) | `main` @ `4bcd99167c265f135886b282baad77afe06206b2` | present |
| `gruvbox.nvim` | Optional colorscheme, disabled — `lua/sethy/plugins/colorscheme.lua` | [ellisonleao/gruvbox.nvim](https://github.com/ellisonleao/gruvbox.nvim) | `main` @ `154eb5ff5b96d0641307113fa385eaf0d36d9796` | absent (disabled) |
| `kanagawa.nvim` | Optional colorscheme, disabled — `lua/sethy/plugins/colorscheme.lua` | [rebelot/kanagawa.nvim](https://github.com/rebelot/kanagawa.nvim) | `master` @ `bb85e4bfc8d89b0e62c8fa53ccdd13d12e2f77b3` | absent (disabled) |
| `lazy.nvim` | Historical manager — source setup was `lua/sethy/lazy.lua` | [folke/lazy.nvim](https://github.com/folke/lazy.nvim) | `main` @ `306a05526ada86a7b30af95c5cc81ffba93fef97` | installed in source baseline; excluded from new setup |
| `lualine.nvim` | Statusline — `lua/sethy/plugins/lualine.lua` | [nvim-lualine/lualine.nvim](https://github.com/nvim-lualine/lualine.nvim) | `master` @ `221ce6b2d999187044529f49da6554a92f740a96` | present |
| `mason-lspconfig.nvim` | LSP installer bridge — `lua/sethy/plugins/lsp/mason.lua` | [mason-org/mason-lspconfig.nvim](https://github.com/mason-org/mason-lspconfig.nvim) | `main` @ `3a5cd6d562a01f6829a35ae761dc383264ea452b` | present |
| `mason-tool-installer.nvim` | Mason tool installer — `lua/sethy/plugins/lsp/mason.lua` | [WhoIsSethDaniel/mason-tool-installer.nvim](https://github.com/WhoIsSethDaniel/mason-tool-installer.nvim) | `main` @ `443f1ef8b5e6bf47045cb2217b6f748a223cf7dc` | present |
| `mason.nvim` | External tool manager — `lua/sethy/plugins/lsp/mason.lua` | [mason-org/mason.nvim](https://github.com/mason-org/mason.nvim) | `main` @ `2a6940af80375532e5e9e7c1f2fc6319a1b7a69d` | present |
| `mini.nvim` | MiniJump2d and sessions — `lua/sethy/plugins/mini-jump2d.lua` | [echasnovski/mini.nvim](https://github.com/echasnovski/mini.nvim) | `main` @ `6d5a29e86a7352739506c28e0bc50fe214b5216f` | present |
| `mini.surround` | Surround editing — `lua/sethy/plugins/mini-surround.lua` | [echasnovski/mini.surround](https://github.com/echasnovski/mini.surround) | `main` @ `5357f00aca51a3b43e7775901b1ad9699f8c2678` | present |
| `monokai-pro.nvim` | Optional colorscheme, disabled — `lua/sethy/plugins/colorscheme.lua` | [loctvl842/monokai-pro.nvim](https://github.com/loctvl842/monokai-pro.nvim) | `master` @ `a68e38b8e55d69a215d0f02598900a79c356da9d` | absent (disabled) |
| `nvim-lint` | Linting — `lua/sethy/plugins/linting.lua` | [mfussenegger/nvim-lint](https://github.com/mfussenegger/nvim-lint) | `master` @ `52107ce2076a27a285af781248e2c59bad817cd0` | present |
| `nvim-lsp-file-operations` | LSP file-operation actions — `lua/sethy/plugins/lsp/lspconfig.lua` | [antosha417/nvim-lsp-file-operations](https://github.com/antosha417/nvim-lsp-file-operations) | `master` @ `a76cdd2c4f0ad3ce6219506aad1208c81d600e20` | present |
| `nvim-lspconfig` | LSP configuration — `lua/sethy/plugins/lsp/lspconfig.lua`, `lua/sethy/plugins/lsp/mason.lua` | [neovim/nvim-lspconfig](https://github.com/neovim/nvim-lspconfig) | `master` @ `adfbb74472f6c231b651b650a89f414c2680fb31` | present |
| `nvim-tree.lua` | File tree — `lua/sethy/plugins/nvim-tree.lua` | [nvim-tree/nvim-tree.lua](https://github.com/nvim-tree/nvim-tree.lua) | `master` @ `69eb0c34ed3d836d5a0d92d913b77dd73b054f2f` | present |
| `nvim-treesitter` | Parsers/highlighting — `lua/sethy/plugins/treesitter.lua` | [nvim-treesitter/nvim-treesitter](https://github.com/nvim-treesitter/nvim-treesitter) | `main` @ `0195cd62fa89950f34c0e0d648ea7897ab85d4d3` | present |
| `nvim-treesitter-textobjects` | Treesitter text objects — `lua/sethy/plugins/treesitter-textobjects.lua` | [nvim-treesitter/nvim-treesitter-textobjects](https://github.com/nvim-treesitter/nvim-treesitter-textobjects) | `main` @ `5c7b0263797dfd1bd6202f2b219f3b53a80b2187` | present |
| `nvim-ts-autotag` | HTML/tag editing — `lua/sethy/plugins/treesitter.lua` | [windwp/nvim-ts-autotag](https://github.com/windwp/nvim-ts-autotag) | `main` @ `d7220b55e16ed3c04e88086256def5d282429493` | present |
| `nvim-ts-context-commentstring` | Commentstring integration — `lua/sethy/plugins/comment.lua` | [JoosepAlviste/nvim-ts-context-commentstring](https://github.com/JoosepAlviste/nvim-ts-context-commentstring) | `main` @ `6141a40173c6efa98242dc951ed4b6f892c97027` | present |
| `nvim-ufo` | Folding — `lua/sethy/plugins/nvim-ufo.lua` | [kevinhwang91/nvim-ufo](https://github.com/kevinhwang91/nvim-ufo) | `main` @ `ab3eb124062422d276fae49e0dd63b3ad1062cfc` | present |
| `nvim-web-devicons` | Icons — dependencies in `nvim-tree.lua`, `lualine.lua`, `telescope.lua`, `trouble.lua`, `oil.lua`, `render-markdown.lua` | [nvim-tree/nvim-web-devicons](https://github.com/nvim-tree/nvim-web-devicons) | `master` @ `ec309a0eaff6ea967e58c275996155ab5c16938d` | present |
| `oil.nvim` | File explorer — `lua/sethy/plugins/oil.lua` | [stevearc/oil.nvim](https://github.com/stevearc/oil.nvim) | `master` @ `d3733d933833a0e59b813ecec99341527adf0c28` | present |
| `plenary.nvim` | Shared Lua utility — dependencies in plugin specs | [nvim-lua/plenary.nvim](https://github.com/nvim-lua/plenary.nvim) | `master` @ `74b06c6c75e4eeb3108ec01852001636d85a932b` | present |
| `promise-async` | Async utility — dependency in `lua/sethy/plugins/nvim-ufo.lua` | [kevinhwang91/promise-async](https://github.com/kevinhwang91/promise-async) | `main` @ `119e8961014c9bfaf1487bf3c2a393d254f337e2` | present |
| `render-markdown.nvim` | Markdown rendering — `lua/sethy/plugins/render-markdown.lua` | [MeanderingProgrammer/render-markdown.nvim](https://github.com/MeanderingProgrammer/render-markdown.nvim) | `main` @ `8e8795368391036643b622875a6da6a51bcd33f4` | present |
| `rose-pine` | Optional colorscheme, disabled — `lua/sethy/plugins/colorscheme.lua` | [rose-pine/neovim](https://github.com/rose-pine/neovim) | `main` @ `ff483051a47e27d84bdef47703538df1ed9f4a47` | absent (disabled) |
| `snacks.nvim` | UI, pickers and utilities — `lua/sethy/plugins/snacks.lua` | [folke/snacks.nvim](https://github.com/folke/snacks.nvim) | `main` @ `882c996cf28183f4d63640de0b4c02ec886d01f2` | present |
| `solarized-osaka.nvim` | Optional colorscheme — `lua/sethy/plugins/colorscheme.lua` (`lazy = true`) | [craftzdog/solarized-osaka.nvim](https://github.com/craftzdog/solarized-osaka.nvim) | `main` @ `a21176efde15fab21fabda0bf2ba123ed6d7332d` | present |
| `telescope-fzf-native.nvim` | Telescope native FZF extension; `make` build — `lua/sethy/plugins/telescope.lua` | [nvim-telescope/telescope-fzf-native.nvim](https://github.com/nvim-telescope/telescope-fzf-native.nvim) | `main` @ `b25b749b9db64d375d782094e2b9dce53ad53a40` | present |
| `telescope-themes` | Telescope themes extension — `lua/sethy/plugins/telescope.lua` | [andrew-george/telescope-themes](https://github.com/andrew-george/telescope-themes) | `main` @ `65721365bd7a04a6c9679e76b6387b60320fd5f3` | present |
| `telescope.nvim` | Search/pickers — `lua/sethy/plugins/telescope.lua` | [nvim-telescope/telescope.nvim](https://github.com/nvim-telescope/telescope.nvim) | `master` @ `40aedd8a68c78a656a10a8d62d80c54af59420fb` | present |
| `todo-comments.nvim` | Todo search/diagnostics — dependency in `lua/sethy/plugins/trouble.lua` | [folke/todo-comments.nvim](https://github.com/folke/todo-comments.nvim) | `main` @ `31e3c38ce9b29781e4422fc0322eb0a21f4e8668` | present |
| `tokyodark.nvim` | Active colorscheme — `lua/sethy/plugins/tokyodark.lua` | [tiagovla/tokyodark.nvim](https://github.com/tiagovla/tokyodark.nvim) | `master` @ `d641d15fd1007649d1a9b35876ae05a2e1bde1df` | present |
| `trouble.nvim` | Diagnostics list — `lua/sethy/plugins/trouble.lua` | [folke/trouble.nvim](https://github.com/folke/trouble.nvim) | `main` @ `bd67efe408d4816e25e8491cc5ad4088e708a69a` | present |
| `undotree` | Undo history — `lua/sethy/plugins/undotree.lua` | [mbbill/undotree](https://github.com/mbbill/undotree) | `master` @ `6fa6b57cda8459e1e4b2ca34df702f55242f4e4d` | present |
| `vim-fugitive` | Git commands — `lua/sethy/plugins/gitstuff.lua` | [tpope/vim-fugitive](https://github.com/tpope/vim-fugitive) | `master` @ `3b753cf8c6a4dcde6edee8827d464ba9b8c4a6f0` | present |
| `vim-repeat` | Repeat support — `lua/sethy/plugins/repeat.lua` | [tpope/vim-repeat](https://github.com/tpope/vim-repeat) | `master` @ `65846025c15494983dafe5e3b46c8f88ab2e9635` | present |
| `which-key.nvim` | Keymap helper — `lua/sethy/plugins/which-key.lua` | [folke/which-key.nvim](https://github.com/folke/which-key.nvim) | `main` @ `3aab2147e74890957785941f0c1ad87d0a44c15a` | present in source baseline |
| `zen-mode.nvim` | Zen mode — `lua/sethy/plugins/zen-mode.lua` | [folke/zen-mode.nvim](https://github.com/folke/zen-mode.nvim) | `main` @ `8564ce6d29ec7554eb9df578efa882d33b3c23a7` | present |

**Source baseline count:** 52 entries in `/Users/mobe/.config/nvim/lazy-lock.json`: 51 plugin repositories plus Lazy.nvim. Six locked optional colorschemes are disabled in the source specs and were not present in the Lazy install directory. For every other lock entry, including Lazy.nvim, the installed Git `HEAD` matched the locked commit when checked. All installed repositories used Git remotes; no local-directory or archive-only plugin source was found. The lockfile itself uses Lazy.nvim's format and cannot be reused as a `vim.pack` lockfile.

The source config used Lazy-specific load triggers and dependency declarations. In `nvim.new`, the 46 package sources and branch/version constraints are explicit in the native manifest; the three build actions are registered with `PackChanged`. The old `version = false` declarations for mini.nvim and mini-jump2d are represented by their locked native revisions and `main` branch. Unused source plugin modules are documented above and were removed from the new copy.

The native setup eagerly loads the selected packages (`vim.pack.add(..., { load = true })`); it does not recreate deferred loading triggers. The headless startup sample was about 302 ms, and interactive feature testing is still incomplete. Neovim 0.12.6 writes native lock state to `nvim-pack-lock.json`; it is the only lock file in `nvim.new`.

### Additional plugin specs found outside the lockfile

These declarations were found in the original source Lua files but have no entry in the source `lazy-lock.json`. They were not part of the active source setup, except `lazygit.nvim`, which was disabled. The corresponding unused spec files are absent from `nvim.new`; these entries remain here as source-baseline history and are not in the native manifest.

| Repository | Declaring file | Baseline observation |
|---|---|---|
| [windwp/nvim-autopairs](https://github.com/windwp/nvim-autopairs) | `lua/sethy/plugins/auto-pairs.lua` | Not locked; module not imported by active Lazy setup |
| [NvChad/nvim-colorizer.lua](https://github.com/NvChad/nvim-colorizer.lua) | `lua/sethy/plugins/colorizer.lua` | Not locked; module not imported by active Lazy setup |
| [kdheepak/lazygit.nvim](https://github.com/kdheepak/lazygit.nvim) | `lua/sethy/plugins/gitstuff.lua` | Not locked; spec explicitly disabled |
| [thePrimeagen/harpoon](https://github.com/thePrimeagen/harpoon) | `lua/sethy/plugins/harpoon.lua` | Not locked; module not imported by active Lazy setup |
| [christoomey/vim-tmux-navigator](https://github.com/christoomey/vim-tmux-navigator) | `lua/sethy/plugins/init.lua` | Not locked; this module is not imported by active Lazy setup |
| [folke/lazydev.nvim](https://github.com/folke/lazydev.nvim) | `lua/sethy/plugins/init.lua` | Not locked; this module is not imported by active Lazy setup |
| [brianhuster/live-preview.nvim](https://github.com/brianhuster/live-preview.nvim) | `lua/sethy/plugins/live-preview.lua` | Not locked; module not imported by active Lazy setup |
| [scalameta/nvim-metals](https://github.com/scalameta/nvim-metals) | `lua/sethy/plugins/metals.lua` | Not locked; module not imported by active Lazy setup |
| [echasnovski/mini.files](https://github.com/echasnovski/mini.files) | `lua/sethy/plugins/mini.lua` | Not locked; `mini.lua` is not imported by active Lazy setup |
| [echasnovski/mini.trailspace](https://github.com/echasnovski/mini.trailspace) | `lua/sethy/plugins/mini.lua` | Not locked; `mini.lua` is not imported by active Lazy setup |
| [echasnovski/mini.splitjoin](https://github.com/echasnovski/mini.splitjoin) | `lua/sethy/plugins/mini.lua` | Not locked; `mini.lua` is not imported by active Lazy setup |
| [echasnovski/mini.misc](https://github.com/echasnovski/mini.misc) | `lua/sethy/plugins/mini.lua` | Not locked; `mini.lua` is not imported by active Lazy setup |
| [echasnovski/mini.notify](https://github.com/echasnovski/mini.notify) | `lua/sethy/plugins/mini.lua` | Not locked; `mini.lua` is not imported by active Lazy setup |
| [nvzone/showkeys](https://github.com/nvzone/showkeys) | `lua/sethy/plugins/showkeys.lua` | Not locked; module not imported by active Lazy setup |
| [susliko/tla.nvim](https://github.com/susliko/tla.nvim) | `lua/sethy/plugins/tla.lua` | Not locked; module not imported by active Lazy setup |
| [szw/vim-maximizer](https://github.com/szw/vim-maximizer) | `lua/sethy/plugins/vim-maximizer.lua` | Not locked; module not imported by active Lazy setup |

## Existing Keymap Guide

## Keymaps

Key notation: `C` = Control, `M` = Meta/Alt (Option on macOS), and `D` = macOS Command in Neovide. Alacritty passes Command+O/Z/B/S/E/G through tmux. Ghostty passes Command+Z/B/S/E/G through tmux; its Command+O toggles a centered Quick Terminal that stays visible when unfocused. Ghostty's Quick Terminal inherits the active window directory and preserves its shell while hidden. Command+Z opens LazyGit in a tmux popup rooted at the current pane directory. Command+B opens the tmux FZF branch/worktree picker in any tmux pane. Command+S/E/G open fzf pickers in shell panes and Snacks pickers in terminal Neovim panes, forwarded as `<C-Space>s`, `<C-Space>e`, and `<C-Space>g`. Neovide uses local `<D-b>`, `<D-s>`, `<D-e>`, and `<D-g>` mappings. The Neovide/Neovim pickers use a left search/list pane and a right preview. Their sizes are snippets 80% × 60%, files 80% × 80%, and dictionary/branches 60% × 70%; shell tmux popups use snippets/dictionary/branches 60% × 70% and files 80% × 80%. All panes use the same floating background with 10% blend, border color, and orange title; the preview title stays `Preview`. Ghostty/tmux forwards Command+R and Command+Shift+T to terminal Neovim as `<M-r>` and `<M-T>`.

### General

| Key | Mode | Action |
|-----|------|--------|
| `jk` | insert | Exit insert mode |
| `<leader><leader>` | normal | Source current file |
| `<C-c>` | normal | Clear search and temporary word-match highlights |
| `<C-c>` | insert | Exit insert mode |

### Navigation

| Key | Mode | Action |
|-----|------|--------|
| `0` | normal/visual | Jump to first non-whitespace character |
| `^` | normal/visual | Jump to true column 0 |
| `11` | normal | Jump to start of file and center |
| `22` | normal | Jump to end of file and center |
| `33` | normal | Search word under cursor and center |
| `ff` | normal | Jump to next `def` (Python/Scala) |
| `FF` | normal | Jump to previous `def` (Python/Scala) |
| `<C-d>` | normal | Half-page down, center cursor |
| `<C-u>` | normal | Half-page up, center cursor |
| `n` / `N` | normal | Next/prev search result, centered |

### Mini.jump & Mini.jump2d

| Key | Mode | Action |
|-----|------|--------|
| `f{char}` | normal/visual/operator-pending | Jump forward to the next matching character across lines |
| `F{char}` | normal/visual/operator-pending | Jump backward to the previous matching character across lines |
| `t{char}` | normal/visual/operator-pending | Jump forward, stopping just before the matching character |
| `v` then `t{char}` | normal | Select from the cursor to just before the next matching character (e.g. `vt{` excludes `{`) |
| `T{char}` | normal/visual/operator-pending | Jump backward, stopping just after the matching character |
| `;` | normal/visual/operator-pending | Repeat the last MiniJump in the same direction |
| `\` | normal | Start MiniJump2d text query; enter text, press Enter, then choose the in-buffer match label |

MiniJump highlights matching characters. During an active jump sequence, the opposite motion (`F` after `f`, `f` after `F`, `T` after `t`, or `t` after `T`) reuses the target in the other direction.

MiniJump2d searches visible lines.

### Editing

| Key | Mode | Action |
|-----|------|--------|
| `<leader>=` | normal | Increment number under cursor |
| `<leader>-` | normal | Toggle Oil floating file explorer |
| `<C-s>` | normal/insert/visual | Save the current file (`:w`) |
| `<leader>R` (`Space` + `Shift+r`) | normal | Force reload the current file from disk (`:e!`); discard unsaved changes |
| `<C-a>` | normal | Toggle boolean under cursor (`true` ↔ `false`, case preserved); increment a number |
| `<C-x>` | normal | Toggle boolean under cursor; decrement a number |
| `g<C-a>` | visual | Increment numbers on selected lines as a sequence (`0, 0, 0` becomes `1, 2, 3`) |
| `J` | normal | Join lines (cursor stays in place) |











| `J` / `K` | visual | Move selected lines down/up |
| `<S-A-Down>` | normal/visual | Move line(s) down (IntelliJ style) |
| `<S-A-Up>` | normal/visual | Move line(s) up (IntelliJ style) |
| `<M-d>` (Option+d) | normal | Duplicate current line |
| `<M-D-Left>` (Option+Command+Left) | normal | Jump back in the jumplist (same as `<C-o>`) |
| `<D-=>` (Neovide, Command+=) | normal/insert/visual | Increase Neovide scale by 10% |
| `<D-->` (Neovide, Command+-) | normal/insert/visual | Decrease Neovide scale by 10% |
| `<D-0>` (Neovide, Command+0) | normal/insert/visual | Reset Neovide scale |
| `<D-c>` (Neovide, Command+C) | visual | Copy selection to the system clipboard |
| `<D-v>` (Neovide, Command+V) | normal/insert/visual/cmdline/terminal | Paste from the system clipboard |
| Command+O (Ghostty Quick Terminal; `<C-Space>O` via tmux in Alacritty) | normal/insert | Ghostty toggles a centered Quick Terminal; Alacritty opens an ephemeral 75% × 50% tmux shell popup at the pane's current directory |
| Command+Z (`<C-Space>Z` via tmux) | any tmux pane | Open LazyGit in a floating window rooted at the pane's current directory |
| Command+B (`<D-b>` in Neovide, `<C-Space>b` via tmux) | normal/insert | In tmux: worktrees sort by latest HEAD-reflog activity, branches by newest commit; Enter checks out a branch or opens a worktree, and Option+Enter creates/opens a worktree. Neovide's Snacks picker sorts branches by newest commit first |
| Command+S (`<D-s>` in Neovide, `<C-Space>s` via tmux) | normal/insert | Pick a line from `~/.config/tmux/snippets.txt`, insert it at the cursor, and copy it to the clipboard |
| Command+E (`<D-e>` in Neovide, `<C-Space>e` via tmux) | normal | Open the Snacks file picker and open the selected file |
| Command+G (`<D-g>` in Neovide, `<C-Space>g` via tmux) | normal/insert | Pick a dictionary word and insert it at the cursor |
| Command+Shift+T (`<D-T>` in Neovide, `<M-T>` in Ghostty/tmux) | normal/insert/visual | Toggle Dark Modern / Solarized Osaka |
| `<C-d>` | visual | Duplicate selected lines |
| `~~` | normal | Yank entire file |
| `p` | normal | Paste on new line below |
| `P` | normal | Paste on new line above |
| `p` | visual | Paste without overwriting clipboard |
| `[` then `<Space>` | normal | Add one empty line above; keep Normal mode and the cursor on the current line (built in) |
| `]` then `<Space>` | normal | Add one empty line below; keep Normal mode and the cursor on the current line (built in) |
| `<leader><CR>` | normal | Add empty line above (custom alias) |
| `<leader>O` | normal | Add empty line below (custom alias) |
| `vv` / `vw` | normal | Visual select word under cursor |
| `<2-LeftMouse>` (double-click) | normal | Select the clicked whole word and temporarily highlight its case-insensitive whole-word matches in the current buffer; clears when the cursor moves |
| `<leader>vp` | normal/visual | Select the next bracket block's inner text or expand the current selection one level |
| `.` | visual | Expand the bracket selection to the next enclosing block |
| `<S-Up>` | normal | Start visual line selection |
| `<S-Down>` | normal | Start visual line selection |
| `<S-Up>` / `<S-Down>` | visual | Extend visual line selection |
| `x` | normal | Delete character without affecting clipboard |
| `<leader>d` | normal/visual | Delete without affecting clipboard |
| `db` | normal | Delete word backward |
| `df{char}` | normal | Delete from the cursor through the next occurrence of `{char}` |
| `daw` | normal | Delete word under cursor |
| `diw` | normal | Delete word under cursor (without whitespace) |
| `<leader>s` | normal | Replace word under cursor globally |
| `<leader>fm` | normal | Format file (LSP) |
| `<leader>mp` | normal/visual | Run Ruff autofixes and format the current Python buffer |
| `<leader>oi` | normal | Organize Python imports with Ruff |
| `<leader>X` | normal | Make file executable (`chmod +x`) |
| `<leader>b` | normal | Run `bannerize.sh` on current line (default width 96) |
| `<` / `>` | visual | Indent/dedent and reselect |

Select several lines that contain `0`, then press `g<C-a>` to create a sequence. The selected values become `1`, `2`, `3`, and so on. To make an index start at zero, do not include the first `0` in the selection. For example, selecting only the final two lines changes `0, 0, 0` into `0, 1, 2`.

Use a count with the built-in empty-line mappings to add several lines at once. For example, `3]<Space>` adds three empty lines below the cursor. The cursor does not move, and Neovim stays in Normal mode. These mappings come from Neovim; the `<leader>` mappings remain as custom aliases.

Example: on `one,two`, with the cursor on `o`, type `df,` to delete `one,` through the comma. The native `df{char}` motion is available in LSP buffers too.

Example: with `Peter` under the cursor, double-click it to select `Peter` and highlight whole-word matches such as `Peter`, `peter`, and `PETER` in the current buffer. Move the cursor or click elsewhere to clear the preview.

Place the cursor on a word and press `Space`, then `s` once. Neovim opens a whole-buffer replacement prompt with the current word filled in as both the search term and replacement. Change the replacement text and press `Enter`. For example, with `Peter` under the cursor, enter `Alex` as the replacement to replace every exact-case, whole-word `Peter` in the current buffer.

### Markdown list keys

Use these keys only in Markdown files. In Normal mode, they change the line under the cursor. In Visual mode, they change the selected lines. An open task starts with `- [ ]`. A done task starts with `- [x]`.

| Key | Mode | Action |
|-----|------|--------|
| `tn` | normal/visual | Add a number before each line, or remove existing numbers. |
| `tb` | normal/visual | Add a bullet before each line, or remove existing bullets. |
| `tc` | normal/visual | Add task boxes (`[ ]`). Change existing task boxes back to bullets. |
| `tt` | normal/visual | Mark open tasks done. Mark done tasks open. |
| `tl` | normal/visual | Move to the next type in this order: plain text, bullet, checkbox, number, plain text. |
| `<leader>tc` | normal | Mark each `- [ ]` task as done. |
| `<leader>tu` | normal | Mark each `- [x]` task as open. |

In this configuration, `<leader>` means Space.

### Commenting (Comment.nvim)

| Key | Mode | Action |
|-----|------|--------|
| `gc{motion}` | normal/operator-pending | Toggle linewise comments over the motion |
| `gb{motion}` | normal/operator-pending | Toggle blockwise comments over the motion |
| `gcc` | normal | Toggle a linewise comment on the current line |
| `gbc` | normal | Toggle a blockwise comment on the current line |
| `gc` / `gb` | visual | Toggle linewise/blockwise comments on the selection |

Examples: `gc2j` line-comments the current line and the next two; `gcG` line-comments through the end of the file; `gcap` line-comments around a paragraph; `gbaw` block-comments around the word; `gbiw` block-comments the word's inner text; and `gbap` block-comments around a paragraph. In Visual mode, select a range and press `gc` for linewise comments or `gb` for blockwise comments. Comment.nvim uses the Tree-sitter context to choose the comment syntax for the current language or embedded section.

### Tree-sitter Text Objects

| Key | Mode | Action |
|-----|------|--------|
| `af` | operator-pending/visual | Select around the current function or method, including its definition and body |
| `if` | operator-pending/visual | Select the inner body of the current function or method |
| `ar` | operator-pending/visual | Select around the current return statement |
| `aC` | operator-pending/visual | Select around the current call expression |
| `iC` | operator-pending/visual | Select the call's arguments without the surrounding parentheses |
| `ac` | operator-pending/visual | Select the whole class, including decorators such as `@dataclass` |
| `ic` | operator-pending/visual | Select the class body |
| `a=` | operator-pending/visual | Select the whole assignment, including a multiline right-hand side |
| `i=` | operator-pending/visual | Select the assignment's right-hand side |
| `aa` | operator-pending/visual | Select around the current parameter/argument or C designated initializer entry |
| `ia` | operator-pending/visual | Select inside the current parameter/argument or C designated initializer entry |
| `an` | operator-pending/visual | Select the parent (outer) Tree-sitter node; repeat `an` to expand outward |
| `in` | operator-pending/visual | Select the child (inner) Tree-sitter node |
| `van` | normal | Enter Visual mode and select the Tree-sitter node under the cursor |
| `vl` | normal | Select the left-hand side of the assignment under the cursor |
| `vr` | normal | Select the right-hand side of the assignment under the cursor |
| `cl` | normal | Change the left-hand side of the assignment under the cursor |
| `cr` | normal | Change the right-hand side of the assignment under the cursor |

Use `van` to select the Tree-sitter syntax node under the cursor. Press `an` again to expand the selection to the parent node. For example, a selection can grow from `two` to `(one, two)` and then to the complete `foo(one, two)` call. Use a count, such as `v3an`, to expand by several parent levels at once. The `.` command does not repeat a selection motion such as `an`; it repeats the last editing command.

Use `vaC` to visually select a whole call expression, or `viC` for its arguments. The Python Tree-sitter query captures calls as `@call.outer`; with lookahead enabled, `vaC` can find the next call when the cursor is just above it. Use `vaf` to visually select a whole function, or `vif` to select its body. Use `var` to visually select a whole return statement, or `dar` to delete one. Use `vac` for the whole class including decorators such as `@dataclass`, or `vic` for the class body. Use `va=` for a complete assignment and `vi=` for its value. Use `vaa` or `via` for the outer or inner parameter/argument. The `vl` and `vr` mappings are language-neutral and use the current filetype's Tree-sitter assignment captures. In Python, keyword arguments such as `description=value` also count as assignments for `vl`, `vr`, `a=`, and `i=`. On an annotated Python assignment such as `item: Item = value`, `vl` selects the name and its type annotation as the complete left-hand side. In C, the same captures also cover designated initializer entries such as `.vertical = 1`; `via` selects the entry without a neighboring comma, while `vaa` includes a neighboring comma when present. Use `vl` and `vr` in Normal mode to select an assignment's left- or right-hand side. Use `cl` and `cr` to change those same sides and enter Insert mode. These mappings override the native `v`-then-`l`, `v`-then-`r`, `c`-then-`l`, and `c`-then-`r` sequences. Assignment and parameter text objects use Tree-sitter captures. The cursor can be anywhere inside the relevant syntax node. These text objects also work with operators such as `y` and `d`.

### Selection & Copy

| Key | Mode | Action |
|-----|------|--------|
| `~~` | normal | Yank entire file |
| `<leader>yp` | normal | Copy absolute file path to clipboard |
| `<leader>yl` | normal | Copy absolute file path and cursor line number to clipboard |
| `<leader>yy` | normal or visual | Copy the current line or selected source lines as Markdown with the absolute file path, line range, and original line numbers |

Press `Space`, `y`, `y` in Normal mode to copy the current line. In Visual mode (for example, after `Shift+V` for whole lines), press the same keys to copy the selected lines. Since `<leader>` is Space, this copies a snippet to the system clipboard with a `path:first-last` header and a language-tagged code fence. Paste the snippet into chat.

### Message History

| Key | Mode | Action |
|-----|------|--------|
| `<leader>k` (`Space` + `k`) | normal | Copy the last Snacks notification and recent `:messages` history to the clipboard; each part is included when present |

### Command History

| Key | Mode | Action |
|-----|------|--------|
| `q:` | normal | Open the command-line history window for previously entered `:` commands |
| `q/` | normal | Open the command-line window for `/` search history |
| `q?` | normal | Open the command-line window for `?` search history |
| `<C-f>` | command-line | Open the command-line window while editing a `:` or search prompt |

Use `:history` to list command histories, or `:history :`, `:history /`, and `:history ?` to show a specific history. Browse and select entries in the command-line window; press Enter to run a command or use your usual mouse/visual selection to copy its text.

### Testing

| Key | Mode | Action |
|-----|------|--------|
| `<leader>rr` (`Space` + `r`, `r`) | normal | Run the enclosing Python `test_*` method with `uv run --frozen pytest` in a terminal split |
| `<leader>rt` (`Space` + `r`, `t`) | normal | List pytest tests that directly reference the symbol under the cursor with a source preview; Enter jumps to the test |
| `<M-r>` (Option+R) | normal/insert/visual/terminal | Rerun the most recently launched pytest target from any window |

Place the cursor inside a test method and press `<leader>rr`. The current buffer is saved before pytest runs. Place the cursor on a Python symbol and press `<leader>rt` to list test functions in common pytest locations (`tests/`, `test_*.py`, or `*_test.py`) that directly reference it. Tests that exercise it indirectly or use custom pytest file patterns may not appear. `<M-r>` repeats the most recently launched target and project directory for the rest of the Neovim session.

### Splits & Tabs

| Key | Mode | Action |
|-----|------|--------|
| `<leader>sv` | normal | Split window vertically |
| `<leader>sh` | normal | Split window horizontally |
| `<leader>se` | normal | Make splits equal size |
| `<C-Up>` / `<C-Down>` | normal/insert/visual | Move the nearest horizontal split boundary up/down by 2 rows |
| `<C-Left>` / `<C-Right>` | normal/insert/visual | Move the nearest vertical split boundary left/right by 4 columns |
| `<leader>mx` | normal | Maximize/restore the current window |
| `<C-w>{count}>` | normal | Widen current window by `{count}` columns (e.g. Ctrl-W, `30`, `>`) |
| `<C-w>{count}<` | normal | Narrow current window by `{count}` columns |
| `<C-w>w` | normal | Cycle focus to the next Neovim window/split |
| `<leader>sx` | normal | Close current split |
| `<leader>to` | normal | Open new tab |
| `<leader>tx` | normal | Close current tab |
| `<leader>tn` | normal | Go to next tab |
| `<leader>tp` | normal | Go to previous tab |
| `<leader>tf` | normal | Open current buffer in new tab |

### Git

`<leader>` is Space.

#### Git interfaces and branches

| Key | Mode / context | Action |
|-----|----------------|--------|
| `<leader>lg` | normal | Open Lazygit through Snacks |
| `<leader>gl` | normal | Open Lazygit logs |
| `<leader>gg` | normal | Open Fugitive Git status in a new full-screen tab |
| `<leader>gbr` | normal | Open a Snacks picker of local branches; Enter checks out the selected branch |
| `<leader>wc` | normal | Create a Git worktree and branch |
| `<leader>wl` | normal | List worktrees in Telescope; Enter switches to the selected worktree |

In the branch picker, Ctrl-A adds a branch and Ctrl-X deletes one. In the worktree picker, Ctrl-D deletes a worktree and Ctrl-F toggles force for the next deletion.

#### Fugitive status buffer

| Key | Mode / context | Action |
|-----|----------------|--------|
| `<leader>P` | normal, Fugitive status buffer | Push to the remote |
| `<leader>p` | normal, Fugitive status buffer | Pull with rebase |
| `<leader>t` | normal, Fugitive status buffer | Open `:Git push -u origin ` prefilled for setting an upstream branch |
| `:Git` / `:G` | command | Open or run Fugitive Git commands |

#### Gitsigns

| Key | Mode / context | Action |
|-----|----------------|--------|
| `]h` / `[h` | normal | Jump to the next / previous changed hunk |
| `<leader>gs` | normal | Stage the hunk under the cursor |
| `<leader>gs` | visual | Stage the selected hunk range |
| `<leader>gr` | normal/visual | Reset the current hunk or selected range |
| `<leader>gS` | normal | Stage all changes in the current buffer |
| `<leader>gR` | normal | Reset changed lines throughout the current buffer; this can discard edits |
| `<leader>gu` | normal | Undo the most recent hunk-staging action from this session |
| `<leader>gp` | normal | Preview the hunk under the cursor |
| `<leader>gbl` | normal | Show full blame for the current line |
| `<leader>gB` | normal | Toggle inline blame for the current line |
| `<leader>gd` | normal | Diff the current file against the Git index |
| `<leader>gD` | normal | Diff the current file against `~` (the previous commit) |
| `ih` | operator-pending/visual | Select a Git hunk as a text object, e.g. `vih` |

Resetting a hunk or buffer changes working-tree lines and can discard edits.

#### Unsaved buffer changes

| Key | Mode | Action |
|-----|------|--------|
| `]u` / `[u` | normal | Jump to the next / previous changed hunk that differs from disk |
| `<leader>up` | normal | Preview the unsaved changed hunk under the cursor |
| `<leader>ur` | normal | Restore the current hunk from the disk snapshot; press `u` to undo |
| `<leader>uv` | normal | Open the full unsaved diff / changed code in a popup |
| `<leader>da` | normal | Copy the diff and send a review request to the current Agentic provider |

A muted `~` in the gutter marks lines that differ from the last read or saved disk contents. Unsaved markers take priority over Gitsigns on the same line. Saving clears the unsaved marker and leaves Git hunk indicators available. The AI review preserves an existing unsent Agentic draft and never applies model edits or saves the buffer.

#### Undo tree

| Key | Mode | Action |
|-----|------|--------|
| `<leader>u` | normal | Toggle the UndoTree for the current buffer |
| `<leader>uo` | normal | Toggle the same UndoTree |

Example: press `Space`, `u` or `Space`, `u`, `o`. Both mappings run `:UndotreeToggle`, which opens the tree when it is closed and closes it when it is open. The current config has no `<leader>ud` mapping.

### Sessions (mini.sessions)

| Key | Mode | Action |
|-----|------|--------|
| `<leader>qs` | normal | Save the active session; prompts for a name on the first save |
| `<leader>ql` | normal | List sessions in a picker and load the selected session |

The first save creates a named session in MiniSessions' global session directory. Later saves update the active session. Session files store the editor layout and open buffers; write modified file contents separately. Agentic widget buffers are omitted from the layout, and visible ACP conversations are saved with the session and restored when it is loaded. Loading a Neovim session closes current Agentic widgets and stops active generations. Provider conversations hidden when the session was saved remain available through `<leader>pq`.

#### Delete and rename sessions

- **Delete:** Run `:lua MiniSessions.select("delete")` and select the session. Deletion happens immediately.
- **Rename the active session:** Run `:lua MiniSessions.write("new-name")` with a new name, then run `:lua MiniSessions.select("delete")` and select the old name.
- **Rename an inactive session:** Rename its file in the directory shown by `:lua print(MiniSessions.config.directory)`, then reopen the `<leader>ql` picker.

### LSP

| Key | Mode / context | Action |
|-----|---------------|--------|
| `gd` | normal | Go to definition |
| `gD` | normal | Go to declaration |
| `gi` | normal | Go to implementation |
| `gt` | normal | Go to type definition |
| `gra` | normal/visual | Open the Neovim LSP code-action menu |
| `gR` | normal | Show references (Telescope) |
| `K` | normal; diagnostic on cursor line | Open the diagnostic popup (diagnostics take priority over hover) |
| `K` | normal; no diagnostic on cursor line | Show LSP hover information |
| `y` | normal; diagnostic popup | Copy popup contents to the clipboard |
| `a` | normal; diagnostic popup, prompt empty, Pi ready | Send diagnostic details and nearby code to Agentic; display the response in chat |
| `a` | normal; diagnostic popup, unsent Agentic draft exists | Preserve the draft and ask you to clear or send it before retrying |
| `a` | normal; diagnostic popup, Pi initializing | Leave the request prefilled for submission when ready |
| `q` / `<Esc>` | normal; diagnostic popup | Close the popup and return to the source buffer |
| `<C-a>` | insert | Trigger Blink completion, including ty auto-import suggestions |
| `<C-h>` | insert | Signature help |
| `<leader>yd` | normal | Copy the current line's diagnostic message(s) with absolute file path and line number |
| `<leader>D` | normal | Show buffer diagnostics |
| `<leader>rn` | normal | Rename symbol |
| `<leader>vca` | normal/visual | Code action |
| `<leader>vct` | normal | Review and apply a variable type annotation from Ty's inlay hints or hover; `.` opens a fresh review at the cursor |
| `<leader>lw` | normal | Toggle Snacks LSP word-reference highlights |
| `<leader>lx` | normal | Toggle inline diagnostic text (off by default); signs and squiggles remain visible |
| `<leader>ll` | normal | Open a Telescope outline picker with all LSP symbols in the current file/module, including classes, methods, and functions |
| `<leader>lL` | normal | Open a Telescope picker for LSP symbols across the workspace/project |
| `<leader>lt` | normal | Open a Telescope picker with Treesitter symbols from the current file |
| `<leader>lm` | normal | Open a current-file LSP picker filtered to methods |
| `<leader>lf` | normal | Open a current-file LSP picker filtered to methods and functions |
| `<leader>lv` | normal | Open a current-file LSP picker filtered to variables |
| `<leader>lc` | normal | Open a current-file LSP picker filtered to classes, interfaces, and methods |

### Diagnostic prompt sent to Pi

| Item | Behavior |
|------|----------|
| Context | Current-line diagnostic metadata and a short surrounding code excerpt; the full buffer is not sent |
| Requested answer | Friendly explanation and minimal suggested fix; do not edit files |
| Web search | Search authoritative sources and include citations when uncertain; state when web search is unavailable |

On a Python assignment, `<leader>vct` opens a picker to review a type annotation from Ty's inlay hints. If Ty provides no inlay edit, the helper offers a type from hover for a simple assignment, such as `schema: StructType = ...`. Press Enter to apply the selected annotation or Escape to cancel. After a successful edit, press `.` at another eligible line to request and review a fresh annotation there.

### Harpoon (disabled)

| Key | Mode | Action |
|-----|------|--------|
| `<leader>a` | normal | Add file to Harpoon |
| `<C-e>` | normal | Toggle Harpoon quick menu |
| `<C-y>` | normal | Jump to Harpoon file 1 |
| `<C-i>` | normal | Jump to Harpoon file 2 |
| `<C-n>` | normal | Jump to Harpoon file 3 |
| `<C-s>` | normal | Jump to Harpoon file 4 |
| `<C-S-P>` | normal | Harpoon previous file |
| `<C-S-N>` | normal | Harpoon next file |

### NvimTree

| Key | Mode | Action |
|-----|------|--------|
| `<leader>xx` | normal | Toggle NvimTree; opening it reveals the current file and updates its root when needed |
| `<leader>eX` | normal | Toggle NvimTree at its current root |
| `<leader>xe` | normal | Choose a root from the nearest PyCharm `.idea/scopes` definitions |
| `<leader>ec` | normal | Collapse the tree |
| `<leader>er` | normal | Refresh the tree |

The fuzzy scope picker reads `.idea/scopes/*.xml` and the matching `.idea/*.iml` module roots. Search by scope name or directory path. Composite scopes list each directory as a separate tree root because NvimTree displays one root at a time. Duplicate roots keep the named project scope (for example, `ANGLOG`) instead of a `PYPROJECT` entry. A unique project root from `PYPROJECT` is labeled with its module name. `PIPELINES` roots appear last. Selecting a root shows the most recently visited file under that root in the editor pane and moves focus to the editor. When no matching file is available, the editor pane stays empty and focus remains in NvimTree. `:NvimTreeScope` opens the same picker.

### Snacks.nvim

`<leader>` is Space. `<D-…>` keys are Neovide shortcuts; `<C-Space>…` keys are forwarded by tmux.

| Key / trigger | Snacks feature | Action / behavior |
|---------------|----------------|-------------------|
| `<leader>lg` | Lazygit | Open Lazygit in Snacks. |
| `<leader>gl` | Lazygit log | Open the Lazygit log view. |
| `<leader>rN` | Rename | Rename the current file. |
| `<leader>dB` | Buffer delete | Close or delete the current buffer with confirmation. |
| `<leader>gbr` | Git branches | Pick a local branch and check it out. |
| `<D-b>` (Neovide) | Git branches | Open the Snacks branch picker, sorted by newest commit first. |
| `<leader>pws` (normal/visual) | Grep word | Search for the word under the cursor or the selected text. |
| `<leader>pk` | Keymaps picker | Search configured keymaps using the Ivy layout. |
| `<leader>D` | Buffer diagnostics | Open buffer diagnostics in a Snacks picker (LSP buffer mapping). |
| `<leader>xe`, `:NvimTreeScope` | PyCharm scope picker | Choose a `.idea/scopes` root and open it in NvimTree. |
| `<leader>th` | Colorschemes | Pick a colorscheme using the Ivy layout. |
| `<leader>vh` | Help | Search Neovim help pages. |
| `<leader>zs` (normal/visual) | Spelling | Pick a spelling suggestion. |
| `<leader>pt`, `<leader>pT` | TODO comments | Browse all TODO comments or the configured keywords `TODO`, `FORGETNOT`, and `FIXME`; requires `todo-comments.nvim`. |
| `<leader>zg`, `<C-g>` (insert), `<D-g>`, `<C-Space>g` | Dictionary | Fuzzy-search `/usr/share/dict/words` and insert the selected word. |
| `<D-s>`, `<C-Space>s` | Snippets | Pick a line from `~/.config/tmux/snippets.txt`, insert it, and copy it to the clipboard. |
| `<D-e>`, `<C-Space>e` | Files | Open the Snacks file picker. |
| `LspAttach`, `<leader>lw` | Words / toggle | Highlight LSP references when the attached server supports document highlighting; toggle the feature with `<leader>lw`. |
| `ii`, `ai`, `[i`, `]i` | Scope | Select the inner/full indent scope or jump to its top/bottom edge. |
| Neovim startup | Dashboard | Show the Snacks dashboard with its header, key hints, and startup section. |
| `vim.notify()` | Notifier | Display Neovim and plugin notifications as Snacks popups. |
| `vim.ui.input()` | Input | Use Snacks’ styled input prompt; `<C-c>` cancels it. |
| `vim.ui.select()` | Picker | Use Snacks’ picker for Neovim selection menus. |
| Large-file buffers | Bigfile | Apply Snacks’ large-file handling to reduce expensive buffer features. |
| File opening | Quickfile | Render files early during startup. |
| File explorer | Snacks explorer (disabled) | The built-in Snacks explorer is off; NvimTree is the configured file explorer. |
| Scrolling | Snacks scroll (disabled) | Smooth-scroll animation is off. |
| Editor gutter | Statuscolumn | Show marks and signs on the left, with fold and Git indicators on the right. |
| Markdown buffers | Images | Snacks image handling is gated to Markdown. Inline, floating, and LaTeX math rendering are disabled; conversions use ImageMagick (`magick`) and configured image directories. Terminal detection is forced to Ghostty with `SNACKS_GHOSTTY`. |
| Picker defaults | Picker | Use the Telescope layout, enable frecency matching, disable cwd bonus, and exclude `.git`, `node_modules`, `dist`, and `build`. Custom pickers also use full-split, Ivy, or select layouts. |

### Trouble

| Key | Mode | Action |
|-----|------|--------|
| `<leader>xw` | normal | Toggle workspace diagnostics |
| `<leader>xd` | normal | Toggle diagnostics for the current buffer |
| `<leader>xq` | normal | Toggle the quickfix list |
| `<leader>xl` | normal | Toggle the location list |
| `<leader>xt` | normal | Show TODO comments in Trouble |

### Telescope

| Key | Mode | Action |
|-----|------|--------|
| `<leader>ff`  | normal    | Fuzzy find files                        |
| `<leader>fu`  | normal    | List staged, unstaged, and untracked files that have uncommitted changes, with Git status and file icons |
| `<leader>fb`  | normal    | Open Telescope buffer picker, most recently used first |
| `<leader>fr`  | normal    | Recent files                            |
| `<leader>pr`  | normal    | Search the 20 most recent existing files |
| `<leader>fs`  | normal    | Live grep (find string)                 |
| `<leader>fc`  | normal | Telescope: search the project for the word under the cursor |
| `<leader>pws` | normal/visual | Snacks: search the whole word under the cursor, or the selected text in Visual mode |
| `<leader>,`   | normal | Fuzzy find in the current buffer |
| `<leader>.`   | normal | Fuzzy search the Neovim README as `Nvim Help` |
| `<leader>pWs` | normal | Telescope: search the whole WORD under the cursor |
| `<leader>ft`  | normal | Find todos |

### FFF live grep

| Key | Mode | Action |
|-----|------|--------|
| `<leader>ps` (`Space` + `p`, `s`) | normal | Open FFF live text search |

It opens fff.nvim’s live text-search picker. Type a query to search file contents; the mapping enables both fuzzy and plain grep modes. Press Enter to open a result, Ctrl-S to open it in a split, Ctrl-V in a vertical split, or Ctrl-T in a new tab. Esc or Ctrl-C closes the picker.

### Terminal

| Key | Mode | Action |
|-----|------|--------|
| `<leader>tt` | normal | Open a 14-line terminal split at the bottom and enter terminal mode |
| `<C-\><C-n>` | terminal | Leave terminal mode so you can navigate Neovim windows |
| `<Esc><Esc>` | terminal | Exit terminal → next tab |
| `<C-Left>` | terminal | Switch to previous tab |
| `<C-Right>` | terminal | Switch to next tab |

### Spell Checking

| Key | Mode | Action |
|-----|------|--------|
| `<leader>zt` | normal | Toggle spell checking |
| `<leader>zn` | normal | Next misspelled word |
| `<leader>zp` | normal | Previous misspelled word |
| `<leader>za` | normal | Add word to spell list |
| `<leader>zs` | normal/visual | Spelling suggestions picker (Snacks) |
| `<leader>zg` | normal | Fuzzy search `/usr/share/dict/words`, insert chosen word at cursor |
| `<C-g>` | insert | Same dictionary search, inserts word at cursor and returns to insert mode (overrides native `<C-g>` prefix commands like `<C-g>u`) |
| `z=` | normal | Native Vim spelling suggestions for word under cursor |

### Quit

| Key | Mode | Action |
|-----|------|--------|
| `<leader>QQ` | normal | Force quit all |
| `<leader>QS` | normal | Save all files and quit |
| `<leader>re` | normal | Restart Neovim |
| `<leader>lr` | normal | Restart LSP |

Use `<leader>QS` to save modified files and quit.

## Surround (mini.surround)

Add, delete, and replace surrounding characters like quotes, brackets, and tags. Keys follow vim-surround (IdeaVim) where mapped, otherwise mini.surround defaults.


### Add

| Key | Mode | Action |
|-----|------|--------|
| `ysiw"` | normal | Surround word under cursor with `"` |
| `ys$"` | normal | Surround from cursor to end of line with `"` |
| `ysap"` | normal | Surround current paragraph with `"` |
| `ys2w"` | normal | Surround next two words with `"` |
| `yss"` | normal | Surround entire current line with `"` |
| `S"` | visual | Surround selection with `"` |
| `saiw"` | normal | Same as `ysiw"` (mini.surround native) |
| `sa"` | visual | Same as `S"` (mini.surround native) |

Notes:
- Use `ysiw"`, or select with `viw` and then press `S"`.
- `S` in visual mode is remapped to surround, replacing Vim's native "change line".

### Delete

| Key | Mode | Action |
|-----|------|--------|
| `ds"` | normal | Delete surrounding `"` |
| `ds{` / `ds}` | normal | Delete surrounding `{}` |
| `ds'` | normal | Delete surrounding `'` |
| `ds(` / `ds)` | normal | Delete surrounding `()` |


### Delete line

| Key | Mode | Action |
|-----|------|--------|
| `d/ID/e`        | normal | delete until ID (including) |
| `d/ID`          | normal | delete until ID (excluding) |


### Replace

| Key | Mode | Action |
|-----|------|--------|
| `ca'"` | normal | Change surrounding `'` to `"` |
| `ca(]` | normal | Change surrounding `()` to `[]` |

Mini.surround uses `ca` for replace, not vim-surround's `cs`.

### Find & Highlight

| Key | Mode | Action |
|-----|------|--------|
| `sf` | normal | Find surrounding to the right |
| `sF` | normal | Find surrounding to the left |
| `sh` | normal | Highlight surrounding |
| `sn` | normal | Update number of lines searched |

## LSP — Detailed Keybinding Reference

> Applies to **Neovim v0.12.6** (`:help lsp`). Neovim provides the built-in
> `gra` code-action mapping when an LSP server attaches. The additional
> buffer-local mappings below are registered by the `LspAttach` autocmd in
> `lua/sethy/plugins/lsp/lspconfig.lua` (augroup `UserLspConfig`).

### Neovim built-in LSP mapping

| Key | Mode | Triggers | Source | Action |
|-----|------|----------|--------|--------|
| `gra` | normal, visual | `vim.lsp.buf.code_action()` | Neovim built-in LSP mapping | Open available code actions |

### Buffer-local maps (set on LspAttach)

Source: `lua/sethy/plugins/lsp/lspconfig.lua`, callback at `lspconfig.lua:12`.
All use `opts = { buffer = ev.buf, silent = true }` (i.e. buffer-local, silent).

| Key | Mode / context | Triggers | Source line | Action |
|-----|---------------|----------|-------------|--------|
| `gR` | normal | `<cmd>Telescope lsp_references<CR>` | `lspconfig.lua:18` | Show LSP references (Telescope picker) |
| `gD` | normal | `vim.lsp.buf.declaration` | `lspconfig.lua:21` | Go to declaration (first definition site) |
| `gd` | normal | `<cmd>Telescope lsp_definitions<CR>` | `lspconfig.lua:24` | Show definitions (Telescope picker) |
| `gi` | normal | `<cmd>Telescope lsp_implementations<CR>` | `lspconfig.lua:27` | Show implementations (Telescope picker) |
| `gt` | normal | `<cmd>Telescope lsp_type_definitions<CR>` | `lspconfig.lua:30` | Show type definitions (Telescope picker) |
| `<leader>vca` | normal, visual | `vim.lsp.buf.code_action()` | `lspconfig.lua:33` | See / apply available code actions |
| `<leader>vct` | normal | `<Plug>(TyInferredType)` | `lspconfig.lua:51` | Review and apply a type annotation from Ty's inlay hints or hover; `.` opens a fresh review at the current cursor |
| `<leader>rn` | normal | `vim.lsp.buf.rename` | `lspconfig.lua:52` | Smart rename symbol (affects all references) |
| `<leader>D` | normal | `require("snacks").picker.diagnostics_buffer()` | `lspconfig.lua:57` | Show all buffer diagnostics (Snacks picker) |
| `K` | normal; diagnostic on cursor line | `require("sethy.core.diagnostic_float").show_line_diagnostics_or_hover()` | `lspconfig.lua` | Open native-style diagnostic popup with copy and Agentic actions; diagnostics take priority over hover |
| `K` | normal; no diagnostic on cursor line | `require("sethy.core.diagnostic_float").show_line_diagnostics_or_hover()` | `lspconfig.lua` | Show LSP hover information |
| `y` | normal; diagnostic popup | Buffer-local copy action | `diagnostic_float.lua` | Copy popup text |
| `a` | normal; diagnostic popup, prompt empty, Pi ready | Buffer-local ask action | `diagnostic_float.lua` | Send diagnostic metadata and surrounding excerpt; display Pi response in Agentic |
| `a` | normal; diagnostic popup, unsent draft exists | Buffer-local ask action | `diagnostic_float.lua` | Preserve draft; ask user to clear or send it before retrying |
| `a` | normal; diagnostic popup, Pi initializing | Buffer-local ask action | `diagnostic_float.lua` | Leave request prefilled for later submission |
| `q` / `<Esc>` | normal; diagnostic popup | Buffer-local close action | `diagnostic_float.lua` | Close popup and return to the source buffer |
| `<C-h>` | **insert** | `vim.lsp.buf.signature_help()` | `lspconfig.lua:68` | Signature help — parameter info for a function call (insert mode) |

### General / global LSP maps

| Key | Mode | Triggers | Source line | Action |
|-----|------|----------|-------------|--------|
| `<leader>fm` | normal | `vim.lsp.buf.format` | `keymaps.lua:45` | Format buffer via attached LSP (conform.nvim fallback otherwise) |
| `<leader>lr` | normal | `vim.cmd("lsp restart")` | `keymaps.lua:89` | Restart the LSP client(s) for the current buffer |
| `<leader>lx` | normal | `vim.diagnostic.config({virtual_text = ...})` | `lspconfig.lua:86` | Toggle diagnostic virtual text on/off (off by default) |

### Outline / symbol pickers (Telescope)

These open Telescope-style picker windows. `<leader>ll` is the current-file outline: it lists LSP symbols from the current document/module, including available classes, methods, and functions. Use `<leader>lc` for classes, interfaces, and methods; use `<leader>lf` for methods and functions. `<leader>lL` searches symbols across the workspace.

| Key | Mode | Triggers | Source line | Action |
|-----|------|----------|-------------|--------|
| `<leader>ll` | normal | `<cmd>Telescope lsp_document_symbols<cr>` | `keymaps.lua:147` | All LSP document symbols in the current file/module |
| `<leader>lL` | normal | `<cmd>Telescope lsp_workspace_symbols<cr>` | `keymaps.lua:148` | LSP symbols across the workspace/project |
| `<leader>lt` | normal | `<cmd>Telescope treesitter<cr>` | `keymaps.lua:149` | Treesitter-defined symbols in the current file |
| `<leader>lm` | normal | `lsp_document_symbols({symbols={"method"}})` | `keymaps.lua:150` | Methods only |
| `<leader>lf` | normal | `lsp_document_symbols({symbols={"method","function"}})` | `keymaps.lua:153` | Methods and functions |
| `<leader>lv` | normal | `lsp_document_symbols({symbols={"variable"}})` | `keymaps.lua:156` | Variables only |
| `<leader>lc` | normal | `lsp_document_symbols({symbols={"class","interface","method"}})` | `keymaps.lua:159` | Classes, interfaces, and methods |

## AI Completion (copilot.lua)

GitHub Copilot integration via `zbirenbaum/copilot.lua`.
M = Option/Alt

| Key | Mode | Action |
|-----|------|--------|
| `<Tab>` | insert | Advance an active snippet; otherwise accept a visible Copilot suggestion |
| `<M-w>` | insert | Accept the next word of a Copilot suggestion |
| `<C-K>` | insert | Next suggestion |
| `<C-U>` | insert | Previous suggestion |
| `<C-x>` | insert | Dismiss the remaining Copilot suggestion |
| `<C-g>` | insert | Toggle auto-trigger on/off |
| `:Copilot auth` | normal | Sign in to GitHub Copilot |
| `:Copilot status` | normal | Check Copilot connection status |
| `:Copilot panel` | normal | Open suggestion panel |

## AI Agent (Agentic.nvim / Pi ACP)

Pi coding-agent chat through the `pi-acp` Agent Client Protocol adapter, configured to launch `/Users/mobe/.local/bin/pi-bolt` via `PI_ACP_PI_COMMAND`.

| Key sequence | Mode / context | Action |
|--------------|----------------|--------|
| `<leader>pp` | normal | Toggle Pi ACP chat (starts a fresh session when none is active) |
| `<leader>pq` | normal | Choose and restore a previous provider session |
| `:lua require("agentic").stop_generation()` | Neovim command line | Stop the current Pi ACP generation or tool execution; keep the session active |
| `<leader>ax` | visual | Add the exact selection and the numbered Markdown payload from `<leader>yy` to Pi chat context, then open the Agentic sidebar |
| `<leader>ak` | visual | Send the exact selection to Pi and ask it to add a concise comment immediately above the selected code |
| `<leader>af` | normal or visual, file buffer | Add the current file to Pi chat context and open the Agentic sidebar |
| `\m` | normal, Agentic widget | Open the model picker for the current Pi ACP session |
| `\s` | normal, Agentic widget | Switch ACP provider |
| `\t` | normal, Agentic widget | Select thought effort level |
| `\o` | normal, Agentic widget | Open options |
| `\l` | normal, Agentic widget | Select a live session |
| `\]` | normal, Agentic widget | Next session |
| `\[` | normal, Agentic widget | Previous session |
| `\D` | normal, Agentic widget | Destroy current session |
| `\p` | normal, Agentic prompt | Paste image from clipboard |

From a file buffer, press `Space`, `a`, `f` to add the whole current file to Pi chat context. Select text in Visual mode and press `Space`, `a`, `x` to add the exact selection with its source path and line/column range, plus the same numbered, whole-line Markdown payload copied by `<leader>yy`. Column values are 1-based Neovim buffer byte columns. Then enter your question and submit with `<C-s>` or Enter. Use `<leader>pq` to choose and restore a previous provider session manually.

The `\` prefix means press backslash, then the following key (for example, `\m`).
In this config, `maplocalleader` is unset, so Agentic's `<localLeader>` mappings use backslash.
These sequences work only with the Agentic widget focused; `\p` is for its prompt buffer.

