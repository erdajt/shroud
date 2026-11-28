local keys = require("wraith.manager.spec_keys")

local function rejects(value, message)
	local ok, err = pcall(keys.validate, value)
	assert(not ok and tostring(err):find(message or "", 1, true), tostring(err))
end

local defaults = keys.normalize("x", "tool")
assert(#defaults == 5)
local modes = {}
for _, mapping in ipairs(defaults) do
	modes[mapping.mode] = true
	assert(mapping.keys == "x" and mapping.action == nil and mapping.description == "load tool")
end
for _, mode in ipairs({ "prompt.normal", "chat.normal", "output.normal", "buffer.normal", "terminal.copy.normal" }) do
	assert(modes[mode], mode)
end

for alias, count in pairs({ n = 5, i = 2, v = 5, x = 5, o = 5, c = 1, t = 1 }) do
	assert(#keys.normalize({ { "x", mode = alias } }, "tool") == count, alias)
end
assert(#keys.normalize({ { "x", mode = { "n", "chat.normal", "n" } } }, "tool") == 5)
assert(keys.normalize({ { "x", mode = "prompt.argument" } }, "tool")[1].mode == "prompt.argument")

local callback = function() end
local normalized = keys.normalize({
	{ "j", "command.help", mode = "chat.normal", desc = "help" },
	{ keys = "k", action = callback, mode = "chat.normal", description = "callback" },
	{ "l", "", mode = "chat.normal" },
	{ "h", "<NoP>", mode = "chat.normal" },
	{ "g", mode = "chat.normal" },
}, "tool")
assert(#normalized == 5 and normalized[1].action == "command.help" and normalized[1].description == "help")
assert(normalized[2].action == callback and normalized[2].description == "callback")
assert(normalized[3].action == "" and normalized[4].action == "" and normalized[5].action == nil)

local replaced = keys.normalize({
	{ "<Tab>", "command.help", mode = "chat.normal" },
	{ "z", "command.help", mode = "chat.normal" },
	{ "<C-i>", "command.settings", mode = "chat.normal" },
}, "tool")
assert(#replaced == 2 and replaced[1].action == "command.settings" and replaced[2].keys == "z")
local moved = keys.normalize({
	{ "<Tab>", false, mode = "chat.normal" },
	{ "<C-i>", "command.help", mode = "chat.normal" },
}, "tool", 64, replaced)
assert(#moved == 2 and moved[1].keys == "z" and moved[2].action == "command.help")
assert(replaced[1].action == "command.settings")

local inherited = keys.normalize({ { "x", callback, mode = "n" } }, "tool")
local removed = keys.normalize({ { keys = "x", action = false, mode = "chat.normal" } }, "tool", 64, inherited)
assert(#removed == 4 and #inherited == 5)
for _, mapping in ipairs(removed) do
	assert(mapping.mode ~= "chat.normal")
end
assert(#keys.normalize(false, "tool", 64, inherited) == 0)
assert(#keys.normalize({}, "tool", 64, inherited) == 5)

for _, value in ipairs({
	true,
	42,
	{ { "x", true } },
	{ { "x", { keys = "j" } } },
	{ { "x", mode = false } },
	{ { "x", mode = {} } },
	{ { "x", mode = { "n", false } } },
	{ { "x", mode = "s" } },
	{ { "x", desc = false } },
	{ { "x", "noop", keys = "x" } },
	{ { "x", "noop", action = false } },
	{ { "x", desc = "one", description = "two" } },
	{ { "x", unknown = true } },
	{ { "<invalid>", "noop" } },
	{ [1] = "x", [3] = "y" },
	{ "x", named = true },
}) do
	rejects(value)
end

local input = { { "x", mode = { "n", "i" } } }
local captured = keys.validate(input)
input[1][1], input[1].mode[1] = "changed", "bad"
assert(captured[1][1] == "x" and captured[1].mode[1] == "n")
