local normalize = require("wraith.manager.spec").normalize
local matcher, calls = wraith.events.matches, {}
wraith.events.matches = function(pattern, subject)
	calls[pattern] = (calls[pattern] or 0) + 1
	return matcher(pattern, subject)
end

local order, retained = {}, nil
local graph = normalize({
	{ "owner/app", event = { "test.shared", "test.shared src/*", "test.shared " } },
	{
		name = "app",
		dependencies = { { "owner/library", event = "test.shared src/*" } },
		event = function(spec, inherited)
			assert(#spec.event == 0 and #inherited == 3)
			assert(inherited[2].pattern == "src/*" and inherited[3].pattern == "")
			order[#order + 1] = "event"
			inherited[#inherited + 1] = { event = "test.shared", pattern = "*" }
			retained = inherited
			return false
		end,
		keys = function(spec)
			assert(#spec.event == 4 and spec.event[4].pattern == "*")
			order[#order + 1] = "key"
			return {}
		end,
	},
	{ name = "app", event = { { event = "test.shared", pattern = { "src/*", "", "*" } } } },
	{ "owner/excluded", enabled = false, event = "test.hidden src/*" },
	{ "owner/conditional", cond = false, event = "test.hidden src/*" },
	{ "owner/optional", optional = true, event = "test.hidden src/*" },
	{ "owner/reset", event = "test.reset src/*" },
	{ name = "reset", event = false },
})
assert(table.concat(order, ",") == "event,key")
assert(calls["src/*"] == 1 and calls[""] == 1 and calls["*"] == 1)
assert(#graph.event_groups == 1 and graph.event_groups[1].event == "test.shared")
local group = graph.event_groups[1]
assert(#group.patterns == 3 and table.concat(group.patterns, ",") == "src/*,,*")
assert(group.members[1].name == "library" and not group.members[1].unconditional)
assert(group.members[2].name == "app" and group.members[2].unconditional)
assert(table.concat(group.members[2].pattern_indices, ",") == "1,2,3")
retained[2].pattern = "changed"
assert(graph.by_name.app.event[2].pattern == "src/*" and group.patterns[1] == "src/*")
normalize({ { "owner/independent", event = "test.independent src/*" } })
assert(calls["src/*"] == 2, "a second graph reused syntax validation state")

graph = normalize({
	{ "owner/active", event = "test.active scoped/*" },
	{ "owner/parent", enabled = false, specs = { { "owner/removed", event = "test.removed scoped/*" } } },
})
assert(calls["scoped/*"] == 1 and #graph.event_groups == 1)
assert(graph.event_groups[1].event == "test.active" and graph.by_name.removed == nil)

local evaluated = 0
local function forbidden()
	evaluated = evaluated + 1
	error("discarded generator executed")
end
local function rejects(input, expected)
	local ok, failure = pcall(normalize, input)
	assert(not ok and tostring(failure):find(expected, 1, true), tostring(failure))
	assert(evaluated == 0)
end
for _, excluded in ipairs({ "enabled", "cond", "optional" }) do
	local declaration = { "owner/invalid", event = "test.hidden [", keys = forbidden }
	declaration[excluded] = excluded == "optional"
	rejects({ declaration }, "event pattern")
end
rejects({ { "owner/invalid", event = "test.hidden [" }, { name = "invalid", event = false } }, "event pattern")
rejects({
	{ "owner/parent", enabled = false, specs = { { "owner/invalid", event = "test.hidden [" } } },
}, "event pattern")
rejects({ { "owner/native", event = { event = "ready", pattern = "*" } } }, "namespaced custom event")

graph = normalize({
	{ "owner/reset", event = forbidden },
	{ name = "reset", event = false },
	{ name = "reset", event = "test.reset after/*" },
	{
		"owner/replace",
		event = function()
			return { event = "test.replace", pattern = "old/*" }
		end,
	},
	{
		name = "replace",
		event = function(_, inherited)
			assert(inherited[1].pattern == "old/*")
			inherited[1].pattern = "discarded/*"
			return { "test.replace new/*" }
		end,
	},
})
assert(evaluated == 0 and graph.by_name.reset.event[1].pattern == "after/*")
assert(#graph.by_name.replace.event == 1 and graph.by_name.replace.event[1].pattern == "new/*")
assert(calls["discarded/*"] == nil, "discarded generator mutation was compiled")
wraith.events.matches = matcher
