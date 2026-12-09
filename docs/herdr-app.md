# Herdr app

The native [Herdr](https://herdr.dev) desktop app (`herdr-app`, with
herdr-core `hc` underneath) is the third host of this workbench, beside tmux
and [Herdr TUI](herdr.md). The app and the TUI are separate programs that do
not share agents or servers; both can be installed and run side by side. The
app's own keys are Cmd-based and its configuration lives in
`~/.config/herdr-app`; this repository adds the `C-a` prefix on top, with the
same keys, popups and pickers as the other two hosts.

Everything here is rendered into `~/.config/herdr-app` by
`scripts/herdr-app-config.sh`; `dotup` and `C-a r` rerun it. The app reloads
mods, keys and themes as the files change; nothing restarts.

## Install

```bash
bash install.sh                 # desktop: the app is installed and configured (with the TUI and tmux)
bash install.sh --no-herdr-app  # leave the app out
bash install.sh --server --herdr-app   # add it to a server install
scripts/herdr-app-config.sh     # configure an app that is already installed
scripts/herdr-app-config.sh --check    # render and validate, write nothing
```

The installer runs herdr.dev's app installer when `herdr-app` is missing
(`curl -fsSL https://releases.herdr.dev/app/install.sh | sh`), then installs
this repository's files: the `wb-prefix` mod with its generated
`bindings.js`, three `ctrl-a` entries merged into `keys.json` (everything else
in that file is kept; an existing file stays personal), `layouts/workbench.json`
cloned from the app's main layout and written once, `AGENTS.local.md` written
once, and every palette as a `themes/wb-<id>.json`. Every `wb-*` mod passes
`herdr-app check` before the keys change, so a broken mod never takes
`ctrl-a` with it.

Machines: `hc machine add <alias>` puts another computer's agents in the
sidebar. For the popups that run on the target machine (below) the workbench
checkout must exist there too, as `~/.config/tmux`; `doctor` lists the
machines where it is missing, and the prefix shows a toast with the install
line when one is used.

## Keys

`C-a`, then a key. Script actions open in a floating terminal over the
layout and close when the script ends; `Esc` cancels the prefix, `C-a C-a`
sends a literal Ctrl-A to the program, `C-a ?` lists every key (the
workbench actions first; `?` again opens the full reference). Keys marked
*repeat* keep a 500 ms window in which the next key needs no prefix, as
tmux's `bind -r`.

Workbench actions (`actions.tsv`, rows whose `hosts` include `all` or
`herdr-app`): the same list as the other hosts. The ones that differ:

| Key | Under the app |
|-----|---------------|
| `C-a w` | every terminal with a status, on every machine, in sidebar order with its helpers beneath; `hc read` preview with the context trend; Enter focuses, `C-s` prompts through `hc send` |
| `C-a C-b` | back to the agent last prompted or jumped to, after `hc ls` confirms it still runs |
| `C-a C-r` | `/reload-plugins` to every idle Claude Code terminal `hc ls` knows; the working ones are named |
| `C-a v`, `C-a C-v` | the editor in a split beside the focused pane (`pane.split`) |
| `C-a s` | a machine the app knows (`hc machine ls`) gets a space there, so its agents join the sidebar; any other host is a plain `ssh` tab |
| `C-a P` | `ssh` in a split |
| `C-a N`, `C-a .`, `C-a ,` | new space in the focused folder, rename the focused space, rename the focused tab |
| `C-a C-d` send to the agent | the text is submitted (`hc send` presses Enter; herdr-core has no paste without it); tmux and the TUI leave it in the input |
| `C-a g`, `d`, `t`, `f`, `C-u`, `C-d`, `i` | run on the machine of the focused space (`where=target` in `actions.tsv`), in that machine's checkout and the focused folder |

App commands (`herdr-app/keys.tsv`), the tmux keys as the app's own
commands:

| Key | Command |
|-----|---------|
| `c`, `x`, `\|`, `-`, `z` | new tab, close pane, split right, split down, zoom |
| `p`, `]`, `1`–`9`, `<`, `>` | previous, next, nth tab; move the tab |
| `h j k l`, arrows, `Tab` | focus a pane (repeat) |
| `H J K L` | resize (repeat) |
| `{`, `}` | swap the pane up or down (repeat) |
| `S`, `W`, `Q`, `BSpace` | the app's space and tab picker; close the space; previous space |
| `b`, `C-n`, `C-p` | sidebar on or off; next or previous agent (repeat) |
| `[` | scroll back a page (repeat) |
| `C-g` | the app's worktree dialog for a task |
| `:`, `F1`, `q` | the command palette; the app's key list; minimise the window |
| `r` | re-render the workbench files (`scripts/herdr-app-config.sh`) and say so in a toast |

## Where things run

Under the app a popup is a throwaway herdr-core terminal:
`hc run --bg --rm -- env WB_TARGET_TERMINAL=… bash …/actions.sh run <id>`,
shown in a dialog over the layout and focused. The scripts learn the pane an
action was opened over from `WB_TARGET_TERMINAL`, `WB_TARGET_CWD`,
`WB_TARGET_SPACE`, `WB_TARGET_TAB` and `WB_TARGET_MACHINE`; `wb_target_read`
in `scripts/lib.sh` reads that pane's text on every host (the pickers and
the history search use it).

Rows with `where=target` run `hc run --on <machine>` with the machine's
own `~/.config/tmux/scripts` (its home is asked for first: `hc exec` runs
without a shell, so a `~` would reach it unexpanded) and that machine's bare
ids in the `WB_TARGET_*` variables; rows without run on this computer, so the notes,
projects, searches, theme and help are always local. `wb_backend` returns
`herdr-app` when `HC_TERMINAL_ID` is set, `herdr` under the TUI, `tmux` in
tmux.

## What the app does itself

Kept from the app rather than ported: agent status (the agent reports it over
OSC 7501; Claude Code and Codex do), sidebar grouping and the changes, branch,
ahead and behind readings per space, done and blocked sounds with toasts,
worktrees, the space and tab pickers, terminal search (Cmd-F) and copy. The
TUI's `herdr_agent_sort` and `$changes` token have no equivalent here because
the sidebar covers them.

Ported, because the app has nothing like it: every popup, `C-a w` with
preview and context trend, the `C-a C-d` review with send-to-agent, `C-a F`
with tool availability, `C-a ?` across hosts, `C-a C-r` over `hc ls`.

New on the app only: `C-a s` opens a space on a known machine. Coming in the
next part: a sidebar clone with context size and helper marks, the status
row, Cmd-click on `file:line`, the Dock badge, the workbench actions in the
app's palette, resuming Claude sessions after a reboot.

## Personal settings

- `~/.config/herdr-app/AGENTS.local.md` is yours; the installer writes it
  once with the workbench notes for an agent working in the app.
- The renderer waits for the app's first start (`layouts/main.json`, which
  the app writes every time it starts): a `keys.json` the app never wrote
  would count as a personal edit and the default shortcuts would be gone.
  `install.sh` says so when the app is new; the next `dotup` finishes the job.
- A `keys.json` that is not valid JSON is reported and left alone.
- `layouts/workbench.json` is written once; edit it freely (`herdr-app do
  layout.reset` is the way back, or delete it and rerun the renderer).
- `keys.json`: the renderer touches only the three `ctrl-a` entries. Change
  the prefix by editing those three by hand; the renderer leaves a different
  value alone only if you also remove it from the three it writes (edit
  `scripts/herdr-app-config.sh`).
- The default editor, the last agent, the agent journal and `popup_size`
  are shared with tmux and the TUI through `~/.config/tmux-user/options.env`
  and `~/.local/share/tmux/`.
- `HERDR_APP_HOME` moves the app folder (the tests use it).

## Checks

```bash
python3 -m unittest tests.test_herdr_app -v   # fake herdr-app and hc on PATH; the real herdr-app only checks the mod
scripts/herdr-app-config.sh --check           # render and validate without installing
scripts/herdr-app-config.sh --print-bindings  # the bindings.js the prefix mod would get
herdr-app check ~/.config/herdr-app/mods/wb-prefix   # load the installed mod once and report what is wrong
scripts/doctor.sh                             # versions, the ctrl-a binding, the mods, the machines without the checkout
```
