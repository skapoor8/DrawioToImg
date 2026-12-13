local bdd = require("tests.bdd")
local config = require("drawiotoimg.config")
local diagram = require("drawiotoimg.utils.diagram")
local helpers = require("tests.helpers")

bdd.describe("Given Draw.io and SVG diagram path and CLI helpers", function()
	local temp

	bdd.before_each(function()
		temp = vim.fn.tempname()
		vim.fn.mkdir(temp .. "/diagrams", "p")
	end)

	bdd.after_each(function()
		vim.fn.delete(temp, "rf")
	end)

	bdd.it("when checking supported paths, then .drawio, .drawio.svg, and non-Mermaid diagrams/*.svg match", function()
		-- Arrange
		helpers.write_text(temp .. "/diagrams/plain.svg", helpers.SAMPLE_SVG)
		helpers.write_text(temp .. "/diagrams/mermaid.svg", helpers.SAMPLE_SVG)
		helpers.write_text(temp .. "/diagrams/mermaid.mmd", "flowchart LR; A-->B")

		-- Assert
		assert(diagram.supported(temp .. "/any.drawio"))
		assert(diagram.supported(temp .. "/any.drawio.svg"))
		assert(diagram.supported(temp .. "/diagrams/plain.svg"))
		assert(diagram.supported("diagrams/plain.svg"))
		assert(not diagram.supported(temp .. "/diagrams/mermaid.svg"))
		assert(not diagram.supported(temp .. "/outside.svg"))
		assert(not diagram.supported(temp .. "/readme.md"))
	end)

	bdd.it(
		"when deriving output paths, then .drawio namespace is preserved without colliding with plain .svg",
		function()
			-- Assert
			assert(diagram.output("arch.drawio") == "arch.drawio.png")
			assert(diagram.output("arch.drawio.svg") == "arch.drawio.png")
			assert(diagram.output("diagrams/arch.svg") == "diagrams/arch.png")
		end
	)

	bdd.it("when parsing SVG dimensions, then viewBox and numeric width/height attributes resolve cleanly", function()
		-- Act
		local w1, h1 = diagram.svg_dimensions('<svg viewBox="0 0 800 400" width="100%" height="100%"></svg>')
		local w2, h2 = diagram.svg_dimensions('<svg xmlns="http://www.w3.org/2000/svg" width="120px" height="60px"/>')
		local w3, h3 = diagram.svg_dimensions('<svg width="100%" height="50%"></svg>')

		-- Assert
		assert(w1 == 800 and h1 == 400)
		assert(w2 == 120 and h2 == 60)
		assert(w3 == nil and h3 == nil)
	end)

	bdd.it(
		"when computing SVG render scale, then oversized SVGs clamp while small SVGs keep configured scale",
		function()
			-- Arrange
			local settings = config.merge(nil, {
				scale = 2,
				max_png_dimension = 1600,
				max_png_rgba = 4 * 1024 * 1024,
			})

			-- Act
			local small = diagram.scale_for_source(".svg", '<svg width="40" height="20"></svg>', settings)
			local huge = diagram.scale_for_source(".svg", '<svg width="4000" height="4000"></svg>', settings)
			local huge_drawio_svg =
				diagram.scale_for_source(".drawio.svg", '<svg width="4000" height="4000"></svg>', settings)
			local plain_drawio_svg = diagram.scale_for_source(".drawio.svg", "<mxfile/>", settings)
			local drawio = diagram.scale_for_source(".drawio", "<mxfile/>", settings)

			-- Assert
			assert(small == 2)
			assert(huge <= 0.25 and huge >= 0.1)
			assert(huge_drawio_svg <= 0.25 and huge_drawio_svg >= 0.1)
			assert(plain_drawio_svg == 2)
			assert(drawio == 2)
		end
	)

	bdd.it("when building CLI args, then rsvg-convert and drawio receive distinct non-shell argument lists", function()
		-- Arrange
		local settings = config.merge(nil, { command = "/opt/drawio", svg_command = "/opt/rsvg-convert", scale = 2 })

		-- Act
		local svg_args = diagram.build_args(".svg", settings, "/tmp/in.svg", "/tmp/out.png", 1.5)
		local drawio_args = diagram.build_args(".drawio", settings, "/tmp/in.drawio", "/tmp/out.png")

		-- Assert
		assert(vim.deep_equal(svg_args, {
			"/opt/rsvg-convert",
			"--format=png",
			"--zoom=1.5",
			"--output=/tmp/out.png",
			"/tmp/in.svg",
		}))
		assert(vim.deep_equal(drawio_args, {
			"/opt/drawio",
			"--export",
			"--format",
			"png",
			"--scale",
			"2",
			"--output",
			"/tmp/out.png",
			"/tmp/in.drawio",
		}))
	end)

	bdd.it("when settings change, then cache key changes deterministically", function()
		-- Arrange
		local base = config.merge(nil, {})
		local tighter = config.merge(nil, { max_png_dimension = 1200 })

		-- Assert
		assert(diagram.key(helpers.SAMPLE_SVG, base) == diagram.key(helpers.SAMPLE_SVG, base))
		assert(diagram.key(helpers.SAMPLE_SVG, base) ~= diagram.key(helpers.SAMPLE_SVG, tighter))
	end)
end)
