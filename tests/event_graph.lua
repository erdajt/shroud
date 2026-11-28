local normalize = require("wraith.manager.spec").normalize
local calls, retained = {}, nil
local graph = normalize({
	{ "owner/tool", event = { "ready", "ready" }, cmd = "inspect" },
	{
		name = "tool",
		priority = 80,
		dependencies = {
			{
				"owner/library",
				event = function(spec, inherited)
					calls[#calls + 1] = "event:" .. spec.name
					assert(spec.lazy and #spec.event == 0 and #spec.keys == 0 and #inherited == 0)
					return "test.library"
				end,
				keys = function(spec)
					calls[#calls + 1] = "key:" .. spec.name
					assert(#calls == 3 and spec.event[1] == "test.library" and spec.lazy)
					return {}
				end,
			},
		},
		event = function(spec, inherited)
			calls[#calls + 1] = "event:" .. spec.name
			assert(spec.priority == 80 and spec.dependencies[1] == "library")
			assert(spec.source.url == "https://github.com/owner/tool.git" and spec.order == 1)
			assert(spec.lazy and #spec.event == 0 and #spec.keys == 0)
			assert(#inherited == 1 and inherited[1] == "ready")
			inherited[2], retained = "test.tool", inherited
			spec.source.url, spec.dependencies[1] = "changed", "changed"
			return false
		end,
		keys = function(spec)
			calls[#calls + 1] = "key:" .. spec.name
			assert(table.concat(spec.event, ",") == "ready,test.tool" and spec.lazy)
			return {}
		end,
		opts = function()
			error("opts evaluated during event normalization")
		end,
	},
	{ name = "tool", cmd = { "inspect", "inspect.more" } },
})
assert(table.concat(calls, ",") == "event:library,event:tool,key:library,key:tool")
assert(table.concat(graph.by_name.tool.event, ",") == "ready,test.tool")
assert(table.concat(graph.by_name.tool.cmd, ",") == "inspect,inspect.more")
assert(graph.by_name.tool.dependencies[1] == "library" and #graph.start == 0)
retained[1] = "test.changed"
assert(graph.by_name.tool.event[1] == "ready")

local evaluated = 0
local function forbidden()
	evaluated = evaluated + 1
	return {}
end
local function rejects(input, expected)
	local ok, failure = pcall(normalize, input)
	assert(not ok and tostring(failure):find(expected, 1, true), tostring(failure))
	assert(evaluated == 0)
end
rejects({ { "owner/tool", event = forbidden, keys = forbidden, dependencies = { "missing" } } }, "unknown dependency")
rejects({
	{ "owner/first", event = forbidden, keys = forbidden, dependencies = { "second" } },
	{ "owner/second", dependencies = { "first" } },
}, "dependency cycle")
rejects({
	{ "owner/first", event = forbidden, keys = forbidden, main = "shared" },
	{ "owner/second", main = "shared" },
}, "duplicate package main module")
rejects({
	{ "owner/first", event = forbidden, keys = forbidden, cmd = "inspect" },
	{ "owner/second", cmd = "inspect" },
}, "duplicate command trigger")
local many = {}
for index = 1, 64 do
	many[index] = { "owner/package" .. index, event = forbidden, keys = forbidden }
end
rejects(many, "enabled packages exceed 63")

graph = normalize({
	{ "owner/tool", event = "ready" },
	{ "owner/disabled", enabled = false, event = forbidden, specs = { { name = "tool", event = forbidden } } },
	{ "owner/conditional", cond = false, event = forbidden },
	{ "owner/optional", optional = true, event = forbidden },
})
assert(evaluated == 0 and #graph.ordered == 1 and graph.by_name.tool.event[1] == "ready")
graph = normalize({
	{ "owner/reset", event = forbidden },
	{ name = "reset", event = false },
	{ "owner/cleared", event = "ready" },
	{
		name = "cleared",
		event = function()
			return {}
		end,
	},
	{ "owner/explicit", event = "ready", lazy = false },
	{ "owner/empty", event = false, lazy = true },
})
assert(evaluated == 0 and #graph.by_name.reset.event == 0 and #graph.by_name.cleared.event == 0)
assert(table.concat(graph.start, ",") == "reset,cleared,explicit" and graph.by_name.empty.lazy)

for _, policy in ipairs({ false, true }) do
	graph = normalize({
		{
			"owner/default",
			event = function(spec)
				assert(spec.lazy == policy and #spec.event == 0)
				return {}
			end,
		},
	}, { lazy = policy })
	assert(graph.by_name.default.lazy == policy and #graph.start == (policy and 0 or 1))
end
local event_count = 0
graph = normalize({
	{ "owner/parent", dependencies = { "shared" } },
	{
		"owner/other",
		dependencies = {
			{
				"owner/shared",
				event = function(spec)
					event_count = event_count + 1
					assert(spec.lazy)
					return {}
				end,
			},
		},
	},
	{
		"owner/generated",
		event = function(spec)
			assert(not spec.lazy)
			return "test.generated"
		end,
		keys = function(spec)
			assert(spec.lazy and spec.event[1] == "test.generated")
			return {}
		end,
	},
	{
		"owner/keyonly",
		event = function(spec)
			assert(not spec.lazy)
			return {}
		end,
		keys = function(spec)
			assert(not spec.lazy and #spec.event == 0)
			return "x"
		end,
	},
})
assert(event_count == 1 and graph.by_name.shared.lazy and graph.by_name.generated.lazy and graph.by_name.keyonly.lazy)

local latest = function()
	return "test.latest"
end
local snapshots = 0
for _, raw in ipairs({ latest, false }) do
	graph = normalize({
		{ "owner/snapshot", event = "ready" },
		{
			name = "snapshot",
			event = raw,
			enabled = function(spec)
				assert(spec.event == raw)
				snapshots = snapshots + 1
				return true
			end,
			cond = function(spec)
				assert(spec.event == raw)
				snapshots = snapshots + 1
				return true
			end,
		},
	})
	assert(#graph.by_name.snapshot.event == (raw == false and 0 or 1))
end
assert(snapshots == 4)

local directory = wraith.paths.stdpath("data") .. "/event-development"
wraith.fs.mkdir(directory, { parents = true })
for _, raw in ipairs({ latest, false }) do
	local selected = 0
	graph = normalize(
		{
			{ "owner/development", event = "ready", dev = true },
			{ name = "development", event = raw },
		},
		nil,
		{
			path = function(spec)
				assert(spec.event == raw)
				selected = selected + 1
				return directory
			end,
		}
	)
	assert(selected == 1 and graph.by_name.development.source.dir == directory)
end

graph = normalize({
	{ "owner/restored", event = "test.original" },
	{ "owner/removed", enabled = false, specs = { { name = "restored", event = false } } },
})
assert(graph.by_name.restored.event[1] == "test.original" and graph.by_name.restored.lazy)

package.preload["event_specs.original"] = function()
	return { { "owner/imported", event = "ready" } }
end
package.preload["event_specs.override"] = function()
	return { {
		name = "imported",
		event = function()
			error("event fixture failure")
		end,
	} }
end
local ok, failure = pcall(normalize, {
	{ import = "event_specs.original" },
	{ import = "event_specs.override" },
	{ "owner/late", keys = forbidden },
})
assert(not ok and evaluated == 0)
for _, text in ipairs({
	"package imported",
	"event layer 2",
	"event_specs.original",
	"event_specs.override",
	"event fixture failure",
}) do
	assert(tostring(failure):find(text, 1, true), tostring(failure))
end
rejects({
	{ "owner/tool", event = "unknown_native_event" },
	{ name = "tool", event = false, keys = forbidden },
}, "unknown event")

local later = 0
ok, failure = pcall(normalize, {
	{ "owner/first", priority = 100, keys = forbidden },
	{
		"owner/invalid",
		event = function()
			return { "unknown_native_event" }
		end,
	},
	{
		"owner/later",
		event = function()
			later = later + 1
			return {}
		end,
	},
})
assert(not ok and evaluated == 0 and later == 0)
assert(tostring(failure):find("package invalid", 1, true) and tostring(failure):find("event layer 1", 1, true))
