local missing = require("wraith.manager.store_missing")
local copy = require("wraith.manager.spec_fields").copy
local specs = {
	{
		name = "app",
		source = { kind = "git", url = "https://example.com/app" },
		selector = { kind = "head" },
		pin = false,
		dependencies = { "dependency", "local" },
	},
	{
		name = "dependency",
		source = { kind = "git", url = "https://example.com/dependency" },
		selector = { kind = "branch", value = "work" },
		pin = true,
	},
	{
		name = "local",
		source = { kind = "local", dir = "/explicit/plugin" },
		selector = { kind = "head" },
		pin = false,
	},
}
local rows = {
	{ name = "app", availability = "absent" },
	{ name = "dependency", availability = "absent" },
	{ name = "local", availability = "available" },
}
local lock = { version = 1, generation = "before", packages = {} }
for _, spec in ipairs(specs) do
	if spec.source.kind == "git" then
		lock.packages[spec.name] = {
			source = copy(spec.source),
			selector = copy(spec.selector),
			pin = spec.pin,
			commit = string.rep("a", 40),
		}
	end
end
local snapshot = wraith.json.encode({ specs, rows, lock })
assert(table.concat(missing.select(specs, rows, lock), ",") == "dependency,app")
assert(wraith.json.encode({ specs, rows, lock }) == snapshot)

local result = missing.select(specs, rows, { version = 1, generation = "empty", packages = {} })
result[1] = "changed"
assert(table.concat(missing.select(specs, rows, lock), ",") == "dependency,app")
rows[2].availability = "available"
assert(table.concat(missing.select(specs, rows, lock), ",") == "app")

local function rejects(inspected, locked, message)
	local ok, err = pcall(missing.select, specs, inspected, locked)
	assert(not ok and tostring(err):find(message, 1, true), tostring(err))
end
for _, name in ipairs({ "app", "dependency" }) do
	local wrong = copy(lock)
	wrong.packages[name].pin = not wrong.packages[name].pin
	rejects(rows, wrong, "pin changed")
	wrong = copy(lock)
	wrong.packages[name].selector = { kind = "tag", value = "other" }
	rejects(rows, wrong, "selector changed")
	wrong = copy(lock)
	wrong.packages[name].source.url = "https://example.com/other"
	rejects(rows, wrong, "source changed")
end

local invalid = copy(rows)
invalid[3].availability = "absent"
rejects(invalid, lock, "local package directory is missing: local")
for _, index in ipairs({ 1, 2, 3 }) do
	invalid = copy(rows)
	invalid[index].availability, invalid[index].error = "blocked", "permission denied"
	rejects(invalid, lock, "permission denied")
	invalid[index].availability, invalid[index].error = nil, nil
	rejects(invalid, lock, "installation is blocked")
end
rejects({ rows[1], rows[1] }, lock, "invalid inspected package")
rejects({ rows[1] }, lock, "missing inspected package")
rejects({ { name = "unknown" } }, lock, "invalid inspected package")

rows[1].availability = "available"
local changed = copy(lock)
changed.packages.app.selector = { kind = "tag", value = "other" }
changed.packages.dependency.pin = false
assert(#missing.select(specs, rows, changed) == 0)
assert(#missing.select({}, {}, lock) == 0)

rows[1].availability = "absent"
local crowded, retained = { version = 1, generation = "before", packages = {} }, {}
for index = 1, 63 do
	local name = "retained" .. index
	crowded.packages[name], retained[name] = copy(lock.packages.app), true
end
local ok, err = pcall(missing.select, specs, rows, crowded, retained)
assert(not ok and tostring(err):find("lock exceeds 63", 1, true), tostring(err))

local config = wraith.paths.stdpath("config")
local root = wraith.paths.stdpath("data") .. "/missing-preflight"
local store = require("wraith.manager.store").new({
	{ name = "app", source = specs[1].source },
}, { root = root, lockfile = config .. "/missing-preflight.json" })
assert(table.concat(store.missing(), ",") == "app")
local id, names = store.plan_missing()
assert(type(id) == "string" and table.concat(names, ",") == "app")
local next_id = store.plan_missing()
assert(next_id ~= id and store.status() == nil)
assert(not wraith.fs.stat(root, { missing_ok = true }).exists)

local available = require("wraith.manager.store").new({
	{ name = "local", source = { kind = "local", dir = config } },
}, { root = root, lockfile = config .. "/missing-preflight.json" })
assert(#available.missing() == 0 and available.plan_missing() == nil)
assert(available.status() == nil)
