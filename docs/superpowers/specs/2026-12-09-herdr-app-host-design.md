# The Herdr app as a third workbench host

Date: 2026-12-09. Status: approved in chat ("go ahead and build it"); audit and builder-check decisions folded in.

## Intent

Herdr split in late 2026. The program this repository configures today, now called Herdr TUI (0.9.5), keeps working but is no longer where Herdr's development goes. The new "Herdr" is a native desktop app (`herdr-app`) on a terminal runtime (`herdr-core`, command `hc`) with its own agents sidebar, machines over SSH, and a phone client. The user wants the complete workbench experience there: the same C-a prefix and the same keys as on tmux and Herdr TUI, so nothing has to be relearned, plus the things the app can do that the TUI could not (coloured status readings, an agents list that shows context size and a mark for an agent waiting on a helper).

The user keeps Herdr TUI and tmux working while this is built, and switches when the app version is ready. The TUI stays installed as a fallback.

## Goals

1. **Same keys everywhere.** C-a, then the key from `actions.tsv` or from tmux's own bindings, does the same thing in the app as on tmux and the TUI. The app's native Cmd and Ctrl keys stay as Herdr ships them.
2. **Every action in `actions.tsv` works in the app** unless its `hosts` column excludes it. Popups open as floating terminals over the layout; the editor, SSH and shell actions open as splits or tabs as they do today.
3. **The app's own strengths are used, not replaced:** its sidebar, agent status from OSC 7501, done and blocked sounds, helpers under their parent, machines, worktrees.
4. **What the TUI could not do:** a status row with coloured CPU, memory, battery, network and SSH readings; context size and trend beside each Claude agent; a mark when an agent is waiting on a background helper.
5. **One theme choice** drives tmux, the TUI, the app, lazygit, fzf and the prompt, as C-a C-t does today.
6. **Install, update and doctor** cover the app like the other hosts, including the four SSH machines already added (dune, mnode01, turing, reef).
7. **A one-shot migration** recreates the TUI's workspaces as app spaces and can resume each Claude conversation in place.

## Non-goals

- Replacing Herdr's shipped sidebar, tab bar or menus. We add blocks and a prefix; the shipped layout's parts are reused in our layout.
- Windows support for the app host in this version. The scripts stay portable, the installer and tests target macOS and Linux here.
- The phone client, telemetry, or Herdr's update channel. The app updates itself.
- Removing or changing anything on the tmux or TUI hosts. Their tests must still pass unchanged.
- Herdr TUI's `[plugins]`-style events. The app has no plugin events; status changes are observed by our sidebar mod instead.

## Anti-goals

- A second copy of `lib.sh`, `actions.sh` or the action registry. If the app host needs a branch, it is a branch in the existing script.
- Editing Herdr's shipped files. Every file we add is ours (`wb-` prefix) or a clone the app told us to make.
- Keys that take typing away from programs. We bind only `ctrl-a` at the app level, as tmux does; everything else lives inside the prefix popup.

## Constraints and facts the design rests on

- The app rewrites `~/.config/herdr-app/AGENTS.md`, `frame/`, `icons/`, the shipped `layouts/*.json` and `mods/*` on every start. Personal notes go in `AGENTS.local.md`. Personal mods and layouts are never touched.
- Any edit to `keys.json` makes the whole file personal: new Herdr defaults then have to be added by hand. Our renderer therefore merges into the existing file and keeps everything it did not write.
- A mod is JavaScript on gpui-kit: `main.js` exporting a `View`; no `setTimeout`, no top-level await, `exec` and `hc` for anything slow. `herdr-app check <mod folder>` validates a mod.
- A terminal in the app is a herdr-core terminal. Inside it `HC_TERMINAL_ID` is set; `HERDR_ENV` and `TMUX` are not. `hc read <t>` prints its screen and history, `hc send` types into it, `hc run --bg --rm` starts a throwaway terminal.
- `openOverlay({kind, layout: {... {terminal: "t7"} ...}})` shows a terminal over the layout and closes itself when that terminal ends. The gallery's "Tmux prefix" example mod shows how a mod opened by a key takes the keyboard, reads one key and runs a command.
- Agent status comes from the agent (OSC 7501). Claude Code emits it. An agent inside tmux inside the app cannot report.
- Spaces can live on other machines; `exec(cmd, args, {on: machine})` and `hc run --on` run there. Scripts on a remote machine must be installed there.
- Theme files are `themes/<name>.json` with `background`, `foreground`, `selection`, `cursor`, `ansi[16]` and an optional `colors` block (surface, accent, working, blocked, done, idle and the rest).

## What gets built

### 1. The host in the scripts

`wb_backend` in `scripts/lib.sh` returns `herdr-app` when `HC_TERMINAL_ID` is set and neither `TMUX` nor `HERDR_ENV` is. The `hosts` column of `actions.tsv` and `help.tsv` accepts a comma-separated list (`herdr,herdr-app`) as well as the existing single values; `wb_host_match`, `help.py`, `actions.sh bind` and `herdr-config.sh` honour it. The existing `herdr` value keeps meaning the TUI only.

Options come from `~/.config/tmux-user/options.env` as they do under the TUI. The last-prompted agent, the editor default and the agent journal are shared across hosts as today.

The pane an action was opened over reaches the script as `WB_TARGET_TERMINAL` (an hc address such as `t7` or `dune/t7`) and `WB_TARGET_CWD`, set by the prefix mod when it starts the popup. A new helper `wb_target_read` prints the target pane's text on every host (tmux `capture-pane`, TUI `herdr pane read`, app `hc read`), and the history, URL, open-file and pick actions use it instead of their host branches.

**Where an action runs.** `herdr-app` exists only on the computer with the window; the machines have `hc` and the checkout. So the prefix mod decides per row: `local` (the default) runs the script on this computer with `WB_TARGET_TERMINAL` set to the focused terminal's full address (`dune/t7`), which `hc read`, `hc send` and `herdr-app do` all accept from here; `target` runs it on the focused terminal's machine, for rows that need that machine's disk: git, docker, top, info, the floating shell, update, review. A new seventh column `where` in `actions.tsv` holds `target` for those rows and is empty otherwise; the tmux and TUI renderers ignore it. App commands (new space, rename, splits, the editor beside the pane, SSH) always run locally through `herdr-app do`, which puts the split or tab in the focused space whichever machine it is on.

Under the app, the actions that act on the multiplexer map to app commands through `herdr-app do`: new session → `space.new`, rename session → `space.rename`, rename window → `tab.rename`, SSH in new window → `space.new --machine` when the host is one of `hc machine ls` (its agents then join the sidebar) and otherwise `tab.new` with an ssh argv, SSH split and the editor split → `pane.split` with argv, floating shell → a popup terminal, worktree → the app's worktree dialog (`mod.open` worktree with the focused space), session and window pickers (C-a S, C-a W) → the app's picker. The agents picker lists agents from `herdr-app ls` and `hc ls --json`, previews with `hc read`, jumps with `agent.focus`, prompts with `hc send`. C-a C-b (last agent) and the review's send use the same.

### 2. The prefix mod: `mods/wb-prefix`

`keys.json` gets three entries: `global` and `terminal` `ctrl-a` open the mod; inside it a second `ctrl-a` sends a literal Ctrl-A to the terminal, as tmux does.

The mod opens as a small popup near the top of the window, reads one key, and does one of:

- **popup action** (most rows of `actions.tsv`): starts `hc run --bg --rm --no-notify --cwd <target cwd> -- env WB_TARGET_TERMINAL=<t> WB_TARGET_CWD=<cwd> bash <scripts>/actions.sh run <id>` on the target's machine, then opens a centred dialog overlay holding that terminal, focused. The overlay closes when the script exits. Size comes from the row's `size` column (cells, converted with the layout's font metrics) or the shared `popup_size` option (percent of the window). If the target's machine has no workbench checkout, the mod says so in a toast with the install command instead of opening an empty window.
- **app command** (tmux's own bindings): `c` new tab, `x` close pane, `|` and `-` splits, `n`/`p`/`]` tabs, `1`–`9` tab by number, `z` zoom, `h j k l` and arrows focus, `H J K L` resize, `{` `}` swap, `<` `>` move tab, `,` rename tab, `.` rename space, `N` new space, `S` space picker, `W` go to, `Q` close space, `Backspace` previous space, `b` sidebar, `C-n`/`C-p` next and previous agent, `[` scroll to the start of the last output page (copy mode is the app's own selection), `Tab` cycle panes, `r` re-render our files and reload, `q` minimise the window, `:` command palette, `F1` the app's help. The table is `herdr-app/keys.tsv` in the repo, one row per key with the app command and arguments, and it is the same list the TUI's `config.toml` encodes, so the two never drift.
- **`?`** shows the full binding list inside the popup, as the gallery mod does; the workbench reference (C-a ?) stays a popup action.

The mod never hard-codes the table. `scripts/herdr-app-config.sh` renders `mods/wb-prefix/bindings.json` from `actions.tsv`, `herdr-app/keys.tsv` and the installed tool availability; the mod imports it. Repeatable keys (focus, resize, swap, spaces) keep a 500 ms repeat window.

### 3. The status row: `mods/wb-status`

A 24 px block at the bottom of the work column in our layout. Every five seconds it runs `status_right.sh --parts` on this computer, which prints one reading per line as `name<TAB>icon<TAB>text<TAB>role` (role is a palette role such as `green`, `yellow`, `red`, `muted`), and paints each reading with the theme's colour for that role. Readings are the ones tmux shows: SSH session, CPU with the busiest process over the threshold, memory, battery, network, the date with the special-day motif. The block hides readings from the right when the window is narrow, in the same order tmux drops them. Clicking the CPU reading opens the system monitor popup; clicking the date opens the special-day art.

### 4. The agents list: `mods/wb-side`

The shipped `main` layout draws its sidebar with `sheet-side` (spaces, agents, top and footer in one mod; `mods/agents` is a different list for personal layouts). Our layout uses a clone of `sheet-side` named `wb-side`, with only its `agents.js` edited. Two additions per Claude row: the context size and its hour trend from the journal (`197k · +47k/h`), coloured past the warning threshold as the TUI tokens are, and a `⏳ waiting on 2` mark while background helpers run. It also keeps the journal: on every render it compares each agent's `seq` with what it saw last and appends a line to `agent-journal.tsv` through `agent-events.sh --app <address> <status> <space> <ctx>` when one changed; `agents()` lists every machine's agents, so the journal is local and complete. The context size and helper count come from a small state file the Claude hooks write on the agent's machine (section 5); the mod reads them with one `exec` per machine every 15 seconds (`cat` of that machine's state folder), never per render, and only for machines that have the checkout. The sort toggle, grouping, rail and helper folds stay as Herdr shipped them. It also sets the Dock badge to the number of agents that need you. When Herdr changes `sheet-side`, `dotup` reports that our clone is behind its source and offers to re-clone; it never overwrites edits silently.

### 5. Claude Code hooks

The installer adds three hooks to `~/.claude/settings.json`, merging with what is there (Herdr's own SessionStart hook stays): `SessionStart` records the Claude session id for the terminal; `SubagentStart`, `SubagentStop` and `Stop` refresh one state file per terminal, `$TMUX_DATA_DIR/agent-state/<HC_TERMINAL_ID>`, holding the context size in k read from the transcript, the number of running helpers and a timestamp. The address in the file name is the bare one (`t7`); the sidebar qualifies it with the machine it read it from. The hooks are one script, `scripts/claude-hooks.sh`, do nothing outside an hc terminal, so they are safe on tmux and the TUI, and are installed by every install profile and by `dotup`, so the machines get them with their next update.

### 6. Themes

`appearance.py` gains a `herdr-app` output: for every palette in `themes.json` it writes `~/.config/herdr-app/themes/wb-<id>.json` with the terminal colours and a `colors` block derived from the palette (surface and chrome from the background, accent, the four status colours from green, yellow, blue and muted). `themes.sh apply` under the app also runs `herdr-app do app.theme --name wb-<id>`, and C-a C-t previews as it does now. A theme picked in the app's own settings wins until the next C-a C-t, as with the TUI.

### 7. The layout: `layouts/workbench.json`

A clone of the shipped `main` layout with `wb-agents` in place of the agents block, the status row added, and a `preview` SVG. It is written by the renderer, switched to on first install, and left alone afterwards unless `herdr-app-config.sh --reset-layout` is asked for. The clone records what it was cloned from so `dotup` can say when Herdr's `main` changed.

### 8. Install, update, doctor, docs, tests

- `install.sh --herdr-app` installs the app when missing (`releases.herdr.dev/app/install.sh`), renders everything with `scripts/herdr-app-config.sh`, writes `AGENTS.local.md` with our notes for the user's own agents, and installs the Claude hooks. When `herdr-app` is already on PATH the default install configures it, as it does for the TUI. `install.ps1` is unchanged.
- `scripts/herdr-app-config.sh` is idempotent and is what `dotup` and C-a r run: copies `herdr-app/mods/wb-*` into the app's `mods/`, renders `bindings.json`, merges `keys.json`, writes the layout if absent, runs `herdr-app check` on each mod, and tells the app to reload (`app.restart` is not needed; saving files reloads mods live).
- The machines are not re-installed. Every machine `hc machine ls` reports (dune, mnode01, turing, reef, lnode01, lnode02 today) already has the checkout at `~/.config/tmux`; `dotup` on this computer runs `hc exec --on <machine> ~/.config/tmux/update.sh --quick` on each that answers and has the checkout, reports the ones that do not, and the update there installs the hooks. Their profile stays whatever it is.
- `doctor.sh` reports the app and core versions, whether our mods pass `herdr-app check`, whether `keys.json` still has the prefix entries, and which machines lack the checkout.
- Docs: `docs/herdr-app.md` (what is different from the TUI, the key table, the migration), `docs/herdr.md` renamed in its title to say it is the TUI, README and CHANGELOG, `features.md` and `customization.md` for the new options.
- Tests: `tests/test_herdr_app.py` with fakes for `hc` and `herdr-app` (as `test_herdr.py` fakes `herdr`), covering backend detection, host lists, `bindings.json` rendering, `keys.json` merge idempotence, theme output, the migration script, the hooks and `status_right.sh --parts`. When `herdr-app` is installed the suite also runs `herdr-app check` on each mod; CI skips that.

### 9. Open a `file:line` by clicking: `mods/wb-open`

A link-handler mod (`link.js`, no view) declared for file links. Cmd-click on a path in any terminal opens it in the default editor from `wb_editor` beside the pane (`pane.split` with argv `hx +line file` or the editor's equivalent), on the terminal's machine; images and URLs pass to the next handler. C-a C-f stays for keyboards.

### 10. The app's palette and migration

Our rows appear in the app's Cmd-Shift-P palette as well: `wb-prefix/mod.json` lists one palette entry per `actions.tsv` row (group "Workbench"), rendered by the same script as `bindings.json`, each running `wb-prefix.<id>`.

`scripts/herdr-app-migrate.sh` reads the TUI's workspaces, tabs and pane folders, and creates the same spaces and tabs in the app on this computer, named as in the TUI. With `--resume`, each tab whose TUI pane ran Claude Code starts `claude --resume <session id>` in that folder (the TUI knows the session id per pane; `--continue` where it does not). The same script with `--from-journal` resumes Claude in the folders the journal knows after a reboot, which the palette offers as "Resume Claude sessions". Prints what it made and what it skipped. Nothing in the TUI is changed or closed.

## Feature audit: the app against the workbench

Keep the app's and drop ours on this host: agent status, sidebar grouping and the priority sort (`herdr_agent_sort` and the `$changes` token do not apply here; the sidebar shows changes, branch, ahead and behind itself); done and blocked sounds with toasts; worktrees (C-a C-g opens the app's dialog); space and tab pickers (C-a S, C-a W open the app's picker); terminal search and copy (C-a [ scrolls to the last page, Cmd-F searches; C-a Space and C-a u keep working through `hc read`).

Port ours, the app has nothing like it: every popup (lazygit, lazydocker, monitor, notes, projects, web search, AI, man, cheat, tldr, LLM usage, special days, editor pick, theme pick, update); C-a w with preview and context trend; C-a C-d review with send-to-agent; C-a F with tool availability and C-a ? across hosts; C-a C-r over `hc ls`; the status row.

New on the app only: Cmd-click opens a `file:line` in the editor; the Dock badge; our actions in the app's palette; resume Claude sessions after a reboot; C-a s opens a space on a known machine.

## Decisions made here (the user's)

- C-a is the prefix in the app, with the same keys as tmux and the TUI. The app's own keys stay.
- Same repository, a third host, not a separate project.
- Both Herdr programs stay installed; the TUI keeps running during the build.
- Machines dune, mnode01, turing and reef are in the app already.

## Decisions I made (open to change)

- Popups are centred dialog overlays holding a terminal, not split panes, because that is what a tmux popup is and what the scripts expect (fzf, less, a key to close).
- Scripts for a remote space run on that machine, not locally, so Files, Git and the editor see the right disk. A machine without the checkout gets a toast, not a broken popup.
- The context size, trend and the helper mark live in a cloned agents mod rather than a separate panel, so the user looks in one place.
- Hooks for the helper count go in Claude Code's settings, not in Herdr, because Herdr cannot know about an agent's in-process subagents.
- Remote agents get the context size and helper mark too, through state files on their machine polled by the sidebar every 15 seconds; the journal stays local because the app sees every machine's agents.
- Actions run locally unless a row says `target`; the mod, not the script, knows which machine the focused terminal is on.
- `sheet-side` is the mod cloned for the sidebar, since that is what the shipped layout draws with.
- Machines are updated in place by `dotup`, never re-installed or re-profiled by this work.
- `hosts` becomes a comma-separated list rather than adding a fourth special word, because some rows will want exactly two hosts.
- The status row is local-machine only in this version; a remote space still shows this computer's readings.
- The done sound stays Herdr's. The helper mark is visual only; if the user wants the sound deferred until helpers finish, that is a later change to `settings.json` sounds plus a hook.

## Left to the builder

- The exact px sizes and font metrics for popup conversion, and the popup's chrome.
- How `bindings.json` encodes repeatable keys and tool availability.
- Whether `wb-agents` is a full copy of the shipped mod or imports its pieces; the app's clone command is the starting point either way.
- The precise `colors` derivation for themes, as long as every role passes the same contrast test `themes.json` already documents.
- Test fakes' shapes for `hc ls --json`, `herdr-app ls` and `hc read`.
- The order of the plan.

## Success looks like

In the app, with the `workbench` layout: C-a w opens the agents picker with preview and context trend; C-a g opens lazygit over the pane and closes on quit; C-a v splits Helix beside the shell; C-a C-t changes the theme in the app and in tmux; the bottom row shows coloured readings; a Claude agent that hands work to a background helper shows the waiting mark until the helper is done; `dotup` updates this Mac and the four machines; and the tmux and TUI test suites pass unchanged.
