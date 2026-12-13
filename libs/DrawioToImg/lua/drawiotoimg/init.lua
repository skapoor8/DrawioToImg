-- Public plugin entry point for DrawioToImg: wiring, user commands, autocmds, and notifications.
local Config = require("drawiotoimg.config")
local Diagram = require("drawiotoimg.utils.diagram")
local Fence = require("drawiotoimg.utils.fence")
local Outputs = require("drawiotoimg.utils.outputs")
local Png = require("drawiotoimg.utils.png")
local Resolver = require("drawiotoimg.utils.resolver")
local Service = require("drawiotoimg.services.service")
local RenderService = require("drawiotoimg.services.render_service")
local SnacksService = require("drawiotoimg.services.snacks_service")
local Component = require("drawiotoimg.ui.component")
local InlinePreview = require("drawiotoimg.ui.inline_preview")
local InlineView = require("drawiotoimg.ui.inline_view")
local ScrollGuard = require("drawiotoimg.ui.scroll_guard")

local plugin_dir = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))))
local options = Config.merge(nil, nil)

local M = {}

local inline_preview = InlinePreview.new({
	on_error = function(err)
		vim.notify("DrawioToImg: " .. err, vim.log.levels.ERROR)
	end,
})

local snacks_service = SnacksService.new({
	get_options = function()
		return options
	end,
	resolve = function(file, src)
		return M.resolve(file, src)
	end,
	on_stale = function(path, done)
		M.render(path, done)
	end,
	on_attached = function(image)
		inline_preview:configure(M, options, plugin_dir, image)
	end,
})

local render_service = RenderService.new({
	get_settings = function()
		return M.settings()
	end,
	get_max_concurrency = function()
		return options.max_concurrency
	end,
	on_error = function(err)
		vim.notify("DrawioToImg: " .. err, vim.log.levels.ERROR)
	end,
	on_rendered = function(path)
		snacks_service:clear_failure(path)
		snacks_service:refresh()
	end,
})

M.defaults = Config.defaults
M.config = Config
M.utils = {
	diagram = Diagram,
	fence = Fence,
	outputs = Outputs,
	png = Png,
	resolver = Resolver,
}
M.services = {
	base = Service,
	render = render_service,
	snacks = snacks_service,
	RenderService = RenderService,
	SnacksService = SnacksService,
}
M.ui = {
	component = Component,
	inline_preview = inline_preview,
	InlinePreview = InlinePreview,
	InlineView = InlineView,
	ScrollGuard = ScrollGuard,
}

M.png_scale = Png.scale

function M.settings()
	return Diagram.snapshot(options)
end

function M.supported(path)
	return Diagram.supported(path)
end

function M.output(path)
	return Diagram.output(path)
end

function M.cache_png(path)
	return Resolver.cache_png(path)
end

function M.resolve(file, src)
	return snacks_service:resolve(file, src)
end

function M.refresh()
	snacks_service:refresh()
	inline_preview:refresh()
end

function M.attach_snacks()
	snacks_service:attach()
end

function M.render(path, callback, settings, opts)
	render_service:render(path, callback, settings, opts)
end

function M.render_all(dir, callback)
	render_service:render_all(dir, callback)
end

function M.show_error(buf, row)
	buf = buf or vim.api.nvim_get_current_buf()
	row = row or vim.api.nvim_win_get_cursor(0)[1]
	local ok, win_or_msg, err_buf = inline_preview:open_error(buf, row)
	if not ok then
		vim.notify("DrawioToImg: " .. tostring(win_or_msg), vim.log.levels.INFO)
		return nil
	end
	return win_or_msg, err_buf
end

function M.setup(opts)
	options = Config.merge(options, opts)
	if not options.snacks then
		inline_preview:stop()
	end
	vim.api.nvim_create_user_command("DrawioToImg", function(args)
		M.render(args.args ~= "" and args.args or nil)
	end, { nargs = "?", complete = "file", force = true })
	vim.api.nvim_create_user_command("DrawioToImgAll", function(args)
		M.render_all(args.args ~= "" and args.args or nil, function(err, count)
			if not err then
				vim.notify("DrawioToImg: rendered " .. count .. " diagrams")
			end
		end)
	end, { nargs = "?", complete = "dir", force = true })
	vim.api.nvim_create_user_command("DrawioToImgError", function()
		M.show_error()
	end, { desc = "Open focusable float for the DrawioToImg inline error at cursor", force = true })
	local group = vim.api.nvim_create_augroup("DrawioToImg", { clear = true })
	if options.auto_render then
		vim.api.nvim_create_autocmd("BufWritePost", {
			group = group,
			pattern = { "*.drawio", "*.svg" },
			callback = function(ev)
				local file = vim.fs.normalize(vim.fn.fnamemodify(ev.file, ":p"))
				if M.supported(file) then
					M.render(file)
				end
			end,
		})
	end
	vim.api.nvim_create_autocmd({ "FocusGained", "BufEnter", "ColorScheme", "VimEnter" }, {
		group = group,
		callback = function()
			M.attach_snacks()
			M.refresh()
		end,
	})
	vim.api.nvim_create_autocmd("User", {
		group = group,
		pattern = { "LazyLoad", "VeryLazy" },
		callback = function()
			M.attach_snacks()
		end,
	})
	M.attach_snacks()
	vim.api.nvim_create_autocmd("OptionSet", {
		group = group,
		pattern = "background",
		callback = function()
			vim.schedule(function()
				M.refresh()
			end)
		end,
	})
end

return M
