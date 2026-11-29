local receipts = require("wraith.manager.install_continuations")
local fields = require("wraith.manager.spec_fields")
local M = {}
local event = "shroud.startup.pending"

-- new retains startup progress in host lifecycles and a cancellable subscription.
function M.new(graph, store, loader, release, changed)
	local self, marker, completed = {}, nil, {}
	local initial = store.status()
	local initial_id = initial and initial.id
	local known = {}
	for _, spec in ipairs(graph.ordered) do
		known[spec.name] = true
	end

	function self.pending()
		for _, id in ipairs(wraith.events.listeners(event)) do
			if id == marker then
				return true
			end
		end
		return false
	end

	function self.queued()
		return #receipts.pending()
	end

	function self.wake(retry)
		if self.pending() then
			wraith.events.dispatch(event, { retry = retry == true }, { listeners = { marker } })
		end
	end

	function self.retry()
		if self.pending() then
			self.wake(true)
		else
			assert(#receipts.pending() > 0, "no pending package startup or actions")
			receipts.wake(marker)
		end
	end

	-- checkpoint validates selected packages against their original startup generation.
	function self.checkpoint(names, context)
		assert(self.pending(), "package startup is no longer pending")
		local observed = {}
		for _, name in ipairs(fields.array(names == nil and {} or names, "checkpoint packages", 63)) do
			assert(type(name) == "string" and known[name], "unknown checkpoint package: " .. tostring(name))
			assert(not observed[name], "duplicate checkpoint package: " .. name)
			observed[name] = { identity = loader.identity(name) }
		end
		context = context and fields.copy(context)
		assert(not context or #wraith.json.encode(context) <= 131072, "queued package context exceeds 128 kib")
		assert(not context or not context.argument_truncated, "queued package argument was truncated")
		if context then
			context = { target = context.target, session = (context.session or {}).id }
		end

		return function(selected, current)
			current = type(current) == "table" and current or {}
			assert(not self.pending(), "package startup has not completed")
			local cohort, seen = {}, {}
			for _, name in ipairs(fields.array(selected, "selected checkpoint packages", 63)) do
				assert(
					type(name) == "string" and observed[name],
					"package was not captured at startup: " .. tostring(name)
				)
				assert(not seen[name], "duplicate selected checkpoint package: " .. name)
				seen[name] = true
				local original = observed[name]
				assert(
					completed[name] ~= nil and (not original.identity or original.identity == completed[name]),
					"queued package lifecycle changed: " .. name
				)
				local identity = loader.identity(name)
				assert(identity == completed[name], "queued package lifecycle changed: " .. name)
				cohort[#cohort + 1] = { name = name, identity = identity }
			end
			if context then
				assert(context.target == current.target, "queued package target changed")
				assert(context.session == (current.session or {}).id, "queued package session changed")
			end
			return cohort
		end,
			marker
	end

	function self.queue(attempt, names, context)
		names = fields.copy(names or {})
		local check, operation = self.checkpoint(names, context)
		return receipts.add(operation, function(current)
			check(names, current)
			attempt(current)
		end)
	end

	function self.available()
		if self.pending() then
			for _, spec in ipairs(graph.ordered) do
				if not loader.available(spec.name) then
					return false
				end
			end
		end
		return true
	end

	function self.check()
		assert(self.available(), "package installation is pending; retry after startup completes")
	end

	-- step performs one lifecycle transition under the normal callback deadline.
	function self.step(retry)
		if not self.pending() then
			return
		end

		local operation = store.status()
		loader.refresh(store.inspect())
		local missing = store.missing()
		if #missing > 0 then
			if store.busy() then
				return
			end
			if operation and operation.id ~= initial_id and not retry then
				return
			end

			local plan = store.plan_missing()
			if plan then
				store.execute(plan, changed, function(result)
					changed()
					if result.error then
						wraith.notify(
							"package startup: " .. result.error .. "; use /packages.retry or /packages.cancel"
						)
					end
					self.wake()
				end)
				return
			end
			loader.refresh(store.inspect())
		end

		if loader.initialize_one() then
			changed()
			self.wake()
			return
		end
		for _, name in ipairs(graph.start) do
			if not loader.is_loaded(name) then
				local ready = require("wraith.manager.loader_ready")
				local before = ready.capture()
				loader.load(name)
				ready.replay(before)
				changed()
				self.wake()
				return
			end
		end

		for _, spec in ipairs(graph.ordered) do
			completed[spec.name] = loader.identity(spec.name)
			release(spec.name)
		end
		wraith.events.off(marker)
		receipts.wake(marker)
		changed()
	end

	function self.cancel()
		local pending = self.pending()
		local queued = #receipts.pending() > 0
		wraith.events.off(marker)
		receipts.cancel_all()
		for _, spec in ipairs(graph.ordered) do
			release(spec.name)
		end
		if pending then
			store.cancel()
		end
		return pending or queued
	end

	marker = wraith.events.on(event, function(ctx)
		local retry = type(ctx.data) == "table" and ctx.data.retry == true
		wraith.schedule(function()
			self.step(retry)
		end)
	end)
	return self
end

return M
