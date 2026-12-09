local M = {}
local sources = require("wraith.manager.spec_source")
local specification = require("wraith.manager.spec")
local allowed = {
	name = true,
	repo = true,
	url = true,
	dir = true,
	main = true,
	dependencies = true,
	enabled = true,
	priority = true,
	lazy = true,
	module = true,
	cmd = true,
	event = true,
	keys = true,
	init = true,
	opts = true,
	config = true,
	branch = true,
	tag = true,
	commit = true,
	pin = true,
	opts_extend = true,
	optional = true,
	specs = true,
	cond = true,
	dev = true,
	build = true,
}

function M.array(value, label, limit)
	assert(type(value) == "table", label .. " must be an array")
	local count = 0
	for key in pairs(value) do
		assert(type(key) == "number" and key % 1 == 0 and key >= 1 and key <= #value, label .. " must be consecutive")
		count = count + 1
	end
	assert(count == #value and count <= limit, label .. " exceeds its limit")
	return value
end

function M.copy(value)
	local active, count = {}, 0
	local function visit(item, depth)
		if type(item) ~= "table" then
			return item
		end

		assert(depth <= 16 and not active[item], "package options contain a cycle or exceed depth 16")
		active[item] = true
		local result = {}
		for key, child in pairs(item) do
			count = count + 1
			assert(
				count <= 4096 and (type(key) == "string" or type(key) == "number"),
				"package options exceed their limit or contain invalid keys"
			)
			result[key] = visit(child, depth + 1)
		end

		active[item] = nil
		return result
	end

	return visit(value, 1)
end

-- failure retains bounded configuration origins after the import stack has unwound.
function M.failure(name, origins, failure)
	local lines = { tostring(failure):sub(1, 4096), "package " .. name .. " declared at:" }
	local seen = {}
	for index, origin in ipairs(origins or {}) do
		if index <= 4 or index > #origins - 4 then
			local location = origin.module and ((origin.import or origin.module) .. ": " .. origin.module)
				or "fragment " .. origin.index
			if origin.path then
				location = location .. " (" .. origin.path .. ")"
			end
			if not seen[location] then
				seen[location] = true
				lines[#lines + 1] = location:sub(1, 384)
			end
		elseif index == 5 then
			lines[#lines + 1] = "additional origins omitted"
		end
	end

	return table.concat(lines, "\n"):sub(1, 8192)
end

local function strings(value, label)
	if value == nil then
		return {}
	end
	if type(value) == "string" then
		value = { value }
	end

	local result, seen = {}, {}
	for _, item in ipairs(M.array(value, label, 64)) do
		assert(type(item) == "string" and #item > 0 and #item <= 128 and not item:find("%c"), "invalid " .. label)
		assert(not seen[item], "duplicate " .. label .. ": " .. item)
		seen[item], result[#result + 1] = true, item
	end
	return result
end

-- main validates an explicit or inferred entry module.
function M.main(value)
	assert(
		type(value) == "string"
			and #value > 0
			and #value <= 128
			and not value:find("..", 1, true)
			and value:sub(1, 1) ~= "."
			and value:sub(-1) ~= ".",
		"invalid package main module"
	)
	for part in value:gmatch("[^.]+") do
		assert(part:match("^[A-Za-z_][A-Za-z0-9_-]*$"), "invalid package main module")
	end

	assert(
		value ~= "shroud"
			and value:sub(1, 7) ~= "shroud."
			and value ~= "wraith.manager"
			and value:sub(1, 15) ~= "wraith.manager.",
		"manager module namespace is reserved"
	)
	return value
end

-- triggers validates raw declarations without evaluating generated events or keys.
local function triggers(value, validate_pattern)
	local commands = strings(value.cmd, "command trigger")
	for _, command in ipairs(commands) do
		assert(
			#command <= 80
				and command:match("^[a-z][a-z0-9.%-]*!?$")
				and not command:find("..", 1, true)
				and not command:find("%.!*$"),
			"invalid command trigger: " .. command
		)
		for segment in command:gsub("!$", ""):gmatch("[^.]+") do
			assert(segment:match("^[a-z0-9][a-z0-9%-]*$"), "invalid command trigger segment: " .. command)
		end
	end

	require("wraith.manager.spec_event_recipes").validate(value.event, validate_pattern)
	require("wraith.manager.spec_keys").validate(value.keys)
	return commands
end

-- revision validates raw selectors before later declarations can replace them.
local function revision(value)
	local selected, count = { kind = "head" }, 0
	for _, kind in ipairs({ "branch", "tag", "commit" }) do
		if value[kind] ~= nil then
			selected, count = { kind = kind, value = value[kind] }, count + 1
		end
	end
	assert(count <= 1, "choose one branch, tag or commit")
	return specification.selector(selected)
end

-- preflight validates combined selectors and triggers without copying dependency trees.
function M.preflight(value, validate_pattern)
	local selected = revision(value)
	local commands = triggers(value, validate_pattern)
	return selected, commands
end

-- build accepts what runs after a package is installed or updated: a function, a shell line or an argument list.
function M.build(value)
	if value == nil or type(value) == "function" then
		return value
	end
	if type(value) == "string" then
		assert(#value > 0 and #value <= 4096 and not value:find("%z"), "build must be a command of at most 4096 bytes")
		return value
	end

	assert(type(value) == "table", "build must be a function, a command or its arguments")
	M.array(value, "build arguments", 64)
	assert(#value > 0, "build arguments must name a program")
	for _, argument in ipairs(value) do
		assert(
			type(argument) == "string" and #argument <= 4096 and not argument:find("%z"),
			"build arguments must be strings of at most 4096 bytes"
		)
	end
	return value
end

-- declaration validates a raw fragment without evaluating callbacks or traversing child declarations.
function M.declaration(value, validate_pattern)
	if type(value) == "string" then
		value = { repo = value }
	end
	assert(type(value) == "table", "package spec must be a table or repository")
	local detached = {}
	for key, child in pairs(value) do
		assert(key == 1 or allowed[key], "unknown package field: " .. tostring(key))
		if key ~= "dependencies" and key ~= "specs" then
			detached[key] = child
		end
	end

	if value.name ~= nil then
		specification.name(value.name)
	end
	assert(value.pin == nil or type(value.pin) == "boolean", "pin must be boolean")
	assert(value.optional == nil or type(value.optional) == "boolean", "optional must be boolean")

	local selected = M.preflight(value, validate_pattern)
	local repo = value.repo
	if repo == nil then
		repo = value[1]
	end
	if value.url ~= nil or value.dir ~= nil or repo ~= nil then
		assert(value[1] == nil or value.repo == nil, "choose one repository field")
		if
			value.url == nil
			and value.dir == nil
			and type(repo) == "string"
			and not repo:find("[/:]")
			and repo ~= "~"
		then
			specification.name(repo)
			assert(value.name == nil or value.name == repo, "name-only declaration cannot rename a package")
		else
			local source, _, declared = sources.normalize(value)
			assert(
				declared.remote or source.kind ~= "local" or selected.kind == "head" and not value.pin,
				"local packages cannot select or pin git revisions"
			)
		end
	else
		assert(value.name ~= nil, "package override requires a name or source")
	end

	if value.main ~= nil then
		M.main(value.main)
	end

	assert(
		value.enabled == nil or type(value.enabled) == "boolean" or type(value.enabled) == "function",
		"enabled must be boolean or function"
	)
	assert(
		value.cond == nil or type(value.cond) == "boolean" or type(value.cond) == "function",
		"cond must be boolean or function"
	)

	assert(
		value.priority == nil
			or type(value.priority) == "number" and value.priority % 1 == 0 and math.abs(value.priority) <= 1000000,
		"priority must be an integer within 1000000"
	)
	assert(value.lazy == nil or type(value.lazy) == "boolean", "lazy must be boolean")
	assert(value.module == nil or type(value.module) == "boolean", "module must be boolean")
	assert(value.dev == nil or type(value.dev) == "boolean", "dev must be boolean")

	assert(value.init == nil or type(value.init) == "function", "init must be a function")
	M.build(value.build)
	assert(
		value.config == nil or type(value.config) == "boolean" or type(value.config) == "function",
		"config must be boolean or function"
	)

	assert(
		value.dependencies == nil or type(value.dependencies) == "table" or type(value.dependencies) == "string",
		"dependencies must be declarations or a package name"
	)
	assert(
		value.specs == nil or type(value.specs) == "table" or type(value.specs) == "string",
		"specs must be declarations"
	)
	require("wraith.manager.spec_options").capture({ { value = value.opts, extend = value.opts_extend } })

	detached = M.copy(detached)
	detached.dependencies, detached.specs = value.dependencies, value.specs
	return detached
end

-- normalize resolves one validated merged declaration and evaluates enabled once.
function M.normalize(value, descriptor, dependency, default_lazy, selection, validate_pattern)
	value = M.declaration(value, validate_pattern)
	local source, basename, declared = sources.normalize(value)
	local selected, commands = M.preflight(value, validate_pattern)
	if selection then
		source = M.copy(selection.source)
	end

	local local_override = declared.remote and source.kind == "local"
	local result = descriptor({
		name = value.name == nil and basename:lower() or value.name,
		source = source,
		selector = local_override and { kind = "head" } or selected,
		pin = not local_override and value.pin or false,
	})
	result.declared_source = M.copy(declared.remote or source)
	result.declared_selector, result.declared_pin = M.copy(selected), value.pin == true
	if selection then
		result.dev = selection.dev
	else
		result.dev = value.dev
	end
	result.dir = source.kind == "local" and source.dir or nil

	result.main = value.main ~= nil and M.main(value.main) or nil
	result.priority = value.priority == nil and 50 or value.priority
	result.init, result.opts, result.config = value.init, M.copy(value.opts), value.config
	result.build = M.copy(value.build)
	result.opts_extend = M.copy(value.opts_extend)
	result.cmd, result.event, result.keys = commands, {}, {}

	result.module = value.module
	result.lazy = value.lazy
	if result.lazy == nil then
		result.lazy = dependency == true or default_lazy == true or #result.cmd > 0
	end

	result.enabled = value.enabled ~= false
	if type(value.enabled) == "function" then
		local snapshot = M.copy(value)
		snapshot.dir, snapshot.dev = source.kind == "local" and source.dir or nil, result.dev
		result.enabled = value.enabled(snapshot)
		assert(type(result.enabled) == "boolean", "enabled must return boolean")
	end
	return result
end

return M
