local bdd = require("tests.bdd")
local InlineView = require("drawiotoimg.ui.inline_view")
local helpers = require("tests.helpers")

bdd.describe("Given InlineView per-block placements, conceals, and error virtual lines", function()
	local buf, view, backend, state, temp, png_path

	bdd.before_each(function()
		temp = vim.fn.tempname()
		vim.fn.mkdir(temp, "p")
		png_path = temp .. "/diagram.png"
		helpers.write_bytes(png_path, helpers.MINIMAL_PNG)

		vim.cmd.enew()
		buf = vim.api.nvim_get_current_buf()
		vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
			"# Title",
			helpers.SAMPLE_SVG,
			"",
			"```svg",
			helpers.SAMPLE_SVG,
			"```",
		})
		view = InlineView.new()
		backend, state = helpers.fake_snacks_backend()
	end)

	bdd.after_each(function()
		view:unmount_all()
		if vim.api.nvim_buf_is_valid(buf) then
			vim.api.nvim_buf_delete(buf, { force = true })
		end
		vim.fn.delete(temp, "rf")
	end)

	bdd.it(
		"when rendering raw SVG vs fenced SVG, then only fenced blocks conceal delimiters and ranges match content",
		function()
			-- Arrange
			local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
			local raw_block = { first = 2, last = 2, fenced = false }
			local fenced_block = { first = 4, last = 6, fenced = true }

			-- Act
			view:render(
				buf,
				{ kind = "image", id = "raw", block = raw_block, lines = lines, png_path = png_path, backend = backend }
			)
			local raw_marks = helpers.fence_mark_count(buf)
			view:render(buf, {
				kind = "image",
				id = "fenced",
				block = fenced_block,
				lines = lines,
				png_path = png_path,
				backend = backend,
			})
			local fenced_marks = helpers.fence_mark_count(buf)

			-- Assert
			assert(raw_marks == 0, "Raw SVG must not create fence conceal extmarks")
			assert(fenced_marks == 2, "Fenced block must conceal opening and closing fences")
			assert(state.active == 2)
			assert(vim.deep_equal(state.placements[1].opts.pos, { 2, 0 }))
			assert(vim.deep_equal(state.placements[2].opts.pos, { 5, 0 }))
			assert(state.placements[2].opts.range[1] == 5 and state.placements[2].opts.range[3] == 5)
		end
	)

	bdd.it(
		"when closing the last placement of an image, then img.sent resets so re-mounting re-transmits cleanly",
		function()
			-- Arrange
			local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
			local block = { first = 2, last = 2, fenced = false }
			view:render(
				buf,
				{ kind = "image", id = "raw", block = block, lines = lines, png_path = png_path, backend = backend }
			)
			assert(state.sent_count == 1)

			-- Act
			view:remove_block(buf, "raw")
			assert(state.images[png_path].sent == false)
			view:render(
				buf,
				{ kind = "image", id = "raw", block = block, lines = lines, png_path = png_path, backend = backend }
			)

			-- Assert
			assert(state.sent_count == 2)
			assert(state.active == 1)
		end
	)

	bdd.it(
		"when sync_blocks removes one block, then untouched sibling placements stay mounted without churn",
		function()
			-- Arrange
			local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
			view:render(buf, {
				kind = "image",
				id = "a",
				block = { first = 2, last = 2, fenced = false },
				lines = lines,
				png_path = png_path,
				backend = backend,
			})
			view:render(buf, {
				kind = "image",
				id = "b",
				block = { first = 4, last = 6, fenced = true },
				lines = lines,
				png_path = png_path,
				backend = backend,
			})

			-- Act
			view:sync_blocks(buf, { b = true })

			-- Assert
			assert(state.active == 1)
			assert(state.closed == 1)
			assert(view:has_images(buf))
		end
	)

	bdd.it(
		"when rendering an error block, then DrawioToImgError virtual lines, diagnostics, and focusable float work",
		function()
			-- Act
			view:render(buf, {
				kind = "error",
				id = "err",
				block = { first = 2, last = 2, fenced = false },
				error_lines = { "DrawioToImg: Diagram render failed", "Malformed XML" },
				raw_error = "Malformed XML\nLine 2: unexpected EOF",
			})
			local diags = vim.diagnostic.get(buf)
			local opened, win, err_buf = view:open_error_float(buf, 2)
			local float_lines = opened and vim.api.nvim_buf_get_lines(err_buf, 0, -1, false) or {}
			local focusable = opened and vim.api.nvim_win_get_config(win).focusable or false
			if opened and vim.api.nvim_win_is_valid(win) then
				vim.api.nvim_win_close(win, true)
			end

			-- Assert
			local errs = helpers.read_error_lines(buf)
			assert(#errs == 2)
			assert(errs[1] == "! DrawioToImg: Diagram render failed")
			assert(errs[2] == "  Malformed XML")
			assert(helpers.fence_mark_count(buf) == 0)
			assert(not view:has_images(buf))
			assert(#diags == 1 and diags[1].source == "DrawioToImg")
			assert(diags[1].message:find("unexpected EOF", 1, true))
			assert(opened and focusable)
			assert(vim.deep_equal(float_lines, { "Malformed XML", "Line 2: unexpected EOF" }))

			-- Cleanup clears diagnostics
			view:remove_block(buf, "err")
			assert(#vim.diagnostic.get(buf) == 0)
		end
	)
end)
