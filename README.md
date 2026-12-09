# shroud

package management for wraith. declare plugins in lua, configure their options and [activate them through require](docs/configuration.md#require-activation), commands, [events and subject patterns](docs/events.md) or [lazy keys](docs/keys.md).

```lua
require("shroud").setup({
	{
		"owner/plugin.wraith",
		main = "plugin",
		opts = {},
	},
})
```

missing git plugins [install automatically](docs/startup.md) before initialization. early commands, keys and events wait for startup; `:shroud retry` resumes failed work and `:shroud cancel` discards pending actions. set `install.missing = false` for explicit installation.

## managing packages

`:shroud` opens one window in the middle of the screen with every declared package and its state. `:Shroud` is the same command. move, scroll and search it like any buffer; each key acts at once, with no plan to review and no second dialog.

| key | action |
| --- | --- |
| `S` | sync: install what is missing and update the rest |
| `i` `u` `s` | install, update or restore the package under the cursor |
| `b` | run its [build](docs/configuration.md#build) again |
| `c` | clean: remove checkouts and builds nothing names any more |
| `l` `d` | load or unload it |
| `<Enter>` | unfold its source, path, revisions, build, load time and last error below its row |
| `f` | ask for words and show only the packages whose name, state or source holds them |
| `p` | profile: the loaded packages by the time each took to load, slowest first |
| `o` | show the last operation and its log in the same window |
| `t` `x` | retry pending work, or cancel the running operation and what is queued |
| `r` `q` | refresh, close; `q` first leaves the log, the profile or a filter |

the same actions are arguments of the command: `:shroud sync`, `:shroud install [NAME]`, `:shroud update [NAME]`, `:shroud restore [NAME]`, `:shroud build [NAME]`, `:shroud clean`, `:shroud profile`, `:shroud filter [WORDS]`, `:shroud load NAME`, `:shroud unload NAME`, `:shroud retry` and `:shroud cancel`. without a name, install, update and restore take every package and build takes every package that declares one. `:shroud filter` without words shows every package again.

clean keeps the checkout the lock names for each declared or retained package and the one this session started with, and removes every other directory under `objects/` and `builds/` of the package root. it leaves the lock alone. another wraith still running an older checkout needs `/reload` afterwards. the time a package took is measured around its load: once with the packages it pulled in, once without them.

`ui.position` places the window: `center`, the default, or a split to the `right`, `left`, `above` or `below`. `ui.keys` rebinds an action by the names `sync`, `install`, `update`, `restore`, `build`, `clean`, `load`, `unload`, `inspect`, `filter`, `profile`, `log`, `retry`, `cancel`, `refresh` and `close`; `false` leaves one unbound. a wraith without `wraith.capabilities.window_center` opens the window as a split on the right. `ui.hints` is `true` by default and draws the two rows that name the keys; `false` leaves them out, and `"tips"` draws them only while wraith's `tips` setting is on.

shroud keeps installed revisions separate from loaded code. changing an exposed source path or revision requires a fresh runtime. package operations use a versioned lock, immutable checkouts and recoverable publication.

requires wraith host api 2, `wraith.capabilities.plugins_identity` and git. lifecycle checks read native plugin identities; update wraith if the capability is missing. this repository contains the package source; wraith integration tests validate the selected package commit through the host runtime.

packages a wraith release ships are [declared first](docs/configuration.md#packages-wraith-ships) and can be configured or disabled by name. see [imports](docs/imports.md) for modular specs, [configuration](docs/configuration.md) for inherited options and repeated declarations, and [source declarations](docs/sources.md) for GitHub URLs, SSH, local directories and options. package-owned assertions in `tests/` run against the installed candidate bundle through wraith's contract suite. a contract may return a function for checks after the host accepts startup changes, including deferred cleanup.

## development

format lua with [stylua](https://github.com/JohnnyMorganz/StyLua) 2.6.0 using the repository's [configuration](stylua.toml):

```sh
stylua --verify lua tests
stylua --check --verify lua tests
```

separate logical steps with blank lines. keep a lookup, its validation and its related assignment together. the formatter handles layout; review the grouping when changing a function. [ci](.github/workflows/format.yml) checks formatting on pushes to main and pull requests.

licensed under [gnu gpl v3](LICENSE).
