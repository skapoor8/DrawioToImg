-- Buffer UI component owning per-block fence conceal extmarks, error virtual lines, and Snacks placements.
local Component = require("drawiotoimg.ui.component")

local fences_ns = vim.api.nvim_create_namespace("drawiotoimg.fences")
local errors_ns = vim.api.nvim_create_namespace("drawiotoimg.errors")

local function ensure_error_hl()
	vim.api.nvim_set_hl(0, "DrawioToImgError", { default = true, link = "DiagnosticError" })
end

ensure_error_hl()
vim.diagnostic.config({ virtual_text = false, signs = false, underline = false }, errors_ns)

local function sync_diagnostics(buf, state)
	if not vim.api.nvim_buf_is_valid(buf) then
		return
	end
	local diagnostics = {}
	for _, entry in pairs(state.blocks) do
		if entry.kind == "error" then
			diagnostics[#diagnostics + 1] = {
				lnum = math.max(0, entry.first - 1),
				end_lnum = math.max(0, entry.last - 1),
				col = 0,
				severity = vim.diagnostic.severity.ERROR,
				source = "DrawioToImg",
				message = entry.raw_error or table.concat(entry.error_lines or {}, "\n"),
			}
		end
	end
	table.sort(diagnostics, function(a, b)
		return a.lnum < b.lnum
	end)
	vim.diagnostic.set(errors_ns, buf, diagnostics)
end

local function compute_bounds(buf)
	local width, height = 80, 40
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		local info = vim.fn.getwininfo(win)[1]
		-- Reserve sign/number columns and margins; Snacks fits the PNG proportionally.
		width = math.min(width, info.width - info.textoff - 2)
		height = math.min(height, info.height - 4)
	end
	return math.max(1, width), math.max(1, height)
end

local function apply_conceal(buf, state)
	-- Conceal must remain active on the cursor line in normal mode.
	-- Restore the user's window settings when source editing resumes or we detach.
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		if not state.windows[win] then
			local level, cursor = vim.wo[win].conceallevel, vim.wo[win].concealcursor
			local applied_level = math.max(2, level)
			local applied_cursor = cursor:find("n", 1, true) and cursor or cursor .. "n"
			state.windows[win] = {
				level = level,
				cursor = cursor,
				applied_level = applied_level,
				applied_cursor = applied_cursor,
			}
			vim.wo[win].conceallevel, vim.wo[win].concealcursor = applied_level, applied_cursor
		end
	end
end

local function restore_conceal(state)
	for win, saved in pairs(state.windows) do
		if vim.api.nvim_win_is_valid(win) then
			if vim.wo[win].conceallevel == saved.applied_level then
				vim.wo[win].conceallevel = saved.level
			end
			if vim.wo[win].concealcursor == saved.applied_cursor then
				vim.wo[win].concealcursor = saved.cursor
			end
		end
		state.windows[win] = nil
	end
end

local function has_image_blocks(state)
	for _, entry in pairs(state.blocks) do
		if entry.kind == "image" then
			return true
		end
	end
	return false
end

local function close_placement(placement)
	if not placement then
		return
	end
	local img = placement.img
	placement:close()
	-- Snacks deletes the terminal image on last placement close without clearing img.sent.
	if img and img.sent and (not img.placements or next(img.placements) == nil) then
		img.sent = false
	end
end

local function remove_block_entry(buf, state, id)
	local entry = state.blocks[id]
	if not entry then
		return
	end
	state.blocks[id] = nil
	close_placement(entry.placement)
	if vim.api.nvim_buf_is_valid(buf) then
		for _, mark_id in ipairs(entry.fence_marks or {}) do
			pcall(vim.api.nvim_buf_del_extmark, buf, fences_ns, mark_id)
		end
		if entry.error_mark then
			pcall(vim.api.nvim_buf_del_extmark, buf, errors_ns, entry.error_mark)
		end
	end
	if not has_image_blocks(state) then
		restore_conceal(state)
	end
	sync_diagnostics(buf, state)
end

local InlineView = Component.define({
	name = "InlineView",
	initial_buffer_state = function()
		return {
			blocks = {},
			windows = {},
		}
	end,
	render = function(_, buf, state, props)
		if type(props) ~= "table" then
			return nil
		end
		local id = props.id or (props.block.first .. ":" .. props.block.last)
		local existing = state.blocks[id]

		if props.kind == "error" then
			local raw_error = props.raw_error or table.concat(props.error_lines or {}, "\n")
			if
				existing
				and existing.kind == "error"
				and existing.last == props.block.last
				and existing.raw_error == raw_error
				and vim.deep_equal(existing.error_lines, props.error_lines)
			then
				return existing.error_mark
			end
			remove_block_entry(buf, state, id)
			ensure_error_hl()
			local virt_lines = {}
			for idx, text in ipairs(props.error_lines) do
				local prefix = idx == 1 and "! " or "  "
				virt_lines[idx] = { { prefix .. text, "DrawioToImgError" } }
			end
			local mark_id = vim.api.nvim_buf_set_extmark(buf, errors_ns, props.block.last - 1, 0, {
				virt_lines = virt_lines,
			})
			state.blocks[id] = {
				kind = "error",
				first = props.block.first,
				last = props.block.last,
				error_lines = vim.deepcopy(props.error_lines),
				raw_error = raw_error,
				error_mark = mark_id,
			}
			sync_diagnostics(buf, state)
			return mark_id
		end

		if props.kind == "image" then
			local width, height = compute_bounds(buf)
			local fenced = props.block.fenced == true
			if
				existing
				and existing.kind == "image"
				and existing.png_path == props.png_path
				and existing.first == props.block.first
				and existing.last == props.block.last
				and existing.fenced == fenced
				and existing.width == width
				and existing.height == height
			then
				apply_conceal(buf, state)
				return existing.placement
			end
			remove_block_entry(buf, state, id)
			apply_conceal(buf, state)
			local fence_marks = {}
			if fenced then
				for _, row in ipairs({ props.block.first, props.block.last }) do
					fence_marks[#fence_marks + 1] = vim.api.nvim_buf_set_extmark(
						buf,
						fences_ns,
						row - 1,
						0,
						{ end_col = #(props.lines[row] or ""), conceal = "" }
					)
				end
			end
			local first_row = props.block.first + (fenced and 1 or 0)
			local last_row = props.block.last - (fenced and 1 or 0)
			local placement = props.backend.placement.new(buf, props.png_path, {
				pos = { first_row, 0 },
				-- Fence delimiters may have conceal_lines from Markdown highlighting.
				-- Anchor and reserve image rows on visible content instead.
				range = { first_row, 0, last_row, #(props.lines[last_row] or "") },
				inline = true,
				conceal = true,
				type = "chart",
				max_width = width,
				max_height = height,
			})
			state.blocks[id] = {
				kind = "image",
				first = props.block.first,
				last = props.block.last,
				fenced = fenced,
				png_path = props.png_path,
				width = width,
				height = height,
				fence_marks = fence_marks,
				placement = placement,
			}
			return placement
		end

		error("Unknown InlineView render kind: " .. tostring(props.kind), 0)
	end,
	unmount = function(_, buf, state)
		local ids = {}
		for id in pairs(state.blocks) do
			ids[#ids + 1] = id
		end
		for _, id in ipairs(ids) do
			remove_block_entry(buf, state, id)
		end
		restore_conceal(state)
		if vim.api.nvim_buf_is_valid(buf) then
			vim.api.nvim_buf_clear_namespace(buf, fences_ns, 0, -1)
			vim.api.nvim_buf_clear_namespace(buf, errors_ns, 0, -1)
			vim.diagnostic.reset(errors_ns, buf)
		end
	end,
	methods = {
		bounds = function(_, buf)
			return compute_bounds(buf)
		end,

		remove_block = function(self, buf, id)
			local state = self:get_state(buf)
			if state then
				remove_block_entry(buf, state, id)
			end
		end,

		sync_blocks = function(self, buf, keep_ids)
			local state = self:get_state(buf)
			if not state then
				return
			end
			local stale = {}
			for id in pairs(state.blocks) do
				if not keep_ids[id] then
					stale[#stale + 1] = id
				end
			end
			for _, id in ipairs(stale) do
				remove_block_entry(buf, state, id)
			end
		end,

		has_images = function(self, buf)
			local state = self:get_state(buf)
			return state ~= nil and has_image_blocks(state)
		end,

		open_error_float = function(self, buf, row)
			local state = self:get_state(buf)
			if not state then
				return false, "No DrawioToImg inline errors in this buffer"
			end
			local target, best_dist
			for _, entry in pairs(state.blocks) do
				if entry.kind == "error" then
					if row and row >= entry.first and row <= entry.last then
						target = entry
						break
					end
					local dist = row and math.min(math.abs(row - entry.first), math.abs(row - entry.last)) or 0
					if not target or dist < best_dist then
						target, best_dist = entry, dist
					end
				end
			end
			if not target then
				return false, "No DrawioToImg inline errors in this buffer"
			end
			local text = target.raw_error or table.concat(target.error_lines or {}, "\n")
			local lines = vim.split(text, "\n", { plain = true })
			local max_len = 32
			for _, line in ipairs(lines) do
				max_len = math.max(max_len, vim.fn.strdisplaywidth(line))
			end
			local width = math.min(math.max(40, max_len + 2), math.max(40, vim.o.columns - 8))
			local height = math.min(math.max(1, #lines), math.max(4, vim.o.lines - 6))
			local err_buf = vim.api.nvim_create_buf(false, true)
			vim.api.nvim_buf_set_lines(err_buf, 0, -1, false, lines)
			vim.bo[err_buf].buftype = "nofile"
			vim.bo[err_buf].bufhidden = "wipe"
			vim.bo[err_buf].modifiable = false
			vim.bo[err_buf].filetype = "text"
			local win = vim.api.nvim_open_win(err_buf, true, {
				relative = "cursor",
				row = 1,
				col = 0,
				width = width,
				height = height,
				style = "minimal",
				border = "rounded",
				title = " DrawioToImg Error ",
				title_pos = "left",
				focusable = true,
			})
			vim.wo[win].wrap = true
			for _, key in ipairs({ "q", "<Esc>" }) do
				vim.keymap.set("n", key, function()
					if vim.api.nvim_win_is_valid(win) then
						vim.api.nvim_win_close(win, true)
					end
				end, { buffer = err_buf, silent = true, desc = "DrawioToImg: close error float" })
			end
			return true, win, err_buf
		end,
	},
})

return InlineView
