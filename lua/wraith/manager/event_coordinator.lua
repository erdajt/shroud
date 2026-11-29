local fields = require("wraith.manager.spec_fields")
local receipts = require("wraith.manager.install_continuations")
local M = {}
local operation = "shroud.event.pending"

-- new keeps event selection behind owned matcher resources and continuation receipts.
function M.new(groups, loader, startup, dispatch)
	assert(#groups == 0 or wraith.capabilities.json_encode_limits, "package events require bounded json encoding")

	local self = {}
	for _, group in ipairs(groups) do
		wraith.events.on(group.event, function(ctx)
			local candidates, states = {}, loader.states()
			local starting = startup and startup.pending()
			local patterned, unconditional = false, false
			for index, member in ipairs(group.members) do
				local state = states[member.name]
				if not state.loaded and (state.managed or starting) then
					candidates[#candidates + 1] = {
						name = member.name,
						identity = loader.identity(member.name),
						index = index,
					}
					unconditional = unconditional or member.unconditional
					patterned = patterned or ctx.match ~= nil and not member.unconditional
				end
			end
			if not patterned and not unconditional then
				return
			end

			local target, session, subject = ctx.target, (ctx.session or {}).id, ctx.match
			local encoded = wraith.json.encode({
				event = group.event,
				data = ctx.data,
				match = subject,
				observed = wraith.events.listeners(group.event),
				target = target,
				session = session,
				patterned = patterned,
				candidates = candidates,
			}, { max_depth = 16, max_nodes = 4096, max_bytes = 131072 })
			local check, pending = nil, operation
			if starting then
				local names = {}
				for _, candidate in ipairs(candidates) do
					names[#names + 1] = candidate.name
				end
				check, pending = startup.checkpoint(names, {
					target = target,
					session = { id = session },
					argument_truncated = ctx.argument_truncated,
				})
			end

			local function select(matches)
				local cohort = {}
				for _, candidate in ipairs(candidates) do
					local member = group.members[candidate.index]
					local selected = member.unconditional
					if not selected and matches then
						for _, index in ipairs(member.pattern_indices) do
							if matches[index] then
								selected = true
								break
							end
						end
					end
					if selected then
						cohort[#cohort + 1] = { name = candidate.name, identity = candidate.identity }
					end
				end
				return cohort
			end

			local function deliver(cohort, current)
				if #cohort == 0 then
					return
				end
				if check then
					local names = {}
					for _, member in ipairs(cohort) do
						names[#names + 1] = member.name
					end
					cohort = check(names, current)
				elseif patterned then
					assert(target == current.target, "queued package target changed")
					assert(session == (current.session or {}).id, "queued package session changed")
					for _, member in ipairs(cohort) do
						assert(
							loader.identity(member.name) == member.identity,
							"queued package lifecycle changed: " .. member.name
						)
					end
				end
				dispatch(wraith.json.decode(encoded), cohort)
			end

			if not patterned then
				local attempt = function(current)
					deliver(select(), current)
				end
				if check then
					receipts.add(pending, attempt)
				else
					wraith.schedule(attempt)
				end
				return
			end

			local receipt
			local resource = wraith.events.match_async(group.patterns, subject, function()
				receipts.wake(pending, receipt)
			end)
			receipt = receipts.add(pending, function(current)
				local status = wraith.resource.status(resource)
				if status.state ~= "completed" then
					wraith.notify(
						"package event " .. group.event .. ": " .. (status.error or "matching " .. status.state)
					)
					return
				end

				local matches = type(status.result) == "table" and status.result.matches
				local valid = type(matches) == "table" and #matches == #group.patterns
				if valid then
					valid = pcall(fields.array, matches, "event match results", #group.patterns)
					for _, value in ipairs(matches) do
						valid = valid and type(value) == "boolean"
					end
				end
				if not valid then
					wraith.notify("package event " .. group.event .. ": invalid matcher result")
					return
				end
				deliver(select(matches), current)
			end, {
				resource = resource,
				ready = function()
					local status = wraith.resource.status(resource)
					if status.state == "reserved" or status.state == "running" then
						return false
					end
					return status.state ~= "completed" or not check or not startup.pending()
				end,
			})
		end)
	end

	function self.retry()
		receipts.wake(operation)
	end
	return self
end

return M
