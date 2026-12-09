# configuration

[readme](../README.md) · [sources](sources.md) · [imports](imports.md) · [lazy keys](keys.md) · [lazy events](events.md)

split plugin declarations across files or add overrides after an imported spec:

```lua
require("shroud").setup({
  {
    "owner/tool.wraith",
    main = "tool",
    opts = { window = { width = 80 }, sources = { "history" } },
  },
  {
    "tool.wraith",
    opts_extend = { "sources" },
    opts = { window = { height = 24 }, sources = { "commands" } },
  },
})
```

both declarations select one plugin. its options contain both window dimensions and both sources. a name-only override can appear before its source declaration; a name without any source is an error.

## merge order

fragments follow declaration order, including imports and nested dependencies. the first fragment establishes ordering. later scalar fields replace earlier fields, including `false`. omitted fields preserve earlier values. the first surviving resolved source stays selected; changing it under the same name is an error. remote URLs with or without a trailing `.git` match, but different transports and local directories remain distinct.

| field | repeated declarations |
| --- | --- |
| `opts` | nested maps merge; lists replace |
| `opts_extend` | dotted paths whose lists append; inherited by later fragments |
| `dependencies` | names combine in first-seen order; nested declarations also merge |
| `cmd` | triggers combine in first-seen order |
| `event` | exact names and custom subject patterns; lists append unique entries; `false` resets; generators mutate or replace |
| `keys` | later action replaces the same normalized key and mode |
| `init`, `config`, `enabled`, `cond`, `lazy`, `module`, `priority`, `main`, `pin`, `dir`, `dev` | last supplied value wins |

`opts_extend` takes effect from its declaration onward. it does not change earlier merges. an empty list resets extension paths. when both inherited and new targets are tables, both must be lists; otherwise the value follows normal merge rules. later canonical key aliases replace earlier ones within a fragment too. see [lazy keys](keys.md) for removals, generated lists and shared bindings.

choose one revision selector across the merged plugin: `branch`, `tag` or `commit`. selectors are validated before merging; they do not silently override a selector of another kind. this stricter rule differs from lazy.nvim's selector precedence. [local overrides](sources.md) preserve remote selector intent while using the local directory without git operations.

## packages wraith ships

a host with `wraith.capabilities.plugins_official` reports the packages its release ships as verified local checkouts. `setup` declares each one ahead of your own declarations: a local source that keeps its remote identity, is never lazy and requests automatic setup. shroud never installs, updates or locks a local source.

```lua
require("shroud").setup({
	{ "erdajt/agents.wraith", enabled = false },
})
```

`shipped.follow` names shipped packages that track their remote instead of the copy the release ships: `true` for all of them, or a list of the names wraith gives them.

```lua
require("shroud").setup({}, { shipped = { follow = { "agents" } } })
```

a followed package is declared by its remote alone, so shroud installs it, locks it and updates it like any other, and it needs the network the first time. leaving it out of `follow` again returns to the shipped copy. shroud itself is not in the list: the host binds the manager from the commit its release pins before `init.lua` runs, so shroud moves with a wraith release.

a shipped package is named like any other, after its remote. a later fragment for the same remote or name merges as a repeated declaration, so it can pass `opts`, change `priority` or leave the package out. `defaults.lazy` and `defaults.cond` do not apply to shipped packages. `setup()` without declarations is valid on such a host and selects the shipped packages alone.

when a shipped package cannot join your configuration, for example because another package already uses its name with a different remote, your declarations are used alone and a startup notice names the reason. declarations that only make sense with the shipped package, such as a fragment that configures it, fail with that same reason.

## scoped and optional declarations

```lua
{ "owner/workspace.wraith", enabled = false, specs = {
  { "owner/history.wraith", optional = true, opts = { limit = 200 } },
} }
```

`specs` owns nested declarations without creating dependency edges or dependency-only loading defaults. removing a parent removes its contributions to those children. independently declared children survive with only their remaining settings. cached imports keep their original scope; replay cannot rescue removed declarations. use `dependencies` for activation ordering.

`optional = true` keeps a contribution only when a surviving nonoptional declaration names that plugin. a full dependency declaration or name-only override qualifies; a bare dependency reference does not. optional-only declarations may omit sources. surviving declarations must resolve a source, and cannot borrow one from a removed scope.

collection precedes pruning, including trusted import execution. malformed declarations and conflicting remote sources fail before pruning. merged selectors and trigger counts are validated before evaluating gates for that revision. final dependency and trigger ownership checks use survivors. references to known excluded packages disappear; unknown dependencies still fail. scoped self-overrides are allowed.

excluded packages do not run init or setup, register triggers or install missing sources. explicit load, unload and install requests report the exclusion reason. change the configuration and reload to activate them. status distinguishes `disabled`, `conditional`, `optional` and `scope`; an existing explicitly disabled nonoptional package pin is labeled `retained pin`, without claiming an installed checkout. optional-only and scope-removed entries are pruned from the lock on install/update unless a false condition protects them. files are retained; object garbage collection is not implemented.

## conditions

```lua
require("shroud").setup({
  { "owner/review.wraith", cond = function()
    return os.getenv("WRAITH_REVIEW") == "1"
  end },
}, { defaults = { cond = true } })
```

package `cond` overrides `defaults.cond`; both accept booleans or functions returning a boolean. functions receive a detached initial merged spec with original dependency names. each condition runs once in declaration order before disabled/optional pruning. false bypasses enabled evaluation and activation. changing contributions later does not reverse that initial decision. defaults are validated before imports; unsupported defaults fail rather than being ignored.

a false condition protects existing pins for its original declared dependency closure, including optional conditional roots. scoped children are not included by ownership alone. cycles are safe in excluded closures; unknown references never protect unrelated pins. a conditional child removed with its parent keeps its protection even when its exclusion reason is scope. independently active dependencies follow their normal source and revision rules, including removal of old git pins when made local.

retention does not install missing plugins, create new pins or verify existing objects. native object cleanup is not implemented. explicit loading cannot override a false condition; change the configuration and reload.

## option callbacks

```lua
{ "tool.wraith", opts = function(plugin, opts)
  opts.window.width = 100
end }
```

callbacks receive the final plugin spec and options inherited so far. returning `nil` retains mutations; returning a table replaces the options. `wraith.json.null` in a table declaration removes a map value. an empty map preserves inherited map fields, while an empty table replaces an inherited list. options and callback arguments are detached from the input declarations.

option callbacks run when the plugin activates. `enabled` runs once per effective contribution and dependency revision during normalization. removing a scope may change that revision; unchanged predicates are not repeated. callbacks receive detached merged fields and effective dependency names, without recursive `specs`. normalization allows at most 1,024 combined `cond` and `enabled` predicate calls. `init` and `config` retain their lifecycle timing. invalid declarations, cycles and structural limits fail before initialization. option failures during activation roll back owned registrations; a later load can retry.

specs allow 256 fragments and 63 enabled plugins. option copying allows 4096 entries and depth 16, including inherited recipes and callback results. these are structural limits, not byte limits for strings.

## startup order

`defaults.lazy` defaults to false. when true, packages without an explicit lazy value default to lazy loading. explicit `lazy = false` still requests startup, including packages with triggers or dependency-only declarations. false preserves ordinary dependency/trigger inference. this default is applied after condition and enabled callbacks; it is not injected into their raw snapshots.

plugins declared only inside `dependencies` default to lazy loading. a separate top-level declaration makes that plugin eager unless it has triggers or an explicit `lazy = true`. `lazy = false` always requests startup loading. a completed import does not create another declaration, so repeating a dependency import at the top level does not change its loading default.

`priority` defaults to `50`; explicit zero and negative values remain valid. eager plugins start in descending priority, with first declaration order breaking ties. each plugin loads its dependencies before its own configuration. a high-priority lazy plugin does not pull its dependencies ahead in the startup queue.

## setup

`opts = {}` or `config = true` requests `require(main).setup(opts)`. an options function runs at activation and can mutate or replace inherited options. the entry module must return a table with a callable `setup`; missing setup is an activation error.

without `opts` or a truthy `config`, activation exposes the package path without requiring its main module. `main` and `opts_extend` alone do not request setup. libraries can be required by their dependents when needed.

`config = false` skips configuration only when no options are declared. with `opts`, automatic setup still runs, matching lazy.nvim. this replaces the earlier behavior where false always suppressed setup.

`config = function(plugin, opts) ... end` owns setup and any require calls. its returned cleanup function runs on unload; shroud does not infer a module teardown for that callback. automatic setup retains its returned cleanup and the module's `teardown`, each called once on unload or failed publication.

unlike lazy.nvim's logged setup errors, failed shroud setup rejects activation and rolls back owned registrations. its original lazy trigger remains available for retry. newly executed, verified module caches are cleared after rollback cleanup. runtime paths, retained Lua references and arbitrary external effects remain outside that rollback.

## build

`build` runs after a package is installed or its revision changes, once the lock is published. it is a function, a shell line or a list of arguments.

```lua
{ "owner/parser.wraith", build = "make -C \"$WRAITH_PACKAGE_DIR\" OUT=\"$WRAITH_BUILD_DIR\"" }
{ "owner/tool.wraith", build = { "cargo", "build", "--release" } }
{ "owner/data.wraith", build = function(plugin) ... end }
```

a checkout stays exactly as git made it, so a build does not write into it. every revision has a directory of its own, `builds/NAME/COMMIT` under the package root, or `builds/NAME/local` for a local source. a command starts in that directory with `WRAITH_PACKAGE_DIR` and `WRAITH_BUILD_DIR` set, the inherited `PATH`, `HOME` and proxy variables, and the storage timeout. a function receives `name`, `dir`, `build_dir` and `commit` and runs inside the callback that finished the installation, so long work belongs in a command. `require("shroud").build_dir(NAME)` returns the directory once the build of the installed revision has finished, and nothing before.

a failed build does not undo the installation: the package stays installed, its row reads `not built`, the reason is shown as a notice and in the log, and `:shroud build NAME` or `b` runs it again. a local source is built only on request. installing a package at startup runs its build before it loads.

## ready subscribers

subscribers created before the first workspace `ready` broadcast receive that broadcast. subscribers added later by package source or setup receive catchup after the host accepts their activation. nested loads share host replay deduplication within the current effect batch, so overlapping source and setup captures do not deliver the same catchup twice.

failed or rejected activation discards its pending replay effects. this is transactional catchup, not durable delivery across abandoned effect chains. other triggering events retain their separate, targeted dispatch. explicit `events.dispatch` calls remain independent of [ready replay](https://github.com/erdajt/wraith/blob/main/docs/plugins.md).

## entrypoints

explicit `main` selects that module inside the installed plugin. otherwise, automatic setup inspects immediate files and directories with `init.lua` under its `lua/` directory. it selects one normalized name match, then a sole candidate. missing or ambiguous candidates require `main` or a custom `config` function.

name matching lowercases names, strips `wraith-`, `.wraith`, `.lua` and `-lua` affixes, and ignores separators. digits remain significant. exact module names use dotted identifiers; each part starts with a letter or underscore. `shroud` and `wraith.manager` namespaces are reserved. two explicit `main` declarations cannot claim the same name, even when configuration is skipped.

inferred setup loads the selected file through native `require` caching. it cannot fall back to a same-named configuration file or global preload. explicit `main` may select a deliberate `package.preload` function; diagnostics label that source `preload`. custom config controls its own require calls. libraries without setup do not infer a main; their requested modules use the [require activation](#require-activation) resolver.

callbacks receive the declared `main`, which stays nil when inferred. status reports `requested_main`, `selected_main`, `loaded_main`, `main_source_kind` and `main_source_path` separately. `loaded_main` exists only during active automatic setup. selected provenance survives unload and failed publication; a checkout commit does not identify a synthetic preload's code.

once exposed, package source, checkout, requested main and resolved entrypoint remain fixed for the runtime. changing them requires `/reload`. unknown cached modules are rejected before setup. clearing an owned cache permits the same source to load again; it does not permit a source change. ordinary source exceptions retry when native require cleared its own marker. failed activation clears newly executed verified caches after cleanup; a previously loaded owned cache can remain available. source errors that changed the cache or preload require reload.

a timed-out entry load requires `/reload` because its Lua bookkeeping may not finish. shroud preserves source-written cache values and never adopts them after interruption. managed source failures include source stack traces as diagnostic strings. replacing package/cache/preload tables before manager loading is unsupported; replacing captured tables afterward is rejected. direct calls to the manager's private preload wrappers are unsupported; use `require` or a [bound source loader](https://github.com/erdajt/wraith/blob/main/docs/lua/modules.md).

## require activation

`require("tool.part")` can activate an installed lazy plugin before loading that exact module. namespace directories do not need their own `init.lua`. declared dependencies load first; default setup and custom config run once per activation. custom config can require the same requested module. an init callback can require its own plugin during initial setup and after an accepted unload. initialization runs before activation preparation completes, including when require is called from a coroutine.

`module = false` disables activation through require while the plugin is unloaded. use `require("shroud").load("plugin-name")` first; require then routes its main and submodules through the active plugin owner. a previously claimed module from an unloaded `module = false` plugin reports the manual-load requirement.

previously claimed modules keep their selected source. for an unclaimed name, existing cache/preload entries and the normal configuration paths take precedence: `lua/name.lua`, `lua/name/init.lua`, `name.lua`, then `name/init.lua`. installed plugin roots are searched next. one matching plugin wins; multiple matches require a unique normalized plugin-name match to the root module segment. otherwise require reports the candidates. this managed lookup precedes arbitrary extra `package.path` entries and custom searchers; it does not reproduce every native loader ordering.

source verification runs before activation and native execution, including imports made by custom config after dependency callbacks. changing a claimed path, checkout, inferred main or preload requires `/reload`. edits to source bytes at the same local path remain available on the next uncached execution. registrations made by module source belong to its active plugin. the resolver belongs to the manager runtime. imports made by another plugin create real unload dependencies.

use manager `unload` or `unload_all` for managed plugins. they unload init and active owners together and reject dependents outside the requested group. accepted unload runs cleanup before clearing verified owned module caches; rejected publication restores the live owners. foreign cache replacements are preserved and require reload. retained Lua references are ordinary references, so clearing a cache does not revoke values already held by callers. the synthetic `wraith.manager.package.*` lifecycle names are internal; direct mutation or unloading is unsupported.

## development selection

set per-plugin `dev` or setup `dev.path`, `dev.patterns` and `dev.fallback` to select [development copies](sources.md#development-copies). settings are validated and detached before imports run. all changed declarations pass merged selector and trigger checks before their path callbacks run. scoped overrides use the last surviving `dir` and `dev`; removing an override restores the surviving source choice.

path callbacks receive a detached merged snapshot. cond and enabled snapshots include the selected local directory and development state. init, opts and config receive normalized source metadata; declared remote revision intent remains separate from the local source used for activation.

## pending actions

[installation selection](sources.md) and continuation delivery are separate. the private continuation module retains pending work as owned event subscriptions, with at most 16 receipts. waking an operation only schedules an attempt; the attempt must inspect current installation state before loading code. [startup installation](startup.md) uses these receipts for early actions and a separate owned subscription to retain its initialization barrier. [patterned events](events.md#delivery-and-retry) use the same receipt limit and retain their matcher resources until accepted consumption or cancellation. readiness checks can wait for matching, startup or both without scheduling a polling loop.

attempts run under the normal callback budget. accepted completion removes the receipt; a failed or rejected callback restores it and rolls back staged host changes. duplicate scheduled attempts skip a consumed receipt. already queued attempts can retry after failure or rejection; the module schedules no new retry itself. discarded schedules leave work pending for `:shroud retry` or cancellation. `unload_all` and manager runtime retirement remove its pending work; per-package unload can leave a stale occurrence for explicit cancellation. these receipts do not guarantee durable delivery or undo external effects performed by plugin code.

resource-backed attempts stage listener removal and resource release before activation. failed or rejected attempts restore both. `:shroud retry` wakes retained startup and ordinary event work; `:shroud cancel` and `unload_all` discard both. an explicit cancellation id must match the current package operation before any action is removed. `.status().pending_actions` includes all retained receipts.
