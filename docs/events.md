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

native names are `ready`, `session_changed`, `window_changed`, `buffer_changed`, `response_finished`, `jobs_changed`, `terminals_changed` and `environment_changed`. custom names use the host's namespaced event API. names are exact; Neovim event names, pattern suffixes and `{ event = ..., pattern = ... }` descriptors are not supported.

## inherited declarations

| declaration | result |
| --- | --- |
| omitted | inherit earlier events |
| string or list | append unique names in first-seen order |
| `{}` | preserve inherited events |
| `false` | clear events and skip all earlier event generators |
| function returning `nil` or `false` | retain mutations to its inherited list |
| function returning a string or list | replace inherited events |
| function returning `{}` | clear inherited events |

later declarations can add events after `false`. repeated names produce one trigger. every raw declaration is validated, including declarations before a reset or on an excluded plugin.

add a generated override after the plugin's source declaration:

```lua
{ "history.wraith", event = function(plugin, events)
	if plugin.priority > 50 then
		events[#events + 1] = "response_finished"
	end
end }
```

generators run once for each surviving layer after the last `false`. dependencies, module ownership, command ownership and package limits are checked first. excluded plugins and removed scoped contributions do not run generators. failures identify the plugin, declaration origins and event layer.

each generator receives detached plugin metadata and inherited names. metadata contains the final source and dependencies; `event` and `keys` are empty during event generation. `lazy` reflects explicit settings, dependency defaults, `defaults.lazy` and commands. all event generators finish before key generators; key generators see resolved events and the updated lazy inference. final inferred lazy loading includes commands, events and keys. explicit `lazy = false` still starts the plugin eagerly.

condition and development callbacks see the latest raw `event` layer, which may be a string, list, function or `false`. option callbacks remain deferred until activation. generators are trusted Lua code; external side effects cannot be rolled back.

## delivery

one manager listener coordinates each event name. matching unloaded plugins activate in dependency order. newly registered listeners owned by that activation receive the captured event data; existing and unrelated listeners are not replayed. `ready` uses the host's separate ready-delivery path.

events during automatic installation retain their cohort through [startup receipts](startup.md). cancellation discards queued actions. ordinary deferred events have no automatic retry receipt after a failed activation. another event or an explicit load can retry. replay preserves captured event data; it does not freeze the entire UI context.

## limits

each static layer accepts up to 64 names. generated lists and the resolved list allow 512 names; at most 256 layers are accepted per plugin. raw list size is checked before duplicate removal. event names have at most 128 bytes and cannot contain control characters.

these limits bound declarations. host registration and callback limits still apply when the manager installs listeners; a valid declaration can exceed the available runtime capacity and fail setup.
