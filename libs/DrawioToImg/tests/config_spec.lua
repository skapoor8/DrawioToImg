local bdd = require("tests.bdd")
local config = require("drawiotoimg.config")

bdd.describe("Given plugin configuration merging", function()
	bdd.it("when options are valid, then merge applies overrides and preserves defaults", function()
		-- Act
		local merged = config.merge(nil, { scale = 3, inline_fences = true, max_concurrency = 4 })

		-- Assert
		assert(merged.scale == 3)
		assert(merged.inline_fences == true)
		assert(merged.max_concurrency == 4)
		assert(merged.command == "drawio")
		assert(merged.svg_command == "rsvg-convert")
		assert(merged.max_png_rgba == 12 * 1024 * 1024)
		assert(merged.max_png_dimension == 2400)
		assert(merged.inline_max_png_rgba == 4 * 1024 * 1024)
		assert(merged.inline_max_png_dimension == 1600)
		assert(merged.timeout == 120000)
	end)

	bdd.it(
		"when scale, timeout, concurrency, or PNG limits are invalid, then merge raises validation errors",
		function()
			-- Assert
			assert(not pcall(config.merge, nil, { scale = 0 }))
			assert(not pcall(config.merge, nil, { scale = -1 }))
			assert(not pcall(config.merge, nil, { timeout = 0 }))
			assert(not pcall(config.merge, nil, { max_concurrency = 0 }))
			assert(not pcall(config.merge, nil, { max_png_rgba = 0 }))
			assert(not pcall(config.merge, nil, { max_png_dimension = 0 }))
			assert(not pcall(config.merge, nil, { inline_max_png_rgba = -5 }))
			assert(not pcall(config.merge, nil, { inline_max_png_dimension = 0 }))
		end
	)

	bdd.it("when inspecting excluded directories, then VCS and build caches are skipped", function()
		-- Assert
		assert(config.EXCLUDED_DIRS[".git"] == true)
		assert(config.EXCLUDED_DIRS.node_modules == true)
		assert(config.EXCLUDED_DIRS.target == true)
		assert(config.EXCLUDED_DIRS[".cache"] == true)
	end)
end)
