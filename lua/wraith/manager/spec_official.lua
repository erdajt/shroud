local M = {}

-- followed reads which shipped packages track their remote instead of the copy the release ships.
local function followed(options)
	options = options == nil and {} or options
	assert(type(options) == "table", "shipped options must be a table")
	for key in pairs(options) do
		assert(key == "follow", "unknown shipped option: " .. tostring(key))
	end

	local follow = options.follow == nil and {} or options.follow
	if type(follow) == "boolean" then
		return function()
			return follow
		end
	end

	assert(type(follow) == "table", "shipped follow is true, false or a list of package names")
	local names, known = {}, {}
	for _, shipped in ipairs(wraith.plugins.official()) do
		known[shipped.name] = true
	end
	for _, name in ipairs(require("wraith.manager.spec_fields").array(follow, "shipped follow", 63)) do
		assert(type(name) == "string" and known[name], "wraith ships no package named " .. tostring(name))
		names[name] = true
	end
	return function(name)
		return names[name] == true
	end
end

-- declare places the packages the host ships ahead of the caller's declarations, which override them by name.
-- a followed package is declared by its remote alone, so it is installed, locked and updated like any other.
-- it also returns how many it placed.
function M.declare(specs, options)
	if not wraith.capabilities.plugins_official then
		assert(options == nil, "this wraith ships no packages to follow")
		return specs, 0
	end

	local declared, follows = {}, followed(options)
	for _, shipped in ipairs(wraith.plugins.official()) do
		declared[#declared + 1] = {
			shipped.source,
			dir = not follows(shipped.name) and shipped.directory or nil,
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
function M.normalize(specs, defaults, dev, options)
	local normalize = require("wraith.manager.spec").normalize
	local declared, count = M.declare(specs, options)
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
