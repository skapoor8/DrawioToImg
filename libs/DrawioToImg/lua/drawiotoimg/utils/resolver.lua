-- Stateless local Draw.io/SVG link resolver returning bounded versioned PNG cache symlinks.
local diagram = require("drawiotoimg.utils.diagram")
local uv = vim.uv

local M = {}

-- Resolve symlink chains before naming cached PNGs. Chained resolvers must not
-- keep appending cache prefixes to a basename on every refresh.
function M.cache_png(path)
	if type(path) ~= "string" or path:match("^%a[%w+.-]*:") or not path:lower():match("%.png$") then
		return path
	end
	local source = uv.fs_realpath(path)
	local stat = source and uv.fs_stat(source)
	if not stat or stat.type ~= "file" then
		return path
	end
	local cache = vim.fn.stdpath("cache") .. "/drawiotoimg"
	local version = vim.fn.sha256(source .. stat.mtime.sec .. stat.mtime.nsec .. stat.size)
	local cached = cache .. "/" .. version .. ".png"
	if not uv.fs_stat(cached) then
		vim.fn.mkdir(cache, "p")
		if not uv.fs_symlink(source, cached) then
			return source
		end
	end
	return cached
end

function M.source_signature(path)
	local stat = uv.fs_stat(path)
	if not stat or stat.type ~= "file" then
		return nil
	end
	return stat.mtime.sec .. ":" .. stat.mtime.nsec .. ":" .. stat.size
end

-- Only claim supported Draw.io/SVG source files; other resolvers (including MmdToImg) retain ownership.
function M.resolve(file, src, on_stale)
	if type(src) ~= "string" or src:match("^%a[%w+.-]*:") or src:sub(1, 2) == "//" then
		return nil
	end
	local path = vim.fs.normalize(src:sub(1, 1) == "/" and src or vim.fs.dirname(file) .. "/" .. src)
	if not diagram.supported(path) or vim.fn.filereadable(path) ~= 1 then
		return nil
	end
	local output = diagram.output(path)
	local stat, source = uv.fs_stat(output), uv.fs_stat(path)
	local is_stale = not stat
		or (
			source
			and (
				stat.mtime.sec < source.mtime.sec
				or (stat.mtime.sec == source.mtime.sec and stat.mtime.nsec < source.mtime.nsec)
			)
		)
	if is_stale and type(on_stale) == "function" then
		local source_sig = source and (source.mtime.sec .. ":" .. source.mtime.nsec .. ":" .. source.size) or nil
		on_stale(path, source_sig)
	end
	if not stat then
		return nil
	end
	return M.cache_png(output)
end

return M
