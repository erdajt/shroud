local M = {}

-- new keeps incomplete cohorts covered without owning plugin-defined mappings.
function M.new(groups, loader, trigger)
	local self = {}

	function self.reconcile()
		for _, group in ipairs(groups.ordered) do
			wraith.keymap.release(group.mode, group.keys)
			if group.noop then
				wraith.keymap.set(group.mode, group.keys, function() end, group.description)
			elseif not loader.keys_ready(group.identity) then
				wraith.keymap.set(group.mode, group.keys, function(ctx)
					trigger(group.identity, ctx)
				end, group.description)
			end
		end
	end

	return self
end

return M
