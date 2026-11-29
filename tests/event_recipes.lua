local recipes = require("wraith.manager.spec_event_recipes")
local spec = {
	name = "tool",
	source = { kind = "local", dir = "/tmp/tool" },
	dependencies = { "library" },
	priority = 40,
}
local calls, retained = 0, {}
local raw = { "ready", "test.first", "ready" }
local layers = recipes.capture({
	{ value = raw },
	{
		value = function(metadata, inherited)
			calls = calls + 1
			assert(metadata.priority == 40 and metadata.dependencies[1] == "library")
			assert(#inherited == 2 and inherited[1] == "ready" and inherited[2] == "test.first")
			metadata.source.dir, metadata.dependencies[1] = "/changed", "changed"
			inherited[#inherited + 1] = "test.second"
			retained[#retained + 1] = inherited
		end,
	},
	{
		value = function(metadata, inherited)
			calls = calls + 1
			assert(metadata.source.dir == "/tmp/tool" and metadata.dependencies[1] == "library")
			assert(#inherited == 3 and inherited[3] == "test.second")
			inherited[#inherited + 1] = "test.first"
			inherited[#inherited + 1] = "test.third"
			return false
		end,
	},
})
assert(calls == 0 and layers[1].value ~= raw)
raw[1] = "test.changed"
local result = recipes.resolve(spec, layers)
assert(calls == 2 and table.concat(result, ",") == "ready,test.first,test.second,test.third")
retained[1][1] = "test.changed"
assert(result[1] == "ready" and spec.source.dir == "/tmp/tool" and spec.dependencies[1] == "library")

local function resolve(...)
	local entries = {}
	for index = 1, select("#", ...) do
		entries[index] = { value = select(index, ...) }
	end
	return recipes.resolve(spec, entries)
end

assert(recipes.validate(nil) == nil and recipes.validate(false) == false)
assert(recipes.validate("ready") == "ready")
local callback = function() end
assert(recipes.validate(callback) == callback)
assert(#resolve() == 0 and #resolve(false) == 0)
assert(table.concat(resolve("ready", nil, {}, { "ready", "test.first" }), ",") == "ready,test.first")
assert(table.concat(
	resolve("ready", function(_, inherited)
		assert(inherited[1] == "ready")
		return { "test.new", "test.new", "test.last" }
	end),
	","
) == "test.new,test.last")
assert(resolve("ready", function()
	return "test.replaced"
end)[1] == "test.replaced")
assert(#resolve("ready", function()
	return {}
end) == 0)

local ignored = function()
	error("generator before false must not run")
end
assert(#resolve(ignored, "ready", false) == 0)
assert(table.concat(
	resolve(ignored, false, ignored, false, "test.after", function(_, inherited)
		assert(#inherited == 1 and inherited[1] == "test.after")
		inherited[#inherited + 1] = "test.final"
	end),
	","
) == "test.after,test.final")

local patterned = resolve("test.event pattern")
assert(#patterned == 1 and patterned[1].event == "test.event" and patterned[1].pattern == "pattern")
assert(resolve({ event = "ready" })[1] == "ready")
assert(table.concat(resolve({ "ready", { "test.nested" } }), ",") == "ready,test.nested")

local invalid = {
	true,
	42,
	"",
	"unknown_native_event",
	"test.new\nline",
	string.rep("x", 129) .. ".event",
	{ event = "ready", pattern = "*" },
	{ [2] = "ready" },
	{ "ready", named = "test.event" },
	{ "ready", false },
	{ "ready", function() end },
}
local cycle = {}
cycle[1] = cycle
invalid[#invalid + 1] = cycle
for index, value in ipairs(invalid) do
	local ok = pcall(recipes.validate, value)
	assert(not ok, "accepted invalid event declaration " .. index)

	ok = pcall(recipes.capture, { { value = value }, { value = false } })
	assert(not ok, "false hid invalid static layer " .. index)

	local later = false
	local accepted, failure = pcall(resolve, function()
		return value
	end, function()
		later = true
	end)
	assert(not accepted and not later, "accepted invalid generated events " .. index)
	assert(tostring(failure):find("event layer 1", 1, true))
end

local accepted, failure = pcall(resolve, "ready", function()
	error("generated event failure")
end)
assert(
	not accepted
		and tostring(failure):find("event layer 2", 1, true)
		and tostring(failure):find("generated event failure", 1, true)
)
local evaluated = false
accepted = pcall(recipes.resolve, spec, {
	{
		value = function()
			evaluated = true
		end,
	},
	{ value = "invalid_native_name" },
	{ value = false },
})
assert(not accepted and not evaluated)
for _, value in ipairs({ false, { [2] = { value = "ready" } }, { { value = "ready", unknown = true } } }) do
	assert(not pcall(recipes.capture, value))
end

local native = {
	"ready",
	"session_changed",
	"window_changed",
	"buffer_changed",
	"response_finished",
	"jobs_changed",
	"terminals_changed",
	"environment_changed",
}
assert(table.concat(resolve(native), ",") == table.concat(native, ","))
local boundary_name = "test." .. string.rep("x", 123)
assert(#boundary_name == 128 and resolve(boundary_name)[1] == boundary_name)

local static, repeated, combined = {}, {}, {}
for group = 1, 8 do
	local events = {}
	for index = 1, 64 do
		events[index] = "test.event" .. ((group - 1) * 64 + index)
	end
	combined[group] = { value = events }
end
for index = 1, 64 do
	static[index], repeated[index] = "test.event" .. index, "ready"
end
assert(#recipes.validate(static) == 64 and #resolve(static) == 64)
assert(#resolve(repeated) == 1)
static[65], repeated[65] = "test.event65", "ready"
assert(not pcall(recipes.validate, static) and not pcall(recipes.validate, repeated))

local full = recipes.resolve(spec, combined)
assert(#full == 512 and full[1] == "test.event1" and full[512] == "test.event512")
combined[#combined + 1] = { value = "test.event513" }
assert(not pcall(recipes.resolve, spec, combined))
combined[#combined] = { value = false }
assert(#recipes.resolve(spec, combined) == 0)

local generated, duplicate = {}, {}
for index = 1, 512 do
	generated[index], duplicate[index] = "test.event" .. index, "ready"
end
assert(#resolve(function()
	return generated
end) == 512)
assert(#resolve(function()
	return duplicate
end) == 1)
assert(#resolve(function(_, inherited)
	for _, event in ipairs(generated) do
		inherited[#inherited + 1] = event
	end
end) == 512)
generated[513], duplicate[513] = "test.event513", "ready"
assert(not pcall(resolve, function()
	return generated
end))
assert(not pcall(resolve, function()
	return duplicate
end))
assert(not pcall(resolve, function(_, inherited)
	for _, event in ipairs(generated) do
		inherited[#inherited + 1] = event
	end
	return false
end))

local maximum = {}
for index = 1, 256 do
	maximum[index] = { value = "ready" }
end
assert(#recipes.capture(maximum) == 256 and #recipes.resolve(spec, maximum) == 1)
maximum[257] = { value = false }
assert(not pcall(recipes.capture, maximum) and not pcall(recipes.resolve, spec, maximum))
