local bdd = require("tests.bdd")
local outputs = require("drawiotoimg.utils.outputs")
local helpers = require("tests.helpers")

bdd.describe("Given atomic PNG output publication", function()
	local temp

	bdd.before_each(function()
		temp = vim.fn.tempname()
		vim.fn.mkdir(temp, "p")
	end)

	bdd.after_each(function()
		vim.fn.delete(temp, "rf")
	end)

	bdd.it("when publishing a valid PNG, then destination is replaced cleanly with no leftover temps", function()
		-- Arrange
		local src = temp .. "/new.png"
		local dest = temp .. "/diagram.png"
		helpers.write_bytes(src, helpers.MINIMAL_PNG)
		helpers.write_bytes(dest, helpers.TINY_PNG)

		-- Act
		outputs.publish_png(src, dest)

		-- Assert
		assert(helpers.read_bytes(dest) == helpers.MINIMAL_PNG)
		local leftovers = vim.fs.find(function(name)
			return name:find("%.drawiotoimg%-") ~= nil
		end, { path = temp, type = "file" })
		assert(#leftovers == 0)
	end)

	bdd.it("when source PNG is invalid, then publish rejects and preserves the existing destination", function()
		-- Arrange
		local bad = temp .. "/bad.png"
		local dest = temp .. "/diagram.png"
		helpers.write_bytes(bad, "corrupt")
		helpers.write_bytes(dest, helpers.MINIMAL_PNG)

		-- Act
		local ok = pcall(outputs.publish_png, bad, dest)

		-- Assert
		assert(not ok)
		assert(helpers.read_bytes(dest) == helpers.MINIMAL_PNG)
	end)

	bdd.it("when destination is a directory, then publish rejects and cleans up staged files", function()
		-- Arrange
		local src = temp .. "/good.png"
		local dir_dest = temp .. "/not-a-file"
		helpers.write_bytes(src, helpers.MINIMAL_PNG)
		vim.fn.mkdir(dir_dest, "p")

		-- Act
		local ok = pcall(outputs.publish_png, src, dir_dest)

		-- Assert
		assert(not ok)
		local leftovers = vim.fs.find(function(name)
			return name:find("%.drawiotoimg%-") ~= nil
		end, { path = temp, type = "file" })
		assert(#leftovers == 0)
	end)
end)
