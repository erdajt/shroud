local recipes = require("wraith.manager.spec_key_recipes")
local spec =
	{ name = "tool", source = { kind = "local", dir = "/tmp/tool" }, dependencies = { "library" }, priority = 40 }
local evaluations, retained = 0, {}
spec.opts = function()
	error("options must remain deferred")
end
local raw = { { "x", "command.help", mode = "chat.normal" } }
local layers = recipes.capture({
	{ value = raw },
	{
		value = function(metadata, inherited)
			evaluations = evaluations + 1
			assert(metadata.priority == 40 and metadata.dependencies[1] == "library")
			assert(#inherited == 1 and inherited[1][1] == "x" and inherited[1][2] == "command.help")
			assert(inherited[1].mode == "chat.normal")
			metadata.source.dir, metadata.dependencies[1] = "/changed", "changed"
			inherited[#inherited + 1] = { "y", mode = "chat.normal" }
			retained[#retained + 1] = inherited
		end,
	},
	{
		value = function(metadata, inherited)
			evaluations = evaluations + 1
			assert(metadata.source.dir == "/tmp/tool" and metadata.dependencies[1] == "library")
			assert(#inherited == 2 and inherited[2][1] == "y")
			inherited[1][2] = "command.settings"
			return inherited
		end,
	},
})
assert(evaluations == 0)
raw[1][1] = "changed"
local result = recipes.resolve(spec, layers)
assert(evaluations == 2 and #result == 2 and result[1].keys == "x" and result[1].action == "command.settings")
retained[1][1][1] = "changed"
assert(result[1].keys == "x" and spec.source.dir == "/tmp/tool" and spec.dependencies[1] == "library")

local cleared = recipes.resolve(
	spec,
	recipes.capture({
		{ value = "x" },
		{ value = false },
		{
			value = function(_, inherited)
				assert(#inherited == 0)
				return { { "z", mode = "chat.normal" } }
			end,
		},
		{ value = {} },
	})
)
assert(#cleared == 1 and cleared[1].keys == "z")
assert(#recipes.resolve(
	spec,
	recipes.capture({ { value = "x" }, {
		value = function()
			return {}
		end,
	} })
) == 0)
assert(#recipes.resolve(
	spec,
	recipes.capture({ {
		value = function()
			return "x"
		end,
	} })
) == 5)

local calls = 0
local function invalid(value)
	local ok = pcall(
		recipes.resolve,
		spec,
		recipes.capture({
			{
				value = function()
					return value
				end,
			},
			{
				value = function()
					calls = calls + 1
					return {}
				end,
			},
		})
	)
	assert(not ok and calls == 0)
end
invalid(false)
invalid(42)
invalid({ { "x", { keys = "j" } } })
invalid({ { "<invalid>" } })
local failed, failure = pcall(recipes.resolve, spec, { {
	value = function()
		error("recipe failed")
	end,
} })
assert(
	not failed and tostring(failure):find("key layer 1", 1, true) and tostring(failure):find("recipe failed", 1, true)
)

local ok = pcall(recipes.capture, {
	{ value = { { "<invalid>", "noop" } } },
	{ value = false },
})
assert(not ok)
ok = pcall(recipes.capture, { { value = { { "x", { keys = "j" } } } }, { value = "x" } })
assert(not ok)

local first, second = {}, {}
for index = 1, 64 do
	first[index] = { "a" .. index, mode = "chat.normal" }
	second[index] = { "b" .. index, mode = "chat.normal" }
end
local inherited = recipes.resolve(
	spec,
	recipes.capture({
		{ value = first },
		{ value = second },
		{
			value = function(_, values)
				assert(#values == 128)
			end,
		},
		{
			value = function(_, values)
				local copy = {}
				for index, entry in ipairs(values) do
					copy[index] = { entry[1], entry[2], mode = entry.mode, desc = entry.desc }
				end
				return copy
			end,
		},
	})
)
assert(#inherited == 128 and inherited[1].keys == "a1" and inherited[128].keys == "b64")
