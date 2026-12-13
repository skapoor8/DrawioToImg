local bdd = require("tests.bdd")
local config = require("drawiotoimg.config")
local RenderService = require("drawiotoimg.services.render_service")
local helpers = require("tests.helpers")

bdd.describe("Given RenderService bounded concurrency, priority queue, and atomic publishing", function()
	local temp

	bdd.before_each(function()
		temp = vim.fn.tempname()
		vim.fn.mkdir(temp .. "/diagrams", "p")
	end)

	bdd.after_each(function()
		vim.fn.delete(temp, "rf")
	end)

	bdd.it(
		"when multiple jobs are queued, then active workers stay within max_concurrency and priority jobs jump ahead",
		function()
			-- Arrange
			local paths = {}
			for i = 1, 5 do
				local p = temp .. "/diagrams/d" .. i .. ".svg"
				helpers.write_text(p, helpers.SAMPLE_SVG)
				paths[i] = p
			end
			local inflight = {}
			local active, peak = 0, 0
			local started_order = {}
			local service = RenderService.new({
				get_settings = function()
					return config.merge(nil, { max_concurrency = 2 })
				end,
				get_max_concurrency = function()
					return 2
				end,
				system = function(args, _, cb)
					active = active + 1
					peak = math.max(peak, active)
					local out_flag = args[4]
					local out_path = out_flag:gsub("^%-%-output=", "")
					local input_path = args[5]
					started_order[#started_order + 1] = input_path
					inflight[#inflight + 1] = function()
						helpers.write_bytes(out_path, helpers.MINIMAL_PNG)
						active = active - 1
						cb({ code = 0, stdout = "", stderr = "" })
					end
				end,
			})
			local completed = {}

			-- Act: queue 1..4 normally, then 5 with priority (and promote 4 to priority)
			for i = 1, 4 do
				service:render(paths[i], function(err)
					assert(not err)
					completed[#completed + 1] = i
				end)
			end
			service:render(paths[5], function(err)
				assert(not err)
				completed[#completed + 1] = 5
			end, nil, { priority = true })
			service:render(paths[4], nil, nil, { priority = true })

			-- Drain simulated async workers
			local ticks = 0
			while #completed < 5 and ticks < 50 do
				if #inflight > 0 then
					local finish = table.remove(inflight, 1)
					finish()
				end
				vim.wait(10, function()
					return false
				end)
				ticks = ticks + 1
			end

			-- Assert
			assert(#completed == 5)
			assert(peak == 2, "Expected bounded peak concurrency of 2, got " .. tostring(peak))
			-- Jobs 1 and 2 start first; priority jobs 5 and 4 must complete before low-priority job 3
			assert(completed[3] == 5 or completed[3] == 4)
			assert(completed[5] == 3)
		end
	)

	bdd.it("when rendering an oversized SVG, then RenderService clamps --zoom within PNG size limits", function()
		-- Arrange
		local huge_svg = temp .. "/diagrams/huge.svg"
		helpers.write_text(huge_svg, '<svg xmlns="http://www.w3.org/2000/svg" width="4000" height="4000"></svg>')
		local captured_args
		local service = RenderService.new({
			get_settings = function()
				return config.merge(nil, { scale = 2, max_png_dimension = 1600, max_png_rgba = 4 * 1024 * 1024 })
			end,
			system = function(args, _, cb)
				captured_args = args
				local out_path = args[4]:gsub("^%-%-output=", "")
				helpers.write_bytes(out_path, helpers.MINIMAL_PNG)
				cb({ code = 0, stdout = "", stderr = "" })
			end,
		})
		local done = false

		-- Act
		service:render(huge_svg, function(err)
			assert(not err)
			done = true
		end)
		assert(vim.wait(2000, function()
			return done
		end))

		-- Assert
		local zoom = tonumber(captured_args[3]:match("^%-%-zoom=(.+)$"))
		assert(zoom and zoom <= 0.25 and zoom >= 0.1)
	end)

	bdd.it(
		"when renderer fails, then RenderService emits error without vim.notify and preserves existing PNG",
		function()
			-- Arrange
			local svg_path = temp .. "/diagrams/fail.svg"
			local png_path = temp .. "/diagrams/fail.png"
			helpers.write_text(svg_path, helpers.SAMPLE_SVG)
			helpers.write_bytes(png_path, helpers.MINIMAL_PNG)
			local emitted_errors = {}
			local notified = false
			local orig_notify = vim.notify
			vim.notify = function()
				notified = true
			end
			local service = RenderService.new({
				get_settings = function()
					return config.merge(nil, {})
				end,
				on_error = function(err)
					emitted_errors[#emitted_errors + 1] = err
				end,
				system = function(_, _, cb)
					cb({ code = 1, stdout = "", stderr = "parse error" })
				end,
			})
			local done, got_err = false, nil

			-- Act
			service:render(svg_path, function(err)
				got_err = err
				done = true
			end)
			assert(vim.wait(2000, function()
				return done
			end))
			vim.notify = orig_notify

			-- Assert
			assert(got_err and got_err:find("parse error", 1, true))
			assert(#emitted_errors == 1)
			assert(not notified, "RenderService must never call vim.notify directly")
			assert(helpers.read_bytes(png_path) == helpers.MINIMAL_PNG)
		end
	)

	bdd.it(
		"when silent = true is passed, then render failure invokes callback without emitting an error toast event",
		function()
			-- Arrange
			local svg_path = temp .. "/diagrams/silent-fail.svg"
			helpers.write_text(svg_path, helpers.SAMPLE_SVG)
			local emitted_errors = {}
			local service = RenderService.new({
				get_settings = function()
					return config.merge(nil, {})
				end,
				on_error = function(err)
					emitted_errors[#emitted_errors + 1] = err
				end,
				system = function(_, _, cb)
					cb({ code = 1, stdout = "", stderr = "bad svg" })
				end,
			})
			local done, got_err = false, nil

			-- Act
			service:render(svg_path, function(err)
				got_err = err
				done = true
			end, nil, { silent = true })
			assert(vim.wait(2000, function()
				return done
			end))

			-- Assert
			assert(got_err and got_err:find("bad svg", 1, true))
			assert(#emitted_errors == 0, "Silent inline render must not emit toast errors")
		end
	)

	bdd.it(
		"when scanning with render_all, then excluded directories, outside SVGs, and Mermaid SVGs are skipped",
		function()
			-- Arrange
			vim.fn.mkdir(temp .. "/node_modules", "p")
			helpers.write_text(temp .. "/diagrams/one.svg", helpers.SAMPLE_SVG)
			helpers.write_text(temp .. "/diagrams/two.drawio", "<mxfile/>")
			helpers.write_text(temp .. "/diagrams/mmd.svg", helpers.SAMPLE_SVG)
			helpers.write_text(temp .. "/diagrams/mmd.mmd", "flowchart LR; A-->B")
			helpers.write_text(temp .. "/outside.svg", helpers.SAMPLE_SVG)
			helpers.write_text(temp .. "/node_modules/skip.drawio", "<mxfile/>")
			local service = RenderService.new({
				get_settings = function()
					return config.merge(nil, {})
				end,
				system = function(args, _, cb)
					local out_path = args[1] == "rsvg-convert" and args[4]:gsub("^%-%-output=", "") or args[8]
					helpers.write_bytes(out_path, helpers.MINIMAL_PNG)
					cb({ code = 0, stdout = "", stderr = "" })
				end,
			})
			local done, count, err_out = false, nil, nil

			-- Act
			service:render_all(temp, function(err, n)
				err_out, count, done = err, n, true
			end)
			assert(vim.wait(2000, function()
				return done
			end))

			-- Assert
			assert(not err_out)
			assert(count == 2)
		end
	)
end)
