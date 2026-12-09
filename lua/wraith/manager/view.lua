local M = {}

-- text makes untrusted text safe for one bounded line.
local function text(value, limit)
	value = tostring(value or "")
	local clipped = #value > limit
	value = wraith.ui.decode(value:sub(1, limit)):gsub("[\r\n\t]", " ")
	return clipped and value .. "..." or value
end

-- source names where a package comes from.
local function source(item)
	local value = item.source
	if type(value) ~= "table" then
		return text(value, 240)
	end
	return text(value.url or value.dir, 240)
end

-- runes counts the characters of valid UTF-8 text.
local function runes(value)
	local _, count = value:gsub("[^\128-\191]", "")
	return count
end

-- shipped maps the directory of each package the release ships to its remote.
local function shipped()
	local remotes = {}
	if wraith.capabilities.plugins_official then
		for _, entry in ipairs(wraith.plugins.official()) do
			remotes[entry.directory] = entry.source
		end
	end
	return remotes
end

-- condition summarises one package for its row.
local function condition(item, remote)
	local state = item.loaded and "loaded" or item.state or (item.installed and "installed" or "missing")
	if remote then
		state = state == "local" and "shipped" or state .. " · shipped"
	elseif type(item.source) == "table" and item.source.kind == "local" and state ~= "local" then
		state = state .. " · local"
	end
	if item.exclusion then
		state = state .. " · " .. text(item.exclusion, 128)
	end
	if item.retained_commit then
		state = state .. " · retained pin " .. text(tostring(item.retained_commit):sub(1, 8), 8)
	end
	if item.pin then
		state = state .. " · pinned"
	end
	if item.commit then
		state = state .. " · " .. text(tostring(item.commit):sub(1, 8), 8)
	end
	if item.restart_required then
		state = state .. " · reload required"
	end
	if item.build and item.installed and not item.built then
		state = state .. " · not built"
	end
	if item.error then
		state = state .. " · failed"
	end
	return state
end

-- details lists everything known about one package, for the lines unfolded below its row.
local function details(item, remote)
	local lines = {}
	if item.exclusion then
		lines[#lines + 1] = "excluded: " .. text(item.exclusion, 128) .. "; change its configuration and reload"
		if item.retained_commit then
			lines[#lines + 1] = "retained pin: " .. text(item.retained_commit, 64)
		end
	else
		lines[#lines + 1] = "source: " .. (remote and text(remote, 240) .. " · shipped with wraith" or source(item))
		if item.path then
			lines[#lines + 1] = "path: " .. text(item.path, 1024)
		end
		if item.commit then
			lines[#lines + 1] = "installed commit: " .. text(item.commit, 64)
		end
		if item.loaded_commit then
			lines[#lines + 1] = "loaded commit: " .. text(item.loaded_commit, 64)
		end
		if item.build then
			lines[#lines + 1] = "build: " .. (item.built and "done" or "not run for this checkout; b runs it")
		end
		if item.load_ms then
			lines[#lines + 1] = string.format("loaded in %.1f ms, %.1f ms of it its own", item.load_ms, item.own_ms)
		end
	end
	if item.error then
		lines[#lines + 1] = "error: " .. text(item.error, 4096)
	end
	return lines
end

-- journal lists the last operation and the end of its log.
local function journal(operation)
	if not operation then
		return { "no package operation yet" }
	end

	local lines = { "operation " .. text(operation.id, 128) .. " · " .. text(operation.state, 128) }
	for _, field in ipairs({
		{ "phase", "phase" },
		{ "name", "package" },
		{ "message", "message" },
		{ "error", "error" },
		{ "cleanup_warning", "cleanup" },
	}) do
		if operation[field[1]] then
			lines[#lines + 1] = field[2] .. ": " .. text(operation[field[1]], 2048)
		end
	end
	local failed = {}
	for name in pairs(operation.build_errors or {}) do
		failed[#failed + 1] = name
	end
	table.sort(failed)
	for _, name in ipairs(failed) do
		lines[#lines + 1] = "build of " .. text(name, 128) .. ": " .. text(operation.build_errors[name], 2048)
	end

	lines[#lines + 1] = ""
	local log = tostring(operation.log or "")
	local clipped = #log > 8192 or operation.log_truncated
	log = wraith.ui.decode(log:sub(-8192))
	local count = 0
	for line in (log .. "\n"):gmatch("([^\n]*)\n") do
		if count == 256 then
			clipped = true
			break
		end
		lines[#lines + 1], count = line, count + 1
	end
	if clipped then
		lines[#lines + 1] = "[log excerpt truncated]"
	end
	return lines
end

-- new builds the one window packages are managed in: every action runs from it without a further dialog.
function M.new(manager, options)
	options = options == nil and {} or options
	assert(type(options) == "table", "manager ui options must be a table")
	for key in pairs(options) do
		assert(key == "position" or key == "keys" or key == "hints", "unknown manager ui option: " .. tostring(key))
	end

	local position = options.position == nil and "center" or options.position
	local hints = options.hints == nil or options.hints
	assert(hints == true or hints == false or hints == "tips", 'manager ui hints is true, false or "tips"')
	assert(
		position == "center" or position == "right" or position == "left" or position == "above" or position == "below",
		"invalid manager window position"
	)

	local keys = {
		sync = "S",
		install = "i",
		update = "u",
		restore = "s",
		build = "b",
		clean = "c",
		profile = "p",
		filter = "f",
		load = "l",
		unload = "d",
		inspect = "<Enter>",
		log = "o",
		retry = "t",
		cancel = "x",
		refresh = "r",
		close = "q",
	}
	assert(options.keys == nil or type(options.keys) == "table", "manager ui keys must be a table")
	for action, key in pairs(options.keys or {}) do
		assert(keys[action] ~= nil, "unknown manager binding: " .. tostring(action))
		assert(
			key == false or type(key) == "string" and #key > 0 and #key <= 128,
			"invalid manager binding: " .. action
		)
		keys[action] = key
	end

	local used = {}
	for _, key in pairs(keys) do
		if key then
			wraith.keymap.validate("buffer.normal", key)
			local identity = table.concat(wraith.keymap.parse(key), "\0")
			assert(not used[identity], "duplicate manager binding: " .. key)
			used[identity] = true
		end
	end

	local buffer, window
	local at, unfolded, logging, api = {}, {}, false, {}
	local profiling, wanted = false, ""

	-- selected returns the package whose row or details hold the cursor.
	local function selected(ctx)
		if not buffer or not ctx.input then
			return
		end

		local offset, row = ctx.input.cursor, 1
		for _, line in ipairs(wraith.buffers.get(buffer).lines) do
			local count = runes(line)
			if offset <= count then
				break
			end
			offset, row = offset - count - 1, row + 1
		end

		return at[row]
	end

	-- run starts a package action at once and reports a refusal as a notice.
	local function run(action, argument)
		local started, reason = pcall(manager[action], argument)
		if not started then
			wraith.notify("shroud: " .. text(reason, 512))
		end
		api.refresh()
	end

	-- bind maps every configured key onto the buffer.
	local function bind()
		local actions = {
			sync = function()
				run("update")
			end,
			retry = function()
				run("retry")
			end,
			cancel = function()
				run("cancel")
			end,
			refresh = function()
				api.refresh()
			end,
			close = function()
				if logging or profiling or wanted ~= "" then
					logging, profiling, wanted = false, false, ""
					api.refresh()
				else
					api.close()
				end
			end,
			log = function()
				logging = not logging
				api.refresh()
			end,
			clean = function()
				run("clean")
			end,
			profile = function()
				logging, profiling = false, not profiling
				api.refresh()
			end,
			filter = function()
				wraith.ui.input({ title = "show packages matching", initial = wanted }, function(ctx)
					if not ctx.data.cancelled then
						api.filter(ctx.data.value or "")
					end
				end)
			end,
		}

		for _, action in ipairs({ "install", "update", "restore", "build", "load", "unload", "inspect" }) do
			actions[action] = function(ctx)
				local item = selected(ctx)
				if not item then
					wraith.notify("put the cursor on a package")
				elseif action == "inspect" then
					unfolded[item.name] = not unfolded[item.name] or nil
					api.refresh()
				elseif action == "load" or action == "unload" then
					run(action, item.name)
				else
					run(action, { item.name })
				end
			end
		end

		for action, key in pairs(keys) do
			if key then
				wraith.buffers.set_keymap(buffer, "buffer.normal", key, actions[action], action .. " packages")
			end
		end
	end

	function api.refresh()
		if not buffer then
			return
		end
		if not pcall(wraith.buffers.get, buffer) then
			buffer, window = nil, nil
			return
		end

		local status = manager.status()
		local operation = status.operation
		local waiting = status.starting or status.pending_actions and status.pending_actions > 0
		local count = #status.packages == 1 and "1 package" or #status.packages .. " packages"
		local lines = { count .. (operation and " · " .. text(operation.state, 128) or "") }
		if status.starting then
			lines[1] = lines[1] .. " · startup pending"
		end
		if status.pending_actions and status.pending_actions > 0 then
			lines[1] = lines[1] .. " · " .. status.pending_actions .. " queued"
		end

		local spans = {}
		local groups = {
			{ "sync", "install", "update", "restore", "build", "clean", "load", "unload" },
			{ "inspect", "filter", "profile", "log", "retry", "cancel", "refresh", "close" },
		}
		if hints == "tips" then
			local known, tips = pcall(wraith.config.get, "tips")
			if known and tips == false then
				groups = {}
			end
		elseif not hints then
			groups = {}
		end
		for _, group in ipairs(groups) do
			local line, column = "", 0
			for _, action in ipairs(group) do
				local key = keys[action]
				if key then
					local label = text(key, 128) .. " " .. (action == "inspect" and "details" or action) .. "  "
					spans[#spans + 1] = {
						start = { line = #lines, column = column },
						["end"] = { line = #lines, column = column + runes(text(key, 128)) },
						style = { foreground = action == "close" and "hint_quit" or "accent" },
					}
					line, column = line .. label, column + runes(label)
				end
			end
			lines[#lines + 1] = line:gsub("%s+$", "")
		end

		if waiting then
			lines[#lines + 1] = ":shroud retry resumes · :shroud cancel discards what is queued"
		end
		if operation and operation.message then
			local subject = operation.name and text(operation.name, 128) .. ": " or ""
			lines[#lines + 1] = subject .. text(operation.message, 512)
		end
		if operation and operation.error then
			lines[#lines + 1] = "error: " .. text(operation.error, 512)
		end
		if operation and operation.cleanup_warning then
			lines[#lines + 1] = "cleanup: " .. text(operation.cleanup_warning, 512)
		end
		lines[#lines + 1] = ""

		at = {}
		if logging then
			for _, line in ipairs(journal(operation)) do
				lines[#lines + 1] = line
			end
		else
			local widest, remotes, shown = 0, shipped(), {}
			for _, item in ipairs(status.packages) do
				local remote = type(item.source) == "table" and remotes[item.source.dir] or nil
				local row = { item = item, remote = remote, state = condition(item, remote) }
				local subject = (text(item.name, 128) .. " " .. row.state .. " " .. (remote or source(item))):lower()
				if (wanted == "" or subject:find(wanted:lower(), 1, true)) and (not profiling or item.load_ms) then
					shown[#shown + 1] = row
					widest = math.max(widest, runes(text(item.name, 128)))
				end
			end
			if wanted ~= "" then
				lines[#lines + 1] = "matching " .. text(wanted, 128) .. ": " .. #shown .. " of " .. #status.packages
			end
			if profiling then
				local spent = 0
				for _, row in ipairs(shown) do
					spent = spent + row.item.own_ms
				end
				table.sort(shown, function(left, right)
					return left.item.own_ms > right.item.own_ms
				end)
				lines[#lines + 1] = string.format("%d loaded in %.1f ms · slowest first", #shown, spent)
			end
			for _, row in ipairs(shown) do
				local item, remote = row.item, row.remote
				local name = text(item.name, 128)
				local state = row.state
				if profiling then
					state = string.format(
						"%7.1f ms  with what it pulled in %.1f ms  loaded #%d",
						item.own_ms,
						item.load_ms,
						item.load_order
					)
				end
				lines[#lines + 1] = (item.loaded and "● " or "○ ")
					.. name
					.. string.rep(" ", widest - runes(name) + 2)
					.. state
				at[#lines] = item
				if unfolded[item.name] then
					for _, line in ipairs(details(item, remote)) do
						lines[#lines + 1] = "    " .. line
						at[#lines] = item
					end
				elseif item.error then
					lines[#lines + 1] = "    error: " .. text(item.error, 240)
					at[#lines] = item
				end
			end
			if #status.packages == 0 then
				lines[#lines + 1] = "no packages configured"
			elseif #shown == 0 then
				lines[#lines + 1] = profiling and "no package has loaded yet" or "no package matches"
			end
		end

		wraith.buffers.set_lines(buffer, 0, -1, lines)
		wraith.buffers.set_spans(buffer, spans)
	end

	-- filter shows only the packages whose name, state or source holds the words given; none shows all.
	function api.filter(words)
		wanted = text(words, 128):match("^%s*(.-)%s*$")
		api.refresh()
	end

	function api.open(mode)
		if buffer and not pcall(wraith.buffers.get, buffer) then
			buffer, window = nil, nil
		end
		if not buffer then
			buffer = wraith.buffers.create({ name = "shroud", lines = { "shroud" } })
			bind()
		end

		logging, profiling, wanted = false, mode == "profile", ""
		api.refresh()
		if window and pcall(wraith.windows.get, window) then
			wraith.windows.focus(window)
			return
		end

		local place = { position = position, focus = true, title = "shroud" }
		if position == "center" and wraith.capabilities.window_center then
			place.kind, place.width, place.height = "float", 100, 28
		elseif position == "center" then
			place.position = "right"
		end
		window = wraith.windows.open(buffer, place)
	end

	function api.close()
		if window and pcall(wraith.windows.get, window) then
			wraith.windows.close(window)
		end
	end

	return api
end

return M
