local official = require("wraith.manager.spec_official")
local remote = "https://example.com/owner/shipped.wraith.git"

wraith.plugins.official = function()
	return { { name = "release-name", source = remote, directory = "/shipped/checkout", module = "wraith.entry" } }
end

local alone = official.normalize(nil, { lazy = true, cond = false }).ordered
assert(#alone == 1)

local shipped = alone[1]
assert(shipped.name == "shipped.wraith" and shipped.main == "wraith.entry" and shipped.config == true)
assert(shipped.lazy == false and shipped.source.kind == "local" and shipped.source.dir == "/shipped/checkout")
assert(shipped.declared_source.url == remote)

local beside = official.normalize({ { remote, priority = 10 }, { dir = "/own/package", name = "own" } })
assert(#beside.ordered == 2 and beside.by_name["shipped.wraith"].priority == 10 and beside.by_name.own)
assert(beside.by_name["shipped.wraith"].source.dir == "/shipped/checkout")

local single = official.normalize("/own/package").ordered
assert(#single == 2 and single[1].name == "shipped.wraith" and single[2].name == "package")

assert(#official.normalize({ { name = "shipped.wraith", enabled = false } }).ordered == 0)

local taken = official.normalize({ { "https://example.com/another/shipped.wraith.git" } }).ordered
assert(#taken == 1 and taken[1].source.kind == "git")

local failed, reason = pcall(official.normalize, { { name = "missing" } })
assert(not failed and not tostring(reason):find("shipped", 1, true))

local leaning =
	{ { name = "shipped.wraith", opts = { a = 1 } }, { dir = "/own/package", name = "own", main = "wraith.entry" } }
failed, reason = pcall(official.normalize, leaning)
assert(not failed and tostring(reason):find("duplicate package main module", 1, true))

local specs = {}
wraith.capabilities.plugins_official = nil
assert(official.declare(specs) == specs)
