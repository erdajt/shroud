local events = require("wraith.manager.spec_events")
local matches = wraith.events.matches
local calls = {}
wraith.events.matches = function(pattern, subject)
	calls[pattern] = (calls[pattern] or 0) + 1
	return matches(pattern, subject)
end

local validate = events.validator()
for _, name in ipairs({ "test.first", "test.second", "test.first" }) do
	local result = events.normalize({ event = name, pattern = { "src/*", "src/*", "" } }, 64, validate)
	assert(#result == 2 and result[1].pattern == "src/*" and result[2].pattern == "")
end
assert(calls["src/*"] == 1 and calls[""] == 1, "shared validation recompiled a successful pattern")

for _ = 1, 2 do
	assert(not pcall(validate, "["))
end
assert(calls["["] == 2, "syntax errors entered the successful cache")
validate("src/*")
assert(calls["src/*"] == 1)

local independent = events.validator()
independent("src/*")
assert(calls["src/*"] == 2, "validator instances shared a global cache")
events.normalize("test.default src/*")
events.normalize("test.default src/*")
assert(calls["src/*"] == 4, "default normalization retained global validation state")

for _, value in ipairs({ false, 1, {} }) do
	assert(not pcall(events.normalize, "test.event *", 64, value), "accepted a non-function validator")
	assert(not pcall(validate, value), "accepted a non-string pattern")
end
assert(not pcall(validate, nil))
assert(not pcall(validate, function() end))
local injected
local result = events.normalize("test.injected injected/*", 64, function(pattern)
	injected = pattern
	validate(pattern)
end)
assert(injected == "injected/*" and result[1].pattern == injected)
local before = calls["src/*"]
assert(not pcall(events.normalize, { event = "ready", pattern = "src/*" }, 64, validate))
assert(calls["src/*"] == before, "native pattern reached syntax validation")
for _, capability in ipairs({ "event_match_metadata", "event_pattern_matching" }) do
	local enabled = wraith.capabilities[capability]
	wraith.capabilities[capability] = false
	assert(not pcall(events.normalize, "test.event src/*", 64, validate), "cache bypassed host capability validation")
	assert(events.normalize("ready", 64, validate)[1] == "ready")
	wraith.capabilities[capability] = enabled
end

local count = events.validator()
for _ = 1, 3 do
	assert(not pcall(count, "["))
end
count("")
for index = 1, 511 do
	count("count" .. index)
end
local ok, problem = pcall(count, "overflow")
assert(not ok and tostring(problem):find("512 unique patterns", 1, true))
local compiled = calls.count1
count("count1")
count("")
assert(calls.count1 == compiled, "full cache stopped accepting existing patterns")
assert(calls.overflow == nil, "count overflow compiled before admission")

local bytes = events.validator()
local patterns = {}
for index = 1, 63 do
	patterns[index] = string.format("%03d", index) .. string.rep("x", 1021)
	assert(#patterns[index] == 1024)
	bytes(patterns[index])
end
local last = string.rep("é", 511) .. "z"
assert(#last == 1023)
bytes(last)
for _ = 1, 2 do
	assert(not pcall(bytes, "["))
end
bytes("a")
ok, problem = pcall(bytes, "b")
assert(not ok and tostring(problem):find("64 kib", 1, true), "unique byte admission used rune counts")
assert(calls.b == nil, "byte overflow compiled before admission")
compiled = calls[patterns[1]]
bytes(patterns[1])
bytes("")
assert(calls[patterns[1]] == compiled, "full byte budget rejected cached declarations")

local recovered = events.validator()
assert(not pcall(recovered, string.rep("x", 1025)))
for _, pattern in ipairs(patterns) do
	recovered(pattern)
end
recovered(last)
recovered("a")
assert(not pcall(recovered, "b"), "invalid pattern changed successful byte accounting")
wraith.events.matches = matches
