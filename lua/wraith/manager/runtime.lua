local fields = require("wraith.manager.spec_fields")
local ready = require("wraith.manager.loader_ready")
local receipts = require("wraith.manager.install_continuations")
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

	local builds = {}
	for _, spec in ipairs(graph.ordered) do
		builds[spec.name] = spec.build
	end
	local store = require("wraith.manager.store").new(descriptors, options.storage, graph.retain_lock, builds)
	local rows = store.inspect()
	local installations = require("wraith.manager.loader_installations").new(graph, rows)
	local loader = require("wraith.manager.loader").new(graph, installations, runtime, function(name)
		wraith.plugins.call(runtime, "release_startup", name)
	end)
	local facade = {}
	for _, method in ipairs({
		"status",
		"install",
		"update",
		"restore",
		"build",
		"clean",
		"cancel",
		"retry",
		"load",
		"unload",
	}) do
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

	state.events =
		require("wraith.manager.event_coordinator").new(graph.event_groups, loader, state.startup, M.on_event)

	wraith.commands.create(
		"shroud",
		function(ctx)
			local action, name = ctx.argument:match("^%s*(%S*)%s*(.-)%s*$")
			if action == "" then
				view.open()
			elseif action == "sync" then
				assert(name == "", "sync takes every package; name one with update")
				view.open()
				wraith.plugins.call(runtime, "update")
			elseif action == "install" or action == "update" or action == "restore" or action == "build" then
				wraith.plugins.call(runtime, action, name ~= "" and name or nil)
			elseif action == "clean" then
				assert(name == "", "clean takes no package name")
				wraith.plugins.call(runtime, "clean")
			elseif action == "profile" then
				assert(name == "", "profile takes no package name")
				view.open("profile")
			elseif action == "filter" then
				view.open()
				view.filter(name)
			elseif action == "load" or action == "unload" then
				assert(name ~= "", "choose a package name")
				wraith.plugins.call(runtime, action, name)
			elseif action == "retry" or action == "cancel" then
				M[action]()
			else
				error(
					"unknown action "
						.. action
						.. ": use sync, install, update, restore, build, clean, profile, filter, load, unload, retry or cancel",
					0
				)
			end
		end,
		"manage lua packages: sync, install, update, restore, build, clean, profile, filter, load, unload, retry, cancel",
		{
			arguments = wraith.capabilities.command_optional_arguments and "optional" or true,
			aliases = wraith.capabilities.command_aliases and { "Shroud" } or nil,
			complete = wraith.capabilities.command_completions and {
				{ "sync", "install what is missing and update the rest" },
				{ "install", "install every missing package, or the one named" },
				{ "update", "update every package, or the one named" },
				{ "restore", "put every package back to what the lockfile names, or the one named" },
				{ "build", "run the build of every package that has one, or of the one named" },
				{ "clean", "remove checkouts and builds nothing names any more" },
				{ "profile", "show how long each package took to load" },
				{ "filter", "show only the packages matching the words after it; none shows all" },
				{ "load", "load the package named" },
				{ "unload", "unload the package named" },
				{ "retry", "try the failed work again" },
				{ "cancel", "stop the work in progress" },
			} or nil,
		}
	)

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
	local states, timings = state.loader.states(), state.loader.timings()
	local builder = require("wraith.manager.store_build")
	for _, row in ipairs(rows) do
		local timing = timings[row.name]
		if timing then
			row.load_order, row.load_ms, row.own_ms = timing.order, timing.total_ms, timing.own_ms
		end
		if state.graph.by_name[row.name].build ~= nil then
			row.build = true
			row.built = row.path ~= nil and builder.built(state.store.root(), row.name, row.commit)
		end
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
		pending_actions = #receipts.pending(),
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

function M.on_event(envelope, cohort)
	assert(state, "package manager is not configured")
	state.loader.refresh(state.store.inspect())
	local function validate(member)
		assert(
			state.loader.identity(member.name) == member.identity,
			"package event lifecycle changed: " .. member.name
		)
	end
	if envelope.patterned then
		for _, member in ipairs(cohort) do
			validate(member)
		end
	end

	local before, selected, existing = ready.capture(), {}, {}
	for _, id in ipairs(envelope.observed) do
		existing[id] = true
	end
	for _, member in ipairs(cohort) do
		if envelope.patterned then
			validate(member)
		end
		if envelope.patterned or state.loader.identity(member.name) == member.identity then
			state.loader.load(member.name)
			selected[#selected + 1] = member.name
		end
	end
	if envelope.patterned then
		for _, member in ipairs(cohort) do
			validate(member)
		end
	end

	if envelope.event ~= "ready" then
		local listeners = {}
		for _, id in ipairs(state.loader.listeners(selected, envelope.event)) do
			if not existing[id] then
				listeners[#listeners + 1] = id
			end
		end
		if #listeners > 0 then
			wraith.events.dispatch(envelope.event, envelope.data, { listeners = listeners, match = envelope.match })
		end
	end

	ready.replay(before)
end

function M.unload(name)
	assert(state, "package manager is not configured")
	assert(
		not state.startup or not state.startup.pending(),
		"package startup is pending; use :shroud cancel before unloading"
	)
	require_active(name)
	state.loader.unload(name)
end

function M.unload_all()
	assert(state, "package manager is not configured")
	if state.startup then
		state.startup.cancel()
	else
		receipts.cancel_all()
	end
	state.store.cancel()
	state.loader.unload_all()
end

function M.plan(action, names, rebuild)
	assert(state, "package manager is not configured")
	assert(
		not state.startup or not state.startup.pending(),
		"package startup is pending; use :shroud retry or :shroud cancel"
	)
	if names ~= nil then
		names = fields.array(names, "package names", math.huge)
		assert(#names > 0, "choose at least one package")
		for _, name in ipairs(names) do
			require_active(name)
		end
	end

	local id, summary = state.store.plan(action, names, rebuild)
	return { id = id, summary = summary }
end

-- finished refreshes what is shown after an operation and says what went wrong.
local function finished(current)
	return function(result)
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
		local names = {}
		for name in pairs(result.build_errors or {}) do
			names[#names + 1] = name
		end
		table.sort(names)
		for _, name in ipairs(names) do
			wraith.notify("build of " .. name .. " failed: " .. tostring(result.build_errors[name]):sub(1, 512))
		end
	end
end

function M.execute(id)
	assert(state, "package manager is not configured")
	assert(
		not state.startup or not state.startup.pending(),
		"package startup is pending; use :shroud retry or :shroud cancel"
	)
	local current = state
	return current.store.execute(id, function()
		if state == current then
			current.view.refresh()
		end
	end, finished(current))
end

-- build runs the build of the packages named, or of every package that declares one.
function M.build(names)
	assert(state, "package manager is not configured")
	if type(names) == "string" then
		names = { names }
	end
	if names == nil then
		names = {}
		for _, spec in ipairs(state.graph.ordered) do
			if spec.build ~= nil then
				names[#names + 1] = spec.name
			end
		end
		assert(#names > 0, "no package declares a build")
	end

	local rebuild = {}
	for _, name in ipairs(fields.array(names, "package names", math.huge)) do
		local spec = assert(state.graph.by_name[name], "unknown package: " .. tostring(name))
		assert(spec.build ~= nil, "package " .. name .. " declares no build")
		rebuild[name] = true
	end

	return M.execute(M.plan("install", names, rebuild).id)
end

-- build_dir names where a package's build wrote, or nothing when it has not been built.
function M.build_dir(name)
	assert(state, "package manager is not configured")
	local rows = state.store.inspect()
	local builder = require("wraith.manager.store_build")
	for _, row in ipairs(rows) do
		if row.name == name and row.path and builder.built(state.store.root(), name, row.commit) then
			return builder.directory(state.store.root(), name, row.commit)
		end
	end
	return nil
end

-- clean removes every checkout and build that neither the lock nor a loaded package names.
function M.clean()
	assert(state, "package manager is not configured")
	assert(
		not state.startup or not state.startup.pending(),
		"package startup is pending; use :shroud retry or :shroud cancel"
	)

	local rows, lock = state.store.inspect()
	local keep = {}
	local function hold(name, commit)
		keep[name] = keep[name] or { ["local"] = true }
		if commit then
			keep[name][commit] = true
		end
	end
	for name, entry in pairs(lock.packages) do
		if state.graph.by_name[name] or state.graph.retain_lock[name] then
			hold(name, entry.commit)
		end
	end
	for _, row in ipairs(rows) do
		hold(row.name, row.commit)
		local chosen = state.installations.get(row.name)
		if chosen and chosen.commit then
			hold(row.name, chosen.commit)
		end
	end

	local current = state
	return current.store.clean(keep, function()
		if state == current then
			current.view.refresh()
		end
	end, finished(current))
end

function M.cancel(id)
	assert(state, "package manager is not configured")
	if id ~= nil then
		local operation = state.store.status()
		assert(operation and operation.id == id, "unknown package operation")
	end

	local cancelled = #receipts.pending() > 0
	if state.startup then
		cancelled = state.startup.cancel() or cancelled
	else
		receipts.cancel_all()
	end
	local stopped = state.store.cancel(id)
	M.reconcile_keys()
	return cancelled or stopped
end

function M.retry()
	assert(state, "package manager is not configured")
	assert(
		state.startup and state.startup.pending() or #receipts.pending() > 0,
		"no pending package startup or actions"
	)
	if state.startup then
		state.startup.retry()
	end
	state.events.retry()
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
