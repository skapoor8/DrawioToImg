-- Stateful optional Snacks.nvim image integration, link resolution deduplication, and targeted refresh service.
local resolver = require("drawiotoimg.utils.resolver")
local Service = require("drawiotoimg.services.service")

return Service.define({
	name = "SnacksService",
	initial_state = function()
		return {
			resolver = nil,
			backend = nil,
			resolving = {},
			failed = {},
		}
	end,
	methods = {
		clear_failure = function(self, path)
			if path then
				self.state.failed[path] = nil
			else
				self.state.failed = {}
			end
		end,

		resolve = function(self, file, src)
			return resolver.resolve(file, src, function(path, source_sig)
				if self.state.resolving[path] then
					return
				end
				if source_sig and self.state.failed[path] == source_sig then
					return
				end
				if type(self.deps.on_stale) == "function" then
					self.state.resolving[path] = true
					self.deps.on_stale(path, function(err)
						self.state.resolving[path] = nil
						if err then
							self.state.failed[path] = source_sig or true
						else
							self.state.failed[path] = nil
						end
					end)
				end
			end)
		end,

		refresh = function()
			for _, buf in ipairs(vim.api.nvim_list_bufs()) do
				if
					vim.api.nvim_buf_is_loaded(buf)
					and vim.bo[buf].filetype == "markdown"
					and vim.b[buf].snacks_image_attached
				then
					-- Refresh only Snacks' image observer, never scroll animations or other plugins.
					local group = "snacks.image.inline." .. buf
					if vim.fn.exists("#" .. group .. "#WinScrolled") == 1 then
						vim.api.nvim_exec_autocmds("WinScrolled", { group = group, buffer = buf, modeline = false })
					end
				end
			end
		end,

		-- Attach after Snacks loads without requiring it for users who do not install it.
		attach = function(self)
			local options = self.deps.get_options()
			local snacks = self.deps.get_snacks and self.deps.get_snacks() or nil
			if not self.deps.get_snacks then
				snacks = package.loaded["snacks"]
			end
			if not options.snacks or not snacks or not snacks.did_setup then
				return
			end
			snacks.config.image.enabled = true
			local image = snacks.image
			image.config.enabled = true
			image.config.doc.enabled = true
			self:emit("attached", image)
			if self.state.backend ~= image then
				local previous = image.config.resolve
				self.state.resolver = function(file, src)
					local current = self.deps.get_options()
					local resolved = (current.snacks and self.deps.resolve(file, src))
						or (previous and previous(file, src) or nil)
					return resolved and resolver.cache_png(resolved) or nil
				end
				self.state.backend = image
				image.config.resolve = self.state.resolver
				snacks.config.image.resolve = self.state.resolver
			end
			image.setup()
			for _, buf in ipairs(vim.api.nvim_list_bufs()) do
				if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "markdown" then
					image.doc.attach(buf)
				end
			end
		end,
	},
})
