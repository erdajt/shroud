local receipts = require("wraith.manager.install_continuations")
local resource = wraith.events.match_async({}, nil, function() end)
local callback = function()
	error("contract must not consume a receipt during setup")
end

for _, options in ipairs({
	false,
	"resource",
	{ unknown = true },
	{ [1] = resource },
	{ resource = false },
	{ resource = {} },
	{ resource = "" },
	{ resource = "missing.resource" },
	{ ready = false },
	{ ready = "yes" },
	{ ready = {} },
}) do
	assert(not pcall(receipts.add, "operation", callback, options), "accepted malformed receipt options")
	assert(#receipts.pending() == 0)
	assert(wraith.resource.status(resource).state == "reserved")
end

local foreign
package.preload.receipt_owner = function()
	return {
		setup = function()
			foreign = wraith.events.match_async({}, nil, function() end)
		end,
	}
end
wraith.plugins.load("receipt_owner")
assert(not pcall(receipts.add, "operation", callback, { resource = foreign }))
assert(#receipts.pending() == 0)

local receipt = receipts.add("operation", callback, {
	resource = resource,
	ready = function()
		return false
	end,
})
assert(#receipts.pending() == 1)
assert(not pcall(receipts.add, "duplicate", callback, { resource = resource }))
assert(#receipts.pending() == 1 and wraith.resource.status(resource).state == "reserved")

assert(receipts.cancel(receipt))
assert(#receipts.pending() == 0)
assert(not pcall(wraith.resource.status, resource))
assert(not receipts.cancel(receipt))

resource = wraith.events.match_async({}, nil, function() end)
receipt = receipts.add("released", callback, { resource = resource })
wraith.resource.release(resource)
assert(receipts.cancel(receipt), "missing handle prevented receipt cancellation")
assert(#receipts.pending() == 0)

receipt = receipts.add("plain", callback, {})
assert(#receipts.pending() == 1 and receipts.cancel(receipt))
receipts.cancel_all()
