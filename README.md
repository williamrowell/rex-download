# rex-download

A [Rex](https://www.superlogical.com/rex) plugin that downloads a file from the
focused terminal's machine (local, `ssh://`, or a Rex Tailscale host) to a
folder on your computer, `~/Downloads` by default.

1. Press **Option+Cmd+S** (or run **Download File…** from the command palette).
2. Pick a file from the terminal's working directory. Enter on a folder opens
   it, `..` goes up, and typing a path (`build/app.tar.gz`, `~/logs/x.log`,
   `/var/tmp/y`) jumps straight to it.
3. Confirm. The prompt shows the source, the size, and where the file will land.

Or download a filename you can see:

1. Double-click a filename in the terminal (drag-select a name with spaces).
   This needs **Copy on Selection** on (Settings > Terminal > Selection), or
   press Cmd+C after selecting.
2. Press **Option+Shift+Cmd+S** (or run **Download Selected File** from the
   command palette).
3. Confirm.

The selection is resolved the way the terminal would resolve it, so a
relative name works from the terminal's current folder. Quotes, a `file://`
prefix, and a `:LINE:COL` suffix like grep's are stripped. If the text isn't
a file there, the picker opens in that folder, filtered to the name.

Rex can't bind mouse clicks, so a real modifier-click isn't possible.
Double-click then a shortcut is the closest it gets.

Neither shortcut is used by Rex for Mac or macOS by default. To pick others,
see [Options](#options). Keys are written as in
[Rex's keyboard shortcuts](https://www.superlogical.com/rex/docs/customize/keyboard-shortcuts):
`alt` is Option, and a hyper key is `cmd+ctrl+alt+shift+KEY`.

Either way, the copy runs in the background, and a system notification tells you when it
finishes. An existing file is never overwritten: a second `report.pdf` is
saved as `report (1).pdf`. A partial download lives at `NAME.part` and is
removed if the copy fails. Failures are also logged to
`~/.local/state/rex-download.log`.

## Install

Rex for Mac runs actions on the Mac, from the Mac's own configuration, even
when the focused session is on a remote host. **Install the plugin in the
configuration of the machine where you want the files to land**, which is
usually your Mac.

The plugin is one file. Save it beside your `init.lua`, where Rex's
`require` looks for modules:

```sh
curl -fsSL -o ~/.config/rex/download.lua \
  https://raw.githubusercontent.com/williamrowell/rex-download/main/download.lua
```

Then add this line to `~/.config/rex/init.lua`:

```lua
require("download").setup()
```

**Then reload the configuration** so the shortcuts take effect: choose
**Reload Config** in the command palette, or run `rex config reload`. Reload
again after changing options or updating the file. To update, run the same
`curl` again.

If you set `XDG_CONFIG_HOME`, your configuration is in
`$XDG_CONFIG_HOME/rex/` instead, so save the file there.

## Options

Pass a table to `setup` to change the defaults, then reload the
configuration:

```lua
require("download").setup{
  dir = "~/Downloads",   -- where files land
  key = "alt+cmd+s",               -- the picker; false leaves it unbound
  selection_key = "alt+shift+cmd+s", -- the copied selection; false leaves it unbound
  confirm = true,        -- ask before copying
  show_hidden = false,   -- list dotfiles in the picker
  notify = true,         -- notify when a download finishes (osascript / notify-send)
  rex = nil,             -- path to the rex binary, if it isn't found
  hosts = {              -- per-host overrides, keyed by the server's label
    devbox = { scp = "alice@devbox" },   -- use scp instead of rex cp
  },
}
```

## How it copies

| Session is on | Copied with |
| --- | --- |
| The machine running the action | `cp` |
| Any other Rex host: `ssh://`, Tailscale, a tailnet address | `rex -S HOST cp` |
| A host listed in `hosts` with `scp` | `scp -p -B` |

`rex cp` goes over the connection Rex already has to the host, so it works
with built-in Tailscale (`rex server start --tailscale`) without Tailscale or
ssh on either machine. `scp` is there for hosts where you'd rather use your
ssh keys directly.

## Scripting

The action takes arguments, so it also works without the picker:

```sh
rex do download_file path=build/app.tar.gz            # still asks to confirm
rex do download_file path=/var/log/syslog yes=true dir=/tmp/logs
```

`download_selection` takes the same arguments. Its `path` stands in for the
copied text and is cleaned up the same way.

`path` is resolved the way the focused terminal would resolve it. `wait=true`
blocks until the copy finishes instead of running it in the background.
Actions have a 30-second limit, so use `wait` only for small files.

## Tests

```sh
S=$(rex ls --json | jq -r '.sessions[0].session_id')
# the rex cp and scp branches, using the local server as the "remote"
rex do test/remote.lua server=unix:///run/user/$UID/rex/server.sock session=$S
# turning copied text into a path
rex do test/selection.lua
# the full action against a terminal, without prompts
rex do test/smoke-init.lua --action download_file -s $S -b BLOCK path=SOME_FILE yes=true wait=true dir=/tmp/dl
```

## License

MIT
