local set = vim.opt_local

set.textwidth = 80   -- move text to new line at 80 characters
set.spell = true     -- Enable spell checking
set.linebreak = true
set.formatoptions:append("t")
set.smartindent = false

-- Toggle Line Numbers (Visual Selection)
function ToggleNumberVisualSelection()
    local start_line = vim.fn.line("'<")
    local end_line = vim.fn.line("'>")
    local lines = vim.fn.getline(start_line, end_line)

    -- Check if any line for numbering
    local has_numbers = false
    for i = 1, #lines do
        if lines[i]:match("^%s*%d+%.%s") then
            has_numbers = true
            break
        end
    end

    if has_numbers then
        -- remove numbers, preserving indentation for nested lists
        for i = 1, #lines do
            lines[i] = lines[i]:gsub("^(%s*)%d+%.%s*", "%1")
        end
        print("✓ Numbers removed")
    else
        -- add numbers while preserving indentation for nested lists
        for i = 1, #lines do
            lines[i] = lines[i]:gsub("^(%s*)(.*)$", "%1" .. i .. ". %2")
        end
        print("✓ Numbers added")
    end

    vim.fn.setline(start_line, lines)
end

-- Toggle Line Numbers for Current Line (Normal Mode)
function ToggleNumberCurrentLine()
    local line_num = vim.fn.line(".")
    local line = vim.fn.getline(line_num)

    if line:match("^%s*%d+%.%s") then
        -- Remove number, preserving indentation for nested lists
        line = line:gsub("^(%s*)%d+%.%s*", "%1")
        print("✓ Number removed")
    else
        -- Add number while preserving indentation for nested lists
        line = line:gsub("^(%s*)(.*)$", "%1" .. "1. %2")
        print("✓ Number added")
    end

    vim.fn.setline(line_num, line)
end

-- Toggle Bullet Points for (Visual Selection)
function ToggleBulletVisualSelection()
    local start_line = vim.fn.line("'<")
    local end_line = vim.fn.line("'>")
    local lines = vim.fn.getline(start_line, end_line)

    -- Check if any line has bullets
    local has_bullets = false
    for i = 1, #lines do
        if lines[i]:match("^%s*[%-%*%+]%s") then
            has_bullets = true
            break
        end
    end

    if has_bullets then
        -- Remove bullets
        for i = 1, #lines do
            lines[i] = lines[i]:gsub("^(%s*)[%-%*%+]%s*", "%1")
        end
        print("✓ Bullets removed")
    else
        -- Add bullets
        for i = 1, #lines do
            -- Only add bullet if line isn't already a bullet or checkbox
            if not lines[i]:match("^%s*[%-%*%+]%s") and not lines[i]:match("^%s*%d+%.%s") then
                lines[i] = "- " .. lines[i]
            end
        end
        print("✓ Bullets added")
    end

    vim.fn.setline(start_line, lines)
end

-- Toggle Bullet Points for Current Line (Normal Mode)
function ToggleBulletCurrentLine()
    local line_num = vim.fn.line(".")
    local line = vim.fn.getline(line_num)

    if line:match("^%s*[%-%*%+]%s") then
        -- Remove bullet
        line = line:gsub("^(%s*)[%-%*%+]%s*", "%1")
        print("✓ Bullet removed")
    else
        -- Add bullet
        if not line:match("^%s*%d+%.%s") then
            line = "- " .. line
            print("✓ Bullet added")
        end
    end

    vim.fn.setline(line_num, line)
end

-- Toggle Checkboxes for (Visual Selection)
function ToggleCheckboxVisualSelection()
    local start_line = vim.fn.line("'<")
    local end_line = vim.fn.line("'>")
    local lines = vim.fn.getline(start_line, end_line)

    -- Check if any line has checkboxes
    local has_checkboxes = false
    for i = 1, #lines do
        if lines[i]:match("^%s*%-%s*%[.%]%s") then
            has_checkboxes = true
            break
        end
    end

    if has_checkboxes then
        -- Remove checkboxes (convert back to bullets)
        for i = 1, #lines do
            lines[i] = lines[i]:gsub("^(%s*%-)%s*%[.%]%s*", "%1 ")
        end
        print("✓ Checkboxes removed")
    else
        -- Add checkboxes
        for i = 1, #lines do
            if lines[i]:match("^%s*%-%s") then
                -- Convert existing bullet to checkbox
                lines[i] = lines[i]:gsub("^(%s*%-)%s*", "%1 [ ] ")
            elseif not lines[i]:match("^%s*$") then
                -- Add checkbox with bullet to non-empty lines
                lines[i] = "- [ ] " .. lines[i]
            end
        end
        print("✓ Checkboxes added")
    end

    vim.fn.setline(start_line, lines)
end

-- Toggle Checkboxes for Current Line (Normal Mode)
function ToggleCheckboxCurrentLine()
    local line_num = vim.fn.line(".")
    local line = vim.fn.getline(line_num)

    if line:match("^%s*%-%s*%[.%]%s") then
        -- Remove checkbox (convert back to bullet)
        line = line:gsub("^(%s*%-)%s*%[.%]%s*", "%1 ")
        print("✓ Checkbox removed")
    else
        -- Add checkbox
        if line:match("^%s*%-%s") then
            -- Convert existing bullet to checkbox
            line = line:gsub("^(%s*%-)%s*", "%1 [ ] ")
        elseif not line:match("^%s*$") then
            -- Add checkbox with bullet to non-empty line
            line = "- [ ] " .. line
        end
        print("✓ Checkbox added")
    end

    vim.fn.setline(line_num, line)
end

-- Toggle Task State for (Visual Selection)
function ToggleTaskStateVisualSelection()
    local start_line = vim.fn.line("'<")
    local end_line = vim.fn.line("'>")
    local lines = vim.fn.getline(start_line, end_line)
    local changed = 0

    for i = 1, #lines do
        if lines[i]:match("^%s*%-%s*%[ %]") then
            -- Mark as done
            lines[i] = lines[i]:gsub("(%[) (])", "%1x%2")
            changed = changed + 1
        elseif lines[i]:match("^%s*%-%s*%[x%]") or lines[i]:match("^%s*%-%s*%[X%]") then
            -- Mark as undone
            lines[i] = lines[i]:gsub("(%[)[xX](])", "%1 %2")
            changed = changed + 1
        end
    end

    if changed > 0 then
        vim.fn.setline(start_line, lines)
        print("✓ " .. changed .. " tasks toggled")
    else
        print("○ No checkboxes found to toggle")
    end
end

-- Toggle Task State for Current Line (Normal Mode)
function ToggleTaskStateCurrentLine()
    local line_num = vim.fn.line(".")
    local line = vim.fn.getline(line_num)

    if line:match("^%s*%-%s*%[ %]") then
        -- Mark as done
        line = line:gsub("(%[) (])", "%1x%2")
        print("✓ Task completed")
    elseif line:match("^%s*%-%s*%[x%]") or line:match("^%s*%-%s*%[X%]") then
        -- Mark as undone
        line = line:gsub("(%[)[xX](])", "%1 %2")
        print("○ Task reopened")
    else
        print("○ No checkbox found to toggle")
    end

    vim.fn.setline(line_num, line)
end

-- Smart List Toggle for (Visual Selection)
function SmartListToggleVisualSelection()
    local start_line = vim.fn.line("'<")
    local end_line = vim.fn.line("'>")
    local lines = vim.fn.getline(start_line, end_line)

    -- Determine current state
    local has_numbers = false
    local has_checkboxes = false
    local has_bullets = false

    for i = 1, #lines do
        if lines[i]:match("^%s*%d+%.%s") then
            has_numbers = true
        elseif lines[i]:match("^%s*%-%s*%[.%]%s") then
            has_checkboxes = true
        elseif lines[i]:match("^%s*[%-%*%+]%s") then
            has_bullets = true
        end
    end

    if has_numbers then
        -- Remove all formatting
        for i = 1, #lines do
            lines[i] = lines[i]:gsub("^(%s*)%d+%.%s*", "%1")
        end
        print("✓ All formatting removed")
    elseif has_checkboxes then
        -- Convert to numbers while preserving indentation
        for i = 1, #lines do
            lines[i] = lines[i]:gsub("^(%s*)%-%s*%[.%]%s*", "%1")
            if not lines[i]:match("^%s*$") then
                lines[i] = lines[i]:gsub("^(%s*)(.*)$", "%1" .. i .. ". %2")
            end
        end
        print("✓ Converted to numbered list")
    elseif has_bullets then
        -- Convert to checkboxes
        for i = 1, #lines do
            lines[i] = lines[i]:gsub("^(%s*)[%-%*%+]%s*", "%1- [ ] ")
        end
        print("✓ Converted to checkboxes")
    else
        -- Add bullets
        for i = 1, #lines do
            if not lines[i]:match("^%s*$") then
                lines[i] = "- " .. lines[i]
            end
        end
        print("✓ Added bullets")
    end

    vim.fn.setline(start_line, lines)
end

-- Smart List Toggle for Current Line (Normal Mode)
function SmartListToggleCurrentLine()
    local line_num = vim.fn.line(".")
    local line = vim.fn.getline(line_num)

    if line:match("^%s*%d+%.%s") then
        -- Remove all formatting
        line = line:gsub("^(%s*)%d+%.%s*", "%1")
        print("✓ All formatting removed")
    elseif line:match("^%s*%-%s*%[.%]%s") then
        -- Convert to number while preserving indentation
        line = line:gsub("^(%s*)%-%s*%[.%]%s*", "%1")
        if not line:match("^%s*$") then
            line = line:gsub("^(%s*)(.*)$", "%1" .. "1. %2")
        end
        print("✓ Converted to numbered list")
    elseif line:match("^%s*[%-%*%+]%s") then
        -- Convert to checkbox
        line = line:gsub("^(%s*)[%-%*%+]%s*", "%1- [ ] ")
        print("✓ Converted to checkbox")
    else
        -- Add bullet
        if not line:match("^%s*$") then
            line = "- " .. line
            print("✓ Added bullet")
        end
    end

    vim.fn.setline(line_num, line)
end

-- Setting commands
vim.api.nvim_buf_create_user_command(0, "ToggleNumberVisual", ToggleNumberVisualSelection, {})
vim.api.nvim_buf_create_user_command(0, "ToggleBulletVisual", ToggleBulletVisualSelection, {})
vim.api.nvim_buf_create_user_command(0, "ToggleCheckboxVisual", ToggleCheckboxVisualSelection, {})
vim.api.nvim_buf_create_user_command(0, "ToggleTaskStateVisual", ToggleTaskStateVisualSelection, {})
vim.api.nvim_buf_create_user_command(0, "SmartListToggleVisual", SmartListToggleVisualSelection, {})

-- Keymaps for Bullet, Checkbox, Number list
-- visual mode keymaps (use commands to preserve selection)
vim.keymap.set("v", "tn", ":<C-u>ToggleNumberVisual<CR>", {
    desc = "Toggle numbers on selected lines",
    buffer = true,
})

vim.keymap.set("v", "tb", ":<C-u>ToggleBulletVisual<CR>", {
    desc = "Toggle bullets on selected lines",
    buffer = true,
})

vim.keymap.set("v", "tc", ":<C-u>ToggleCheckboxVisual<CR>", {
    desc = "Toggle checkboxes on selected lines",
    buffer = true,
})

vim.keymap.set("v", "tt", ":<C-u>ToggleTaskStateVisual<CR>", {
    desc = "Toggle task state on selected lines",
    buffer = true,
})

vim.keymap.set("v", "tl", ":<C-u>SmartListToggleVisual<CR>", {
    desc = "Smart list toggle on selected lines",
    buffer = true,
})

-- normal mode keymaps (call functions directly)
vim.keymap.set("n", "tn", ToggleNumberCurrentLine, {
    desc = "Toggle numbers on current line",
    buffer = true,
})

vim.keymap.set("n", "tb", ToggleBulletCurrentLine, {
    desc = "Toggle bullets on current line",
    buffer = true,
})

vim.keymap.set("n", "tc", ToggleCheckboxCurrentLine, {
    desc = "Toggle checkboxes on current line",
    buffer = true,
})

vim.keymap.set("n", "tt", ToggleTaskStateCurrentLine, {
    desc = "Toggle task state on current line",
    buffer = true,
})

vim.keymap.set("n", "tl", SmartListToggleCurrentLine, {
    desc = "Smart list toggle on current line",
    buffer = true,
})

-- Task management keymaps (buffer-local)
local opts = { buffer = 0, silent = true }

-- Status message
local function safe_markdown_cmd(cmd, success_msg)
    return function()
        local buffer = vim.api.nvim_get_current_buf()
        local changedtick = vim.api.nvim_buf_get_changedtick(buffer)
        local ok, err = pcall(vim.cmd, cmd)

        if ok then
            print("✓ " .. success_msg)
        else
            print("✗ Failed: " .. err)
            -- Roll back only if this command changed the buffer.
            if vim.api.nvim_buf_is_valid(buffer)
                and vim.api.nvim_buf_get_changedtick(buffer) ~= changedtick then
                pcall(vim.api.nvim_buf_call, buffer, function()
                    vim.cmd("undo")
                end)
            end
        end
    end
end

vim.keymap.set("n", "<leader>tc",
    safe_markdown_cmd("g/- \\[ ]/s/\\[ ]/[x]/", "Marked all tasks as done"),
    vim.tbl_extend("force", opts, { desc = "Mark all tasks done" }))

vim.keymap.set("n", "<leader>tu",
    safe_markdown_cmd("g/- \\[x]/s/\\[x]/[ ]/", "Marked all tasks as undone"),
    vim.tbl_extend("force", opts, { desc = "Mark all tasks undone" }))

-- Toggle headings 
local function toggle_heading(level)
    local line = vim.api.nvim_get_current_line()
    local cursor_pos = vim.api.nvim_win_get_cursor(0)

    -- Remove any existing heading prefix and track the cursor within the content.
    local old_prefix = line:match("^#+%s*") or ""
    local content = line:sub(#old_prefix + 1)
    local content_column = math.max(0, cursor_pos[2] - #old_prefix)

    -- Check if line already has this heading level
    local current_level = line:match("^(#+)")
    if current_level and #current_level == level then
        -- Remove heading (toggle off), keeping the cursor on the same content character.
        vim.api.nvim_set_current_line(content)
        vim.api.nvim_win_set_cursor(0, { cursor_pos[1], content_column })
    else
        -- Add or change heading level, keeping the cursor on the same content character.
        local new_prefix = string.rep("#", level) .. " "
        vim.api.nvim_set_current_line(new_prefix .. content)
        vim.api.nvim_win_set_cursor(0, { cursor_pos[1], #new_prefix + content_column })
    end
end

-- Heading keymaps 1-6
vim.keymap.set("n", "<leader>h1", function() toggle_heading(1) end, { buffer = true, desc = "Toggle H1" })
vim.keymap.set("n", "<leader>h2", function() toggle_heading(2) end, { buffer = true, desc = "Toggle H2" })
vim.keymap.set("n", "<leader>h3", function() toggle_heading(3) end, { buffer = true, desc = "Toggle H3" })
vim.keymap.set("n", "<leader>h4", function() toggle_heading(4) end, { buffer = true, desc = "Toggle H4" })
vim.keymap.set("n", "<leader>h5", function() toggle_heading(5) end, { buffer = true, desc = "Toggle H5" })
vim.keymap.set("n", "<leader>h6", function() toggle_heading(6) end, { buffer = true, desc = "Toggle H6" })

-- ** Header Colors **
-- Keep the existing heading palette in other schemes and use a cool, readable
-- palette in Tokyodark.
local default_heading_backgrounds = {
    "#ff757f",
    "#4fd6be",
    "#7dcfff",
    "#ff9e64",
    "#7aa2f7",
    "#c0caf5",
}
local tokyodark_heading_backgrounds = {
    "#214969",
    "#1B3B50",
    "#15334B",
    "#0D263B",
    "#1B3B50",
    "#15334B",
}

local function set_markdown_heading_highlights()
    local is_tokyodark = vim.g.colors_name == "tokyodark"
    local backgrounds = is_tokyodark and tokyodark_heading_backgrounds or default_heading_backgrounds
    local foreground = is_tokyodark and "#CBE0F0" or "#1F2335"

    for level, background in ipairs(backgrounds) do
        local highlight = { fg = foreground, bg = background, bold = true }
        vim.api.nvim_set_hl(0, "@markup.heading." .. level .. ".markdown", highlight)

        local suffix = tostring(level)
        vim.api.nvim_set_hl(0, "Headline" .. suffix .. "Bg", { bg = background })
        vim.api.nvim_set_hl(0, "Headline" .. suffix .. "Fg", { fg = foreground, bold = true })
    end
end

set_markdown_heading_highlights()
local heading_highlight_group = vim.api.nvim_create_augroup("SethyMarkdownHeadingHighlights", { clear = true })
vim.api.nvim_create_autocmd("ColorScheme", {
    group = heading_highlight_group,
    callback = function()
        vim.schedule(set_markdown_heading_highlights)
    end,
})

