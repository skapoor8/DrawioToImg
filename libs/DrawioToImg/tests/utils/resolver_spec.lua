local bdd = require("tests.bdd")
local resolver = require("drawiotoimg.utils.resolver")
local helpers = require("tests.helpers")

bdd.describe("Given local Draw.io/SVG link resolution and bounded PNG caching", function()
	local temp

	bdd.before_each(function()
		temp = vim.fn.tempname()
		vim.fn.mkdir(temp .. "/diagrams", "p")
	end)

	bdd.after_each(function()
		vim.fn.delete(temp, "rf")
	end)

	bdd.it("when caching PNG symlinks repeatedly, then cache_png is idempotent with a 68-char basename", function()
		-- Arrange
		local png_path = temp .. "/diagrams/test.png"
		helpers.write_bytes(png_path, helpers.MINIMAL_PNG)

		-- Act
		local cached = resolver.cache_png(png_path)
		for _ = 1, 50 do
			assert(resolver.cache_png(cached) == cached)
		end

		-- Assert
		assert(#vim.fs.basename(cached) == 68)
		assert(vim.uv.fs_realpath(cached) == vim.uv.fs_realpath(png_path))
		assert(resolver.cache_png("https://example.com/a.png") == "https://example.com/a.png")
	end)

	bdd.it(
		"when resolving supported links, then missing or stale outputs invoke on_stale and valid outputs return cached PNG",
		function()
			-- Arrange
			local svg_path = temp .. "/diagrams/flow.svg"
			local png_path = temp .. "/diagrams/flow.png"
			helpers.write_text(svg_path, helpers.SAMPLE_SVG)
			local stale_calls = {}

			-- Act 1: PNG missing -> triggers on_stale and returns nil
			local missing = resolver.resolve(temp .. "/README.md", "diagrams/flow.svg", function(path)
				stale_calls[#stale_calls + 1] = path
			end)

			-- Act 2: PNG exists and is fresh -> returns cached symlink without triggering on_stale
			helpers.write_bytes(png_path, helpers.MINIMAL_PNG)
			local now = os.time()
			vim.uv.fs_utime(svg_path, now - 10, now - 10)
			vim.uv.fs_utime(png_path, now, now)
			local fresh = resolver.resolve(temp .. "/README.md", "diagrams/flow.svg", function(path)
				stale_calls[#stale_calls + 1] = path
			end)

			-- Assert
			assert(missing == nil)
			assert(#stale_calls == 1 and stale_calls[1] == vim.fs.normalize(svg_path))
			assert(fresh ~= nil and vim.uv.fs_realpath(fresh) == vim.uv.fs_realpath(png_path))
			assert(resolver.resolve(temp .. "/README.md", "https://example.com/diagrams/flow.svg") == nil)
			assert(resolver.resolve(temp .. "/README.md", "//cdn.example.com/diagrams/flow.svg") == nil)
		end
	)
end)
