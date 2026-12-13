-- Validate Lua syntax, static one-way import boundaries, vim.notify isolation, and absence of legacy shims.
for _, dir in ipairs({ "lua", "tests" }) do
	for _, path in
		ipairs(vim.fs.find(function(name)
			return name:match("%.lua$") ~= nil
		end, { path = dir, type = "file", limit = math.huge }))
	do
		assert(loadfile(path))
	end
end

for _, shim in ipairs({ "lua/drawiotoimg/inline.lua", "lua/drawiotoimg/scroll.lua" }) do
	assert(vim.fn.filereadable(shim) == 0, "Legacy compatibility shim must not exist: " .. shim)
end

local function read_source(path)
	return table.concat(vim.fn.readfile(path), "\n")
end

local function check_boundaries(path, forbidden_imports, allow_notify)
	local source = read_source(path)
	for mod in source:gmatch("require%s*%(?%s*[\"']([^\"']+)[\"']%s*%)?") do
		for _, pattern in ipairs(forbidden_imports) do
			assert(not mod:match(pattern), path .. " violates layer boundary by requiring " .. mod)
		end
	end
	if not allow_notify then
		assert(not source:find("vim%.notify"), path .. " must not call vim.notify directly (belongs in init.lua)")
	end
end

check_boundaries("lua/drawiotoimg/config.lua", {
	"^drawiotoimg$",
	"^drawiotoimg%.utils%.",
	"^drawiotoimg%.services%.",
	"^drawiotoimg%.ui%.",
}, false)

for _, path in
	ipairs(vim.fs.find(function(name)
		return name:match("%.lua$") ~= nil
	end, { path = "lua/drawiotoimg/utils", type = "file", limit = math.huge }))
do
	check_boundaries(path, {
		"^drawiotoimg$",
		"^drawiotoimg%.services%.",
		"^drawiotoimg%.ui%.",
	}, false)
end

for _, path in
	ipairs(vim.fs.find(function(name)
		return name:match("%.lua$") ~= nil
	end, { path = "lua/drawiotoimg/services", type = "file", limit = math.huge }))
do
	check_boundaries(path, {
		"^drawiotoimg$",
		"^drawiotoimg%.ui%.",
	}, false)
end

for _, path in
	ipairs(vim.fs.find(function(name)
		return name:match("%.lua$") ~= nil
	end, { path = "lua/drawiotoimg/ui", type = "file", limit = math.huge }))
do
	check_boundaries(path, {
		"^drawiotoimg$",
		"^drawiotoimg%.services%.",
	}, false)
end

print("Lua syntax and layer boundary checks passed")
