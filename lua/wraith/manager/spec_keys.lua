local fields = require("wraith.manager.spec_fields")
local M = {}
local aliases = {
	n = { "prompt.normal", "chat.normal", "output.normal", "buffer.normal", "terminal.copy.normal" },
	i = { "prompt.insert", "buffer.insert" },
	v = { "prompt.visual", "chat.visual", "output.visual", "buffer.visual", "terminal.copy.visual" },
	x = { "prompt.visual", "chat.visual", "output.visual", "buffer.visual", "terminal.copy.visual" },
	o = { "prompt.operator", "chat.operator", "output.operator", "buffer.operator", "terminal.copy.operator" },
	c = { "command" },
	t = { "terminal" },
}
local allowed = { [1] = true, [2] = true, keys = true, action = true, mode = true, desc = true, description = true }

-- declarations validates each entry before canonical replacements can hide it.
local function declarations(value, limit)
	if type(value) == "string" then
		value = { value }
	end

	local result = {}
	for _, entry in ipairs(fields.array(value, "key declarations", limit)) do
		if type(entry) == "string" then
			entry = { entry }
		end
		assert(type(entry) == "table", "key declaration must be a string or table")
		for key in pairs(entry) do
			assert(allowed[key], "unknown key declaration field: " .. tostring(key))
		end
		assert(
			not (entry[1] ~= nil and entry.keys ~= nil)
				and not (entry[2] ~= nil and entry.action ~= nil)
				and not (entry.desc ~= nil and entry.description ~= nil),
			"duplicate key declaration fields"
		)

		local lhs, action, description = entry[1], entry[2], entry.desc
		if entry.keys ~= nil then
			lhs = entry.keys
		end
		if entry.action ~= nil then
			action = entry.action
		end
		if entry.description ~= nil then
			description = entry.description
		end
		assert(
			type(lhs) == "string" and #lhs > 0 and #lhs <= 256 and not lhs:find("%c"),
			"invalid key declaration keys"
		)
		assert(
			action == nil
				or action == false
				or type(action) == "function"
				or type(action) == "string" and #action <= 256,
			"key action must be a string, function, false or nil; native input tables belong in keymap.set"
		)
		assert(description == nil or type(description) == "string", "invalid key declaration description")
		if type(action) == "string" and action:lower() == "<nop>" then
			action = ""
		end

		local modes = entry.mode
		if modes == nil then
			modes = "n"
		end
		if type(modes) == "string" then
			modes = { modes }
		end
		fields.array(modes, "key modes", 64)
		assert(#modes > 0, "key modes must not be empty")
		local seen = {}
		local canonical = table.concat(wraith.keymap.parse(lhs), "\0")
		for _, mode in ipairs(modes) do
			assert(type(mode) == "string", "key mode must be a string")
			for _, concrete in ipairs(aliases[mode] or { mode }) do
				wraith.keymap.validate(concrete, lhs)
				if not seen[concrete] then
					seen[concrete] = true
					result[#result + 1] = {
						keys = lhs,
						action = action,
						mode = concrete,
						description = description,
						identity = concrete .. "\0" .. canonical,
					}
				end
			end
		end
	end
	return result
end

-- validate captures a raw layer without evaluating generated declarations.
function M.validate(value, limit)
	if value == nil or value == false or type(value) == "function" then
		return value
	end

	value = fields.copy(value)
	M.normalize(value, "package", limit or 64)
	return value
end

-- normalize folds one layer into detached concrete mappings while retaining declaration order.
function M.normalize(value, name, limit, inherited)
	local result, positions = {}, {}
	for _, mapping in ipairs(fields.copy(inherited or {})) do
		local identity = mapping.mode .. "\0" .. table.concat(wraith.keymap.parse(mapping.keys), "\0")
		positions[identity], result[#result + 1] = #result + 1, mapping
	end
	if value == nil then
		return result
	end
	if value == false then
		return {}
	end

	local removed = {}
	for _, mapping in ipairs(declarations(fields.copy(value), limit or 64)) do
		local identity = mapping.identity
		local index = positions[identity]
		mapping.identity = nil
		if mapping.action == false then
			if index then
				removed[index], positions[identity] = true, nil
			end
		else
			if mapping.description == nil then
				mapping.description = "load " .. name
			end
			index = index or #result + 1
			positions[identity], result[index] = index, mapping
		end
	end

	local folded = {}
	for index, mapping in ipairs(result) do
		if not removed[index] then
			folded[#folded + 1] = mapping
		end
	end
	assert(#folded <= 512, "expanded key declarations exceed 512 mappings")
	return folded
end

return M
