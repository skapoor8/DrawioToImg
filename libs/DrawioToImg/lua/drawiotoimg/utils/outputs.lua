-- Atomic staging, backup, publication, and rollback for rendered PNG outputs.
local png = require("drawiotoimg.utils.png")
local uv = vim.uv

local M = {}

-- Stage beside destination so rename is atomic even across volumes; preserve prior file on failure.
function M.publish_png(source, destination)
	local valid, reason = png.valid_png(source)
	assert(valid, reason)
	local token = vim.fn.sha256(vim.fn.tempname()):sub(1, 16)
	local staged = destination .. ".drawiotoimg-" .. token
	local backup = destination .. ".drawiotoimg-backup-" .. token
	local existed = false
	local published = false

	local ok, err = pcall(function()
		assert(uv.fs_copyfile(source, staged))
		local stat, stat_err, code = uv.fs_stat(destination)
		assert(stat or code == "ENOENT", stat_err)
		if stat then
			assert(stat.type == "file", "Output is not a file: " .. destination)
			assert(uv.fs_copyfile(destination, backup))
			existed = true
		end
		assert(uv.fs_rename(staged, destination))
		published = true
	end)

	local recovery = nil
	local keep_backup = false
	if not ok and published then
		local restored, restore_err
		if existed then
			restored, restore_err = uv.fs_rename(backup, destination)
		else
			restored, restore_err = uv.fs_unlink(destination)
		end
		if not restored then
			recovery = tostring(restore_err) .. "; backup retained at " .. backup
			keep_backup = true
		end
	end
	uv.fs_unlink(staged)
	if not keep_backup then
		uv.fs_unlink(backup)
	end
	if not ok then
		error(tostring(err) .. (recovery and ("\n" .. recovery) or ""))
	end
end

return M
