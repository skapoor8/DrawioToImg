local bdd = require("tests.bdd")
local ScrollGuard = require("drawiotoimg.ui.scroll_guard")

bdd.describe("Given ScrollGuard upward scroll protection component", function()
	local buf

	bdd.before_each(function()
		vim.cmd.enew()
		buf = vim.api.nvim_get_current_buf()
		local lines = {}
		for i = 1, 60 do
			lines[i] = "Line " .. i
		end
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	end)

	bdd.after_each(function()
		if vim.api.nvim_buf_is_valid(buf) then
			vim.api.nvim_buf_delete(buf, { force = true })
		end
	end)

	bdd.it(
		"when mounted and unmounted on Neovim 0.11.4+, then keymaps and snacks_scroll are installed and restored",
		function()
			-- Arrange
			local guard = ScrollGuard.new()
			vim.b[buf].snacks_scroll = true

			-- Act
			guard:mount(buf)
			local mounted = guard:is_mounted(buf)
			local map_while_mounted = vim.fn.maparg("<C-y>", "n", false, true)
			local scroll_flag_while_mounted = vim.b[buf].snacks_scroll
			guard:unmount(buf)

			-- Assert
			if vim.fn.has("nvim-0.11.4") == 1 then
				assert(mounted)
				assert(type(map_while_mounted.callback) == "function")
				assert(scroll_flag_while_mounted == false)
				assert(vim.b[buf].snacks_scroll == true)
				assert(vim.fn.maparg("<C-y>", "n") == "")
			else
				assert(not mounted)
			end
		end
	)

	bdd.it(
		"when a user already mapped <C-y>, then ScrollGuard preserves the user mapping on mount and unmount",
		function()
			-- Arrange
			local custom = function() end
			vim.keymap.set("n", "<C-y>", custom, { buffer = buf })
			local guard = ScrollGuard.new()

			-- Act
			guard:mount(buf)
			local during = vim.fn.maparg("<C-y>", "n", false, true).callback
			guard:unmount(buf)
			local after = vim.fn.maparg("<C-y>", "n", false, true).callback

			-- Assert
			assert(during == custom and after == custom)
		end
	)

	bdd.it("when ScrollGuard.up runs from the bottom of a buffer, then viewport advances upward to line 1", function()
		-- Arrange
		local win = vim.api.nvim_get_current_win()
		vim.cmd("resize 10")
		vim.cmd("normal! G")
		vim.cmd.redraw()
		local start_top = vim.fn.line("w0")

		-- Act
		ScrollGuard.up(win, 5)
		local next_top = vim.fn.line("w0")

		-- Assert
		assert(start_top > 1 and next_top < start_top)
	end)
end)
