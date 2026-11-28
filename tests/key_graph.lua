local normalize = require("wraith.manager.spec").normalize
local calls, retained = {}, nil
local graph = normalize({
	{ "owner/tool", keys = { { "x", "command.help", mode = "chat.normal" } } },
	{
		name = "tool",
		keys = function(spec, inherited)
			calls[#calls + 1] = spec.name
			assert(spec.priority == 80 and spec.dependencies[1] == "library")
			assert(spec.source.url == "https://github.com/owner/tool.git" and spec.order == 1)
			assert(not spec.lazy and spec.key_layers == nil and spec.implicit_lazy == nil)
			assert(#inherited == 1 and inherited[1][2] == "command.help")
			inherited[1][2] = "command.settings"
			retained = inherited
			spec.source.url, spec.dependencies[1] = "changed", "changed"
		end,
	},
	{
		name = "tool",
		priority = 80,
		dependencies = {
			{
				"owner/library",
				keys = function(spec)
					calls[#calls + 1] = spec.name
					assert(spec.lazy)
					return {}
				end,
			},
		},
		opts = function()
			error("options evaluated during graph construction")
		end,
	},
})
assert(table.concat(calls, ",") == "library,tool")
assert(graph.by_name.tool.lazy and #graph.start == 0)
assert(graph.by_name.tool.dependencies[1] == "library")
assert(graph.by_name.tool.keys[1].action == "command.settings")
retained[1][2] = "changed"
assert(graph.by_name.tool.keys[1].action == "command.settings")

local shared = 0
graph = normalize({
	{ "owner/left", dependencies = { "shared" } },
	{
		"owner/right",
		dependencies = { {
			"owner/shared",
			keys = function()
				shared = shared + 1
				return {}
			end,
		} },
	},
})
assert(shared == 1 and #graph.ordered == 3)
assert(graph.by_name.left.dependencies[1] == "shared" and graph.by_name.right.dependencies[1] == "shared")

local evaluated = 0
local function forbidden()
	evaluated = evaluated + 1
	return {}
end
local function rejects(input, expected)
	local ok, err = pcall(normalize, input)
	assert(not ok and tostring(err):find(expected, 1, true), tostring(err))
	assert(evaluated == 0)
end
rejects({ { "owner/tool", keys = forbidden, dependencies = { "missing" } } }, "unknown dependency")
rejects({
	{ "owner/first", keys = forbidden, dependencies = { "second" } },
	{ "owner/second", dependencies = { "first" } },
}, "dependency cycle")
rejects({
	{ "owner/first", keys = forbidden, main = "shared" },
	{ "owner/second", main = "shared" },
}, "duplicate package main module")
rejects({
	{ "owner/first", keys = forbidden, cmd = "inspect" },
	{ "owner/second", cmd = "inspect" },
}, "duplicate command trigger")
local many = {}
for index = 1, 64 do
	many[index] = { "owner/package" .. index, keys = forbidden }
end
rejects(many, "enabled packages exceed 63")

graph = normalize({
	{ "owner/tool", keys = "x" },
	{ "owner/disabled", enabled = false, keys = forbidden, specs = { { name = "tool", keys = forbidden } } },
	{ "owner/conditional", cond = false, keys = forbidden },
	{ "owner/optional", optional = true, keys = forbidden },
})
assert(evaluated == 0 and #graph.ordered == 1 and #graph.by_name.tool.keys == 5)

graph = normalize({
	{ "owner/cleared", keys = "x" },
	{ name = "cleared", keys = false },
	{ "owner/generated", keys = "y" },
	{
		name = "generated",
		keys = function()
			return {}
		end,
	},
	{ "owner/explicit", lazy = false, keys = "z" },
})
assert(table.concat(graph.start, ",") == "cleared,generated,explicit")
assert(#graph.by_name.cleared.keys == 0 and not graph.by_name.explicit.lazy)
graph = normalize(
	{ {
		"owner/default",
		keys = function(spec)
			assert(spec.lazy)
			return {}
		end,
	} },
	{ lazy = true }
)
assert(#graph.start == 0 and graph.by_name.default.lazy)

local ok, err = pcall(normalize, {
	{ "owner/first", keys = { { "<Enter>", mode = "chat.normal" } } },
	{
		"owner/second",
		keys = function()
			return { { "<CR>", mode = "chat.normal" } }
		end,
	},
})
assert(not ok and tostring(err):find("duplicate key trigger", 1, true))
assert(tostring(err):find("package first", 1, true) and tostring(err):find("package second", 1, true))

local later = 0
ok, err = pcall(normalize, {
	{
		"owner/invalid",
		priority = 100,
		keys = function()
			return false
		end,
	},
	{
		"owner/later",
		keys = function()
			later = later + 1
			return {}
		end,
	},
})
assert(not ok and later == 0 and tostring(err):find("package invalid", 1, true))
assert(tostring(err):find("key layer 1", 1, true))
