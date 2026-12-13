-- Stateful Draw.io/SVG render queue with priority scheduling, bounded concurrency, and atomic output publication.
local config = require("drawiotoimg.config")
local diagram = require("drawiotoimg.utils.diagram")
local outputs = require("drawiotoimg.utils.outputs")
local Service = require("drawiotoimg.services.service")

local uv = vim.uv

local function read_text(path)
	return table.concat(vim.fn.readfile(path), "\n")
end

local function format_exit_error(result)
	return (result.stderr ~= "" and result.stderr or result.stdout or "Renderer failed")
		.. " (exit "
		.. result.code
		.. ")"
end

local function execute_job(self, job, finish)
	local temp = vim.fn.tempname()
	local settings = job.settings
	local output = diagram.output(job.path)
	local system = self.deps.system or vim.system

	local function done(err)
		vim.fn.delete(temp, "rf")
		if err then
			if not job.silent then
				self:emit("error", err)
			end
		else
			self:emit("rendered", job.path)
		end
		finish(err)
	end

	local ok, err = pcall(function()
		vim.fn.mkdir(temp, "p")
		local ext = diagram.source_ext(job.path)
		local input = temp .. "/source" .. ext
		assert(uv.fs_copyfile(job.path, input))
		local png = temp .. "/output.png"
		local scale = (ext == ".svg" or ext == ".drawio.svg")
				and diagram.scale_for_source(ext, read_text(input), settings)
			or settings.scale
		local args = diagram.build_args(ext, settings, input, png, scale)
		system(args, { text = true, timeout = settings.timeout }, function(result)
			vim.schedule(function()
				if result.code ~= 0 then
					done(format_exit_error(result))
					return
				end
				local published, publish_err = pcall(outputs.publish_png, png, output)
				done(not published and tostring(publish_err) or nil)
			end)
		end)
	end)
	if not ok then
		done(tostring(err))
	end
end

local function max_concurrency(self, settings)
	local configured = (settings and settings.max_concurrency)
		or (self.deps.get_max_concurrency and self.deps.get_max_concurrency())
		or config.defaults.max_concurrency
	return math.max(1, math.floor(tonumber(configured) or 1))
end

local function insert_by_priority(queue, job)
	if job.priority then
		local pos = 1
		while pos <= #queue and queue[pos].priority do
			pos = pos + 1
		end
		table.insert(queue, pos, job)
	else
		queue[#queue + 1] = job
	end
end

local function promote_job(queue, job)
	if job.priority then
		return
	end
	job.priority = true
	for idx, item in ipairs(queue) do
		if item == job then
			table.remove(queue, idx)
			break
		end
	end
	insert_by_priority(queue, job)
end

local function run_next(self)
	while #self.state.queue > 0 do
		local next_job = self.state.queue[1]
		local limit = max_concurrency(self, next_job.settings)
		if self.state.active >= limit then
			return
		end
		local job = table.remove(self.state.queue, 1)
		self.state.pending[job.path] = nil
		self.state.active = self.state.active + 1
		execute_job(self, job, function(err)
			self.state.active = self.state.active - 1
			for _, callback in ipairs(job.callbacks) do
				local ok, callback_err = pcall(callback, err)
				if not ok then
					self:emit("error", tostring(callback_err))
				end
			end
			run_next(self)
		end)
	end
end

return Service.define({
	name = "RenderService",
	initial_state = function()
		return {
			active = 0,
			queue = {},
			pending = {},
		}
	end,
	methods = {
		render = function(self, path, callback, settings, opts)
			opts = opts or {}
			path = vim.fs.normalize(vim.fn.fnamemodify(path or vim.api.nvim_buf_get_name(0), ":p"))
			if not (diagram.supported(path) or path:match("%.svg$")) or vim.fn.filereadable(path) ~= 1 then
				error("DrawioToImg requires an existing .drawio or .svg file: " .. path)
			end
			settings = settings or assert(self.deps.get_settings, "get_settings dependency is required")()
			local job = self.state.pending[path]
			if not job then
				job = {
					path = path,
					priority = opts.priority == true,
					silent = opts.silent == true,
					callbacks = {},
				}
				self.state.pending[path] = job
				insert_by_priority(self.state.queue, job)
			else
				if opts.priority == true then
					promote_job(self.state.queue, job)
				end
				if opts.silent ~= true then
					job.silent = false
				end
			end
			job.settings = settings
			if callback then
				job.callbacks[#job.callbacks + 1] = callback
			end
			run_next(self)
		end,

		render_all = function(self, dir, callback)
			dir = vim.fn.fnamemodify(dir or vim.fs.root(0, ".git") or uv.cwd(), ":p")
			local files = {}
			local function scan(path)
				for name, kind in vim.fs.dir(path) do
					local child = path .. "/" .. name
					if kind == "directory" and not config.EXCLUDED_DIRS[name] then
						scan(child)
					elseif kind == "file" and diagram.supported(child) then
						files[#files + 1] = child
					end
				end
			end
			scan(dir)
			table.sort(files)
			local remaining, failures = #files, {}
			if remaining == 0 then
				if callback then
					callback(nil, 0)
				end
				return
			end
			for _, file in ipairs(files) do
				self:render(file, function(err)
					if err then
						failures[#failures + 1] = file .. ": " .. err
					end
					remaining = remaining - 1
					if remaining == 0 and callback then
						callback(#failures > 0 and table.concat(failures, "\n") or nil, #files)
					end
				end)
			end
		end,
	},
})
