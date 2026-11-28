local M = {}

-- new owns temporary bindings until each package publishes its init lifecycle.
function M.new(graph, trigger)
	local self = {}
	function self.release(name)
		local spec = assert(graph.by_name[name], "unknown startup package: " .. tostring(name))
		for _, command in ipairs(spec.cmd) do
			wraith.commands.release(command)
		end
		for _, key in ipairs(spec.keys) do
			wraith.keymap.release(key.mode, key.keys)
		end
	end

	for _, spec in ipairs(graph.ordered) do
		for _, command in ipairs(spec.cmd) do
			wraith.commands.create(command, function(ctx)
				trigger(spec.name, "command", { name = command, argument = ctx.argument }, ctx)
			end, "load " .. spec.name, { arguments = true })
		end
		for index, key in ipairs(spec.keys) do
			wraith.keymap.set(key.mode, key.keys, function(ctx)
				trigger(spec.name, "key", { index = index, context = ctx }, ctx)
			end, key.description)
		end
	end
	return self
end

return M
