local fields = require("wraith.manager.spec_fields")

assert(fields.build(nil) == nil and fields.build("make") == "make")
assert(#fields.build({ "cargo", "build" }) == 2)
local run = function() end
assert(fields.declaration({ "owner/tool", build = run }).build == run)

for _, invalid in ipairs({ "", {}, { "make", 1 }, { [2] = "make" }, 7, true }) do
	local ok, reason = pcall(fields.build, invalid)
	assert(not ok and tostring(reason):find("build", 1, true), "an invalid build was taken")
end
