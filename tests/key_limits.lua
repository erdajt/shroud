local keys = require("wraith.manager.spec_keys")
local recipes = require("wraith.manager.spec_key_recipes")
local spec = { name = "tool" }
local function entries(count, mode)
	local values = {}
	for index = 1, count do
		values[index] = { "g" .. index, mode = mode }
	end
	return values
end

assert(#keys.normalize(entries(64, "n"), "tool") == 320)
assert(not pcall(keys.validate, entries(65, "chat.normal")))
local oversized = entries(64, { "n", "x" })
assert(not pcall(keys.validate, oversized))
assert(not pcall(recipes.capture, { { value = oversized }, { value = false } }))
local limit = keys.normalize(entries(512, "chat.normal"), "tool", 512)
assert(#limit == 512)
assert(not pcall(keys.normalize, entries(513, "chat.normal"), "tool", 512))
assert(not pcall(keys.normalize, entries(103, "n"), "tool", 512))

local replaced = keys.normalize({ { "g1", "command.help", mode = "chat.normal" } }, "tool", 64, limit)
assert(#replaced == 512 and replaced[1].action == "command.help")
local moved = keys.normalize({
	{ "g1", false, mode = "chat.normal" },
	{ "g513", mode = "chat.normal" },
}, "tool", 64, replaced)
assert(#moved == 512 and moved[1].keys == "g2" and moved[512].keys == "g513")
assert(not pcall(keys.normalize, { { "g513", mode = "chat.normal" } }, "tool", 64, limit))
assert(#limit == 512 and limit[1].action == nil)

local layers = {}
for index = 1, 256 do
	layers[index] = { value = false }
end
assert(#recipes.capture(layers) == 256 and #recipes.resolve(spec, layers) == 0)
layers[257] = { value = false }
assert(not pcall(recipes.capture, layers))

local generated = recipes.resolve(spec, { {
	value = function()
		return entries(512, "chat.normal")
	end,
} })
assert(#generated == 512)
assert(not pcall(recipes.resolve, spec, { {
	value = function()
		return entries(513, "chat.normal")
	end,
} }))
assert(not pcall(recipes.resolve, spec, { {
	value = function()
		return entries(103, "n")
	end,
} }))

local malformed = { { "x", "command.help" }, { "x", true } }
assert(not pcall(keys.normalize, malformed, "tool"))
assert(not pcall(recipes.capture, { { value = malformed }, { value = false } }))
