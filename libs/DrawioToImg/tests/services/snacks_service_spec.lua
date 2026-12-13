local bdd = require("tests.bdd")
local config = require("drawiotoimg.config")
local SnacksService = require("drawiotoimg.services.snacks_service")
local helpers = require("tests.helpers")

bdd.describe("Given SnacksService attachment, resolver chaining, and stale-link deduplication", function()
	local temp

	bdd.before_each(function()
		temp = vim.fn.tempname()
		vim.fn.mkdir(temp .. "/diagrams", "p")
	end)

	bdd.after_each(function()
		vim.fn.delete(temp, "rf")
	end)

	bdd.it("when attach runs repeatedly with an external resolver wrapper, then wrappers never stack", function()
		-- Arrange
		local svg_path = temp .. "/diagrams/chart.svg"
		local png_path = temp .. "/diagrams/chart.png"
		helpers.write_text(svg_path, helpers.SAMPLE_SVG)
		helpers.write_bytes(png_path, helpers.MINIMAL_PNG)
		local now = os.time()
		vim.uv.fs_utime(svg_path, now - 10, now - 10)
		vim.uv.fs_utime(png_path, now, now)

		local backend = helpers.fake_snacks_backend()
		local options = config.merge(nil, { snacks = true })
		local attached_count = 0
		local service
		service = SnacksService.new({
			get_options = function()
				return options
			end,
			get_snacks = function()
				return { did_setup = true, config = { image = {} }, image = backend }
			end,
			resolve = function(file, src)
				return service:resolve(file, src)
			end,
			on_attached = function()
				attached_count = attached_count + 1
			end,
		})

		-- Act
		service:attach()
		local installed = backend.config.resolve
		local external_calls = 0
		local external = function(...)
			external_calls = external_calls + 1
			return installed(...)
		end
		backend.config.resolve = external
		for _ = 1, 20 do
			service:attach()
		end
		local first = backend.config.resolve(temp .. "/README.md", "diagrams/chart.svg")
		local second = backend.config.resolve(temp .. "/README.md", "diagrams/chart.svg")

		-- Assert
		assert(backend.config.resolve == external)
		assert(attached_count == 21)
		assert(external_calls == 2)
		assert(first == second and #vim.fs.basename(first) == 68)
	end)

	bdd.it(
		"when resolve encounters a missing output multiple times concurrently, then on_stale deduplicates until done",
		function()
			-- Arrange
			local svg_path = temp .. "/diagrams/stale.svg"
			helpers.write_text(svg_path, helpers.SAMPLE_SVG)
			local stale_triggers = 0
			local finish_cb
			local service = SnacksService.new({
				get_options = function()
					return config.merge(nil, {})
				end,
				on_stale = function(_, done)
					stale_triggers = stale_triggers + 1
					finish_cb = done
				end,
			})

			-- Act
			local r1 = service:resolve(temp .. "/README.md", "diagrams/stale.svg")
			local r2 = service:resolve(temp .. "/README.md", "diagrams/stale.svg")
			finish_cb()
			local r3 = service:resolve(temp .. "/README.md", "diagrams/stale.svg")

			-- Assert
			assert(r1 == nil and r2 == nil and r3 == nil)
			assert(stale_triggers == 2)
		end
	)

	bdd.it(
		"when a stale resolve fails, then unchanged refreshes do not retry until the file changes or clear_failure runs",
		function()
			-- Arrange
			local svg_path = temp .. "/diagrams/broken.svg"
			helpers.write_text(svg_path, helpers.SAMPLE_SVG)
			local stale_triggers = 0
			local service = SnacksService.new({
				get_options = function()
					return config.merge(nil, {})
				end,
				on_stale = function(_, done)
					stale_triggers = stale_triggers + 1
					done("Renderer failed (exit 1)")
				end,
			})

			-- Act 1: initial failure then repeated refreshes on unchanged file
			service:resolve(temp .. "/README.md", "diagrams/broken.svg")
			service:resolve(temp .. "/README.md", "diagrams/broken.svg")
			service:resolve(temp .. "/README.md", "diagrams/broken.svg")
			local after_unchanged = stale_triggers

			-- Act 2: file content changes on disk -> retries once
			helpers.write_text(svg_path, helpers.SAMPLE_SVG .. "<!-- updated -->")
			service:resolve(temp .. "/README.md", "diagrams/broken.svg")
			local after_file_change = stale_triggers

			-- Act 3: clear_failure resets backoff explicitly
			service:clear_failure(vim.fs.normalize(svg_path))
			service:resolve(temp .. "/README.md", "diagrams/broken.svg")

			-- Assert
			assert(after_unchanged == 1, "Failed linked diagram must not retry on every refresh")
			assert(after_file_change == 2, "Edited source file must trigger a fresh render attempt")
			assert(stale_triggers == 3, "clear_failure must permit retry")
		end
	)

	bdd.it("when get_snacks returns nil, then attach is a safe no-op without falling back to package.loaded", function()
		-- Arrange
		local prev = package.loaded["snacks"]
		local called = false
		package.loaded["snacks"] = {
			did_setup = true,
			config = { image = {} },
			image = {
				config = { doc = {} },
				setup = function()
					called = true
				end,
				doc = { attach = function() end },
			},
		}
		local service = SnacksService.new({
			get_options = function()
				return config.merge(nil, { snacks = true })
			end,
			get_snacks = function()
				return nil
			end,
		})

		-- Act
		service:attach()
		package.loaded["snacks"] = prev

		-- Assert
		assert(not called)
	end)
end)
