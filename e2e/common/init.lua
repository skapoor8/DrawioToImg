-- Minimal embedded Neovim init for DrawioToImg E2E tests.
local repo_root = assert(vim.env.DRAWIO_E2E_REPO_ROOT, "DRAWIO_E2E_REPO_ROOT must be set")
vim.opt.runtimepath:prepend(repo_root .. "/libs/DrawioToImg")
vim.o.background = "dark"
vim.o.swapfile = false

-- Deterministic Snacks image backend harness that tracks image transmission (t=f) and placements.
local state = {
	placements = {},
	images = {},
	events = {},
	notices = {},
	doc_img_calls = 0,
	doc_img_events = {},
	render_jobs = {},
	peak_renders = 0,
	render_seq = 0,
}
_G.__drawio_e2e = state

local function now_ms()
	return math.floor(vim.uv.hrtime() / 1e6)
end

vim.notify = function(msg, level)
	state.notices[#state.notices + 1] = { msg = tostring(msg), level = level }
end

local next_id = 0
local backend = {
	config = { enabled = false, doc = { enabled = false } },
	setup = function() end,
	doc = {
		attach = function() end,
		_img = function(ctx)
			state.doc_img_calls = state.doc_img_calls + 1
			state.doc_img_events[#state.doc_img_events + 1] = {
				ts_ms = now_ms(),
				lang = ctx.lang,
				buf = ctx.buf,
				action = "wrote_snacks_cache",
			}
			return { src = "snacks-cache-write", lang = ctx.lang }
		end,
		find = function(_, cb)
			cb({})
		end,
	},
	placement = {
		new = function(buf, src, opts)
			local img = state.images[src]
			if not img then
				next_id = next_id + 1
				img = { id = next_id, src = src, sent = false, send_count = 0, placements = {} }
				state.images[src] = img
			end
			if not img.sent then
				img.sent = true
				img.send_count = img.send_count + 1
				state.events[#state.events + 1] = { ts_ms = now_ms(), kind = "send", id = img.id, src = src }
			end
			local placement = {
				buf = buf,
				src = src,
				opts = opts,
				img = img,
				closed = false,
			}
			img.placements[placement] = true
			state.events[#state.events + 1] = { ts_ms = now_ms(), kind = "place", id = img.id, src = src, pos = opts.pos }
			placement.close = function()
				if placement.closed then
					return
				end
				placement.closed = true
				img.placements[placement] = nil
				state.events[#state.events + 1] = { ts_ms = now_ms(), kind = "close", id = img.id, src = src }
				-- Mirrors snacks.image.image:del(): deletes terminal image on last close without clearing img.sent.
				if next(img.placements) == nil then
					state.events[#state.events + 1] = { ts_ms = now_ms(), kind = "delete_image", id = img.id, src = src }
				end
			end
			state.placements[#state.placements + 1] = placement
			return placement
		end,
	},
}

package.loaded["snacks"] = {
	did_setup = true,
	config = { image = {} },
	image = backend,
}

local drawio = require("drawiotoimg")
drawio.setup({
	auto_render = false,
	snacks = true,
	inline_svg = true,
	inline_fences = false,
	command = vim.env.DRAWIO_E2E_DRAWIO_CMD or "drawio",
	svg_command = vim.env.RSVG_CONVERT or "rsvg-convert",
})

-- Observe real render_service jobs (timing, bounded active workers, priority, outputs) without altering behavior.
local original_render = drawio.render
drawio.render = function(path, callback, settings, render_opts)
	state.render_seq = state.render_seq + 1
	local entry = {
		seq = state.render_seq,
		path = path,
		priority = render_opts and render_opts.priority == true or false,
		start_ms = now_ms(),
		active_at_start = 0,
		peak_active = state.peak_renders,
		max_png_rgba = settings and settings.max_png_rgba or nil,
		max_png_dimension = settings and settings.max_png_dimension or nil,
	}
	state.render_jobs[#state.render_jobs + 1] = entry
	local res = original_render(path, function(err)
		entry.end_ms = now_ms()
		entry.duration_ms = entry.end_ms - entry.start_ms
		entry.err = err and tostring(err) or nil
		entry.output_exists = vim.fn.filereadable(drawio.output(path)) == 1
		if callback then
			callback(err)
		end
	end, settings, render_opts)
	local active = drawio.services.render.state.active
	if active > state.peak_renders then
		state.peak_renders = active
	end
	entry.active_at_start = active
	entry.peak_active = state.peak_renders
	return res
end
