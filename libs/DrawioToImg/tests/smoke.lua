-- Run from libs/DrawioToImg: nvim --headless -u NONE -l tests/smoke.lua
vim.opt.runtimepath:prepend(vim.uv.cwd())
local plugin = require("drawiotoimg")
dofile("tests/run.lua")

local temp = vim.fn.tempname()
vim.fn.mkdir(temp .. "/diagrams", "p")
local svg =
	'<svg xmlns="http://www.w3.org/2000/svg" width="40" height="20"><rect width="40" height="20" fill="red"/></svg>'
local function write(path, text)
	vim.fn.writefile(vim.split(text, "\n"), path)
end
local function render(path, settings)
	local done, err = false, nil
	plugin.render(path, function(e)
		done, err = true, e
	end, settings)
	assert(
		vim.wait(10000, function()
			return done
		end),
		"render timed out"
	)
	return err
end
local function png(path)
	local valid, width, height = plugin.utils.png.valid_png(path)
	assert(valid and width > 0 and height > 0, path)
end

local ok, err = xpcall(function()
	plugin.setup({ snacks = false, svg_command = os.getenv("RSVG_CONVERT") or "rsvg-convert" })
	write(temp .. "/diagrams/test.svg", svg)
	assert(not render(temp .. "/diagrams/test.svg"))
	png(temp .. "/diagrams/test.png")
	assert(plugin.resolve(temp .. "/README.md", "diagrams/test.svg"))
	assert(not plugin.resolve(temp .. "/README.md", "https://example.com/diagrams/test.svg"))
	assert(not plugin.resolve(temp .. "/README.md", "other.svg"))
	assert(plugin.output("foo.drawio") == "foo.drawio.png")
	assert(plugin.output("foo.drawio.svg") == "foo.drawio.png")

	-- Fake only the unavailable desktop executable. Verify argument boundaries and source snapshot.
	local fake = temp .. "/fake drawio"
	write(
		fake,
		'#!/usr/bin/env python3\nimport sys, pathlib, base64\na=sys.argv[1:]\nassert a[:6] == ["--export", "--format", "png", "--scale", "2", "--output"]\nassert pathlib.Path(a[-1]).read_text().strip() == "<mxfile/>"\npathlib.Path(a[6]).write_bytes(base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jMZkAAAAASUVORK5CYII="))'
	)
	vim.uv.fs_chmod(fake, 493)
	plugin.setup({ command = fake })
	for _, ext in ipairs({ ".drawio", ".drawio.svg" }) do
		local path = temp .. "/diagrams/a space" .. ext
		write(path, "<mxfile/>")
		assert(not render(path))
		png(plugin.output(path))
	end

	-- Atomic failure rollback preserves previous PNG.
	local old = table.concat(vim.fn.readfile(temp .. "/diagrams/test.png", "b"), "\n")
	local settings = plugin.settings()
	settings.svg_command = "/usr/bin/false"
	local notify = vim.notify
	vim.notify = function() end
	assert(render(temp .. "/diagrams/test.svg", settings))
	vim.notify = notify
	assert(old == table.concat(vim.fn.readfile(temp .. "/diagrams/test.png", "b"), "\n"), "failure overwrote output")

	-- Bounded cache_png idempotency & sibling .mmd exclusion.
	local cached = plugin.cache_png(temp .. "/diagrams/test.png")
	for _ = 1, 100 do
		assert(plugin.cache_png(cached) == cached, "Cache paths must be idempotent")
	end
	assert(#vim.fs.basename(cached) == 68, "Cache basename must have bounded length")
	write(temp .. "/diagrams/mermaid.svg", svg)
	write(temp .. "/diagrams/mermaid.mmd", "flowchart LR; A-->B")
	assert(not plugin.supported(temp .. "/diagrams/mermaid.svg"))

	-- Saving a diagram should render automatically via BufWritePost.
	local saved = temp .. "/saved.drawio"
	vim.cmd.enew()
	vim.api.nvim_buf_set_name(0, saved)
	vim.api.nvim_buf_set_lines(0, 0, -1, false, { "<mxfile/>" })
	vim.cmd.write()
	assert(
		vim.wait(10000, function()
			return vim.fn.filereadable(plugin.output(saved)) == 1
		end),
		"save did not render"
	)
	vim.cmd.bdelete()
	vim.fn.delete(saved)
	vim.fn.delete(plugin.output(saved))

	-- Directory exclusions and standalone SVG policy in render_all.
	vim.fn.mkdir(temp .. "/node_modules", "p")
	write(temp .. "/node_modules/skip.drawio", "<mxfile/>")
	write(temp .. "/outside.svg", svg)
	local finished, count, failure = false
	plugin.render_all(temp, function(e, n)
		finished, failure, count = true, e, n
	end)
	assert(vim.wait(10000, function()
		return finished
	end))
	assert(not failure, failure)
	assert(count == 3, "scan count: " .. tostring(count))

	-- Real Snacks attachment, resolver stability, and inline raw/fenced lifecycle.
	local active, created = 0, 0
	local placement_ranges = {}
	local found = {}
	local image = {
		config = { doc = {} },
		setup = function() end,
		doc = {
			attach = function() end,
			find = function(_, cb)
				cb(found)
			end,
		},
		placement = {},
	}
	image.placement.new = function(_, src, opts)
		placement_ranges[#placement_ranges + 1] = opts.range
		png(src)
		active = active + 1
		created = created + 1
		return {
			close = function()
				active = active - 1
			end,
		}
	end
	package.loaded.snacks = { did_setup = true, config = { image = {} }, image = image }
	plugin.setup({ snacks = true, inline_svg = true, inline_fences = true })
	local resolver = image.config.resolve
	local resolver_calls = 0
	local external_resolver = function(...)
		resolver_calls = resolver_calls + 1
		return resolver(...)
	end
	image.config.resolve = external_resolver
	local ours = image.doc.find
	local external = function(...)
		return ours(...)
	end
	image.doc.find = external
	plugin.attach_snacks()
	plugin.attach_snacks()
	assert(image.doc.find == external, "Repeated setup must preserve wrappers installed by other plugins")
	assert(image.config.resolve == external_resolver, "Repeated setup must not stack resolver wrappers")
	local expected = image.config.resolve(temp .. "/README.md", "diagrams/test.svg")
	for _ = 1, 100 do
		plugin.attach_snacks()
		assert(image.config.resolve(temp .. "/README.md", "diagrams/test.svg") == expected)
	end
	assert(resolver_calls == 101, "Resolver chain must remain constant after repeated attachment")

	plugin.setup({ inline_svg = true, inline_fences = false })
	vim.cmd.enew()
	local buf = vim.api.nvim_get_current_buf()
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "```svg", svg, "```", "", svg })
	vim.bo[buf].filetype = "markdown"
	assert(
		vim.wait(10000, function()
			return active == 1
		end),
		"automatic raw SVG preview missing"
	)
	assert(placement_ranges[#placement_ranges][1] == 5, "Only raw SVG may get an inline placement")
	local before = created
	plugin.ui.inline_preview:render(buf)
	assert(created == before, "unchanged placement recreated")
	plugin.setup({ inline_fences = true })
	plugin.ui.inline_preview:render(buf)
	assert(active == 2, "Explicit fence opt-in must add a preview")
	plugin.setup({ inline_fences = false })
	plugin.ui.inline_preview:render(buf)
	assert(active == 1, "Disabling fence previews must reveal existing fences immediately")
	plugin.setup({ inline_svg = false })
	assert(active == 0)
	assert(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[2] == svg, "source changed")
	vim.api.nvim_buf_delete(buf, { force = true })
	package.loaded.snacks = nil
end, debug.traceback)
plugin.ui.inline_preview:stop()
vim.fn.delete(temp, "rf")
assert(ok, err)
print("DrawioToImg smoke tests passed: BDD suite, rendering, rollback, scanning, resolver, and inline lifecycle")
vim.cmd.qa({ bang = true })
