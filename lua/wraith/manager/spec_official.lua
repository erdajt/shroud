local M = {}

-- declare places the packages the host ships ahead of the caller's declarations, which override them by name.
function M.declare(specs)
	if not wraith.capabilities.plugins_official then
		return specs
	end

	local declared = {}
	for _, shipped in ipairs(wraith.plugins.official()) do
		declared[#declared + 1] = {
			shipped.source,
			name = shipped.name,
			dir = shipped.directory,
			main = shipped.module,
			config = true,
		}
	end
	declared[#declared + 1] = specs

	return declared
end

return M
