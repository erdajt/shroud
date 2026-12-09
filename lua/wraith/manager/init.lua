local M = {}
local runtime = "wraith.manager.runtime"

function M.setup(specs, options)
	options = options == nil and {} or options
	assert(type(options) == "table", "manager options must be a table")
	for key in pairs(options) do
		assert(
			key == "ui" or key == "storage" or key == "defaults" or key == "dev" or key == "install" or key == "shipped",
			"unknown manager option: " .. tostring(key)
		)
	end
	if options.install ~= nil then
		assert(type(options.install) == "table", "install options must be a table")
		for key, value in pairs(options.install) do
			assert(key == "missing" and type(value) == "boolean", "install only accepts missing = boolean")
		end
	end

	local install = options.install and { missing = options.install.missing }
	for _, name in ipairs(wraith.plugins.list()) do
		assert(name ~= runtime, "package manager is already configured")
	end

	local graph =
		require("wraith.manager.spec_official").normalize(specs, options.defaults, options.dev, options.shipped)
	assert(
		#graph.ordered * 2 + #wraith.plugins.list() + 1 + (graph.key_groups.has_fallback and 1 or 0) <= 128,
		"managed packages exceed available lifecycle capacity"
	)

	local configured = require("wraith.manager.spec_fields").copy(options)
	configured.install = install
	wraith.plugins.load(runtime, {}, { dependency = false })
	local ok, err = pcall(wraith.plugins.call, runtime, "configure", graph, configured)
	if not ok then
		local unloaded, failure = pcall(wraith.plugins.unload, runtime)
		if not unloaded then
			error(tostring(err) .. "; manager cleanup: " .. tostring(failure))
		end
		error(err)
	end

	return M
end

for _, method in ipairs({
	"status",
	"load",
	"unload",
	"unload_all",
	"plan",
	"execute",
	"install",
	"update",
	"restore",
	"build",
	"build_dir",
	"clean",
	"cancel",
	"retry",
	"recover",
	"open",
}) do
	M[method] = function(...)
		return wraith.plugins.call(runtime, method, ...)
	end
end

return M
