local planner = require("wraith.manager.store_plan")
local M = {}

-- select validates startup availability before selecting missing git dependencies.
function M.select(specs, rows, lock, retained)
	local inspected, configured, missing = {}, {}, {}
	for _, spec in ipairs(specs) do
		assert(not configured[spec.name], "duplicate package: " .. spec.name)
		configured[spec.name] = spec
	end
	for _, row in ipairs(rows) do
		assert(configured[row.name] and not inspected[row.name], "invalid inspected package: " .. tostring(row.name))
		inspected[row.name] = row
	end

	for _, spec in ipairs(specs) do
		local row = assert(inspected[spec.name], "missing inspected package: " .. spec.name)
		assert(
			row.availability == "available" or row.availability == "absent",
			"package " .. spec.name .. ": " .. tostring(row.error or "installation is blocked")
		)
		if row.availability == "absent" then
			assert(spec.source.kind == "git", "local package directory is missing: " .. spec.name)
			missing[#missing + 1] = spec.name
		end
	end
	if #missing == 0 then
		return missing
	end

	local plan = planner.create(specs, lock, "install", missing, retained)
	local ordered = {}
	for _, item in ipairs(plan.packages) do
		local entry = lock.packages[item.name]
		if item.source.kind == "git" and entry then
			assert(entry.pin == item.pin, "package pin changed; reconcile the lock: " .. item.name)
		end
		if inspected[item.name].availability == "absent" then
			ordered[#ordered + 1] = item.name
		end
	end
	return ordered
end

return M
