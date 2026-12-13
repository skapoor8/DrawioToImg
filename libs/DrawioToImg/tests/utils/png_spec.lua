local bdd = require("tests.bdd")
local png = require("drawiotoimg.utils.png")
local helpers = require("tests.helpers")

bdd.describe("Given PNG header validation and scale clamping", function()
	local temp

	bdd.before_each(function()
		temp = vim.fn.tempname()
		vim.fn.mkdir(temp, "p")
	end)

	bdd.after_each(function()
		vim.fn.delete(temp, "rf")
	end)

	bdd.it("when validating PNG files, then valid IHDR succeeds and corrupt or zero-dimension headers fail", function()
		-- Arrange
		local good = temp .. "/good.png"
		local bad = temp .. "/bad.png"
		local zero = temp .. "/zero.png"
		helpers.write_bytes(good, helpers.MINIMAL_PNG)
		helpers.write_bytes(bad, "not-a-png")
		helpers.write_bytes(zero, "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\0\0\0\0\0\5")

		-- Act
		local ok, width, height = png.valid_png(good)
		local bad_ok = png.valid_png(bad)
		local zero_ok = png.valid_png(zero)
		local missing_ok = png.valid_png(temp .. "/missing.png")

		-- Assert
		assert(ok and width == 2 and height == 3)
		assert(not bad_ok)
		assert(not zero_ok)
		assert(not missing_ok)
	end)

	bdd.it("when clamping PNG scale, then tall or wide diagrams fit both max_dim and max_rgba budgets", function()
		-- Act
		local normal = png.scale(400, 200, 2, 4 * 1024 * 1024, 1600)
		local dim_clamped = png.scale(2000, 100, 2, 12 * 1024 * 1024, 1600)
		local rgba_clamped = png.scale(2000, 2000, 2, 4 * 1024 * 1024, 2400)
		local fallback = png.scale(nil, nil, 2, 4 * 1024 * 1024, 1600)

		-- Assert
		assert(normal == 2)
		assert(dim_clamped * 2000 <= 1600)
		assert(rgba_clamped * rgba_clamped * 2000 * 2000 * 4 <= 4 * 1024 * 1024)
		assert(fallback == 2)
	end)
end)
