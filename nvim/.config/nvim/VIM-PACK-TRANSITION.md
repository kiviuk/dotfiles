# Lazy.nvim to `vim.pack` transition record

**Status:** Native-only setup is active through the user's `~/.config/nvim` symlink. The Snacks dashboard error is fixed, and the `s` session action is restored and verified; original `nvim.old` remains untouched.  
**Source configuration:** `/Users/mobe/.config/nvim`  
**Isolated target:** `/Users/mobe/.config/nvim.new`  
**Rollback rule:** Keep the source configuration untouched. Do not switch `~/.config/nvim` to the new copy until it has been reviewed and accepted.

This file is the running record for the migration. Add each meaningful action as it happens, including commands and test results, failures, workarounds, unexpected behavior, and decisions. Keep this record in the isolated target throughout the work.

## Findings before migration

### Runtime and manager

- Neovim reports `NVIM v0.12.6` (Release).
- The source config bootstraps `folke/lazy.nvim` and calls `require("lazy").setup()` from `lua/sethy/lazy.lua`.
- The source lock file, `lazy-lock.json`, contains 52 rows: the Lazy.nvim manager plus 51 plugin repositories.
- Neovim's official [`vim.pack` documentation](https://neovim.io/doc/user/pack/#vim.pack) says it manages Git repositories, accepts branches/tags/commit hashes (or semantic-version ranges), and maintains its own lockfile. It also documents `PackChanged` for install/update hooks. The documentation currently labels `vim.pack` experimental.
- Checked the actual Neovim 0.12.6 runtime docs/source in `/opt/homebrew/Cellar/neovim/0.12.6/share/nvim/runtime`. This release exposes `vim.pack.add`, `del`, `get`, and `update`; the lockfile path is `stdpath("config") .. "/nvim-pack-lock.json"`, and packages live under `stdpath("data") .. "/site/pack/core/opt"`. `NVIM_APPNAME=nvim.new` resolves the config and data roots to `~/.config/nvim.new` and `~/.local/share/nvim.new`, respectively.
- Version-specific note: Neovim 0.12.6 has no `packlockfile` option and no `:packupdate` / `:packdel` user commands. Use the Lua API and its fixed standard lockfile path. This is based on the installed 0.12.6 runtime, rather than assuming options or commands found in documentation for a newer development build.
- Lazy's `lazy-lock.json` format is not the native `vim.pack` lockfile. Preserve the locked revisions deliberately during seeding; do not allow the first new install to silently advance plugins to current branch heads.

### Compatibility audit of the source lock

A read-only script compared every package directory in `~/.local/share/nvim/lazy` with `lazy-lock.json` and read each Git remote and `HEAD`:

- 46 locked repositories were present on disk, including `lazy.nvim`; each present repository's `HEAD` matched its locked commit.
- Six lock entries had no directory on disk. They are the disabled color schemes in `lua/sethy/plugins/colorscheme.lua`: Catppuccin, TokyoNight, Gruvbox, Kanagawa, Monokai Pro, and Rose Pine.
- The present repositories had Git remotes, all on GitHub. No archive-only or local-directory plugin source was found in the inspected plugin specs.
- No installed plugin version was identified as incompatible with `vim.pack`'s Git source/ref model. This checks package-manager compatibility, not whether every plugin's current runtime API remains healthy.
- Additional plugin declarations outside the lock file are documented in the README. The active Lazy setup does not import their spec modules, except LazyGit, which is explicitly disabled. They should not be activated as an accidental side effect of this migration.

### Behaviors that need an explicit plan

- Recreate relevant Lazy load triggers (`event`, `ft`, `cmd`, `keys`) and dependency/load order, or consciously choose eager loading for a plugin.
- Preserve the exact locked revisions in the initial native lockfile before choosing update behavior.
- Translate Blink's Lazy version selector `v1.*` into a `vim.version.range()` constraint.
- Retain the explicit `main` branch for nvim-treesitter and `master` for Telescope.
- Recreate build actions with `PackChanged`: nvim-treesitter runs `:TSUpdate`; telescope-fzf-native runs `make`; FFF calls `require("fff.download").download_or_build_binary()`.
- Keep existing plugin setup/configuration and user keymaps unchanged unless a concrete incompatibility requires an edit.

## Research references

- Official Neovim package and `vim.pack` docs: https://neovim.io/doc/user/pack/
- Migration experience (secondary source): https://jsongo.dev/blog/migrating-from-lazy-nvim-to-vim-pack-in-neovim-0-12
- Migration experience (secondary source): https://fredrikaverpil.github.io/blog/2026/04/15/from-lazy.nvim-to-vim.pack/

The official docs are the reference for API behavior. The articles are design examples, not requirements for this config.

## Planned sequence

1. Keep the source config unchanged and use `nvim.new` as an isolated copy.
2. Maintain the full plugin inventory in `README.md`; distinguish locked, installed, disabled, and untracked declarations.
3. Implement `vim.pack` only under `nvim.new`. Use an independent Neovim app name (`NVIM_APPNAME=nvim.new`) while testing so configuration, package, and cache paths do not overlap with the original.
4. Keep `nvim-pack-lock.json` as the only package lock and declare package sources plus branch/range constraints in the native manifest. Preserve the audited source revisions; do not update plugins as part of the manager change.
5. Express plugin configuration as direct setup modules and build actions as `PackChanged` handlers. Load eagerly for this first native baseline; do not maintain a Lazy-spec compatibility layer.
6. Run isolated startup and feature/health checks; record exact commands, outputs, and any failures here.
7. Stop before replacing or moving the original config. Switching the active config requires a separate explicit decision after review.

## Chronological work log

### 2026-11-18 — baseline audit and isolated scaffold

- Ran `nvim --version`; result: Neovim `0.12.6`, Release.
- Checked the source Git status. The working tree was clean. The first status showed `main...origin/main [ahead 1]`; a later status showed `main...origin/main` without an ahead count. This changed between observations and is recorded as unexplained; neither output showed uncommitted changes. No Git operation was performed by this migration on the source repo.
- Read the official `vim.pack` documentation and migration reports linked above, then checked the installed 0.12.6 runtime documentation and implementation for version-specific details.
- A probe of `vim.o.packlockfile` returned `E5108: Unknown option 'packlockfile'`. This option is absent in the installed 0.12.6 build; reading `runtime/lua/vim/pack.lua` confirmed the fixed lock path instead. A separate headless probe confirmed `vim.pack` has `add`, `del`, `get`, and `update`; `:packupdate` and `:packdel` do not exist in this release. These were API-discovery checks; no config was loaded or changed.
- Counted and audited `lazy-lock.json` and current plugin Git checkouts as described above. No commit mismatch was found among installed lock entries.
- Confirmed `/Users/mobe/.config/nvim.new` did not exist before scaffolding.
- Copied the source config into the sibling target with `rsync -a --exclude='.git/' --exclude='.ruff_cache/'`. The source's Git metadata and Python cache were deliberately excluded; functional config files were copied.
- Added the pre-migration plugin inventory to `README.md` and created this transition record before changing package-manager code.
- Audited the docs/scaffold: the README contains 52 locked package rows plus 16 repositories declared outside the lockfile. A recursive diff excluding Git/cache and the two documentation files found no other differences between source and copy. A first `rg` probe used a pattern that missed the Lua spelling of `require("lazy").setup()` and returned exit code 1; the corrected search found that call in the copied `lua/sethy/lazy.lua` and found no `vim.pack` call. This was a search-pattern miss, not a config/test failure.
- **Tests:** only the Neovim version command and read-only filesystem/Git/documentation checks above. No config startup or plugin tests have been run yet.
- **Changes to the existing config:** none. The copy in `nvim.new` currently still contains the original Lazy.nvim setup; migration implementation has not started.

### 2026-11-18 — implementation design before first code edit

- Chose a small compatibility bridge for the first working copy: collect only the plugin specs already imported by the active Lazy setup, include their declared dependencies, skip `enabled = false`, and preserve existing config callbacks/options. Do not activate plugin specs that the current setup does not import.
- Seed the new native lock from the copied `lazy-lock.json` commit hashes on the first `nvim.new` startup. Once `nvim-pack-lock.json` exists, use the baseline branch or explicit Lazy version constraint so future updates can follow the same branch/range. This avoids upgrading plugins during the manager change.
- Use the installed 0.12.6 Lua API (`vim.pack.add`) and its `PackChanged` event for builds. Do not rely on a `packlockfile` option or `:packupdate`/`:packdel` commands; those are absent in this installed build.
- For the first baseline, load the selected packages eagerly. Rebuilding Lazy's event/filetype/command/key-trigger system is deferred; test startup and key behavior, and document the performance tradeoff. This isolates package-manager migration from a custom lazy-loader project.
- Keep all implementation edits inside `/Users/mobe/.config/nvim.new`; update this log after each edit/test phase.

### 2026-11-18 — first isolated implementation edit

- Updated `README.md` to state the initial eager-load strategy and native lockfile path.
- Added `lua/sethy/vimpack.lua`. It reads only spec modules imported by the active Lazy setup, resolves their Git dependencies, skips disabled specs, seeds exact revisions from the copied Lazy lock when the native lock is absent, then follows explicit branches/ranges on later starts. It keeps existing `config` callbacks/`opts`, installs explicit RHS key specs, and registers `PackChanged` handlers for declared build steps.
- Changed `init.lua` to call `require("sethy.vimpack").setup()` before loading the current theme.
- Removed the copied `lua/sethy/lazy.lua` so this target no longer bootstraps or calls Lazy.nvim. Kept `lazy-lock.json` unchanged as baseline metadata: it supplies exact first-install commits and branch/version constraints on later starts. The actual vim.pack state is in `nvim-pack-lock.json`.
- No files under `/Users/mobe/.config/nvim` were edited. Runtime and syntax checks are next; no startup/install test has run yet.

### 2026-11-18 — first isolated startup and Lazy API cleanup

- Ran `NVIM_APPNAME=nvim.new nvim --headless -c 'qa!'`. `vim.pack` installed 45 plugins into the separate `~/.local/share/nvim.new/site/pack/core/opt` directory and generated `nvim-pack-lock.json`. The command returned exit code 0, but Neovim printed an `E5113` during `init.lua`: `lua/sethy/plugins/lualine.lua` required `lazy.status`, which is unavailable after removing Lazy.nvim. Treat this startup as **failed** despite the process exit code.
- Build/install observations: nvim-treesitter reported all parsers up to date; FFF reported a successful binary download; LuaSnip fetched its `jsregexp` submodules. telescope-fzf-native's `make` hook produced no error. All 45 package checkouts were created.
- Compared the new native lock to the old Lazy lock and inspected package Git `HEAD`s: 45 native-lock entries, 45 directories, no missing entries, and zero revision mismatches. The new native lock therefore seeded the exact active Lazy revisions.
- Found a second Lazy-specific runtime call with a broad search: `lua/sethy/core/agentic_sessions.lua` called `require("lazy").load()` during session restoration. Replaced that call in the new copy with `vim.cmd.packadd("agentic.nvim")`; this keeps session restoration able to load the package without Lazy.
- Removed the `lazy.status` require and update-count component from the new copy's `lua/sethy/plugins/lualine.lua`. The original config has Lazy's update checker disabled; vim.pack 0.12.6 has no equivalent background checker/status provider configured.
- Re-ran `NVIM_APPNAME=nvim.new nvim --headless -c 'qa!'`. It again returned exit code 0 but printed `E5113`: Lazy had inferred the setup module for `nvim-ts-context-commentstring`; the native adapter's first guess (`nvim-ts-context-commentstring`) was wrong. The correct module is `ts_context_commentstring`. Added that explicit module mapping in `lua/sethy/vimpack.lua`; another startup check is pending.
- The second headless run also emitted nvim-treesitter parser download messages for the configured language set. This eager startup path is doing parser work; inspect completion and startup behavior during later verification.
- A broad-reference `rg` check initially failed due to shell quote syntax (exit 2); the corrected query found Lazy-only calls in Lualine and Agentic session restore, both now removed. A corrected follow-up query found no remaining `require("lazy")` or `lazy.status` references under `lua/`.
- No files under the original `/Users/mobe/.config/nvim` were edited. A clean startup rerun is required after these fixes.
- Checked Lua syntax for `vimpack.lua`, `init.lua`, the updated Lualine module, and Agentic session module: passed.
- Tested `vim.version.range("1.*")` in Neovim 0.12.6: accepted and normalized to `1.0.0 - 2.0.0`, matching the old Blink `v1.*` constraint.
- Re-ran the isolated startup after adding the module override. It printed no startup errors or warnings; the process returned 0. The output shows parser downloads beginning, and immediate `qa!` stops them before binaries appear, so a separate wait-based parser test is still needed.
- Rechecked the native lock and package directories after startup: 45 entries, all present, no commit mismatch against the original Lazy lock. The new lock now records `main`/`master` branches and Blink's translated range while keeping all `rev` values unchanged.
- Confirmed no `require("lazy")` or `lazy.status` references remain in the copied `lua/` tree.

### 2026-11-18 — isolated validation

- Added `:VimPackUpdate` in `lua/sethy/vimpack.lua`, because this Neovim 0.12.6 build has the Lua `vim.pack.update()` API but no built-in update command. It delegates to `vim.pack.update()` and leaves its review/confirmation flow intact.
- The first parser smoke check waited for 24 `.so` files and returned early while `tlaplus.so` was still compiling. This was an insufficient test condition, not a Treesitter failure. Replaced it with a check for every configured language. Result: all 25 expected parser binaries, including `tlaplus.so`, installed.
- Final headless feature smoke check with `NVIM_APPNAME=nvim.new`: 45 plugins active; `:Telescope`, `:Mason`, `:UndotreeToggle`, `:Oil`, and `:VimPackUpdate` all exist; the FFF `Open file picker` keymap exists; selected theme is `tokyodark`. No startup errors appeared.
- `:checkhealth vim.pack` passed. It reports Git 2.56.1, the lockfile at `/Users/mobe/.config/nvim.new/nvim-pack-lock.json`, and plugin storage at `/Users/mobe/.local/share/nvim.new/site/pack/core/opt`.
- Confirmed the telescope-fzf-native build artifact at `build/libfzf.so`; FFF had reported successful binary download on first install. Unusual output: FFF labelled its download target `0.11.1-nightly.1b9c211` although the installed Neovim reports `0.12.6`; the download succeeded, but FFF behavior has not been interactively exercised.
- `--startuptime` reported about 302 ms for the isolated config after installs were complete. This has not been compared with the source config.
- Final revision audit: 45 native-lock entries, 45 plugin directories, no missing entries, and all 45 revisions exactly match `lazy-lock.json`. `vim.pack` health passed and no runtime `require("lazy")` / `lazy.status` references remain under `lua/`.
- Final tree comparison shows only intended differences in the new copy: `init.lua`, the replacement `lua/sethy/vimpack.lua`, the removed `lua/sethy/lazy.lua`, the two Lazy-specific call-site edits (`lualine.lua`, `core/agentic_sessions.lua`), and the native lockfile. Documentation and the copied baseline lock are also present. The original source Git status remains clean; no source files were changed.
- **Not tested:** interactive UI sessions and manual use of all plugin features; the update command's interactive confirmation buffer was not opened. No active-config switch has been made.

### 2026-11-18 — remove the compatibility bridge (requested)

- Review identified two remaining compatibility artifacts: `lua/sethy/vimpack.lua` dynamically imports Lazy-shaped spec tables, and `lazy-lock.json` is still read for version metadata. The plugin modules also retain Lazy spec wrappers even though Lazy itself is no longer installed.
- User requested a fully Lazy-free implementation. The next edits will replace the adapter with a static native `vim.pack` manifest, convert active plugin modules to plain setup functions, remove unused copied Lazy spec modules and `lazy-lock.json`, and use the native lockfile as the version source. Preserve existing native lock revisions and keep the original config untouched.
- This is a new cleanup phase; headless/health checks must be rerun after it. Historical references to Lazy in this transition record and the source plugin inventory remain as migration history.
- Replaced `vimpack.lua` with a static native manifest of 45 Git sources, branches, and Blink's native semantic-version range. It no longer imports plugin metadata or reads a Lazy lockfile. Native `nvim-pack-lock.json` remains the revision lock; the same three `PackChanged` build steps and `:VimPackUpdate` command are retained. The direct `which-key` setup runs after the other setup modules so it sees their keymaps.
- Converted the direct setup modules for Blink, comments, formatting, linting, Git, mini-jump/session setup, nvim-tree, nvim-ufo, Oil, Snacks, Telescope, Treesitter, Treesitter text objects, LSP, Mason, Lualine, FFF, and Solarized to plain setup functions. Added a direct `which-key` setup module. At this checkpoint, several modules and final tests remained; their completion is recorded below.
- Repeated the Lua parse check with `nvim --headless -u NONE` after the latest edits; all 22 non-agent rewritten files parsed successfully. A separate parse check passed for `vimpack.lua` after moving which-key setup to the end of the sequence. Full startup is deferred until the remaining modules are converted.
- The first static-manifest audit script failed because its regex returned five capture groups while the loop unpacked three; this was a checker error. After correcting the unpacking, it confirmed all 45 native manifest entries exactly match the native lock's sources and branch/range constraints, with no missing, extra, or mismatched entries.
- The first focused `rg` check of `vimpack.lua` failed from mismatched shell quotes (exit 2); no files were changed. The corrected search found no Lazy imports, lockfile reads, or top-level Lazy-spec fields in the native manager.
- Removed the copied `lazy-lock.json` and inactive Lazy-shaped plugin files that are not part of the active setup; their source inventory is preserved in the README. Removed Agentic session restore's temporary `packadd` call because the native setup now loads packages eagerly. A filesystem check confirmed the legacy lockfile, `lua/sethy/lazy.lua`, and `lazy.nvim` package directory are absent.
- Rechecked the native lock against the untouched source lock and installed Git checkouts: 45 entries, 45 directories, no missing plugins or revision mismatches. The original source Git status remains clean (`main...origin/main`).
- Converted the remaining plugin modules (Agentic, colorful-winsep, Copilot, darkmodern, mini.surround, render-markdown, tokyodark, Trouble, and zen-mode) to direct setup functions. Audited the plugin directory: all 29 Lua setup modules are referenced exactly once by the native setup list, and no copied inactive spec modules remain.
- Searched the Lua config for Lazy.nvim imports, lockfile reads, bootstrap source, and Lazy spec fields; none were found. Matches for `enabled` are plugin options, and the `priority` match is an unrelated core feature. No files or paths named Lazy remain in the copied config or plugin data.
- Parsed all 43 Lua files under `lua/` with `nvim --headless -u NONE`; all passed.

### 2026-11-18 — native-only validation complete

- Final isolated smoke command: `NVIM_APPNAME=nvim.new nvim --headless` with assertions for plugin state, commands, FFF mapping, and theme. Result: exit 0; `plugins: 45 active: 45 commands/keymap/theme: OK`; no startup errors or warnings.
- Final health command: `NVIM_APPNAME=nvim.new nvim --headless -c 'checkhealth vim.pack' -c 'qa!'`. Result: exit 0; health checks completed.
- Final manifest/lock/revision audit: 45 native specs, 45 lock entries, 45 installed directories; every source and branch/range matches the native lock, and all 45 installed `HEAD`s match the original source lock commits. No missing plugins or mismatches.
- All 25 Treesitter parser binaries are installed, including `tlaplus.so`; telescope-fzf-native has `build/libfzf.so`, and FFF is installed.
- Parsed all 43 Lua files under `lua/` successfully. The native setup asserts every setup module returns a function, and the headless startup passed that assertion.
- Three post-cleanup `--startuptime` samples ended at about 462, 522, and 612 ms. This varies from run to run; an earlier 302 ms sample was from before this cleanup and is not directly comparable.
- Removed the stale Lazy.nvim update-count comment from Lualine. A final Lua scan found no Lazy.nvim imports, Lazy spec schema, `lazy-lock.json` runtime reference, or bootstrap. `lazy-lock.json`, `lua/sethy/lazy.lua`, inactive spec files, and the `lazy.nvim` package directory are absent from the new config. Remaining “lazy” names in plugin code are unrelated features/APIs: Snacks LazyGit, FFF `lazy_sync`, and LuaSnip `lazy_load`.
- The original source tree remains clean (`main...origin/main`). Interactive plugin use and the `:VimPackUpdate` confirmation UI were not tested. No active-config switch has been made.

### 2026-11-19 — Snacks dashboard UIEnter failure after symlink activation

- User renamed the original config to `~/.config/nvim.old`, linked `~/.config/nvim` to `nvim.new`, and launched Neovim. The launch used the default `nvim` app name and package data path `~/.local/share/nvim`, separate from the earlier isolated-test data at `~/.local/share/nvim.new`; downloading the plugins and Blink's pre-built binary for this new data path is expected on first launch and is separate from the dashboard exception.
- The UIEnter traceback points to Snacks' built-in dashboard `startup` section, whose implementation calls `require("lazy.stats").stats()`. This is a Lazy.nvim dependency inside Snacks' optional startup section, not in the native manager.
- Removed `{ section = "startup" }` from the Snacks dashboard section list in `lua/sethy/plugins/snacks.lua`; retained the header and key sections. Did not edit the installed Snacks source or `nvim.old`.
- The first search command for the dependency failed because of shell quoting (exit 2); a corrected search located the `require("lazy.stats")` call at the reported Snacks dashboard line.
- Validated with `NVIM_APPNAME` unset, so Neovim followed `~/.config/nvim -> nvim.new` and used the newly populated default `~/.local/share/nvim` data path. Headless startup had 45 active packages, and the effective dashboard sections were only `header` and `keys`.
- Explicitly rendered the configured dashboard with `require("snacks.dashboard").open({ buf = 0, win = 0 })` under the symlink-based config. Result: exit 0 and “Snacks dashboard rendered without Lazy stats.” A manually triggered `UIEnter` autocmd also exited without errors. `:checkhealth vim.pack` under the default symlink path completed with exit 0.
- The missing session entry had a separate Lazy dependency: Snacks' `session` section calls `M.have_plugin`, which only checks Lazy's registry. Replaced its default preset with explicit native key entries; `s` now runs `:lua require('mini.sessions').read()`, which restores the local session or most recently written global session. Removed the Lazy-only `L` key.
- Verified the effective dashboard preset contains the direct `s` action and no `L` key. Rendered the dashboard under the default symlink path, confirmed the visible “Restore Session” entry and its buffer-local `s` mapping, and triggered `UIEnter`; all passed with exit 0.

### Next step

Launch the default `nvim` app to use the restored `s` action. The existing active symlink points to `/Users/mobe/.config/nvim.new`; no changes were made to `/Users/mobe/.config/nvim.old`.
