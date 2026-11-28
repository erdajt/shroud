local fields = require("wraith.manager.spec_fields")
local M = {}

-- new separates declaration precedence from dependency-ordered cohort activation.
function M.new(graph)
	local declared, rank = {}, {}
	for index, spec in ipairs(graph.ordered) do
		declared[index], rank[spec.name] = spec, index
	end
	table.sort(declared, function(left, right)
		return left.order < right.order
	end)

	local result = { ordered = {}, by_identity = {}, by_package = {}, has_fallback = false }
	local members, positions = {}, {}
	for _, spec in ipairs(declared) do
		result.by_package[spec.name] = {}
		for index, key in ipairs(spec.keys) do
			local identity = key.mode .. "\0" .. table.concat(wraith.keymap.parse(key.keys), "\0")
			local group = result.by_identity[identity]
			if not group then
				assert(#result.ordered < 512, "key groups exceed 512 unique mappings")
				group = {
					identity = identity,
					mode = key.mode,
					keys = key.keys,
					description = key.description,
					members = {},
					noop = key.action == "",
				}
				if key.action ~= nil and not group.noop then
					group.fallback = { name = spec.name, index = index }
					result.has_fallback = true
				end

				local position = #result.ordered + 1
				result.by_identity[identity], result.ordered[position] = group, group
				members[identity], positions[group] = {}, position
			elseif group.noop ~= (key.action == "") then
				local first = group.members[1]
				local failure = fields.failure(
					first,
					graph.origins and graph.origins[first],
					"mixed no-op and activating key declarations: " .. key.keys
				)
				error(fields.failure(spec.name, graph.origins and graph.origins[spec.name], failure), 0)
			end

			if not members[identity][spec.name] then
				members[identity][spec.name] = true
				group.members[#group.members + 1] = spec.name
				result.by_package[spec.name][#result.by_package[spec.name] + 1] = group
			end
		end
	end

	for _, group in ipairs(result.ordered) do
		table.sort(group.members, function(left, right)
			return rank[left] < rank[right]
		end)
	end
	for _, groups in pairs(result.by_package) do
		table.sort(groups, function(left, right)
			return positions[left] < positions[right]
		end)
	end
	return result
end

return M
