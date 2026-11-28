# lazy keys

[readme](../README.md) · [configuration](configuration.md) · [lazy events](events.md) · [startup](startup.md)

```lua
require("shroud").setup({
  {
    "owner/history.wraith",
    keys = {
      { "<leader>h", "command.history", desc = "history" },
      { "<leader>f", mode = { "n", "v" }, desc = "find" },
    },
    opts = {},
  },
})
```

pressing a lazy key loads its plugins and dependencies, publishes their mappings, then replays the original key once. counts, pending operators and input mode remain intact. replay checks the original session and input target; a changed draft, cursor or focus prevents stale input from editing the new target.

## declarations

`keys` accepts a string, a list, a generator function or `false`. a string is a key with no declared action. each list entry is a string or `{ lhs, rhs, mode = ..., desc = ... }`. named `keys`, `action` and `description` fields are also accepted; do not supply both forms of the same field.

| action | behavior |
| --- | --- |
| omitted | load, then use the plugin's mapping or native input |
| action string | fallback to a wraith action, such as `command.history` |
| function | fallback callback receiving the normal input context |
| `false` | remove this key and mode from inherited declarations |
| `""` or `"<nop>"` | consume the key without activating the plugin |

string actions name wraith actions, not neovim key sequences. native input tables belong in `wraith.keymap.set` during plugin setup. a no-op key does not suppress normal startup init callbacks.

within a plugin, later canonical key/mode declarations replace earlier ones. `<Enter>` and `<CR>` refer to the same key. an empty static list preserves inherited keys; `keys = false` clears them. removing and re-adding a key places it after the remaining keys.

## modes

omitted `mode` means `n`. older shroud versions defaulted to `chat.normal`; set that mode explicitly to keep a binding limited to the conversation.

| mode | surfaces |
| --- | --- |
| `n` | normal mode in prompt, conversation, command output, plugin buffers and terminal copy mode |
| `i` | insert mode in prompt and plugin buffers |
| `v`, `x` | visual mode in the five normal-mode surfaces |
| `o` | pending operators in the five normal-mode surfaces |
| `c` | command input |
| `t` | terminal input |

use exact wraith modes such as `prompt.normal` or `buffer.visual` for a narrower binding. a mode list expands and deduplicates overlapping aliases. unsupported modes fail during configuration.

## generated keys

add an override after the plugin declaration:

```lua
{ "history.wraith", keys = function(plugin, keys)
  keys[#keys + 1] = { "<leader>r", "command.history.refresh", mode = "chat.normal" }
end }
```

generators run once per surviving fragment during normalization, after dependency, module and command validation. they receive detached plugin metadata and inherited concrete mappings in positional form. returning `nil` keeps mutations; returning a string or list replaces the inherited keys. returning an empty list clears them. other return types fail with package and layer details.

options remain deferred until activation. generator metadata includes final source and dependency names; `lazy` reflects explicit settings, defaults and non-key triggers before generated keys are resolved. inferred lazy loading is calculated afterward. condition and development callbacks see the latest raw `keys` layer, which may be a function or `false`.

generators are trusted Lua callbacks under the normal execution budget. registration rollback cannot undo arbitrary filesystem or process effects. status inspection does not rerun them.

## shared keys and ownership

several plugins may declare the same key and mode. the first plugin in stable package declaration order supplies its spelling, description and fallback, including an omitted fallback. later explicit actions do not replace that omission. declaration order refers to the package's first collection position, not the position of each later key override.

activation follows dependency order. every member must be loaded before replay. plugin setup mappings take precedence over the declared fallback. mixing a no-op declaration with an activating declaration is an error naming both configuration sources.

failed or rejected activation restores owned registrations and keeps the trigger retryable. unloading a member restores the shared trigger. `unload_all` retains the manager controls and fallback registrations; `/reload` replaces the runtime. rearming follows normal registration precedence: it can cover earlier foreign mappings while preserving them underneath; later foreign mappings can replace it.

early keys use the bounded [startup queue](startup.md#queued-actions). cancellation discards queued input. a fresh key after cancellation can load an installed plugin, but does not restart cancelled installation. with `install.missing = false`, missing-source activation reports an error without fetching.

## limits

each static list allows 64 entries. generated or inherited lists and final expanded mappings allow 512; recipes allow 256 layers. shared groups allow 512 unique key/mode pairs. the host's mapping, callback and plugin-owner budgets also apply. fallback and trigger callbacks consume separate slots, so not every 512-group configuration fits the callback budget. registration failure rolls back the candidate instead of publishing a partial set.
