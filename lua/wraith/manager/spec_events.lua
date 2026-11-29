local fields = require("wraith.manager.spec_fields")
local M = {}

-- normalize keeps exact names compatible while expanding bounded pattern declarations.
function M.normalize(value, limit)
	limit = limit or 64
	local result, seen, validated = {}, {}, {}
	local expanded = 0

	local function append(name, pattern)
		expanded = expanded + 1
		assert(expanded <= 512, "expanded event declarations exceed 512")
		assert(
			type(name) == "string" and #name > 0 and #name <= 128 and not name:find("%c"),
			"event declarations require exact event names"
		)
		wraith.events.listeners(name)
		if pattern ~= nil then
			assert(name:find(".", 1, true), "event patterns require a namespaced custom event: " .. name)
			assert(type(pattern) == "string", "event patterns must be strings")
			assert(
				wraith.capabilities.event_match_metadata and wraith.capabilities.event_pattern_matching,
				"event patterns require match metadata and pattern matching; update wraith"
			)
			if not validated[pattern] then
				wraith.events.matches(pattern, nil)
				validated[pattern] = true
			end
		end

		local identity = pattern
		if identity == nil then
			identity = false
		end
		seen[name] = seen[name] or {}
		if not seen[name][identity] then
			seen[name][identity] = true
			result[#result + 1] = pattern == nil and name or { event = name, pattern = pattern }
		end
	end

	local function descriptor(item)
		for key in pairs(item) do
			assert(key == "event" or key == "pattern", "unknown event descriptor field: " .. tostring(key))
		end
		local events = type(item.event) == "string" and { item.event } or item.event
		fields.array(events, "descriptor event names", 64)
		assert(#events > 0, "descriptor event names cannot be empty")
		if item.pattern == nil then
			for _, name in ipairs(events) do
				append(name)
			end
			return
		end

		local patterns = type(item.pattern) == "string" and { item.pattern } or item.pattern
		fields.array(patterns, "descriptor event patterns", 64)
		assert(#patterns > 0, "descriptor event patterns cannot be empty")
		for _, name in ipairs(events) do
			for _, pattern in ipairs(patterns) do
				append(name, pattern)
			end
		end
	end

	local function declaration(item)
		if type(item) == "string" then
			local name, pattern = item:match("^([^ ]+) +(.*)$")
			append(name or item, pattern)
			return
		end
		assert(type(item) == "table", "event declarations require strings, descriptors or exact-name groups")
		for key in pairs(item) do
			if type(key) == "string" then
				descriptor(item)
				return
			end
		end

		fields.array(item, "grouped event names", 64)
		assert(#item > 0, "grouped event names cannot be empty")
		for _, name in ipairs(item) do
			append(name)
		end
	end

	if type(value) == "string" then
		declaration(value)
		return result
	end
	assert(type(value) == "table", "event declarations require a string, descriptor or list")
	for key in pairs(value) do
		if type(key) == "string" then
			descriptor(value)
			return result
		end
	end
	for _, item in ipairs(fields.array(value, "event declarations", limit)) do
		declaration(item)
	end
	return result
end

return M
