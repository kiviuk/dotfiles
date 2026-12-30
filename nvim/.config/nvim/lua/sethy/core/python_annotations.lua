local M = {}

local function hint_label(hint)
    if type(hint.label) == "string" then
        return hint.label
    end
    if type(hint.label) == "table" then
        local parts = {}
        for _, part in ipairs(hint.label) do
            parts[#parts + 1] = part.value or ""
        end
        return table.concat(parts)
    end
    return "inferred type"
end

local function assignment_target(bufnr, row, col)
    if not vim.treesitter or not vim.treesitter.get_node then
        return nil, "Tree-sitter is unavailable for this Python buffer"
    end

    local ok, node = pcall(vim.treesitter.get_node, {
        bufnr = bufnr,
        pos = { row, col },
    })
    if not ok or not node then
        return nil, "Place the cursor on a simple Python assignment"
    end

    while node and node:type() ~= "assignment" do
        node = node:parent()
    end
    if not node then
        return nil, "Place the cursor on a simple Python assignment"
    end

    local annotation = node:field("type") or {}
    if #annotation > 0 then
        return nil, "This assignment already has a type annotation"
    end

    local targets = node:field("left") or {}
    if #targets ~= 1 or targets[1]:type() ~= "identifier" then
        return nil, "Hover fallback supports a single variable assignment"
    end

    local target = targets[1]
    local _, _, end_row, end_col = target:range()
    local line = vim.api.nvim_buf_get_lines(bufnr, end_row, end_row + 1, false)[1] or ""
    if not line:sub(end_col + 1):match("^%s*=%s*") then
        return nil, "Hover fallback supports a simple '=' assignment"
    end

    return target
end

local function consume_digitpart(value, index, digit_pattern)
    local count = 0
    while index <= #value do
        local char = value:sub(index, index)
        if char:match(digit_pattern) then
            count = count + 1
            index = index + 1
        elseif char == "_" and count > 0 and value:sub(index + 1, index + 1):match(digit_pattern) then
            index = index + 1
        else
            break
        end
    end
    return count > 0 and index or nil
end

local function consume_python_number(value, index)
    local prefix = value:sub(index, index + 1):lower()
    local base_pattern = ({
        ["0b"] = "[01]",
        ["0o"] = "[0-7]",
        ["0x"] = "[0-9a-fA-F]",
    })[prefix]
    if base_pattern then
        return consume_digitpart(value, index + 2, base_pattern)
    end

    local digits_end
    local has_leading_zero = false
    local position = index
    if value:sub(position, position) ~= "." then
        digits_end = consume_digitpart(value, position, "[0-9]")
        if not digits_end then
            return nil
        end
        local digits = value:sub(position, digits_end - 1):gsub("_", "")
        has_leading_zero = #digits > 1 and digits:sub(1, 1) == "0" and digits:find("[1-9]") ~= nil
        position = digits_end
    end

    local has_fraction = false
    if value:sub(position, position) == "." then
        has_fraction = true
        position = position + 1
        local fraction_end = consume_digitpart(value, position, "[0-9]")
        if fraction_end then
            position = fraction_end
        elseif not digits_end then
            return nil
        end
    elseif not digits_end then
        return nil
    end

    local has_exponent = false
    local exponent = value:sub(position, position):lower()
    if exponent == "e" then
        has_exponent = true
        position = position + 1
        local sign = value:sub(position, position)
        if sign == "+" or sign == "-" then
            position = position + 1
        end
        local exponent_end = consume_digitpart(value, position, "[0-9]")
        if not exponent_end then
            return nil
        end
        position = exponent_end
    end

    local suffix = value:sub(position, position):lower()
    local has_imaginary_suffix = suffix == "j"
    if has_imaginary_suffix then
        position = position + 1
    end
    if has_leading_zero and not has_fraction and not has_exponent and not has_imaginary_suffix then
        return nil
    end
    return position
end

local function is_safe_type_expression(value)
    local index = 1
    local length = #value

    local function skip_space()
        while value:sub(index, index):match("%s") do
            index = index + 1
        end
    end

    local max_nesting_depth = 32
    local parse_type
    local function parse_atom(allow_list, depth, allow_literal_string)
        skip_space()
        local char = value:sub(index, index)
        if char == "[" and allow_list then
            index = index + 1
            skip_space()
            if value:sub(index, index) == "]" then
                return false
            end
            while true do
                if not parse_type(true, depth + 1) then
                    return false
                end
                skip_space()
                char = value:sub(index, index)
                if char == "]" then
                    index = index + 1
                    return true
                elseif char ~= "," then
                    return false
                end
                index = index + 1
                skip_space()
                if value:sub(index, index) == "]" then
                    index = index + 1
                    return true
                end
            end
        elseif char == "(" then
            index = index + 1
            skip_space()
            if value:sub(index, index) == ")" then
                if not allow_list then
                    return false
                end
                index = index + 1
                return true
            end
            if not parse_type(allow_list, depth + 1, allow_literal_string) then
                return false
            end
            skip_space()
            while value:sub(index, index) == "," do
                index = index + 1
                skip_space()
                if value:sub(index, index) == ")" then
                    break
                end
                if not parse_type(allow_list, depth + 1, allow_literal_string) then
                    return false
                end
                skip_space()
            end
            if value:sub(index, index) ~= ")" then
                return false
            end
            index = index + 1
            return true
        elseif char == "'" or char == '"' then
            -- Outside Literal, quoted atoms are evaluated as forward references by get_type_hints.
            if not allow_literal_string then
                return false
            end
            local quote = char
            index = index + 1
            while index <= length do
                char = value:sub(index, index)
                if char == "\\" then
                    index = index + 2
                elseif char == quote then
                    index = index + 1
                    return true
                elseif char == "\r" or char == "\n" then
                    return false
                else
                    index = index + 1
                end
            end
            return false
        elseif value:sub(index, index + 2) == "..." then
            index = index + 3
            return true
        elseif char == "-" or char == "+" then
            index = index + 1
            skip_space()
            local number_start = value:sub(index, index)
            if not number_start:match("%d") and number_start ~= "." then
                return false
            end
            local number_end = consume_python_number(value, index)
            if not number_end then
                return false
            end
            index = number_end
            return true
        elseif char:match("%d") or char == "." then
            local number_end = consume_python_number(value, index)
            if not number_end then
                return false
            end
            index = number_end
            return true
        end

        local identifier = value:sub(index):match("^[_%a][_%w]*")
        if not identifier then
            return false
        end
        index = index + #identifier
        while value:sub(index, index) == "." do
            index = index + 1
            identifier = value:sub(index):match("^[_%a][_%w]*")
            if not identifier then
                return false
            end
            index = index + #identifier
        end
        local is_callable = identifier == "Callable"
        local is_literal = identifier == "Literal"

        skip_space()
        if value:sub(index, index) == "[" then
            index = index + 1
            skip_space()
            if value:sub(index, index) == "]" then
                return false
            end
            local argument_index = 1
            while true do
                skip_space()
                local empty_callable_parameters = false
                -- Callable's first type argument may be [] for a zero-parameter signature.
                if is_callable and argument_index == 1 and value:sub(index, index) == "[" then
                    local list_start = index
                    index = index + 1
                    skip_space()
                    if value:sub(index, index) == "]" then
                        index = index + 1
                        empty_callable_parameters = true
                    else
                        index = list_start
                    end
                end
                if not empty_callable_parameters and not parse_type(true, depth + 1, is_literal) then
                    return false
                end
                skip_space()
                char = value:sub(index, index)
                if char == "]" then
                    index = index + 1
                    break
                elseif char ~= "," then
                    return false
                end
                index = index + 1
                argument_index = argument_index + 1
                skip_space()
                if value:sub(index, index) == "]" then
                    index = index + 1
                    break
                end
            end
        end
        return true
    end

    parse_type = function(allow_list, depth, allow_literal_string)
        depth = depth or 0
        if depth > max_nesting_depth then
            return false
        end
        if not parse_atom(allow_list, depth, allow_literal_string) then
            return false
        end
        skip_space()
        while value:sub(index, index) == "|" do
            index = index + 1
            if not parse_atom(allow_list, depth, allow_literal_string) then
                return false
            end
            skip_space()
        end
        return true
    end

    if not parse_type(false) then
        return false
    end
    skip_space()
    return index > length
end

local function hover_type(hover, name)
    local contents = hover and hover.contents
    local text
    if type(contents) == "string" then
        text = contents
    elseif type(contents) == "table" and type(contents.value) == "string" then
        text = contents.value
    elseif type(contents) == "table" then
        local parts = {}
        for _, part in ipairs(contents) do
            if type(part) == "string" then
                parts[#parts + 1] = part
            elseif type(part) == "table" and type(part.value) == "string" then
                parts[#parts + 1] = part.value
            end
        end
        text = table.concat(parts, "\n")
    end

    if not text then
        return nil
    end

    local inferred_type = text:match("```[^\n]*\n(.-)\n```")
    if not inferred_type then
        return nil
    end

    inferred_type = vim.trim(inferred_type)
    if inferred_type:find("[\r\n]") then
        return nil
    end

    -- Ty may return a declaration such as "x: int" in its code block. Reduce
    -- only a declaration for the hovered target; never insert it as a type.
    local declared_name, declared_type = inferred_type:match("^([_%a][_%w]*)%s*:%s*(.+)$")
    if declared_name then
        if declared_name ~= name then
            return nil
        end
        inferred_type = vim.trim(declared_type)
    end

    if inferred_type == "" or not is_safe_type_expression(inferred_type) then
        return nil
    end
    return inferred_type
end

local function apply_choice(bufnr, client, choice, changedtick)
    if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
        vim.notify("The Python buffer is no longer available; annotation was not applied", vim.log.levels.WARN)
        return
    end
    if vim.api.nvim_buf_get_changedtick(bufnr) ~= changedtick then
        vim.notify("Buffer changed while choosing an annotation; try again", vim.log.levels.WARN)
        return
    end

    local ok, err = pcall(vim.lsp.util.apply_text_edits, choice.text_edits, bufnr, client.offset_encoding)
    if not ok then
        vim.notify("Could not insert inferred annotation: " .. tostring(err), vim.log.levels.ERROR)
        return
    end
    if vim.api.nvim_get_current_buf() == bufnr then
        local repeat_target = vim.api.nvim_replace_termcodes("<Plug>(TyInferredType)", true, false, true)
        pcall(vim.fn["repeat#set"], repeat_target, -1)
    end
    vim.notify("Inserted inferred annotation " .. choice.label, vim.log.levels.INFO)
end

local function review_choices(bufnr, client, choices, changedtick)
    if #choices == 0 then
        vim.notify("Ty provided no type annotation for this line", vim.log.levels.INFO)
        return
    end

    vim.ui.select(choices, {
        prompt = "Review annotation (Enter applies, Esc cancels)",
        format_item = function(choice)
            return choice.label
        end,
    }, function(choice)
        if choice then
            apply_choice(bufnr, client, choice, changedtick)
        end
    end)
end

local function request_hover_fallback(bufnr, client, row, col, changedtick)
    local target, target_error = assignment_target(bufnr, row, col)
    if not target then
        vim.notify(target_error, vim.log.levels.INFO)
        return
    end

    local start_row, start_col, end_row, end_col = target:range()
    local name = vim.treesitter.get_node_text(target, bufnr)
    local position = {
        line = start_row,
        character = vim.lsp.util.character_offset(bufnr, start_row, start_col, client.offset_encoding),
    }
    local params = {
        textDocument = vim.lsp.util.make_text_document_params(bufnr),
        position = position,
    }

    client:request("textDocument/hover", params, function(err, hover)
        vim.schedule(function()
            if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
                return
            end
            if vim.api.nvim_buf_get_changedtick(bufnr) ~= changedtick then
                vim.notify("Buffer changed while Ty was checking the type; try again", vim.log.levels.WARN)
                return
            end
            if err then
                vim.notify("Ty could not provide a hover type: " .. tostring(err.message or err), vim.log.levels.WARN)
                return
            end

            local inferred_type = hover_type(hover, name)
            if not inferred_type then
                vim.notify("Ty returned no usable type for this assignment", vim.log.levels.INFO)
                return
            end

            local edit_position = {
                line = end_row,
                character = vim.lsp.util.character_offset(bufnr, end_row, end_col, client.offset_encoding),
            }
            review_choices(bufnr, client, {
                {
                    label = string.format("%s: %s", name, inferred_type),
                    text_edits = {
                        {
                            newText = ": " .. inferred_type,
                            range = {
                                start = edit_position,
                                ["end"] = edit_position,
                            },
                        },
                    },
                },
            }, changedtick)
        end)
    end, bufnr)
end

function M.add_inferred_type()
    local bufnr = vim.api.nvim_get_current_buf()
    if vim.bo[bufnr].filetype ~= "python" then
        vim.notify("Inferred annotations are available in Python buffers", vim.log.levels.WARN)
        return
    end

    local clients = vim.lsp.get_clients({ bufnr = bufnr, name = "ty" })
    local client = clients[1]
    if not client then
        vim.notify("ty is not attached to this Python buffer", vim.log.levels.WARN)
        return
    end

    local cursor = vim.api.nvim_win_get_cursor(0)
    local row = cursor[1] - 1
    local col = cursor[2]
    local changedtick = vim.api.nvim_buf_get_changedtick(bufnr)
    local supports_inlay_hints = client.supports_method
        and client:supports_method("textDocument/inlayHint", bufnr)
    if not supports_inlay_hints then
        request_hover_fallback(bufnr, client, row, col, changedtick)
        return
    end

    local line_count = vim.api.nvim_buf_line_count(bufnr)
    local end_pos
    if row == line_count - 1 and not vim.bo[bufnr].endofline then
        local line = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
        end_pos = {
            line = row,
            character = vim.lsp.util.character_offset(bufnr, row, #line, client.offset_encoding),
        }
    else
        end_pos = { line = row + 1, character = 0 }
    end

    local params = {
        textDocument = vim.lsp.util.make_text_document_params(bufnr),
        range = {
            start = { line = row, character = 0 },
            ["end"] = end_pos,
        },
    }
    local function collect_choices(hints)
        local choices = {}
        for _, hint in ipairs(hints or {}) do
            if
                hint.kind == 1
                and hint.position
                and hint.position.line == row
                and type(hint.textEdits) == "table"
                and #hint.textEdits > 0
            then
                choices[#choices + 1] = {
                    label = string.format("%s at column %d", hint_label(hint), hint.position.character + 1),
                    column = hint.position.character,
                    text_edits = hint.textEdits,
                }
            end
        end
        table.sort(choices, function(a, b)
            return a.column < b.column
        end)
        return choices
    end

    local function finish(choices)
        if #choices > 0 then
            review_choices(bufnr, client, choices, changedtick)
            return
        end
        request_hover_fallback(bufnr, client, row, col, changedtick)
    end

    local function request_hints(attempt)
        client:request("textDocument/inlayHint", params, function(err, hints)
            vim.schedule(function()
                if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
                    return
                end
                if vim.api.nvim_buf_get_changedtick(bufnr) ~= changedtick then
                    vim.notify("Buffer changed while Ty was checking the type; try again", vim.log.levels.WARN)
                    return
                end
                if err then
                    vim.notify("Ty could not provide inlay hints: " .. tostring(err.message or err), vim.log.levels.WARN)
                    return
                end

                local choices = collect_choices(hints)
                if #choices == 0 and attempt < 3 then
                    vim.defer_fn(function()
                        request_hints(attempt + 1)
                    end, 150)
                    return
                end
                finish(choices)
            end)
        end, bufnr)
    end

    request_hints(1)
end

return M
