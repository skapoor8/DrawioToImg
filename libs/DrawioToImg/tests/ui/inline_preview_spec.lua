local bdd = require("tests.bdd")
local config = require("drawiotoimg.config")
local diagram = require("drawiotoimg.utils.diagram")
local InlinePreview = require("drawiotoimg.ui.inline_preview")
local helpers = require("tests.helpers")

bdd.describe("Given InlinePreview viewport windowing, per-block diffing, _img bypass, and error recovery", function()
	local buf, preview, backend, backend_state, cache_paths, orig_mode

	bdd.before_each(function()
		cache_paths = {}
		orig_mode = vim.api.nvim_get_mode
		vim.cmd.enew()
		buf = vim.api.nvim_get_current_buf()
		vim.bo[buf].filetype = "markdown"
		backend, backend_state = helpers.fake_snacks_backend()
		preview = InlinePreview.new()
	end)

	bdd.after_each(function()
		vim.api.nvim_get_mode = orig_mode
		preview:stop()
		if vim.api.nvim_buf_is_valid(buf) then
			vim.api.nvim_buf_delete(buf, { force = true })
		end
		helpers.cleanup_cache_paths(cache_paths)
	end)

	local function make_renderer(opts, render_fn)
		return {
			settings = function()
				return diagram.snapshot(opts)
			end,
			render = function(path, cb, settings, render_opts)
				cache_paths[path] = true
				cache_paths[diagram.output(path)] = true
				if render_fn then
					render_fn(path, cb, settings, render_opts)
				else
					helpers.write_bytes(diagram.output(path), helpers.MINIMAL_PNG)
					cb(nil)
				end
			end,
		}
	end

	bdd.it(
		"when editing block 1 in Insert mode, then only block 1 closes while sibling block 2 stays mounted",
		function()
			-- Arrange
			local opts = config.merge(nil, { inline_svg = true, inline_fences = false })
			local svg1 =
				'<svg xmlns="http://www.w3.org/2000/svg" width="30" height="20"><rect width="30" height="20" fill="red"/></svg>'
			local svg2 =
				'<svg xmlns="http://www.w3.org/2000/svg" width="30" height="20"><rect width="30" height="20" fill="blue"/></svg>'
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "# Doc", svg1, "", svg2 })
			local renderer = make_renderer(opts)
			preview:configure(renderer, opts, ".", backend)
			preview:render(buf)
			assert(backend_state.active == 2 and backend_state.sent_count == 2)

			-- Act: enter Insert mode on block 1, then return to Normal mode
			vim.api.nvim_win_set_cursor(0, { 2, 0 })
			vim.api.nvim_get_mode = function()
				return { mode = "i" }
			end
			preview:visibility(buf)
			local active_during_insert = backend_state.active
			local row4_during_insert = backend_state.active_by_row[4]

			vim.api.nvim_get_mode = function()
				return { mode = "n" }
			end
			preview:visibility(buf)

			-- Assert
			assert(active_during_insert == 1)
			assert(row4_during_insert == 1, "Untouched sibling at row 4 must stay mounted")
			assert(backend_state.active == 2)
			assert(backend_state.sent_count == 3, "Only edited block 1 should re-transmit")
		end
	)

	bdd.it(
		"when rendering inline blocks, then tighter inline PNG limits and core priority are passed to renderer",
		function()
			-- Arrange
			local opts = config.merge(nil, {
				max_png_rgba = 12 * 1024 * 1024,
				max_png_dimension = 2400,
				inline_max_png_rgba = 4 * 1024 * 1024,
				inline_max_png_dimension = 1600,
			})
			local seen_settings, seen_opts
			local unique_svg =
				'<svg xmlns="http://www.w3.org/2000/svg" width="44" height="22"><rect width="44" height="22" fill="green"/></svg>'
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, { unique_svg })
			local renderer = make_renderer(opts, function(path, cb, settings, render_opts)
				seen_settings, seen_opts = settings, render_opts
				helpers.write_bytes(diagram.output(path), helpers.MINIMAL_PNG)
				cb(nil)
			end)
			preview:configure(renderer, opts, ".", backend)

			-- Act
			preview:render(buf)

			-- Assert
			assert(seen_settings.max_png_rgba == 4 * 1024 * 1024)
			assert(seen_settings.max_png_dimension == 1600)
			assert(seen_opts and seen_opts.priority == true)
		end
	)

	bdd.it(
		"when Snacks.image.doc._img runs, then owned SVG/fence blocks bypass while unrelated links pass through",
		function()
			-- Arrange
			local opts = config.merge(nil, { snacks = true, inline_svg = true, inline_fences = false })
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
				"![Normal](photo.png)",
				"```svg",
				helpers.SAMPLE_SVG,
				"```",
				helpers.SAMPLE_SVG,
				"```mermaid",
				"flowchart LR; A-->B",
				"```",
			})
			preview:configure(make_renderer(opts), opts, ".", backend)

			-- Act
			local raw_svg = backend.doc._img({
				buf = buf,
				lang = "html",
				meta = { ["image.type"] = "image" },
				pos = { node = {
					range = function()
						return 4, 0, 0, 4, 20, 0
					end,
				}, meta = {} },
			})
			local fenced_svg = backend.doc._img({
				buf = buf,
				lang = "svg",
				meta = { ["image.ext"] = "chart.svg" },
				pos = { node = {
					range = function()
						return 1, 0, 0, 4, 0, 0
					end,
				}, meta = {} },
			})
			local mermaid = backend.doc._img({
				buf = buf,
				lang = "mermaid",
				meta = { ["image.ext"] = "chart.mmd" },
				pos = { node = {
					range = function()
						return 5, 0, 0, 8, 0, 0
					end,
				}, meta = {} },
			})
			local normal_img = backend.doc._img({
				buf = buf,
				lang = "markdown",
				meta = { ["image.type"] = "image" },
				pos = { node = {
					range = function()
						return 0, 0, 0, 0, 20, 0
					end,
				}, meta = {} },
			})

			-- Assert
			assert(raw_svg == nil, "Owned raw SVG must bypass Snacks _img")
			assert(fenced_svg == nil, "Unopted svg fence must bypass Snacks _img")
			assert(mermaid ~= nil, "Native mermaid fence must pass through")
			assert(normal_img ~= nil, "Ordinary Markdown image must pass through")
			assert(backend_state.doc_img_calls == 2)
		end
	)

	bdd.it(
		"when an inline render fails and is later fixed, then formatted error lines display and clear cleanly",
		function()
			-- Arrange
			local opts = config.merge(nil, { inline_svg = true })
			local broken = '<svg xmlns="http://www.w3.org/2000/svg"><broken></svg>'
			local fixed =
				'<svg xmlns="http://www.w3.org/2000/svg" width="55" height="25"><rect width="55" height="25"/></svg>'
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, { broken })
			local renderer = make_renderer(opts, function(path, cb)
				local text = table.concat(vim.fn.readfile(path), "\n")
				if text:find("broken", 1, true) then
					cb("XML parse error: mismatched tag")
				else
					helpers.write_bytes(diagram.output(path), helpers.MINIMAL_PNG)
					cb(nil)
				end
			end)
			preview:configure(renderer, opts, ".", backend)

			-- Act 1: broken SVG renders error lines
			preview:render(buf)
			local errs = helpers.read_error_lines(buf)
			local active_on_err = backend_state.active

			-- Act 2: fix SVG and refresh
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, { fixed })
			preview:refresh()

			-- Assert
			assert(active_on_err == 0)
			assert(#errs == 2 and errs[1]:find("DrawioToImg: Diagram render failed", 1, true))
			assert(#helpers.read_error_lines(buf) == 0)
			assert(backend_state.active == 1)
		end
	)

	bdd.it(
		"when inline_svg is disabled while snacks stays enabled, then doc.find still filters fenced code examples",
		function()
			-- Arrange
			local opts = config.merge(nil, { snacks = true, inline_svg = false, inline_fences = false })
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
				"```markdown",
				"![Example](diagrams/ex.svg)",
				"```",
				"![Live](diagrams/live.svg)",
			})
			backend_state.matches = {
				{ id = "example", type = "image", range = { 2, 0, 2, 28 } },
				{ id = "live", type = "image", range = { 4, 0, 4, 26 } },
			}
			preview:configure(make_renderer(opts), opts, ".", backend)
			local filtered

			-- Act
			backend.doc.find(buf, function(m)
				filtered = m
			end)

			-- Assert
			assert(#filtered == 1 and filtered[1].id == "live")
		end
	)

	bdd.it(
		"when toggling snacks off and back on while another plugin wraps doc.find and doc._img, then wrappers do not stack",
		function()
			-- Arrange
			local on_opts = config.merge(nil, { snacks = true, inline_svg = true })
			local off_opts = config.merge(nil, { snacks = false, inline_svg = true })
			local renderer = make_renderer(on_opts)
			preview:configure(renderer, on_opts, ".", backend)
			local inner_find = backend.doc.find
			local inner_img = backend.doc._img
			local external_find_calls, external_img_calls = 0, 0
			local external_find = function(...)
				external_find_calls = external_find_calls + 1
				return inner_find(...)
			end
			local external_img = function(...)
				external_img_calls = external_img_calls + 1
				return inner_img(...)
			end
			backend.doc.find = external_find
			backend.doc._img = external_img

			-- Act: disable then re-enable snacks on the same backend
			preview:configure(renderer, off_opts, ".", backend)
			preview:configure(renderer, on_opts, ".", backend)
			backend.doc.find(buf, function() end)
			backend.doc._img({
				buf = buf,
				lang = "markdown",
				meta = { ["image.type"] = "image" },
				pos = { node = {
					range = function()
						return 0, 0, 0, 0, 5, 0
					end,
				}, meta = {} },
			})

			-- Assert
			assert(backend.doc.find == external_find)
			assert(backend.doc._img == external_img)
			assert(external_find_calls == 1)
			assert(external_img_calls == 1)
		end
	)
end)
