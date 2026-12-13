-- Pure Markdown inline SVG/Draw.io block parser, Snacks match filter, and render error formatter.
local M = {}

-- Extract concise error lines and strip noisy stack frames.
function M.format_error(err)
	local details = {}
	for _, raw in ipairs(vim.split(tostring(err or ""), "\n", { plain = true })) do
		local trimmed = vim.trim(raw)
		if trimmed ~= "" and not raw:match("^%s+at%s") then
			details[#details + 1] = raw:gsub("%s+$", "")
			if #details == 6 then
				break
			end
		end
	end
	local lines = { "DrawioToImg: Diagram render failed" }
	if #details == 0 then
		lines[2] = "Unknown render error"
	else
		vim.list_extend(lines, details)
	end
	return lines
end

-- Parse raw SVG and opted-in fences without requiring Treesitter, ignoring nested examples.
function M.blocks(lines, render_fences)
	local blocks, fences, fence, raw, list_indent = {}, {}, nil, nil, nil
	for row, line in ipairs(lines) do
		if not fence and not raw then
			local spaces = #(line:match("^ *") or "")
			if list_indent and line:find("%S") and spaces < list_indent then
				list_indent = nil
			end
			local leading, marker = line:match("^( *)([-+*]%s+)")
			if not marker then
				leading, marker = line:match("^( *)(%d+[.)]%s+)")
			end
			if marker then
				list_indent = list_indent or (#leading + #marker)
			end
		end
		local indent, marker, info = line:match("^( *)([`~]+)(.*)$")
		if
			not raw
			and marker
			and not list_indent
			and #indent <= 3
			and #marker >= 3
			and not marker:find("[^" .. marker:sub(1, 1) .. "]")
		then
			if not fence then
				local lang = vim.trim(info)
				fence = { first = row, marker = marker, lang = lang, indent = #indent }
			elseif marker:sub(1, 1) == fence.marker:sub(1, 1) and #marker >= #fence.marker and vim.trim(info) == "" then
				fences[#fences + 1] = { first = fence.first, last = row, lang = fence.lang }
				if render_fences and (fence.lang == "svg" or fence.lang == "drawio") and row > fence.first + 1 then
					local content = {}
					for i = fence.first + 1, row - 1 do
						content[#content + 1] = lines[i]:gsub("^" .. string.rep(" ", fence.indent), "", 1)
					end
					blocks[#blocks + 1] = {
						first = fence.first,
						last = row,
						content = table.concat(content, "\n"),
						ext = fence.lang == "svg" and ".svg" or ".drawio",
						fenced = true,
					}
				end
				fence = nil
			end
		elseif not fence and not list_indent then
			-- Only standalone SVG elements; do not consume surrounding prose or quoted examples.
			if not raw and line:match("^ ? ? ?<svg[%s>]") then
				raw = row
			end
			if raw and line:match("</svg>%s*$") then
				local content = table.concat(vim.list_slice(lines, raw, row), "\n")
				blocks[#blocks + 1] = { first = raw, last = row, content = content, ext = ".svg", fenced = false }
				raw = nil
			end
		end
	end
	if fence then
		fences[#fences + 1] = { first = fence.first, last = #lines, lang = fence.lang }
	end
	return blocks, fences
end

-- Filter Snacks document matches so code examples and DrawioToImg-owned blocks are not duplicated.
function M.filter_matches(lines, matches, opts)
	opts = opts or {}
	local blocks, fences = M.blocks(lines, opts.inline_fences)
	return vim.tbl_filter(function(match)
		local range = match.range
		if not range then
			return true
		end
		for _, fence in ipairs(fences) do
			if range[1] >= fence.first and range[1] <= fence.last then
				-- Preserve native charts that span their own top-level fence (e.g. math
				-- and Mermaid), but never image links or nested charts inside examples.
				if
					match.type == "image"
					or range[1] > fence.first
					or (not opts.inline_fences and (fence.lang == "svg" or fence.lang == "drawio"))
				then
					return false
				end
			end
		end
		if opts.inline_svg then
			for _, block in ipairs(blocks) do
				-- Own Snacks' HTML match for raw SVG and opted-in fences, avoiding duplicates.
				if range[1] >= block.first and range[3] <= block.last then
					return false
				end
			end
		end
		return true
	end, matches)
end

return M
