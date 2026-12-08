local M = {}

-- declare places the packages the host ships ahead of the caller's declarations, which override them by name.
-- it also returns how many it placed.
function M.declare(specs)
	if not wraith.capabilities.plugins_official then
		return specs, 0
	end

	local declared = {}
	for _, shipped in ipairs(wraith.plugins.official()) do
		declared[#declared + 1] = {
			shipped.source,
			dir = shipped.directory,
			main = shipped.module,
			config = true,
			lazy = false,
			cond = true,
		}
	end

	local count = #declared
	declared[count + 1] = specs

	return declared, count
end

-- normalize keeps the caller's configuration working when a shipped package cannot join it.
-- declarations that need a shipped package to stand fail with the reason it could not join.
function M.normalize(specs, defaults, dev)
	local normalize = require("wraith.manager.spec").normalize
	local declared, count = M.declare(specs)
	if count == 0 then
		return normalize(declared, defaults, dev)
	end

	local ok, graph = pcall(normalize, declared, defaults, dev)
	if ok then
		return graph
	end

	local alone, own = pcall(normalize, specs == nil and {} or specs, defaults, dev)
	assert(alone, graph)
	print("packages shipped with wraith were left out: " .. tostring(graph))

	return own
end

return M
