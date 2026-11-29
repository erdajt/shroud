local fields = require("wraith.manager.spec_fields")
local events = require("wraith.manager.spec_events")
local M = {}

-- validate detaches a raw declaration without evaluating generators.
function M.validate(value, validate_pattern)
	if value == nil or value == false or type(value) == "function" then
		return value
	end

	value = fields.copy(value)
	events.normalize(value, 64, validate_pattern)
	return value
end

-- capture validates all layers before a later false can discard their generators.
function M.capture(layers, validate_pattern)
	validate_pattern = validate_pattern or events.validator()
	local result = {}
	for index, layer in ipairs(fields.array(layers, "event layers", 256)) do
		assert(type(layer) == "table", "event layer must be a table")
		for key in pairs(layer) do
			assert(key == "value", "unknown event layer field: " .. tostring(key))
		end
		local ok, value = pcall(M.validate, layer.value, validate_pattern)
		if not ok then
			error("event layer " .. index .. ": " .. tostring(value), 0)
		end
		result[index] = { value = value }
	end
	return result
end

-- resolve evaluates surviving recipes and keeps their inherited lists detached.
function M.resolve(spec, layers, validate_pattern)
	validate_pattern = validate_pattern or events.validator()
	layers = M.capture(layers, validate_pattern)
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
				return events.normalize(inherited, 512, validate_pattern)
			end
			if value == nil then
				return result
			end

			local incoming = events.normalize(value, 64, validate_pattern)
			local combined, seen = {}, {}
			for _, declarations in ipairs({ result, incoming }) do
				for _, declaration in ipairs(declarations) do
					local name = type(declaration) == "string" and declaration or declaration.event
					local pattern = type(declaration) == "table" and declaration.pattern or false
					seen[name] = seen[name] or {}
					if not seen[name][pattern] then
						seen[name][pattern] = true
						combined[#combined + 1] = fields.copy(declaration)
					end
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
