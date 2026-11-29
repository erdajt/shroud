# startup installation

[readme](../README.md) · [configuration](configuration.md) · [sources](sources.md)

missing git plugins install automatically after the host is ready. dependencies install before their dependents. shroud validates the whole selected installation plan before starting resources: blocked paths, missing local dependencies and conflicting lock source, selector or pin stop startup.

```lua
require("shroud").setup({
	{ "owner/tool.wraith", main = "tool", opts = {} },
}, {
	install = { missing = true },
})
```

`install.missing` defaults to `true`. set it to `false` to manage installations explicitly through `/packages`, `/packages.install NAME` or the lua API. the setting is validated and copied before imports run. local directories are never downloaded. missing or blocked local directories pause initialization without downloading anything. repair their paths and retry, or cancel startup.

## initialization

when selected sources are missing, init waits until every selected source is available. each callback initializes one remaining package, then eager plugins activate in configured startup order. accepted initialization is retained across later failures. plugins already initialized by a nested `require` are skipped.

once all selected installations are available, synchronous `require` and explicit loading can initialize a package before the scheduled startup walk reaches it. an init callback can import its own modules. synchronous require does not wait for downloads or start them as a side effect.

installed-only configurations keep their existing setup timing. current selections remain fixed once available; updates still require `/reload` to select changed code. see [installation selection](sources.md).

## queued actions

commands, keys, events and explicit load requests can wait for startup. at most 16 actions are retained. commands keep their original arguments; truncated arguments and oversized contexts are rejected before queuing. keys and events retain their original context. all queued actions check package lifecycle identity before executing. patterned events wait for matching and startup in either completion order, then validate only their selected original candidates; a package missing at arrival must have the completed startup identity before replay. input-bound actions also check the original session and target.

action receipts belong to the manager runtime. a successful, accepted action consumes its receipt. failed, rejected or discarded callbacks leave it pending. a duplicate scheduled callback skips an already consumed receipt. late ready subscribers receive the host's normal ready replay.

## retry and cancel

| command | behavior |
| --- | --- |
| `/packages` | inspect package installation and operation status |
| `/packages.retry` or `t` in the package view | reconcile current disk state and retry pending startup or retained actions |
| `/packages.cancel` | cancel the active package operation and discard startup and patterned event actions |
| `/reload` | create a fresh runtime and select current installed sources |

there is no automatic refetch loop after failure. retry reads current disk state before planning a new installation. if publication already reached disk, startup can continue without downloading it again. lock conflicts and uncertain publication results are inspected against the current source, selector and pin before a new plan is accepted.

while startup owns the installation, explicit install, update, restore and per-package unload requests report that startup must finish or be cancelled first. cancellation retains accepted initialization and installed files. it removes temporary bindings and pending actions; late worker completion cannot replay them.

`require("shroud").retry()` and `.cancel()` provide the same controls. `.status().starting` reports whether the startup barrier is still present. `.status().pending_actions` counts retained actions, including retries left after that barrier finishes and ordinary [patterned event receipts](events.md#delivery-and-retry) without startup. retry reuses completed matches; cancellation releases their resources.

[lazy key placeholders](keys.md#shared-keys-and-ownership) remain after cancellation. pressing one can load installed members, but never restarts cancelled installation. command placeholders belong to startup and are removed separately.

## limits

receipts live in the current runtime, not on disk. reload discards them. host publication rolls back owned registrations; it cannot undo arbitrary files, processes or Lua side effects created by plugin code. a poisoned module cache or changed exposed source may require reload instead of retry.

startup does not implement lazy.nvim's dynamic specification re-evaluation after installation. declare the complete graph in configuration. semver resolution, build hooks and the remaining package-manager workflows remain pending.
