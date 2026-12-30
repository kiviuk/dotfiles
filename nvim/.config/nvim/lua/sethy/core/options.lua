vim.opt_global.shortmess:remove("F")
vim.g.netrw_banner = 0

vim.opt.termguicolors = true
vim.opt.nu = true
vim.opt.relativenumber = true

-- indentation
vim.opt.tabstop = 4
vim.opt.softtabstop = 4
vim.opt.shiftwidth = 4
vim.opt.expandtab = true
vim.opt.autoindent = true
vim.opt.smartindent = true
vim.opt.wrap = true

-- backup and undo
vim.opt.swapfile = false
vim.opt.backup = false
vim.opt.backupcopy = "yes"
vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile", "FileType" }, {
    group = vim.api.nvim_create_augroup("sethy_backupcopy", { clear = true }),
    callback = function(args)
        if vim.bo[args.buf].buftype == "" then
            vim.bo[args.buf].backupcopy = "yes"
        end
    end,
})

-- Restore the per-file cursor mark saved by ShaDa when a buffer is reopened.
local last_position_group = vim.api.nvim_create_augroup("sethy_last_file_position", { clear = true })
vim.api.nvim_create_autocmd({ "BufReadPost", "BufWinEnter" }, {
    group = last_position_group,
    callback = function(args)
        local bufnr = args.buf
        local win = vim.fn.bufwinid(bufnr)
        if win == -1 or vim.b[bufnr].sethy_last_position_restored then
            return
        end
        vim.b[bufnr].sethy_last_position_restored = true

        local mark = vim.api.nvim_buf_get_mark(bufnr, '"')
        local line = mark[1]
        if line < 1 or line > vim.api.nvim_buf_line_count(bufnr) then
            return
        end

        local line_text = vim.api.nvim_buf_get_lines(bufnr, line - 1, line, false)[1] or ""
        local col = math.min(mark[2], #line_text)
        vim.api.nvim_win_set_cursor(win, { line, col })
    end,
})

vim.opt.undodir = vim.fn.stdpath("data") .. "/undodir"
vim.fn.mkdir(vim.o.undodir, "p")
vim.opt.undofile = true

-- search
vim.opt.ignorecase = true
vim.opt.smartcase = true
vim.opt.inccommand = "split"

-- Publish the full current filename as the terminal title (Ghostty via tmux).
vim.opt.title = true
vim.opt.titlelen = 0
vim.opt.titlestring = "%F"

-- UI
vim.opt.scrolloff = 8
vim.opt.signcolumn = "yes"
vim.o.laststatus = 3

-- Expose Mason binaries without eagerly loading mason.nvim on startup.
local mason_bin = vim.fs.joinpath(vim.fn.stdpath("data"), "mason", "bin")
if not (vim.env.PATH or ""):find(mason_bin, 1, true) then
    vim.env.PATH = mason_bin .. ":" .. (vim.env.PATH or "")
end

vim.filetype.add({
    filename = {
        [".aliases"] = "zsh",
        [".zalias"] = "zsh",
        [".zaliases"] = "zsh",
        [".zsh_aliases"] = "zsh",
        ["aliases"] = "zsh",
    },
})

-- folding
vim.o.foldenable = true
vim.o.foldmethod = "manual"
vim.o.foldlevel = 99
vim.o.foldlevelstart = 99
vim.o.foldcolumn = "0"

-- window splits
vim.opt.splitright = true
vim.opt.splitbelow = true

-- misc
vim.opt.guicursor = "n-v-c:block,i-ci-ve:ver25,r-cr:hor20"

-- Keep Neovide's cursor glide and trailing effect subtle.
if vim.g.neovide then
    vim.g.neovide_cursor_animation_length = 0.06
    vim.g.neovide_cursor_short_animation_length = 0.025
    vim.g.neovide_cursor_trail_size = 0.35
end

vim.opt.isfname:append("@-@")
-- Allow two seconds to finish leader and other mapped key sequences.
vim.opt.timeoutlen = 2000
vim.opt.updatetime = 50
vim.opt.colorcolumn = "0"
vim.opt.clipboard:append("unnamedplus")
vim.opt.mouse = "a"

-- project-local config (.nvim.lua, .nvimrc, .exrc)
vim.opt.exrc = true

-- spelling
vim.opt.spelllang = "en,web2"

-- Hightlight yanking
vim.api.nvim_create_autocmd("TextYankPost", {
    desc = "Highlight when yanking (copying) text",
    callback = function()
        vim.hl.hl_op()
    end,
})
