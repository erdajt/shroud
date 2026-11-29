local groups = require("wraith.manager.event_groups")

-- graph partitions canonical entries without exceeding the per-package declaration limit.
local function graph(entries)
	local result = { ordered = {}, origins = {} }
	for index, entry in ipairs(entries) do
		local position = math.floor((index - 1) / 256) + 1
		if not result.ordered[position] then
			local name = "package" .. position
			result.ordered[position] = { name = name, event = {} }
			result.origins[name] = { { module = "specs." .. name, path = "/tmp/" .. name .. ".lua" } }
		end
		local events = result.ordered[position].event
		events[#events + 1] = entry
	end
	return result
end

-- rejects verifies admission failures identify the responsible package and declaration origin.
local function rejects(input, expected)
	local ok, failure = pcall(groups.new, input)
	assert(not ok and tostring(failure):find(expected, 1, true), tostring(failure))
	local owner = input.ordered[#input.ordered].name
	for _, text in ipairs({ "package " .. owner, "specs." .. owner, "/tmp/" .. owner .. ".lua" }) do
		assert(tostring(failure):find(text, 1, true), tostring(failure))
	end
end

assert(#groups.new({ ordered = {} }) == 0)
local input = {
	ordered = {
		{
			name = "first",
			event = {
				"test.z",
				{ event = "test.a", pattern = "src/*" },
				{ event = "test.a", pattern = "" },
				{ event = "test.a", pattern = "src/*" },
				"test.a",
				"test.a",
			},
		},
		{
			name = "second",
			event = {
				{ event = "test.a", pattern = "" },
				{ event = "test.a", pattern = "*" },
				{ event = "test.a", pattern = "src/*" },
				"ready",
			},
		},
	},
}
local result = groups.new(input)
assert(#result == 3 and result[1].event == "ready" and result[2].event == "test.a" and result[3].event == "test.z")
assert(#result[1].patterns == 0 and #result[1].members == 1)
assert(result[1].members[1].name == "second" and result[1].members[1].unconditional)
assert(#result[1].members[1].pattern_indices == 0)
local shared = result[2]
assert(
	#shared.patterns == 3 and shared.patterns[1] == "src/*" and shared.patterns[2] == "" and shared.patterns[3] == "*"
)
assert(#shared.members == 2 and shared.members[1].name == "first" and shared.members[2].name == "second")
assert(shared.members[1].unconditional and not shared.members[2].unconditional)
assert(table.concat(shared.members[1].pattern_indices, ",") == "1,2")
assert(table.concat(shared.members[2].pattern_indices, ",") == "2,3,1")
shared.patterns[1], shared.members[1].pattern_indices[1] = "changed", 99
assert(input.ordered[1].event[2].pattern == "src/*")
assert(groups.new(input)[2].patterns[1] == "src/*", "returned groups retained shared mutable state")
input.ordered[1].event[3].pattern = "changed input"
assert(shared.patterns[2] == "", "group retained declaration tables")

local exact = {}
for index = 1, 512 do
	exact[index] = "test.event" .. index
end
assert(#groups.new(graph(exact)) == 512)
exact[513] = "test.overflow"
rejects(graph(exact), "event groups exceed 512: test.overflow")

local pairs = {}
for index = 1, 512 do
	pairs[index] = { event = "test.one", pattern = "pattern" .. index }
end
input = graph(pairs)
input.ordered[#input.ordered + 1] = { name = "duplicate", event = pairs }
result = groups.new(input)
assert(#result == 1 and #result[1].patterns == 512 and #result[1].members == 3)
assert(#result[1].members[3].pattern_indices == 512, "repeated package pairs were charged again")
pairs[513] = "ready"
assert(#groups.new(graph(pairs)) == 2, "exact declaration consumed pattern pair capacity")
pairs[513] = { event = "test.two", pattern = "pattern1" }
rejects(graph(pairs), "event pattern pairs exceed 512: test.two")

local bytes, pattern = {}, string.rep("é", 512)
assert(#pattern == 1024)
for index = 1, 64 do
	bytes[index] = { event = "test.bytes" .. index, pattern = pattern }
end
assert(#groups.new(graph(bytes)) == 64, "same pattern under different events lost groups")
input = graph(bytes)
input.ordered[2] = { name = "duplicate", event = bytes }
assert(#groups.new(input) == 64, "repeated package pairs consumed the full byte budget twice")
bytes[65] = { event = "test.bytes65", pattern = "" }
assert(#groups.new(graph(bytes)) == 65, "empty pattern consumed byte capacity")
bytes[66] = { event = "test.bytes66", pattern = "x" }
rejects(graph(bytes), "event pattern bytes exceed 64 kib: test.bytes66")

local capability = wraith.capabilities.event_pattern_matching_async
wraith.capabilities.event_pattern_matching_async = false
assert(#groups.new(graph({ "ready", "test.exact" })) == 2, "exact events required asynchronous matching")
rejects(graph({ { event = "test.async", pattern = "" } }), "event patterns require asynchronous matching")
wraith.capabilities.event_pattern_matching_async = capability
assert(groups.new(graph({ { event = "test.async", pattern = "" } }))[1].patterns[1] == "")
