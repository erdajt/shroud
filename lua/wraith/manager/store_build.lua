local flow = require("wraith.manager.store_flow")
local files = require("wraith.manager.store_files")
local process = require("wraith.manager.store_process")
local M = {}
local stamp = ".shroud-built"

-- directory names where one package's build writes: a checkout stays as git made it.
function M.directory(root, name, commit)
	return root .. "/builds/" .. name .. "/" .. (commit or "local")
end

-- built tells whether the build of this checkout finished.
function M.built(root, name, commit)
	local ok, found = pcall(wraith.fs.stat, M.directory(root, name, commit) .. "/" .. stamp, { missing_ok = true })
	return ok and found.exists == true and found.type == "file"
end

-- start runs one package's build in its own directory and marks it when it succeeds.
function M.start(item, build, options, completed)
	local control = flow.new(completed)
	local output = M.directory(options.root, item.name, item.commit)

	local function failed(reason)
		control.finish({ state = "failed", error = tostring(reason):sub(1, 4096) })
	end

	local function mark()
		control.begin(function(callback)
			return files.start(
				"write",
				{ output .. "/" .. stamp, item.commit or "local", { overwrite = true } },
				callback
			)
		end, function(written)
			if written.state == "completed" then
				control.finish({ state = "completed", path = output })
			else
				failed(written.error)
			end
		end)
	end

	local function run()
		if type(build) == "function" then
			local ok, reason =
				pcall(build, { name = item.name, dir = item.path, build_dir = output, commit = item.commit })
			if ok then
				mark()
			else
				failed(reason)
			end
			return
		end

		local argv = type(build) == "string" and { "/bin/sh", "-c", build } or build
		control.begin(function(callback)
			return process.start(argv, {
				cwd = output,
				env = process.build_environment(item.path, output),
				timeout_ms = options.timeout_ms,
				progress = options.progress,
			}, callback)
		end, function(result)
			if result.state == "completed" and result.exit_code == 0 then
				mark()
				return
			end
			local reason = result.error or ("exit code " .. tostring(result.exit_code))
			if result.stderr and result.stderr ~= "" then
				reason = reason .. ": " .. result.stderr:sub(-2048)
			end
			failed(reason)
		end)
	end

	control.begin(function(callback)
		return files.start("remove", { output .. "/" .. stamp, {} }, callback)
	end, function()
		control.begin(function(callback)
			return files.start("mkdir", { output, { parents = true } }, callback)
		end, function(made)
			if made.state == "completed" then
				run()
			else
				failed(made.error)
			end
		end)
	end)

	return control
end

return M
