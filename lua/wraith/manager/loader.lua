local copy = require("wraith.manager.spec_fields").copy
local sources = require("wraith.manager.loader_sources")
local options = require("wraith.manager.spec_options")
local modules = require("wraith.manager.loader_modules")
local ready = require("wraith.manager.loader_ready")
local M = {}
local wrappers = {}

local function loaded()
	local result = {}
	for _, name in ipairs(wraith.plugins.list()) do
		result[name] = true
	end
	return result
end

function M.new(graph, installations, runtime, before_init)
	assert(
		wraith.capabilities.plugins_state
			and wraith.capabilities.plugins_identity
			and wraith.capabilities.plugins_unload_many
			and wraith.capabilities.owned_registration_release,
		"package lifecycle requires plugin state, identity, grouped unload and registration release; update wraith"
	)
	assert(wraith.capabilities.owned_event_listeners, "package events require owned listener snapshots; update wraith")
	local self, names = {}, {}
	local timings, sequence, nested = {}, 0, 0
	local groups = graph.key_groups or require("wraith.manager.key_groups").new(graph)
	local fallback = "wraith.manager.keys.fallback"
	assert(#groups.ordered == 0 or wraith.capabilities.keymap_replay, "lazy keys require mapped replay; update wraith")

	for _, spec in ipairs(graph.ordered) do
		local chosen = installations.get(spec.name)
		sources.check(spec, chosen.path, chosen.commit)
	end

	local active = loaded()
	assert(
		#graph.ordered * 2 + #wraith.plugins.list() + (groups.has_fallback and 1 or 0) <= 128,
		"managed packages exceed available lifecycle capacity"
	)
	for name in pairs(wrappers) do
		assert(not active[name], "package manager is already configured")
		package.preload[name], package.loaded[name], wrappers[name] = nil, nil, nil
	end

	for _, spec in ipairs(graph.ordered) do
		local prefix = "wraith.manager.package." .. spec.name
		names[spec.name] = { init = prefix .. ".init", activation = prefix .. ".active" }
		for _, module in pairs(names[spec.name]) do
			assert(
				not package.preload[module] and not package.loaded[module],
				"reserved package wrapper already exists: " .. module
			)
		end
	end

	for _, spec in ipairs(graph.ordered) do
		local identity = names[spec.name]
		package.preload[identity.init] = function()
			local init, cleanup = {}, nil

			function init.listeners(event)
				return wraith.events.listeners(event, { owned = true })
			end

			function init.arm()
				for _, command in ipairs(spec.cmd) do
					wraith.commands.create(command, function(ctx)
						wraith.plugins.call(
							runtime,
							"trigger",
							spec.name,
							"command",
							{ name = command, argument = ctx.argument },
							ctx
						)
					end, "load " .. spec.name, { arguments = true })
				end
			end

			function init.disarm()
				for _, command in ipairs(spec.cmd) do
					wraith.commands.release(command)
				end
			end

			function init.setup()
				cleanup = nil
				wraith.plugins.depend(runtime)
				if spec.init then
					cleanup = spec.init(copy(spec))
				end
				assert(
					cleanup == nil or type(cleanup) == "function",
					"package init must return a cleanup function or nil"
				)

				if not self.is_loaded(spec.name) then
					init.arm()
				end
			end

			function init.teardown()
				local callback = cleanup
				cleanup = nil
				if callback then
					callback()
				end
			end
			return init
		end

		package.preload[identity.activation] = function()
			local activation, main, pending_cleanup = {}, nil, nil

			function activation.setup()
				main, pending_cleanup = nil, nil
				wraith.plugins.depend(runtime)
				for _, dependency in ipairs(spec.dependencies) do
					wraith.plugins.depend(names[dependency].activation)
				end

				local result
				if spec.config or spec.opts ~= nil then
					local opts =
						options.resolve(spec, graph.options and graph.options[spec.name] or { { value = spec.opts } })
					if type(spec.config) == "function" then
						result = spec.config(copy(spec), opts)
					else
						main = sources.require(spec.name)
						assert(type(main) == "table", "package entry module must return a table")
						local setup = main.setup
						assert(setup ~= nil, "package entry module must provide setup")
						result = setup(opts)
					end
				end
				pending_cleanup = type(result) == "function" and result or nil

				if pending_cleanup then
					return function()
						local callback = pending_cleanup
						pending_cleanup = nil
						if callback then
							callback()
						end
					end
				end
			end

			function activation.teardown()
				local module = main
				main = nil
				local callback, errors = pending_cleanup, {}
				pending_cleanup = nil
				if callback then
					local ok, err = pcall(callback)
					if not ok then
						errors[#errors + 1] = tostring(err)
					end
				end

				if type(module) == "table" and type(module.teardown) == "function" then
					local ok, err = pcall(module.teardown)
					if not ok then
						errors[#errors + 1] = tostring(err)
					end
				end

				if #errors > 0 then
					error(table.concat(errors, "; "))
				end
			end

			function activation.listeners(event)
				return wraith.events.listeners(event, { owned = true })
			end

			function activation.key(index, ctx)
				local key = assert(spec.keys[index], "unknown package key")
				if type(key.action) == "function" then
					return key.action(ctx)
				end
				wraith.action(key.action)
			end
			return activation
		end
		wrappers[identity.init], wrappers[identity.activation] = true, true
	end

	local function reconcile()
		if #groups.ordered > 0 then
			wraith.plugins.call(runtime, "reconcile_keys")
		end
	end

	if groups.has_fallback then
		assert(
			not package.preload[fallback] and not package.loaded[fallback],
			"reserved package wrapper already exists: " .. fallback
		)
		package.preload[fallback] = function()
			return {
				setup = function()
					wraith.plugins.depend(runtime)
					for _, group in ipairs(groups.ordered) do
						if group.fallback then
							wraith.keymap.set(group.mode, group.keys, function(ctx)
								wraith.plugins.call(runtime, "dispatch_key", group.identity, ctx)
							end, group.description)
						end
					end
				end,
			}
		end
		wrappers[fallback] = true
	end

	local function ensure_fallback()
		if groups.has_fallback and wraith.plugins.state(fallback) ~= "loaded" then
			package.loaded[fallback] = nil
			wraith.plugins.load(fallback, {}, { dependency = false })
			reconcile()
		end
	end

	-- ensure_init initializes one absent lifecycle before activation can require its own modules.
	local function ensure_init(name)
		ensure_fallback()
		local identity = names[name].init
		if wraith.plugins.state(identity) ~= nil then
			reconcile()
			return
		end
		if before_init then
			before_init(name)
		end

		local before = ready.capture()
		package.loaded[identity] = nil
		wraith.plugins.load(identity, {}, { dependency = false })
		reconcile()
		ready.replay(before)
	end

	-- resolver binds selected modules to this loader's actual activation identities.
	function self.resolver(activate, check)
		local choose = modules.new(graph, installations, names, wraith.paths.stdpath("config"))
		return function(name)
			local chosen = choose(name)
			if not chosen then
				return
			end
			if check then
				check()
			end

			local binding = chosen.binding
			if not binding then
				binding = sources.prepare_module(chosen.spec, chosen.path, chosen.commit, chosen.entry)
				binding = sources.reserve_module(chosen.spec, chosen.path, chosen.commit, binding)
			end
			return {
				plugin = chosen.activation,
				prepare = function()
					ensure_init(chosen.name)
				end,
				activate = function()
					activate(chosen.name)
				end,
				check = function(requested, phase, proof, executed)
					sources.verify(chosen.spec, chosen.path, chosen.commit, binding)
					return binding.check(requested, phase, proof, executed)
				end,
			}
		end
	end

	-- refresh adopts only previously unavailable and unexposed installations.
	function self.refresh(rows, lock)
		local active = {}
		for name, identity in pairs(names) do
			active[name] = wraith.plugins.state(identity.activation) ~= nil
		end
		installations.adopt(rows, lock, active)
	end

	function self.initialize()
		for _, spec in ipairs(graph.ordered) do
			ensure_init(spec.name)
		end
	end

	-- initialize_one skips lifecycles already accepted by a previous startup step.
	function self.initialize_one()
		for _, spec in ipairs(graph.ordered) do
			if wraith.plugins.state(names[spec.name].init) == nil then
				ensure_init(spec.name)
				return true
			end
		end
		return false
	end

	function self.available(name)
		return installations.get(name).path ~= nil
	end

	function self.states()
		local active, result = loaded(), {}
		for name, identity in pairs(names) do
			local state = sources.describe(graph.by_name[name], active[identity.activation] == true)
			state.loaded, state.managed = active[identity.activation] == true, active[identity.init] == true
			result[name] = state
		end
		return result
	end

	function self.is_loaded(name)
		return names[name] ~= nil and loaded()[names[name].activation] == true
	end

	function self.keys_ready(identity)
		local group = assert(groups.by_identity[identity], "unknown package key group")
		for _, name in ipairs(group.members) do
			if wraith.plugins.state(names[name].activation) ~= "loaded" then
				return false
			end
		end
		return true
	end

	function self.dispatch_key(identity, ctx)
		local group = assert(groups.by_identity[identity], "unknown package key group")
		assert(self.keys_ready(identity), "package key cohort is not loaded")
		local selected = assert(group.fallback, "package key has no fallback")
		return wraith.plugins.call(names[selected.name].activation, "key", selected.index, ctx)
	end

	function self.is_managed(name)
		return names[name] ~= nil and loaded()[names[name].init] == true
	end

	function self.identity(name)
		local identity = names[name]
		return identity and wraith.plugins.identity(identity.init)
	end

	function self.listeners(cohort, event)
		local selected, visited = {}, {}

		local function collect(name)
			if visited[name] or not self.is_loaded(name) then
				return
			end
			visited[name] = true
			for _, dependency in ipairs(graph.by_name[name].dependencies) do
				collect(dependency)
			end

			for _, identity in ipairs({ names[name].init, names[name].activation }) do
				if wraith.plugins.state(identity) == "loaded" then
					for _, id in ipairs(wraith.plugins.call(identity, "listeners", event)) do
						selected[id] = true
					end
				end
			end
		end

		for _, name in ipairs(cohort) do
			collect(name)
		end

		local result = {}
		for _, id in ipairs(wraith.events.listeners(event)) do
			if selected[id] then
				result[#result + 1] = id
			end
		end
		return result
	end

	function self.load(name)
		local spec = assert(graph.by_name[name], "unknown package: " .. tostring(name))
		assert(spec.enabled and names[name], "package is disabled: " .. name)
		if self.is_loaded(name) then
			reconcile()
			return
		end

		local chosen = installations.get(name)
		local missing = chosen and chosen.error and ("package " .. name .. ": " .. chosen.error)
			or "package is not installed; install and load: " .. name
		local path = assert(chosen.path, missing)
		ensure_init(name)
		if self.is_loaded(name) then
			reconcile()
			return
		end

		local began, outer = os.clock(), nested
		nested = 0
		local ok, err = pcall(function()
			local commit = chosen and chosen.commit
			local binding = sources.prepare(spec, path, commit)
			for _, dependency in ipairs(spec.dependencies) do
				self.load(dependency)
			end
			sources.reserve(spec, path, commit, binding)
			wraith.runtimepath.append(path)
			if wraith.plugins.state(names[name].init) ~= "loading" then
				wraith.plugins.call(names[name].init, "disarm")
			end

			package.loaded[names[name].activation] = nil
			wraith.plugins.load(names[name].activation, {}, { dependency = false })
		end)
		local total = os.clock() - began
		if ok then
			sequence = sequence + 1
			timings[name] = { order = sequence, total_ms = total * 1000, own_ms = (total - nested) * 1000 }
		end
		nested = outer + total
		if not ok then
			error(err, 0)
		end
		reconcile()
	end

	-- timings reports how long each loaded package took, with and without the packages it pulled in.
	function self.timings()
		local result = {}
		for name, timing in pairs(timings) do
			if self.is_loaded(name) then
				result[name] = { order = timing.order, total_ms = timing.total_ms, own_ms = timing.own_ms }
			end
		end
		return result
	end

	function self.trigger(name, kind, data)
		self.load(name)
		if kind == "command" then
			wraith.action("command." .. data.name, data.argument or "")
		else
			error("unknown package trigger")
		end
	end

	function self.unload(name)
		assert(names[name], "unknown package: " .. tostring(name))
		local cohort = {}
		if self.is_loaded(name) then
			cohort[#cohort + 1] = names[name].activation
		end
		if self.is_managed(name) then
			cohort[#cohort + 1] = names[name].init
		end

		wraith.plugins.unload_many(cohort)
		reconcile()
	end

	function self.unload_all()
		local active, cohort = loaded(), {}
		for _, spec in ipairs(graph.ordered) do
			local identity = names[spec.name]
			if active[identity.activation] then
				cohort[#cohort + 1] = identity.activation
			end
			if active[identity.init] then
				cohort[#cohort + 1] = identity.init
			end
		end

		wraith.plugins.unload_many(cohort)
		reconcile()
	end

	return self
end

return M
