-- Configuration defaults, validation, and directory exclusion constants.
local M = {}

M.EXCLUDED_DIRS = {
	[".git"] = true,
	node_modules = true,
	target = true,
	[".cache"] = true,
}

M.defaults = {
	command = "drawio",
	svg_command = "rsvg-convert",
	auto_render = true,
	snacks = true,
	inline_svg = true,
	inline_fences = false,
	scale = 2,
	max_png_rgba = 12 * 1024 * 1024,
	max_png_dimension = 2400,
	inline_max_png_rgba = 4 * 1024 * 1024,
	inline_max_png_dimension = 1600,
	max_concurrency = 3,
	timeout = 120000,
}

function M.merge(current, opts)
	local base = current or vim.deepcopy(M.defaults)
	local updated = vim.tbl_extend("force", base, opts or {})
	assert(type(updated.scale) == "number" and updated.scale > 0, "scale must be positive")
	assert(type(updated.timeout) == "number" and updated.timeout > 0, "timeout must be positive")
	assert(
		type(updated.max_concurrency) == "number" and updated.max_concurrency >= 1,
		"max_concurrency must be a positive number"
	)
	assert(type(updated.max_png_rgba) == "number" and updated.max_png_rgba > 0, "max_png_rgba must be positive")
	assert(
		type(updated.max_png_dimension) == "number" and updated.max_png_dimension > 0,
		"max_png_dimension must be positive"
	)
	assert(
		type(updated.inline_max_png_rgba) == "number" and updated.inline_max_png_rgba > 0,
		"inline_max_png_rgba must be positive"
	)
	assert(
		type(updated.inline_max_png_dimension) == "number" and updated.inline_max_png_dimension > 0,
		"inline_max_png_dimension must be positive"
	)
	return updated
end

return M
