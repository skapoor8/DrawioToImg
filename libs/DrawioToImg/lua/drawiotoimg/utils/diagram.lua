-- Pure Draw.io/SVG support policy, settings snapshot, SVG dimension extraction, and CLI argument builder.
local png = require("drawiotoimg.utils.png")

local M = {}

M.MACOS_DRAWIO_PATH = "/Applications/draw.io.app/Contents/MacOS/draw.io"

local function parse_svg_length(value)
	if type(value) ~= "string" then
		return nil
	end
	local trimmed = vim.trim(value)
	if trimmed:match("%%$") then
		return nil
	end
	local num = tonumber(trimmed:match("^(%d+%.?%d*)"))
	if not num or num <= 0 then
		return nil
	end
	return num
end

function M.snapshot(options)
	local copy = vim.deepcopy(options)
	if
		copy.command == "drawio"
		and vim.fn.executable("drawio") == 0
		and vim.fn.executable(M.MACOS_DRAWIO_PATH) == 1
	then
		copy.command = M.MACOS_DRAWIO_PATH
	end
	return copy
end

function M.supported(path)
	if type(path) ~= "string" then
		return false
	end
	return path:match("%.drawio$") ~= nil
		or path:match("%.drawio%.svg$") ~= nil
		or (
			path:match("%.svg$") ~= nil
			and (path:match("/diagrams/") ~= nil or path:match("^diagrams/") ~= nil)
			and vim.fn.filereadable((path:gsub("%.svg$", ".mmd"))) == 0
		)
end

function M.output(path)
	-- Preserve .drawio in the output name so diagram.svg and diagram.drawio never collide.
	return path:match("%.svg$") and path:gsub("%.svg$", ".png") or path .. ".png"
end

function M.source_ext(path)
	if path:match("%.drawio%.svg$") then
		return ".drawio.svg"
	end
	if path:match("%.drawio$") then
		return ".drawio"
	end
	return ".svg"
end

function M.key(content, settings)
	return vim.fn.sha256(content .. vim.inspect({
		settings.command,
		settings.svg_command,
		settings.scale,
		settings.timeout,
		settings.max_png_rgba,
		settings.max_png_dimension,
	}))
end

function M.svg_dimensions(svg_text)
	if type(svg_text) ~= "string" then
		return nil, nil
	end
	local open_tag = svg_text:match("<svg%f[%s>][^>]*>")
	if not open_tag then
		return nil, nil
	end
	local viewbox = open_tag:match('[%s]viewBox%s*=%s*"([^"]+)"') or open_tag:match("[%s]viewBox%s*=%s*'([^']+)'")
	if viewbox then
		local parts = vim.split(vim.trim(viewbox), "[%s,]+", { trimempty = true })
		local vw, vh = tonumber(parts[3]), tonumber(parts[4])
		if vw and vh and vw > 0 and vh > 0 then
			return vw, vh
		end
	end
	local w_attr = open_tag:match('[%s]width%s*=%s*"([^"]+)"') or open_tag:match("[%s]width%s*=%s*'([^']+)'")
	local h_attr = open_tag:match('[%s]height%s*=%s*"([^"]+)"') or open_tag:match("[%s]height%s*=%s*'([^']+)'")
	local w, h = parse_svg_length(w_attr), parse_svg_length(h_attr)
	if w and h then
		return w, h
	end
	return nil, nil
end

function M.scale_for_source(ext, source_text, settings)
	if (ext == ".svg" or ext == ".drawio.svg") and source_text then
		local width, height = M.svg_dimensions(source_text)
		return png.scale(width, height, settings.scale, settings.max_png_rgba, settings.max_png_dimension)
	end
	return settings.scale
end

function M.build_args(ext, settings, input, output_path, scale)
	local effective_scale = scale or settings.scale
	if ext == ".svg" then
		return {
			settings.svg_command,
			"--format=png",
			"--zoom=" .. tostring(effective_scale),
			"--output=" .. output_path,
			input,
		}
	end
	return {
		settings.command,
		"--export",
		"--format",
		"png",
		"--scale",
		tostring(effective_scale),
		"--output",
		output_path,
		input,
	}
end

return M
