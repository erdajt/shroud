local groups = require("wraith.manager.key_groups")
local keys = require("wraith.manager.spec_keys")

local function package(name, order, declarations)
	return { name = name, order = order, keys = keys.normalize(declarations, name, 512) }
end

local first = package("first", 1, { { "<Enter>", mode = "chat.normal", desc = "first binding" } })
local second = package("second", 2, { { "<CR>", "command.help", mode = "chat.normal" } })
local graph = { ordered = { second, first }, origins = {} }
local result = groups.new(graph)
assert(#result.ordered == 1 and not result.has_fallback)
local shared = result.ordered[1]
assert(shared.keys == "<Enter>" and shared.description == "first binding" and shared.mode == "chat.normal")
assert(shared.fallback == nil and not shared.noop)
assert(table.concat(shared.members, ",") == "second,first")
assert(result.by_identity[shared.identity] == shared)
assert(result.by_package.first[1] == shared and result.by_package.second[1] == shared)
assert(graph.ordered[1] == second and first.keys[1].action == nil)

first.keys[1].action = "command.settings"
result = groups.new(graph)
assert(result.has_fallback and result.ordered[1].fallback.name == "first")
assert(result.ordered[1].fallback.index == 1)
first.keys[1].description, first.name = "changed", "changed"
assert(result.ordered[1].description == "first binding" and result.ordered[1].fallback.name == "first")
assert(result.ordered[1].members[2] == "first")

first = package("first", 1, { { "z", "", mode = "chat.normal" }, { "x", mode = "chat.normal" } })
second = package("second", 2, { { "z", "<nop>", mode = "chat.normal" }, { "a", mode = "chat.normal" } })
result = groups.new({ ordered = { second, first }, origins = {} })
assert(#result.ordered == 3 and not result.has_fallback)
assert(result.ordered[1].keys == "z" and result.ordered[1].noop and result.ordered[1].fallback == nil)
assert(result.ordered[2].keys == "x" and result.ordered[3].keys == "a")
assert(table.concat(result.ordered[1].members, ",") == "second,first")

local literal = package("literal", 1, { { "x", "noop", mode = "chat.normal" } })
result = groups.new({ ordered = { literal }, origins = {} })
assert(not result.ordered[1].noop and result.has_fallback)
assert(result.ordered[1].fallback.name == "literal")

local silent = package("silent", 1, { { "x", "", mode = "chat.normal" } })
local active = package("active", 2, { { "x", mode = "chat.normal" } })
for _, order in ipairs({ { silent, active }, { active, silent } }) do
	order[1].order, order[2].order = 1, 2
	local ok, err = pcall(groups.new, {
		ordered = order,
		origins = { silent = { { module = "plugins.silent" } }, active = { { module = "plugins.active" } } },
	})
	assert(not ok and tostring(err):find("no-op", 1, true), tostring(err))
	assert(tostring(err):find("plugins.silent", 1, true) and tostring(err):find("plugins.active", 1, true))
end

local separate = package("separate", 1, { { "x", mode = { "chat.normal", "prompt.normal" } } })
result = groups.new({ ordered = { separate }, origins = {} })
assert(#result.ordered == 2 and #result.by_package.separate == 2)
assert(result.ordered[1].identity ~= result.ordered[2].identity)

separate.keys[#separate.keys + 1] = separate.keys[1]
result = groups.new({ ordered = { separate }, origins = {} })
assert(#result.ordered == 2 and #result.ordered[1].members == 1 and #result.by_package.separate == 2)

local earlier = package("earlier", 1, { { "a", mode = "chat.normal" }, { "b", mode = "chat.normal" } })
local later = package("later", 2, { { "b", mode = "chat.normal" }, { "a", mode = "chat.normal" } })
result = groups.new({ ordered = { later, earlier }, origins = {} })
assert(result.by_package.later[1].keys == "a" and result.by_package.later[2].keys == "b")
assert(later.keys[1].keys == "b" and earlier.keys[1].keys == "a")

local declarations = {}
for index = 1, 512 do
	declarations[index] = { "g" .. index, mode = "chat.normal" }
end
local full = package("full", 1, declarations)
local duplicate = package("duplicate", 2, { { "g1", mode = "chat.normal" } })
result = groups.new({ ordered = { full, duplicate }, origins = {} })
assert(#result.ordered == 512 and #result.ordered[1].members == 2)
duplicate.keys = keys.normalize({ { "other", mode = "chat.normal" } }, "duplicate")
local ok, err = pcall(groups.new, { ordered = { full, duplicate }, origins = {} })
assert(not ok and tostring(err):find("512", 1, true), tostring(err))

result = groups.new({ ordered = {}, origins = {} })
assert(#result.ordered == 0 and not result.has_fallback and next(result.by_package) == nil)
