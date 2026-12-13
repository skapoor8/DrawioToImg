-- Inline Markdown SVG/Draw.io preview UI component composing InlineView and ScrollGuard.
local config = require("drawiotoimg.config")
local Component = require("drawiotoimg.ui.component")
local InlineView = require("drawiotoimg.ui.inline_view")
local ScrollGuard = require("drawiotoimg.ui.scroll_guard")
local diagram = require("drawiotoimg.utils.diagram")
local fence = require("drawiotoimg.utils.fence")
local png = require("drawiotoimg.utils.png")

local function read_settings(self)
	local s = self.state
	local snapshot = s.plugin.settings and s.plugin.settings() or diagram.snapshot(s.options)
	-- Apply tighter RGBA/dimension limits for inline previews to avoid exhausting terminal image storage.
	local inline_snapshot = vim.deepcopy(snapshot)
	local inline_rgba = s.options.inline_max_png_rgba or config.defaults.inline_max_png_rgba
	local inline_dim = s.options.inline_max_png_dimension or config.defaults.inline_max_png_dimension
	if inline_rgba and (not inline_snapshot.max_png_rgba or inline_rgba < inline_snapshot.max_png_rgba) then
		inline_snapshot.max_png_rgba = inline_rgba
	end
	if inline_dim and (not inline_snapshot.max_png_dimension or inline_dim < inline_snapshot.max_png_dimension) then
		inline_snapshot.max_png_dimension = inline_dim
	end
	return inline_snapshot
end

local function compute_editing(self, buf, blocks)
	local hidden = {}
	local current = vim.api.nvim_get_current_buf() == buf
	local row = current and vim.api.nvim_win_get_cursor(0)[1] or -1
	local mode = vim.api.nvim_get_mode().mode
	for index, block in ipairs(blocks) do
		local policy = self.state.options.inline_source_visible
		local reveal
		if type(policy) == "function" then
			reveal = policy(buf, block.first, block.last)
		end
		if reveal == nil then
			reveal = current
				and (mode:sub(1, 1) == "i" or mode:sub(1, 1) == "R")
				and row >= block.first
				and row <= block.last
		end
		if reveal then
			hidden[index] = true
		end
	end
	return hidden
end

local function viewport_ranges(buf)
	local ranges = {}
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		local info = vim.fn.getwininfo(win)[1]
		if info then
			local height = math.max(1, info.height or 40)
			local topline = math.max(1, info.topline or 1)
			local botline = math.max(info.botline or topline, topline + height)
			local margin = math.max(10, height)
			ranges[#ranges + 1] = {
				core_from = topline,
				core_to = botline,
				from = math.max(1, topline - margin),
				to = botline + margin,
			}
		end
	end
	return ranges
end

local function block_in_ranges(block, ranges)
	local in_window, in_core = false, false
	for _, r in ipairs(ranges) do
		if block.last >= r.from and block.first <= r.to then
			in_window = true
		end
		if block.last >= r.core_from and block.first <= r.core_to then
			in_core = true
		end
	end
	return in_window, in_core
end

local function cached_blocks_and_fences(self, buf)
	local tick = vim.api.nvim_buf_get_changedtick(buf)
	local options = self.state.options
	local inline_fences = options and options.inline_fences == true
	local buf_state = self:get_state(buf)
	if buf_state and buf_state.tick == tick and buf_state.inline_fences == inline_fences and buf_state.blocks then
		return buf_state.blocks, buf_state.fences
	end
	return fence.blocks(vim.api.nvim_buf_get_lines(buf, 0, -1, false), inline_fences)
end

-- Intercept Snacks.image.doc._img before it writes duplicate cache files to disk for owned blocks or fenced examples.
local function owns_ctx(self, ctx)
	local options = self.state.options
	if type(ctx) ~= "table" or not options or not options.snacks then
		return false
	end
	local buf = ctx.buf
	if
		not buf
		or not vim.api.nvim_buf_is_valid(buf)
		or not vim.api.nvim_buf_is_loaded(buf)
		or vim.bo[buf].filetype ~= "markdown"
	then
		return false
	end
	local pos = ctx.pos or ctx.src or ctx.content
	if not pos or not pos.node then
		return false
	end
	local ok, range6 = pcall(vim.treesitter.get_range, pos.node, buf, pos.meta)
	if not ok or type(range6) ~= "table" then
		return false
	end
	local row_start = range6[1] + 1
	local row_end = range6[4] + 1
	if range6[4] > 0 and range6[5] == 0 then
		row_end = row_end - 1
	end
	local meta = ctx.meta or {}
	local kind = meta["image.type"]
	if not kind and meta["image.ext"] then
		kind = tostring(meta["image.ext"]):match("^(%w+)%.")
	end
	local blocks, fences = cached_blocks_and_fences(self, buf)
	for _, f in ipairs(fences) do
		if row_start >= f.first and row_start <= f.last then
			if
				kind == "image"
				or row_start > f.first
				or (not options.inline_fences and (f.lang == "svg" or f.lang == "drawio"))
			then
				return true
			end
		end
	end
	if options.inline_svg then
		for _, block in ipairs(blocks) do
			if row_start >= block.first and row_end <= block.last then
				return true
			end
		end
	end
	return false
end

local function schedule_render_all(self, delay)
	self.state.generation = self.state.generation + 1
	local current = self.state.generation
	vim.defer_fn(function()
		if not self.state.enabled or current ~= self.state.generation then
			return
		end
		for _, buf in ipairs(vim.api.nvim_list_bufs()) do
			self:render(buf)
		end
	end, delay or 150)
end

local function schedule_viewport_render(self, buf)
	self.state.scroll_generation = self.state.scroll_generation + 1
	local current = self.state.scroll_generation
	vim.defer_fn(function()
		if not self.state.enabled or current ~= self.state.scroll_generation then
			return
		end
		if vim.api.nvim_buf_is_valid(buf) then
			self:render(buf)
		end
	end, 50)
end

local InlinePreview = Component.define({
	name = "InlinePreview",
	initial_state = function(deps)
		return {
			enabled = false,
			attached = false,
			generation = 0,
			scroll_generation = 0,
			plugin = nil,
			options = nil,
			plugin_dir = nil,
			image = nil,
			original_find = nil,
			wrapped_find = nil,
			original_img = nil,
			wrapped_img = nil,
			rendering = {},
			render_errors = {},
			view = deps.view or InlineView.new(),
			scroll_guard = deps.scroll_guard or ScrollGuard.new(),
		}
	end,
	render = function(self, buf)
		local s = self.state
		if not s.enabled then
			return
		end
		if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf) then
			return
		end
		if not s.options.inline_svg or not s.options.snacks or vim.bo[buf].filetype ~= "markdown" then
			self:unmount(buf)
			return
		end
		local wins = vim.fn.win_findbuf(buf)
		if #wins == 0 then
			self:unmount(buf)
			return
		end
		local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
		local tick = vim.api.nvim_buf_get_changedtick(buf)
		local previous = self:get_state(buf)
		local inline_fences = s.options.inline_fences == true
		local blocks, fences
		if previous and previous.tick == tick and previous.inline_fences == inline_fences and previous.blocks then
			blocks, fences = previous.blocks, previous.fences
		else
			blocks, fences = fence.blocks(lines, inline_fences)
		end
		local visible_source = compute_editing(self, buf, blocks)
		local ranges = viewport_ranges(buf)
		local ok, snapshot = pcall(read_settings, self)
		if not ok then
			if type(self.deps.on_error) == "function" then
				self.deps.on_error(tostring(snapshot))
			end
			return
		end
		local width, height = s.view:bounds(buf)
		local theme = vim.o.background
		local config_sig = self:key("", snapshot)
		local signature = vim.inspect({
			tick,
			wins,
			ranges,
			width,
			height,
			visible_source,
			theme,
			inline_fences,
			config_sig,
		})
		-- Keep extmarks and virtual rows stable when viewport, edits, and settings are unchanged.
		if previous and previous.signature == signature then
			return
		end

		local buf_state = previous or self:mount(buf)
		buf_state.blocks = blocks
		buf_state.fences = fences
		buf_state.editing = visible_source
		buf_state.tick = tick
		buf_state.signature = signature
		buf_state.theme = theme
		buf_state.inline_fences = inline_fences

		-- Collect only blocks within the active viewport window and not hidden for editing.
		local targets = {}
		local keep_ids = {}
		for index, block in ipairs(blocks) do
			if block.content ~= "" and not visible_source[index] then
				local in_window, in_core = block_in_ranges(block, ranges)
				if in_window then
					local block_id = block.first .. ":" .. block.last .. ":" .. (block.fenced and "f" or "r")
					keep_ids[block_id] = true
					targets[#targets + 1] = {
						index = index,
						id = block_id,
						block = block,
						in_core = in_core,
					}
				end
			end
		end

		-- Unmount only blocks that moved out of the viewport or entered edit mode; keep unchanged siblings live.
		s.view:sync_blocks(buf, keep_ids)
		if not s.view:has_images(buf) then
			s.scroll_guard:unmount(buf)
		end

		-- Process visible core-viewport blocks before margin blocks.
		table.sort(targets, function(a, b)
			if a.in_core ~= b.in_core then
				return a.in_core
			end
			return a.index < b.index
		end)

		local dir = vim.fn.stdpath("cache") .. "/drawiotoimg/inline"
		for _, target in ipairs(targets) do
			local block = target.block
			local key = self:key(block.content, snapshot)
			vim.fn.mkdir(dir, "p")
			local base = dir .. "/" .. key
			local source_path = base .. block.ext
			local png_path = diagram.output(source_path)

			local function display(err)
				local current_state = self:get_state(buf)
				if not current_state or not vim.api.nvim_buf_is_valid(buf) then
					return
				end
				if err then
					local entry
					if type(err) == "table" and err.lines then
						entry = err
					elseif type(err) == "table" then
						entry = { lines = err, raw = table.concat(err, "\n") }
					else
						local raw = tostring(err)
						entry = { lines = fence.format_error(raw), raw = raw }
					end
					s.render_errors[source_path] = entry
					if
						tick ~= vim.api.nvim_buf_get_changedtick(buf)
						or theme ~= vim.o.background
						or current_state.editing[target.index]
					then
						return
					end
					if not block_in_ranges(block, viewport_ranges(buf)) then
						return
					end
					s.view:render(buf, {
						kind = "error",
						id = target.id,
						block = block,
						error_lines = entry.lines,
						raw_error = entry.raw,
					})
					return
				end
				s.render_errors[source_path] = nil
				if
					tick ~= vim.api.nvim_buf_get_changedtick(buf)
					or theme ~= vim.o.background
					or current_state.editing[target.index]
				then
					return
				end
				if not block_in_ranges(block, viewport_ranges(buf)) then
					return
				end
				s.scroll_guard:mount(buf)
				s.view:render(buf, {
					kind = "image",
					id = target.id,
					block = block,
					lines = lines,
					png_path = png_path,
					backend = s.image,
				})
			end

			if png.valid_png(png_path) then
				display()
			elseif s.render_errors[source_path] then
				display(s.render_errors[source_path])
			else
				if vim.fn.filereadable(source_path) == 0 then
					vim.fn.writefile(vim.split(block.content, "\n"), source_path)
				end
				if s.rendering[source_path] then
					s.rendering[source_path][#s.rendering[source_path] + 1] = display
				else
					s.rendering[source_path] = { display }
					s.plugin.render(source_path, function(err)
						local callbacks = s.rendering[source_path] or {}
						s.rendering[source_path] = nil
						for _, callback in ipairs(callbacks) do
							callback(err)
						end
					end, snapshot, { priority = target.in_core, silent = true })
				end
			end
		end
	end,
	unmount = function(self, buf)
		self.state.scroll_guard:unmount(buf)
		self.state.view:unmount(buf)
	end,
	methods = {
		key = function(self, content, snapshot)
			return diagram.key(content, snapshot or read_settings(self))
		end,

		bounds = function(self, buf)
			return self.state.view:bounds(buf)
		end,

		open_error = function(self, buf, row)
			return self.state.view:open_error_float(buf, row)
		end,

		filter = function(self, buf, matches)
			local options = self.state.options
			if
				not options
				or not options.snacks
				or not vim.api.nvim_buf_is_valid(buf)
				or vim.bo[buf].filetype ~= "markdown"
			then
				return matches
			end
			return fence.filter_matches(vim.api.nvim_buf_get_lines(buf, 0, -1, false), matches, options)
		end,

		refresh = function(self)
			if not self.state.enabled then
				return
			end
			for _, buf in ipairs(vim.api.nvim_list_bufs()) do
				if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "markdown" then
					self:render(buf)
				end
			end
		end,

		visibility = function(self, buf)
			local buf_state = self:get_state(buf)
			if
				buf_state
				and buf_state.blocks
				and not vim.deep_equal(compute_editing(self, buf, buf_state.blocks), buf_state.editing)
			then
				-- Diff placements per block so only the edited block hides while siblings stay mounted.
				self:render(buf)
			end
		end,

		stop = function(self)
			local s = self.state
			s.enabled = false
			s.attached = false
			s.generation = s.generation + 1
			s.scroll_generation = s.scroll_generation + 1
			s.render_errors = {}
			pcall(vim.api.nvim_del_augroup_by_name, "DrawioToImgInline")
			self:unmount_all()
			if s.image and s.image.doc then
				if s.wrapped_find and s.image.doc.find == s.wrapped_find then
					s.image.doc.find = s.original_find
					s.original_find, s.wrapped_find = nil, nil
				end
				if s.wrapped_img and s.image.doc._img == s.wrapped_img then
					s.image.doc._img = s.original_img
					s.original_img, s.wrapped_img = nil, nil
				end
			end
		end,

		configure = function(self, renderer, opts, root, backend)
			local s = self.state
			if s.image ~= backend then
				self:stop()
				s.original_find, s.wrapped_find = nil, nil
				s.original_img, s.wrapped_img = nil, nil
			end
			s.plugin, s.options, s.plugin_dir, s.image = renderer, opts, root, backend
			if not opts.snacks then
				self:stop()
				return
			end
			-- Keep Snacks previews for blocks and document types this component cannot handle.
			-- Another plugin may wrap our finder or _img. Keep our existing wrappers in that chain.
			if not s.wrapped_img and type(s.image.doc._img) == "function" then
				s.original_img = s.image.doc._img
				local previous_img = s.original_img
				s.wrapped_img = function(ctx)
					if owns_ctx(self, ctx) then
						return nil
					end
					return previous_img(ctx)
				end
				s.image.doc._img = s.wrapped_img
			end
			if not s.wrapped_find and type(s.image.doc.find) == "function" then
				s.original_find = s.image.doc.find
				local previous = s.original_find
				s.wrapped_find = function(buf, callback, find_opts)
					return previous(buf, function(matches)
						callback(self:filter(buf, matches))
					end, find_opts)
				end
				s.image.doc.find = s.wrapped_find
			end
			if not opts.inline_svg then
				s.enabled = false
				s.attached = false
				s.generation = s.generation + 1
				s.scroll_generation = s.scroll_generation + 1
				s.render_errors = {}
				pcall(vim.api.nvim_del_augroup_by_name, "DrawioToImgInline")
				self:unmount_all()
				return
			end
			s.enabled = true
			if s.attached then
				schedule_render_all(self)
				return
			end
			s.attached = true
			local group = vim.api.nvim_create_augroup("DrawioToImgInline", { clear = true })
			vim.api.nvim_create_autocmd({
				"BufEnter",
				"BufWinEnter",
				"FileType",
				"TextChanged",
				"TextChangedI",
				"BufWritePost",
				"FileChangedShellPost",
				"FocusGained",
				"WinResized",
				"ColorScheme",
			}, {
				group = group,
				callback = function()
					schedule_render_all(self)
				end,
			})
			vim.api.nvim_create_autocmd("WinScrolled", {
				group = group,
				callback = function(ev)
					if vim.api.nvim_buf_is_valid(ev.buf) and vim.bo[ev.buf].filetype == "markdown" then
						schedule_viewport_render(self, ev.buf)
					end
				end,
			})
			vim.api.nvim_create_autocmd("OptionSet", {
				group = group,
				pattern = "background",
				callback = function()
					schedule_render_all(self)
				end,
			})
			vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "ModeChanged" }, {
				group = group,
				callback = function()
					self:visibility(vim.api.nvim_get_current_buf())
				end,
			})
			vim.api.nvim_create_autocmd({ "BufWipeout", "BufWinLeave" }, {
				group = group,
				callback = function(ev)
					self:unmount(ev.buf)
					schedule_render_all(self)
				end,
			})
			schedule_render_all(self)
		end,
	},
})

return InlinePreview
