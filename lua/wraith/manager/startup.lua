local receipts = require("wraith.manager.install_continuations")
local M = {}
local event = "shroud.startup.pending"

-- new retains startup progress in host lifecycles and a cancellable subscription.
function M.new(graph, store, loader, release, changed)
	local self, marker, completed = {}, nil, {}
	local initial = store.status()
	local initial_id = initial and initial.id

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

	function self.queue(attempt, names, context)
		assert(self.pending(), "package startup is no longer pending")
		local copy = require("wraith.manager.spec_fields").copy
		names = copy(names or {})
		local observed = {}
		for _, name in ipairs(names) do
			observed[name] = loader.identity(name)
		end
		context = context and copy(context)
		assert(not context or #wraith.json.encode(context) <= 131072, "queued package context exceeds 128 kib")
		assert(not context or not context.argument_truncated, "queued package argument was truncated")
		return receipts.add(marker, function(current)
			current = type(current) == "table" and current or {}
			assert(not self.pending(), "package startup has not completed")
			for _, name in ipairs(names) do
				assert(
					not observed[name] or observed[name] == completed[name],
					"queued package lifecycle changed: " .. name
				)
				assert(loader.identity(name) == completed[name], "queued package lifecycle changed: " .. name)
			end
			if context then
				assert(context.target == current.target, "queued package target changed")
				local previous, session = context.session or {}, current.session or {}
				assert(previous.id == session.id, "queued package session changed")
			end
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
