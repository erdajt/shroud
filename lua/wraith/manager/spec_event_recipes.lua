local fields = require("wraith.manager.spec_fields")
local M = {}

-- names validates exact host events before folding repeated declarations.
local function names(value, limit)
	if type(value) == "string" then
		value = { value }
	end

	local result, seen = {}, {}
	for _, name in ipairs(fields.array(value, "event declarations", limit)) do
		assert(
			type(name) == "string" and #name > 0 and #name <= 128 and not name:find("%c"),
			"event declarations require exact event names"
		)
		wraith.events.listeners(name)
		if not seen[name] then
			seen[name], result[#result + 1] = true, name
		end
	end
	return result
end

-- validate detaches a raw declaration without evaluating generators.
function M.validate(value)
	if value == nil or value == false or type(value) == "function" then
		return value
	end

	value = fields.copy(value)
	names(value, 64)
	return value
end

-- capture validates all layers before a later false can discard their generators.
function M.capture(layers)
	local result = {}
	for index, layer in ipairs(fields.array(layers, "event layers", 256)) do
		assert(type(layer) == "table", "event layer must be a table")
		for key in pairs(layer) do
			assert(key == "value", "unknown event layer field: " .. tostring(key))
		end
		local ok, value = pcall(M.validate, layer.value)
		if not ok then
			error("event layer " .. index .. ": " .. tostring(value), 0)
		end
		result[index] = { value = value }
	end
	return result
end

-- resolve evaluates surviving recipes and keeps their inherited lists detached.
function M.resolve(spec, layers)
	layers = M.capture(layers)
	local first = 1
	for index, layer in ipairs(layers) do
		if layer.value == false then
			first = index + 1
		end
	end

	local result = {}
	for index = first, #layers do
		local value = layers[index].value
		local ok, resolved = pcall(function()
			if type(value) == "function" then
				local inherited = fields.copy(result)
				local returned = value(fields.copy(spec), inherited)
				if returned ~= nil and returned ~= false then
					inherited = returned
				end
				return names(inherited, 512)
			end
			if value == nil then
				return result
			end

			local combined, seen = fields.copy(result), {}
			for _, name in ipairs(combined) do
				seen[name] = true
			end
			for _, name in ipairs(names(value, 64)) do
				if not seen[name] then
					seen[name], combined[#combined + 1] = true, name
				end
			end
			assert(#combined <= 512, "resolved event declarations exceed 512")
			return combined
		end)
		if not ok then
			error("event layer " .. index .. ": " .. tostring(resolved), 0)
		end
		result = resolved
	end
	return result
end

return M
