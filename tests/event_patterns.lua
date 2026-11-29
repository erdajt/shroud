local events = require("wraith.manager.spec_events")

-- check compares canonical entries without depending on table encoding order.
local function check(value, expected, limit)
	local actual = events.normalize(value, limit)
	assert(#actual == #expected, "unexpected event count")
	for index, entry in ipairs(expected) do
		if type(entry) == "string" then
			assert(actual[index] == entry, "exact event changed at " .. index)
		else
			assert(type(actual[index]) == "table", "pattern lost at " .. index)
			assert(actual[index].event == entry.event and actual[index].pattern == entry.pattern)
		end
	end
	return actual
end

check({}, {})
check("ready", { "ready" })
check({ "ready", "test.changed", "ready" }, { "ready", "test.changed" })
check({ { "ready", "test.first" }, "test.second" }, { "ready", "test.first", "test.second" })
check({ event = "ready" }, { "ready" })
check({ event = { "ready", "test.first", "ready" } }, { "ready", "test.first" })
check("test.changed src/*.go", { { event = "test.changed", pattern = "src/*.go" } })
check("test.changed   {src,lib}/* file", { { event = "test.changed", pattern = "{src,lib}/* file" } })
check("test.changed   ", { { event = "test.changed", pattern = "" } })
check({ event = "test.changed", pattern = "" }, { { event = "test.changed", pattern = "" } })
check({ "test.changed", "test.changed ", "test.changed *", "test.changed", "test.changed ", "test.changed *" }, {
	"test.changed",
	{ event = "test.changed", pattern = "" },
	{ event = "test.changed", pattern = "*" },
})
check({ event = "test.changed", pattern = "  leading space" }, {
	{ event = "test.changed", pattern = "  leading space" },
})

local declaration = {
	event = { "test.first", "test.second", "test.first" },
	pattern = { "src/*", "lib/*", "src/*" },
}
local expected = {
	{ event = "test.first", pattern = "src/*" },
	{ event = "test.first", pattern = "lib/*" },
	{ event = "test.second", pattern = "src/*" },
	{ event = "test.second", pattern = "lib/*" },
}
local detached = check(declaration, expected)
declaration.event[1], declaration.pattern[1] = "test.changed", "changed"
assert(detached[1].event == "test.first" and detached[1].pattern == "src/*")
detached[1].pattern = "modified"
assert(detached[2].pattern == "lib/*" and detached[3].pattern == "src/*")

check({
	"test.first",
	"test.first src/*",
	{ event = "test.first", pattern = "src/*" },
	{ event = "test.first", pattern = "lib/*" },
	"test.first",
}, {
	"test.first",
	{ event = "test.first", pattern = "src/*" },
	{ event = "test.first", pattern = "lib/*" },
})
check({ event = "test.glob", pattern = { "{,x}", "a,b", "[]]", "[^]]", "[!a]", "a\\*" } }, {
	{ event = "test.glob", pattern = "{,x}" },
	{ event = "test.glob", pattern = "a,b" },
	{ event = "test.glob", pattern = "[]]" },
	{ event = "test.glob", pattern = "[^]]" },
	{ event = "test.glob", pattern = "[!a]" },
	{ event = "test.glob", pattern = "a\\*" },
})

local invalid = {
	false,
	true,
	42,
	function() end,
	"",
	"unknown_native_event",
	"test.event\nname",
	"test.event\tpattern",
	{ [2] = "ready" },
	{ "ready", named = "test.event" },
	{ "ready", false },
	{ { { "test.event" } } },
	{ {} },
	{ { "test.event *" } },
	{ { [2] = "test.event" } },
	{ { "test.event", unknown = true } },
	{ event = "test.event", pattern = "*", unknown = true },
	{ "test.event", event = "test.other", pattern = "*" },
	{ pattern = "*" },
	{ event = {}, pattern = "*" },
	{ event = "test.event", pattern = {} },
	{ event = { [2] = "test.event" }, pattern = "*" },
	{ event = "test.event", pattern = { [2] = "*" } },
	{ event = { "test.event *" }, pattern = "*" },
	{ event = { { "test.event" } }, pattern = "*" },
	{ event = "test.event", pattern = { { "*" } } },
	{ event = "test.event", pattern = false },
	{ event = false, pattern = "*" },
	{ event = "ready", pattern = "*" },
	{ event = { "test.event", "response_finished" }, pattern = "*" },
	"ready *",
	"ready ",
	"response_finished *",
}
local cycle = {}
cycle[1] = cycle
invalid[#invalid + 1] = cycle
invalid[#invalid + 1] = { event = cycle, pattern = "*" }
invalid[#invalid + 1] = { event = "test.event", pattern = cycle }
for _, pattern in ipairs({ "[", "{", "a\\", "[z-a]", "[[:alpha:]]", "[a&&b]", string.char(255) }) do
	invalid[#invalid + 1] = { event = "test.event", pattern = pattern }
end
for byte = 0, 31 do
	invalid[#invalid + 1] = { event = "test.event", pattern = "a" .. string.char(byte) }
end
invalid[#invalid + 1] = { event = "test.event", pattern = string.char(127) }
assert(not pcall(events.normalize, nil))
for index, value in ipairs(invalid) do
	assert(not pcall(events.normalize, value), "accepted invalid declaration " .. index)
end

local name = "test." .. string.rep("x", 123)
assert(#name == 128)
check(name, { name })
assert(not pcall(events.normalize, name .. "x"))
local pattern = string.rep("é", 512)
check({ event = "test.boundary", pattern = pattern }, { { event = "test.boundary", pattern = pattern } })
assert(not pcall(events.normalize, { event = "test.boundary", pattern = pattern .. "x" }))

local repeated, generated = {}, {}
for index = 1, 512 do
	generated[index] = "test.event"
	if index <= 64 then
		repeated[index] = "ready"
	end
end
check(repeated, { "ready" })
check(generated, { "test.event" }, 512)
assert(not pcall(events.normalize, generated))
repeated[65], generated[513] = "ready", "test.event"
assert(not pcall(events.normalize, repeated))
assert(not pcall(events.normalize, generated, 512))

local names, patterns = {}, {}
for index = 1, 64 do
	names[index], patterns[index] = "test.event" .. index, "path" .. index
end
assert(#events.normalize({ names }) == 64)
assert(#events.normalize({ event = names, pattern = "*" }) == 64)
assert(#events.normalize({ event = "test.event", pattern = patterns }) == 64)
names[65], patterns[65] = "test.event65", "path65"
assert(not pcall(events.normalize, { names }))
assert(not pcall(events.normalize, { event = names, pattern = "*" }))
assert(not pcall(events.normalize, { event = "test.event", pattern = patterns }))

local eight, sixty_four = {}, {}
for index = 1, 64 do
	sixty_four[index] = "*"
	if index <= 8 then
		eight[index] = "test.same"
	end
end
check({ event = eight, pattern = sixty_four }, { { event = "test.same", pattern = "*" } })
eight[9] = "test.same"
assert(not pcall(events.normalize, { event = eight, pattern = sixty_four }))
eight[9] = nil
assert(not pcall(events.normalize, { { event = eight, pattern = sixty_four }, "test.same *" }))
for index = 1, 64 do
	sixty_four[index] = "pattern" .. index
	if index <= 8 then
		eight[index] = "test.event" .. index
	end
end
local expanded = events.normalize({ event = eight, pattern = sixty_four })
assert(#expanded == 512 and expanded[1].event == "test.event1" and expanded[1].pattern == "pattern1")
assert(expanded[512].event == "test.event8" and expanded[512].pattern == "pattern64")

for _, capability in ipairs({ "event_match_metadata", "event_pattern_matching" }) do
	local original = wraith.capabilities[capability]
	wraith.capabilities[capability] = false
	check({ "ready", "test.event" }, { "ready", "test.event" })
	assert(not pcall(events.normalize, "test.event *"))
	assert(not pcall(events.normalize, { event = "test.event", pattern = "" }))
	wraith.capabilities[capability] = original
end
