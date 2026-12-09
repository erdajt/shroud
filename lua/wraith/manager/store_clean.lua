local flow = require("wraith.manager.store_flow")
local files = require("wraith.manager.store_files")
local M = {}

-- start removes every checkout and build directory that keep does not name.
-- keep maps a package name to the set of commits still in use.
function M.start(options, keep, progress, completed)
	local control = flow.new(completed)
	local doomed = {}

	local function list(path, next)
		control.begin(function(callback)
			return files.start("list", { path, { limit = 1024 } }, callback)
		end, function(result)
			if result.state ~= "completed" then
				next(nil)
				return
			end
			assert(not result.result.truncated, "too many entries to clean safely: " .. path)
			next(result.result.entries)
		end)
	end

	local function remove(index)
		local path = doomed[index]
		if not path then
			local count = #doomed == 1 and "1 directory" or #doomed .. " directories"
			control.finish({ state = "cleaned", removed = #doomed, message = "removed " .. count })
			return
		end

		progress("cleaning", nil, "remove " .. path)
		control.begin(function(callback)
			return files.start("remove", { path, { recursive = true } }, callback)
		end, function(result)
			assert(result.state == "completed", result.error)
			remove(index + 1)
		end)
	end

	local roots = { options.root .. "/objects", options.root .. "/builds" }
	local survey
	survey = function(index)
		local root = roots[index]
		if not root then
			remove(1)
			return
		end

		list(root, function(packages)
			local visit
			visit = function(position)
				local entry = packages and packages[position]
				if not entry then
					survey(index + 1)
					return
				end

				local path, kept = root .. "/" .. entry.name, keep[entry.name]
				if entry.type ~= "directory" or not kept then
					if entry.type == "directory" then
						doomed[#doomed + 1] = path
					end
					visit(position + 1)
					return
				end

				list(path, function(commits)
					for _, commit in ipairs(commits or {}) do
						if commit.type == "directory" and not kept[commit.name] then
							doomed[#doomed + 1] = path .. "/" .. commit.name
						end
					end
					visit(position + 1)
				end)
			end
			visit(1)
		end)
	end

	function control.confirmed()
		return nil
	end

	progress("cleaning", nil, "look for checkouts nothing names")
	survey(1)
	return control
end

return M
