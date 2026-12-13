local bdd = require("tests.bdd")
local fence = require("drawiotoimg.utils.fence")
local helpers = require("tests.helpers")

bdd.describe("Given Markdown inline SVG/Draw.io block parsing and filtering", function()
	bdd.it("when parsing with default fence policy, then only raw top-level SVG blocks are returned", function()
		-- Arrange
		local lines = {
			"```svg",
			helpers.SAMPLE_SVG,
			"```",
			"```drawio",
			"<mxfile/>",
			"```",
			helpers.SAMPLE_SVG,
			"- list item",
			"  " .. helpers.SAMPLE_SVG,
		}

		-- Act
		local blocks, fences = fence.blocks(lines, false)

		-- Assert
		assert(#blocks == 1)
		assert(not blocks[1].fenced and blocks[1].first == 7 and blocks[1].last == 7)
		assert(#fences == 2)
	end)

	bdd.it(
		"when parsing with inline_fences enabled, then svg and drawio fences and raw SVG are all returned",
		function()
			-- Arrange
			local lines = {
				"```text",
				helpers.SAMPLE_SVG,
				"```",
				"```svg",
				helpers.SAMPLE_SVG,
				"```",
				helpers.SAMPLE_SVG,
				"~~~drawio",
				"<mxfile/>",
				"~~~",
				"```svg",
				helpers.SAMPLE_SVG,
			}

			-- Act
			local blocks, fences = fence.blocks(lines, true)

			-- Assert
			assert(#blocks == 3)
			assert(blocks[1].fenced and blocks[1].ext == ".svg")
			assert(not blocks[2].fenced and blocks[2].ext == ".svg")
			assert(blocks[3].fenced and blocks[3].ext == ".drawio")
			assert(#fences == 4, "Unclosed fence must still be tracked")
		end
	)

	bdd.it(
		"when filtering Snacks matches, then fenced examples and owned blocks are excluded while live links stay",
		function()
			-- Arrange
			local lines = {
				"```markdown",
				"![SVG](diagrams/test.svg)",
				"```",
				"````markdown",
				"```svg",
				helpers.SAMPLE_SVG,
				"```",
				"````",
				"```svg",
				helpers.SAMPLE_SVG,
				"```",
				helpers.SAMPLE_SVG,
				"```mermaid",
				"graph LR; A-->B",
				"```",
				"![Live](diagrams/test.svg)",
				"```markdown",
				"![Unclosed](diagrams/test.svg)",
			}
			local matches = {
				{ id = "example-link", type = "image", range = { 2, 0, 2, 30 } },
				{ id = "nested-svg", type = "chart", range = { 5, 0, 7, 3 } },
				{ id = "live-svg", type = "chart", range = { 9, 0, 11, 3 } },
				{ id = "raw-svg", lang = "html", type = "image", range = { 12, 0, 12, #helpers.SAMPLE_SVG } },
				{ id = "mermaid", type = "chart", range = { 13, 0, 15, 3 } },
				{ id = "live-link", type = "image", range = { 16, 0, 16, 30 } },
				{ id = "unclosed-link", type = "image", range = { 18, 0, 18, 30 } },
			}

			-- Act
			local default_filtered = fence.filter_matches(lines, matches, { inline_svg = true, inline_fences = false })
			local fenced_filtered = fence.filter_matches(lines, matches, { inline_svg = true, inline_fences = true })
			local no_inline_filtered =
				fence.filter_matches(lines, matches, { inline_svg = false, inline_fences = true })

			-- Assert
			assert(
				#default_filtered == 2 and default_filtered[1].id == "mermaid" and default_filtered[2].id == "live-link"
			)
			assert(
				#fenced_filtered == 2 and fenced_filtered[1].id == "mermaid" and fenced_filtered[2].id == "live-link"
			)
			assert(
				#no_inline_filtered == 4
					and no_inline_filtered[1].id == "live-svg"
					and no_inline_filtered[4].id == "live-link"
			)
		end
	)

	bdd.it("when formatting render errors, then stack frames are stripped and output is capped cleanly", function()
		-- Act
		local lines = fence.format_error("Error parsing SVG\n    at internal.js:10\nInvalid XML token\n")
		local empty = fence.format_error("")

		-- Assert
		assert(lines[1] == "DrawioToImg: Diagram render failed")
		assert(lines[2] == "Error parsing SVG")
		assert(lines[3] == "Invalid XML token")
		assert(#lines == 3)
		assert(empty[1] == "DrawioToImg: Diagram render failed" and empty[2] == "Unknown render error")
	end)
end)
