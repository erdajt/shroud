local M = {}
local event = "shroud.install.pending"
-- supported receipt calls run under the manager owner, including resource status checks.
local resources = {}

-- identifier bounds operation and listener identities before touching registrations.
local function identifier(value, label)
	assert(
		type(value) == "string" and #value > 0 and #value <= 128 and not value:find("%c"),
		"invalid continuation " .. label
	)
end

-- pending reads the only authority for unconsumed work: live host subscriptions.
function M.pending()
	return wraith.events.listeners(event)
end

-- contains checks current receipt membership, including staged removals in this callback.
local function contains(id)
	for _, current in ipairs(M.pending()) do
		if current == id then
			return true
		end
	end
	return false
end

-- release stages cleanup while keeping birth metadata intact until the handle disappears.
local function release(id)
	local resource = resources[id]
	if resource and pcall(wraith.resource.status, resource) then
		wraith.resource.release(resource)
	end
end

-- add keeps immutable operation identity and work inside one owned listener closure.
function M.add(operation, attempt, options)
	identifier(operation, "operation")
	assert(type(attempt) == "function", "continuation attempt must be a function")
	options = options == nil and {} or options
	assert(type(options) == "table", "continuation options must be a table")
	for key in pairs(options) do
		assert(key == "ready" or key == "resource", "unknown continuation option: " .. tostring(key))
	end
	local ready, resource = options.ready, options.resource
	assert(ready == nil or type(ready) == "function", "continuation readiness must be a function")
	if resource ~= nil then
		identifier(resource, "resource")
		wraith.resource.status(resource)
	end
	assert(#M.pending() < 16, "pending installation continuations exceed 16")

	if resource then
		for receipt, handle in pairs(resources) do
			if not pcall(wraith.resource.status, handle) then
				resources[receipt] = nil
			else
				assert(handle ~= resource, "resource already belongs to a continuation")
			end
		end
	end

	local id
	id = wraith.events.on(event, function(ctx)
		if type(ctx.data) ~= "table" or ctx.data.operation ~= operation then
			return
		end

		wraith.schedule(function(current)
			if not contains(id) then
				return
			end
			if ready then
				local accepted = ready(current)
				assert(type(accepted) == "boolean", "continuation readiness must return a boolean")
				if not accepted then
					return
				end
			end

			wraith.events.off(id)
			release(id)
			attempt(current)
		end)
	end)
	if resource then
		resources[id] = resource
	end
	return id
end

-- wake queues attempts without asserting that an installation succeeded.
function M.wake(operation, receipt)
	identifier(operation, "operation")
	local listeners = M.pending()
	if receipt ~= nil then
		identifier(receipt, "listener")
		if not contains(receipt) then
			return
		end
		listeners = { receipt }
	end
	if #listeners > 0 then
		wraith.events.dispatch(event, { operation = operation }, { listeners = listeners })
	end
end

-- cancel removes only receipts belonging to this private event.
function M.cancel(id)
	identifier(id, "listener")
	if not contains(id) then
		return false
	end
	wraith.events.off(id)
	release(id)
	return true
end

-- cancel_all stages receipt removal and associated worker cleanup together.
function M.cancel_all()
	for _, id in ipairs(M.pending()) do
		wraith.events.off(id)
		release(id)
	end
end

return M
