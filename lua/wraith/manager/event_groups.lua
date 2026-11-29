local fields = require("wraith.manager.spec_fields")
local M = {}

-- new indexes canonical triggers without repeating shared patterns across package cohorts.
function M.new(graph)
	local result, groups, indexes = {}, {}, {}
	local count, bytes = 0, 0
	for _, spec in ipairs(graph.ordered) do
		local ok, failure = pcall(function()
			local members, seen = {}, {}
			for _, declaration in ipairs(spec.event) do
				local event, pattern = declaration, nil
				if type(declaration) == "table" then
					event, pattern = declaration.event, declaration.pattern
				end

				local group = groups[event]
				if not group then
					assert(#result < 512, "event groups exceed 512: " .. event)
					group = { event = event, patterns = {}, members = {} }
					groups[event], indexes[event] = group, {}
					result[#result + 1] = group
				end

				local member = members[event]
				if not member then
					member = { name = spec.name, unconditional = false, pattern_indices = {} }
					members[event], seen[event] = member, {}
					group.members[#group.members + 1] = member
				end
				if pattern == nil then
					member.unconditional = true
				else
					assert(
						wraith.capabilities.event_pattern_matching_async,
						"event patterns require asynchronous matching; update wraith: " .. event
					)
					local index = indexes[event][pattern]
					if not index then
						assert(count < 512, "event pattern pairs exceed 512: " .. event)
						assert(bytes + #pattern <= 65536, "event pattern bytes exceed 64 kib: " .. event)
						count, bytes = count + 1, bytes + #pattern
						index = #group.patterns + 1
						indexes[event][pattern], group.patterns[index] = index, pattern
					end
					if not seen[event][index] then
						seen[event][index] = true
						member.pattern_indices[#member.pattern_indices + 1] = index
					end
				end
			end
		end)
		if not ok then
			error(fields.failure(spec.name, graph.origins and graph.origins[spec.name], failure), 0)
		end
	end

	table.sort(result, function(left, right)
		return left.event < right.event
	end)
	return result
end

return M
