local M = {}

function M.format(file_path, filetype, first_line, last_line, lines)
	local number_width = #tostring(last_line)
	local output = {
		string.format("%s:%d-%d", file_path, first_line, last_line),
		"```" .. filetype,
	}

	for index, line in ipairs(lines) do
		output[#output + 1] = string.format("%" .. number_width .. "d | %s", first_line + index - 1, line)
	end
	output[#output + 1] = "```"

	return table.concat(output, "\n")
end

return M
