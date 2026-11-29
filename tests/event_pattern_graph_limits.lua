local normalize = require("wraith.manager.spec").normalize
local key_calls = 0
local function keys()
	key_calls = key_calls + 1
	return {}
end
local function rejects(input, expected)
	key_calls = 0
	local ok, failure = pcall(normalize, input)
	assert(not ok and tostring(failure):find(expected, 1, true), tostring(failure))
	assert(key_calls == 0, "event admission ran after key generators")
end

local declarations = {}
for package = 1, 9 do
	local patterns = {}
	for index = 1, 64 do
		patterns[index] = "pattern" .. ((package - 1) * 64 + index)
	end
	declarations[package] = {
		"owner/package" .. package,
		event = { event = "test.hidden", pattern = patterns },
		enabled = false,
	}
end
rejects(declarations, "512 unique patterns")
declarations[9] = { "owner/active", event = "test.active pattern1", keys = keys }
local graph = normalize(declarations)
assert(#graph.event_groups == 1 and graph.event_groups[1].patterns[1] == "pattern1")
assert(key_calls == 1, "hidden patterns consumed surviving group capacity")

local hidden_bytes = {}
for package = 1, 9 do
	local patterns = {}
	for index = 1, 8 do
		patterns[index] = string.format("%03d", (package - 1) * 8 + index) .. string.rep("x", 1021)
	end
	hidden_bytes[package] =
		{ "owner/hidden" .. package, enabled = false, event = { event = "test.hidden", pattern = patterns } }
end
rejects(hidden_bytes, "validated event patterns exceed 64 kib")

local incoming = {}
for index = 1, 512 do
	incoming[index] = { event = "test.full", pattern = "pattern" .. index }
end
graph = normalize({
	{
		"owner/full",
		event = function()
			return incoming
		end,
	},
	{ name = "full", event = "test.full pattern1" },
})
assert(#graph.by_name.full.event == 512 and #graph.event_groups[1].patterns == 512)

local generated = 0
local function resolved(event, pattern)
	return function()
		generated = generated + 1
		return { event = event, pattern = pattern }
	end
end
local names = {}
for index = 1, 512 do
	names[index] = "test.group" .. index
end
rejects({
	{
		"owner/first",
		event = function()
			return names
		end,
		keys = keys,
	},
	{ "owner/second", event = resolved("test.extra", "*"), keys = keys },
}, "event groups exceed 512")
assert(generated == 1)
rejects({
	{
		"owner/first",
		event = function()
			return incoming
		end,
		keys = keys,
	},
	{ "owner/second", event = resolved("test.second", "pattern1"), keys = keys },
}, "event pattern pairs exceed 512")
assert(generated == 2)

local large = string.rep("x", 1024)
local bytes = {}
for index = 1, 64 do
	bytes[index] = { event = "test.bytes" .. index, pattern = large }
end
rejects({
	{
		"owner/first",
		event = function()
			return bytes
		end,
		keys = keys,
	},
	{ "owner/second", event = resolved("test.extra", "x"), keys = keys },
}, "event pattern bytes exceed 64 kib")
assert(generated == 3)
local capability = wraith.capabilities.event_pattern_matching_async
wraith.capabilities.event_pattern_matching_async = false
rejects({ { "owner/unsupported", event = "test.async *", keys = keys } }, "asynchronous matching")
wraith.capabilities.event_pattern_matching_async = capability

package.preload["specs.pattern_origin"] = function()
	return { {
		"owner/origin",
		event = function()
			return "test.origin ["
		end,
		keys = keys,
	} }
end
local ok, failure = pcall(normalize, { import = "specs.pattern_origin" })
assert(not ok and tostring(failure):find("package origin", 1, true), tostring(failure))
assert(tostring(failure):find("specs.pattern_origin", 1, true), tostring(failure))
assert(key_calls == 0)
