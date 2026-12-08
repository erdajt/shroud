local declare = require("wraith.manager.spec_official").declare
local normalize = require("wraith.manager.spec").normalize

wraith.plugins.official = function()
	return {
		{
			name = "shipped",
			source = "https://example.com/owner/shipped.wraith.git",
			directory = "/shipped/checkout",
			module = "entry",
		},
	}
end

local alone = normalize(declare(nil)).ordered
assert(#alone == 1)

local shipped = alone[1]
assert(shipped.name == "shipped" and shipped.main == "entry" and shipped.config == true and shipped.lazy == false)
assert(shipped.source.kind == "local" and shipped.source.dir == "/shipped/checkout")
assert(shipped.declared_source.url == "https://example.com/owner/shipped.wraith.git")

local beside =
	normalize(declare({ { name = "shipped", priority = 10 }, { dir = "/own/package", name = "own" } })).ordered
assert(#beside == 2 and beside[1].name == "own" and beside[2].name == "shipped" and beside[2].priority == 10)

local single = normalize(declare("/own/package")).ordered
assert(#single == 2 and single[1].name == "shipped" and single[2].name == "package")

assert(#normalize(declare({ { name = "shipped", enabled = false } })).ordered == 0)

local specs = {}
wraith.capabilities.plugins_official = nil
assert(declare(specs) == specs)
