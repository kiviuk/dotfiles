return function()
	require("nvim-treesitter-textobjects").setup({
		select = {
			lookahead = true,
			selection_modes = {
				["@function.outer"] = "V",
				["@class.outer"] = "V",
				["@assignment.outer"] = "V",
			},
		},
	})

	local select = require("nvim-treesitter-textobjects.select")
	vim.keymap.set({ "x", "o" }, "af", function()
		select.select_textobject("@function.outer", "textobjects")
	end, { desc = "Select around function" })
	vim.keymap.set({ "x", "o" }, "if", function()
		select.select_textobject("@function.inner", "textobjects")
	end, { desc = "Select inside function" })
	vim.keymap.set({ "x", "o" }, "ar", function()
		select.select_textobject("@return.outer", "textobjects")
	end, { desc = "Select around return statement" })
	vim.keymap.set({ "x", "o" }, "aC", function()
		select.select_textobject("@call.outer", "textobjects")
	end, { desc = "Select around call" })
	vim.keymap.set({ "x", "o" }, "iC", function()
		select.select_textobject("@call.inner", "textobjects")
	end, { desc = "Select inside call arguments" })
	vim.keymap.set({ "x", "o" }, "ac", function()
		select.select_textobject("@class.outer", "textobjects")
	end, { desc = "Select around class, including decorators" })
	vim.keymap.set({ "x", "o" }, "ic", function()
		select.select_textobject("@class.inner", "textobjects")
	end, { desc = "Select inside class" })
	vim.keymap.set({ "x", "o" }, "a=", function()
		select.select_textobject("@assignment.outer", "textobjects")
	end, { desc = "Select around assignment" })
	vim.keymap.set({ "x", "o" }, "i=", function()
		select.select_textobject("@assignment.rhs", "textobjects")
	end, { desc = "Select assignment value" })
	vim.keymap.set({ "x", "o" }, "aa", function()
		select.select_textobject("@parameter.outer", "textobjects")
	end, { desc = "Select around parameter or initializer entry" })
	vim.keymap.set({ "x", "o" }, "ia", function()
		select.select_textobject("@parameter.inner", "textobjects")
	end, { desc = "Select inside parameter or initializer entry" })

	local shared = require("nvim-treesitter-textobjects.shared")
	local function select_assignment_lhs()
		local bufnr = vim.api.nvim_get_current_buf()
		local cursor = vim.api.nvim_win_get_cursor(0)
		local point = { cursor[1], cursor[2] }
		local assignment = shared.textobject_at_point("@assignment.outer", "textobjects", bufnr, point)
		if assignment then
			local complete_lhs = shared.find_best_range(
				bufnr,
				"@assignment.lhs_complete",
				"textobjects",
				function(range)
					return range[3] >= assignment[3] and range[6] <= assignment[6]
				end,
				function(range)
					return -(range[6] - range[3])
				end
			)
			if complete_lhs then
				vim.api.nvim_win_set_cursor(0, { assignment[1] + 1, assignment[2] })
				select.select_textobject("@assignment.lhs_complete", "textobjects")
				return
			end
		end
		select.select_textobject("@assignment.lhs", "textobjects")
	end

	local function select_assignment_rhs()
		select.select_textobject("@assignment.rhs", "textobjects")
	end

	local function change_assignment_side(select_side)
		select_side()
		if vim.fn.mode() == "v" then
			vim.api.nvim_feedkeys("c", "ni", false)
		end
	end

	vim.keymap.set("n", "vl", select_assignment_lhs, { desc = "Select assignment left-hand side" })
	vim.keymap.set("n", "vr", select_assignment_rhs, { desc = "Select assignment right-hand side" })
	vim.keymap.set("n", "cl", function()
		change_assignment_side(select_assignment_lhs)
	end, { desc = "Change assignment left-hand side" })
	vim.keymap.set("n", "cr", function()
		change_assignment_side(select_assignment_rhs)
	end, { desc = "Change assignment right-hand side" })
end
