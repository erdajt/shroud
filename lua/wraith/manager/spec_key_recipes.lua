local fields = require("wraith.manager.spec_fields")
local keys = require("wraith.manager.spec_keys")
local M = {}

-- capture validates every raw layer without invoking callbacks.
function M.capture(layers)
	local result = {}
	for index, layer in ipairs(fields.array(layers, "key layers", 256)) do
		assert(type(layer) == "table", "key layer must be a table")
		for key in pairs(layer) do
			assert(key == "value", "unknown key layer field: " .. tostring(key))
		end
		local ok, value = pcall(keys.validate, layer.value)
		if not ok then
			error("key layer " .. index .. ": " .. tostring(value), 0)
		end
		result[index] = { value = value }
	end
	return result
end

-- resolve evaluates surviving recipes with copied metadata and public positional declarations.
function M.resolve(spec, layers)
	local result = {}
	for index, layer in ipairs(M.capture(layers)) do
		local ok, resolved = pcall(function()
			if type(layer.value) ~= "function" then
				return keys.normalize(layer.value, spec.name, 64, result)
			end

			local inherited = {}
			for _, mapping in ipairs(result) do
				inherited[#inherited + 1] = {
					mapping.keys,
					mapping.action,
					mode = mapping.mode,
					desc = mapping.description,
				}
			end
			local returned = layer.value(fields.copy(spec), inherited)
			if returned ~= nil then
				inherited = returned
			end
			assert(
				type(inherited) == "table" or type(inherited) == "string",
				"generated keys must produce a string or list"
			)
			return keys.normalize(inherited, spec.name, 512)
		end)
		if not ok then
			error("key layer " .. index .. ": " .. tostring(resolved), 0)
		end
		result = resolved
	end
	return result
end

return M
