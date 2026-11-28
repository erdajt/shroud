local fields = require("wraith.manager.spec_fields")
local ready = require("wraith.manager.loader_ready")
local copy = fields.copy
local M, state = {}, nil
local runtime = "wraith.manager.runtime"

local function require_active(name)
	local excluded = state.graph.excluded and state.graph.excluded[name]
	assert(
		not excluded,
		"package "
			.. tostring(name)
			.. " is excluded ("
			.. (excluded and excluded.reason or "")
			.. "); change its configuration and reload"
	)
end

function M.setup()
	state = nil
end

function M.configure(graph, options)
	assert(state == nil, "package manager is already configured")
	assert(
		wraith.capabilities.module_providers and wraith.capabilities.module_preparation,
		"package require activation needs module preparation; update wraith"
	)
	local descriptors = {}
	for _, spec in ipairs(graph.ordered) do
		descriptors[#descriptors + 1] = require("wraith.manager.spec").descriptor({
			name = spec.name,
			source = spec.source,
			selector = spec.selector,
			pin = spec.pin,
			dependencies = spec.dependencies,
		})
	end

	local store = require("wraith.manager.store").new(descriptors, options.storage, graph.retain_lock)
	local rows = store.inspect()
	local installations = require("wraith.manager.loader_installations").new(graph, rows)
	local loader = require("wraith.manager.loader").new(graph, installations, runtime, function(name)
		wraith.plugins.call(runtime, "release_startup", name)
	end)
	local facade = {}
	for _, method in ipairs({ "status", "plan", "execute", "cancel", "retry", "load", "unload" }) do
		facade[method] = function(...)
			return wraith.plugins.call(runtime, method, ...)
		end
	end

	local view = require("wraith.manager.view").new(facade, options.ui)
	state = { graph = graph, store = store, loader = loader, installations = installations, view = view }
	local current = state
	state.keys = require("wraith.manager.key_coordinator").new(graph.key_groups, loader, M.key_trigger)
	M.reconcile_keys()
	for _, row in ipairs(rows) do
		if not row.path and not (options.install and options.install.missing == false) then
			assert(
				wraith.capabilities.owned_registration_release and wraith.capabilities.metadata_event_listeners,
				"automatic package installation requires registration release and metadata listeners; update wraith"
			)
			state.triggers = require("wraith.manager.startup_triggers").new(graph, M.trigger)
			state.startup = require("wraith.manager.startup").new(graph, store, loader, M.release_startup, function()
				if state == current then
					view.refresh()
				end
			end)
			break
		end
	end
	wraith.modules.provider(loader.resolver(M.load, function()
		if current.startup then
			current.startup.check()
		end
	end))
	if not state.startup then
		loader.initialize()
	end

	local events, event_names = {}, {}
	for _, spec in ipairs(graph.ordered) do
		for _, event in ipairs(spec.event) do
			if not events[event] then
				events[event] = {}
				event_names[#event_names + 1] = event
			end
			events[event][#events[event] + 1] = spec.name
		end
	end
	table.sort(event_names)
	for _, event in ipairs(event_names) do
		wraith.events.on(event, function(ctx)
			local cohort, states = {}, loader.states()
			for _, name in ipairs(events[event]) do
				if
					not states[name].loaded and (states[name].managed or current.startup and current.startup.pending())
				then
					cohort[#cohort + 1] = { name = name, identity = loader.identity(name) }
				end
			end
			if #cohort == 0 then
				return
			end

			local data, before = copy(ctx.data), wraith.events.listeners(event)
			if current.startup and current.startup.pending() then
				local names = {}
				for _, member in ipairs(cohort) do
					names[#names + 1] = member.name
				end
				current.startup.queue(function()
					for _, member in ipairs(cohort) do
						member.identity = loader.identity(member.name)
					end
					M.on_event(event, data, before, cohort)
				end, names, ctx)
				return
			end
			wraith.schedule(function()
				wraith.plugins.call(runtime, "on_event", event, data, before, cohort)
			end)
		end)
	end

	wraith.commands.create("packages", function()
		view.open()
	end, "manage lua packages")
	for _, method in ipairs({ "install", "update", "restore", "load", "unload" }) do
		wraith.commands.create("packages." .. method, function(ctx)
			local name = ctx.argument:match("^%s*(.-)%s*$")
			assert(name ~= "", "choose a package name")
			wraith.plugins.call(runtime, method, name)
		end, method .. " a package", { arguments = true })
	end
	wraith.commands.create("packages.cancel", function()
		M.cancel()
	end, "cancel package operation")
	wraith.commands.create("packages.retry", function()
		M.retry()
	end, "retry pending package startup")

	if state.startup then
		wraith.schedule(function()
			current.startup.step()
		end)
		return
	end

	local function eager(index)
		local name = graph.start[index]
		if not name then
			return
		end

		wraith.schedule(function()
			local ok, err = pcall(wraith.plugins.call, runtime, "load", name)
			if not ok then
				wraith.notify("package " .. name .. ": " .. tostring(err))
			end
			eager(index + 1)
		end)
	end
	eager(1)
end

function M.status()
	assert(state, "package manager is not configured")
	local rows, lock = state.store.inspect()
	local states = state.loader.states()
	for _, row in ipairs(rows) do
		local chosen = state.installations.get(row.name)
		row.loaded, row.managed = states[row.name].loaded, states[row.name].managed
		row.installed = row.path ~= nil
		local spec = state.graph.by_name[row.name]
		row.lazy, row.dev = spec.lazy, spec.dev
		for _, field in ipairs({ "declared_source", "declared_selector", "declared_pin" }) do
			row[field] = copy(spec[field])
		end

		row.loaded_commit = row.loaded and chosen and chosen.commit or nil
		for _, field in ipairs({
			"requested_main",
			"selected_main",
			"loaded_main",
			"main_source_kind",
			"main_source_path",
		}) do
			row[field] = states[row.name][field]
		end

		row.restart_required = not chosen or row.path ~= chosen.path or row.commit ~= chosen.commit
		if not row.managed then
			row.state = "unloaded"
		end
	end

	local excluded = {}
	for name in pairs(state.graph.excluded or {}) do
		excluded[#excluded + 1] = name
	end
	table.sort(excluded)
	for _, name in ipairs(excluded) do
		local entry = state.graph.excluded[name]
		local retained = state.graph.retain_lock[name] and lock.packages[name]
		rows[#rows + 1] = {
			name = name,
			state = "excluded",
			exclusion = entry.reason,
			loaded = false,
			managed = false,
			origins = copy(entry.origins),
			retained_commit = retained and retained.commit or nil,
		}
	end

	return {
		packages = rows,
		operation = state.store.status(),
		starting = state.startup and state.startup.pending() or false,
		pending_actions = state.startup and state.startup.queued() or 0,
	}
end

function M.reconcile_keys()
	assert(state, "package manager is not configured")
	state.keys.reconcile()
end

function M.dispatch_key(identity, context)
	assert(state, "package manager is not configured")
	return state.loader.dispatch_key(identity, context)
end

function M.key_trigger(identity, context)
	assert(state, "package manager is not configured")
	local group = assert(state.graph.key_groups.by_identity[identity], "unknown package key group")
	if state.startup and state.startup.pending() then
		context = copy(context)
		state.startup.queue(function()
			M.key_trigger(identity, context)
		end, group.members, context)
		wraith.notify("key " .. group.keys .. " queued until startup completes")
		return
	end

	local observed = {}
	for _, name in ipairs(group.members) do
		observed[name] = state.loader.identity(name)
	end
	state.loader.refresh(state.store.inspect())
	local before = ready.capture()
	for _, name in ipairs(group.members) do
		assert(
			not observed[name] or observed[name] == state.loader.identity(name),
			"package key lifecycle changed: " .. name
		)
		state.loader.load(name)
		observed[name] = state.loader.identity(name)
	end
	for _, name in ipairs(group.members) do
		assert(observed[name] == state.loader.identity(name), "package key lifecycle changed: " .. name)
	end
	assert(state.loader.keys_ready(identity), "package key cohort is not loaded")
	M.reconcile_keys()
	ready.replay(before)
	wraith.keymap.replay(group.keys, context)
end

function M.release_startup(name)
	if state and state.triggers then
		state.triggers.release(name)
	end
end

function M.load(name)
	assert(state, "package manager is not configured")
	require_active(name)
	assert(state.graph.by_name[name], "unknown package: " .. tostring(name))
	state.loader.refresh(state.store.inspect())
	if state.startup and state.startup.pending() then
		if not state.startup.available() then
			local spec = state.graph.by_name[name]
			assert(
				spec.source.kind ~= "local" or state.loader.available(name),
				"local package directory is missing: " .. tostring(spec.source.dir)
			)
			state.startup.queue(function()
				M.load(name)
			end, { name })
			wraith.schedule(function()
				wraith.notify("package " .. name .. " queued until startup completes")
			end)
			return
		end
	end

	local before = ready.capture()
	state.loader.load(name)
	ready.replay(before)
end

function M.trigger(name, kind, data, context)
	if state.startup and state.startup.pending() then
		data, context = copy(data), copy(context)
		assert(#wraith.json.encode(data) <= 131072, "queued package trigger exceeds 128 kib")
		state.startup.queue(function()
			M.trigger(name, kind, data, context)
		end, { name }, context or data.context)
		wraith.notify("package " .. name .. " queued until startup completes")
		return
	end
	M.load(name)
	state.loader.trigger(name, kind, data)
end

function M.on_event(event, data, observed, cohort)
	assert(state, "package manager is not configured")
	state.loader.refresh(state.store.inspect())
	local before, selected, existing = ready.capture(), {}, {}
	for _, id in ipairs(observed) do
		existing[id] = true
	end

	for _, member in ipairs(cohort) do
		if state.loader.identity(member.name) == member.identity then
			state.loader.load(member.name)
			selected[#selected + 1] = member.name
		end
	end

	if event ~= "ready" then
		local listeners = {}
		for _, id in ipairs(state.loader.listeners(selected, event)) do
			if not existing[id] then
				listeners[#listeners + 1] = id
			end
		end
		if #listeners > 0 then
			wraith.events.dispatch(event, data, { listeners = listeners })
		end
	end

	ready.replay(before)
end

function M.unload(name)
	assert(state, "package manager is not configured")
	assert(
		not state.startup or not state.startup.pending(),
		"package startup is pending; use /packages.cancel before unloading"
	)
	require_active(name)
	state.loader.unload(name)
end

function M.unload_all()
	assert(state, "package manager is not configured")
	if state.startup then
		state.startup.cancel()
	end
	state.store.cancel()
	state.loader.unload_all()
end

function M.plan(action, names)
	assert(state, "package manager is not configured")
	assert(
		not state.startup or not state.startup.pending(),
		"package startup is pending; use /packages.retry or /packages.cancel"
	)
	if names ~= nil then
		names = fields.array(names, "package names", math.huge)
		assert(#names > 0, "choose at least one package")
		for _, name in ipairs(names) do
			require_active(name)
		end
	end

	local id, summary = state.store.plan(action, names)
	return { id = id, summary = summary }
end

function M.execute(id)
	assert(state, "package manager is not configured")
	assert(
		not state.startup or not state.startup.pending(),
		"package startup is pending; use /packages.retry or /packages.cancel"
	)
	local current = state
	return current.store.execute(id, function()
		if state == current then
			current.view.refresh()
		end
	end, function(result)
		if state ~= current then
			return
		end
		if result.state == "installed" then
			current.loader.refresh(current.store.inspect())
		end
		current.view.refresh()
		if result.error then
			wraith.notify("packages: " .. result.error)
		end
	end)
end

function M.cancel(id)
	assert(state, "package manager is not configured")
	if state.startup then
		if id ~= nil then
			local operation = state.store.status()
			assert(operation and operation.id == id, "unknown package operation")
		end
		local cancelled = state.startup.cancel()
		local stopped = state.store.cancel(id)
		M.reconcile_keys()
		return cancelled or stopped
	end
	return state.store.cancel(id)
end

function M.retry()
	assert(state and state.startup, "no pending package startup")
	state.startup.retry()
end

function M.recover()
	assert(state, "package manager is not configured")
	return state.store.recover()
end

for _, action in ipairs({ "install", "update", "restore" }) do
	M[action] = function(names)
		if type(names) == "string" then
			names = { names }
		end
		return M.execute(M.plan(action, names).id)
	end
end

function M.open()
	assert(state, "package manager is not configured")
	state.view.open()
end

return M
