# lazy events

[readme](../README.md) · [configuration](configuration.md) · [startup](startup.md) · [lazy keys](keys.md)

load a plugin when a native or namespaced custom event fires:

```lua
require("shroud").setup({
	{
		"owner/history.wraith",
		main = "history",
		opts = {},
		event = { "session_changed", "history.open" },
	},
})
```

native names are `ready`, `session_changed`, `window_changed`, `buffer_changed`, `response_finished`, `jobs_changed`, `terminals_changed` and `environment_changed`. custom names use dotted lowercase names. Neovim event names are not supported.

## subject matching

custom events can carry an explicit subject:

```lua
wraith.events.emit("history.open", { id = "task-1" }, { match = "scope/web" })
```

select the first activation with a pattern suffix or descriptor:

```lua
{
	"owner/history.wraith",
	main = "history",
	opts = {},
	event = {
		"history.open scope/web/*",
		{ event = "history.open", pattern = "scope/{web,api}" },
		{ event = { "history.open", "history.preview" }, pattern = { "local/*", "shared/*" } },
	},
}
```

a suffix starts after one or more ASCII spaces. descriptor event names are exact. a descriptor with lists expands every event and pattern pair. descriptors without `pattern` and one-level exact-name groups, such as `{ { "history.open", "history.preview" } }`, remain unconditional.

patterns require namespaced custom events; native events reject patterns. matching uses the explicit `match` string, never the payload or a path inferred from it. see the host's [pattern grammar](https://github.com/erdajt/wraith/blob/main/docs/lua/event-patterns.md) for wildcards, alternatives, escaping and syntax limits.

| declaration | omitted subject | empty subject |
| --- | --- | --- |
| `"history.open"` | activates | activates |
| `{ event = "history.open", pattern = "*" }` | skips | activates |
| `{ event = "history.open", pattern = "" }` | skips | activates |

an unconditional declaration for the same package and event also activates when its patterns do not match. once loaded, the plugin receives later events through its own listeners; these declarations do not permanently filter those listeners.

## inherited declarations

| declaration | result |
| --- | --- |
| omitted | inherit earlier events |
| string, descriptor or list | append unique exact names and event/pattern pairs |
| `{}` | preserve inherited events |
| `false` | clear events and skip all earlier event generators |
| function returning `nil` or `false` | retain mutations to its inherited list |
| function returning a string, descriptor or list | replace inherited events |
| function returning `{}` | clear inherited events |

later declarations can add events after `false`. duplicate declarations retain first-seen order. every raw declaration is validated, including declarations before a reset, on excluded plugins or in discarded scoped contributions. successful pattern syntax checks share one bounded cache per graph normalization.

add a generated override after the plugin's source declaration:

```lua
{ "history.wraith", event = function(plugin, events)
	if plugin.priority > 50 then
		events[#events + 1] = { event = "history.open", pattern = "shared/*" }
	end
end }
```

generators receive detached metadata and a canonical inherited list: exact names are strings; patterned entries are `{ event = "name", pattern = "glob" }`. original declaration tables and metadata remain detached. the resulting event list becomes the next layer’s inherited input.

generators run once per surviving layer after the last `false`. dependencies, module ownership, command ownership and package limits are checked first. excluded plugins and removed scoped contributions do not run generators. failures identify the plugin, declaration origins and event layer.

metadata contains the final source and dependencies; `event` and `keys` are empty during event generation. `lazy` reflects explicit settings, dependency defaults, `defaults.lazy` and commands. all event generators and aggregate event limits finish before key generators. key generators see resolved events and updated lazy inference. explicit `lazy = false` still starts the plugin eagerly.

condition and development callbacks see the latest raw `event` layer. option callbacks remain deferred until activation. generators are trusted Lua code; external side effects cannot be rolled back.

## delivery and retry

one manager listener coordinates each event name. it captures the original payload, subject, listener baseline and candidate identities. matching runs asynchronously; selected unloaded plugins activate in dependency order. only newly registered listeners owned by that activation receive the captured event. existing and unrelated listeners are not replayed. `ready` uses the host's separate ready-delivery path.

patterned occurrences retain a receipt and matcher resource. selected identities, target and session are checked before activation. identities are checked again during activation and before replay, so one plugin cannot silently replace another selected package. unmatched packages do not participate in these checks. separate occurrences can complete out of order.

| outcome | behavior |
| --- | --- |
| matching succeeds and delivery is accepted | consume receipt and release matcher |
| no package matches | consume without activation or context checks |
| matcher fails, is cancelled or returns malformed results | report failure and consume; no partial activation |
| selected identity, target or session changed | retain for explicit retry or cancellation |
| activation fails or publication is rejected | retain original occurrence and completed matches |

`/packages.retry` retries retained work without starting another matcher. `/packages.cancel` discards pending occurrences and releases their resources. `.status().pending_actions` counts these receipts alongside startup actions. `unload_all`, manager runtime retirement and reload remove its pending work. per-package unload leaves any captured occurrence pending; a stale selected identity prevents activation.

events arriving during installation wait for both successful matching and [startup](startup.md). failed or cancelled matching can be cleaned up before startup completes. ordinary exact-only occurrences use the scheduled path without a matcher or persistent retry receipt; they keep the existing stale-member skip behavior. exact occurrences queued during startup use startup receipts.

receipt removal and resource release depend on host acceptance. failed callbacks and rejected publication restore pending work. receipts do not guarantee delivery across abandoned accepted effect chains, survive reload or undo external plugin side effects. replay preserves captured data and subject, not the entire UI state.

## limits

| scope | limit |
| --- | --- |
| event name | 128 bytes, no control characters |
| static list | 64 raw entries |
| generated or resolved list | 512 entries |
| descriptor event list or pattern list | 64 entries each |
| expanded declaration | 512 pairs before duplicate removal |
| inherited layers | 256 per plugin |
| shared syntax validation | 512 distinct patterns, 64 KiB of pattern text per graph |
| final graph | 512 event groups, 512 distinct event/pattern pairs, 64 KiB of pair pattern text |
| pattern and subject | 1024 and 4096 UTF-8 bytes; host syntax limits also apply |
| captured envelope | 128 KiB, depth 16, 4096 JSON nodes |
| retained actions | 16 shared receipts |

JSON nodes count values and object keys, including the root at depth zero. the envelope includes candidate identities and listener metadata, so its payload allowance is smaller than 128 KiB. byte limits apply to raw strings and final JSON. repeated patterns share syntax validation; the same pattern on different events consumes separate final pair budget.

host registration, callback and resource capacities still apply. nonempty event groups require `json_encode_limits`; patterned groups also require match metadata and synchronous/asynchronous matching capabilities. matcher workers have a cooperative five-second deadline. valid declaration sizes do not reserve host capacity or extend callback deadlines.
