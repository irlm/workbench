# Herdr app host, part 1: scripts, prefix, popups, themes, install — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Under the Herdr desktop app, C-a followed by any workbench key does what it does on tmux and Herdr TUI, through a prefix mod that runs the repo's scripts in floating terminals or app commands.

**Architecture:** `wb_backend` gains a third value, `herdr-app`, detected by herdr-core's `HC_TERMINAL_ID`. A renderer (`scripts/herdr-app-config.sh`) turns `actions.tsv` and a new `herdr-app/keys.tsv` into `bindings.js` for a JavaScript mod (`wb-prefix`) that captures C-a, starts `hc run` terminals for script actions and shows them in an overlay, or runs app commands. Scripts talk to the app with `herdr-app do` and to terminals with `hc`; the target pane reaches them as `WB_TARGET_*` variables.

**Tech Stack:** Bash, Python 3 (unittest), JavaScript on gpui-kit (validated with `herdr-app check`), herdr-app 0.1.21 / hc 0.1.23 CLIs.

**Spec:** `docs/superpowers/specs/2026-12-09-herdr-app-host-design.md` (sections 1, 2, 6, 7, 8 and 10's palette entries; the sidebar, status row, hooks, link handler and migration are part 2).

## Global Constraints

- tmux and Herdr TUI behaviour is unchanged: `python3 -m unittest discover -s tests` passes with the same tests green; `shellcheck -S warning -x install.sh setup.sh update.sh scripts/*.sh` clean.
- Nothing shipped by Herdr is edited: our files are `mods/wb-*`, `layouts/workbench.json`, `themes/wb-*.json`, `AGENTS.local.md`, and three merged entries in `keys.json`.
- Only `ctrl-a` is bound at the app level (`global` and `terminal` sections); every other key lives inside the prefix popup.
- The app's home is `${HERDR_APP_HOME:-$HOME/.config/herdr-app}` everywhere (tests point it at a scratch folder).
- `hosts` in `actions.tsv` and `help.tsv` is a comma-separated list; `all`, `tmux`, `herdr`, `herdr-app` are the words. `herdr` means the TUI only.
- A seventh `actions.tsv` column `where` is `target` or empty; tmux and TUI renderers ignore it.
- Commit messages end with `Co-Authored-By: Claude Fable 5.1 <noreply@anthropic.com>`.

## Review Focus

1. The focused terminal is on a machine without the checkout and the row is `target`: the mod must toast "workbench is not installed on dune: ssh dune 'curl -sL …/install.sh | bash -s -- --server'" and open nothing. Test in Task 6 (mod check only; the message text is in `bindings.js` from Task 5).
2. `keys.json` already personalised (other entries, Herdr's defaults edited): the merge keeps every existing entry and only adds the three C-a entries; a second run changes nothing. Test in Task 5.
3. A `target` row with the focused space on this computer runs locally with no `--on`. Test in Task 5 (`bindings.js` carries `where`, the mod decides) and Task 6 (mod check).
4. The agents picker lists a terminal that closed between `herdr-app ls` and the keypress: `hc read` fails and the picker must say it is gone, not show an empty preview or exit silently. Test in Task 4.
5. A popup script that fails at once (missing tool) must leave its reason on screen: `popup.sh`'s "Press any key" path under the app. Test in Task 3.

---

### Task 1: The `herdr-app` backend, host lists and the `where` column

**Files:**
- Modify: `scripts/lib.sh:35-39` (`wb_backend`), `scripts/lib.sh:229-233` (`wb_host_match`)
- Modify: `scripts/help.py:60-69` (`current_host`, `applies`)
- Modify: `scripts/actions.sh:181-188` (`bind`), `scripts/herdr-config.sh` (the row filter that skips `hosts == tmux`)
- Modify: `actions.tsv` (add `where` column header; `w agents` and `C-r reload-agents` become `herdr,herdr-app`; `git docker top info shell update review` get `where=target`)
- Modify: `help.tsv` (rows `Next / previous agent` and the other Herdr-only rows become `herdr,herdr-app` where they apply to the app too; `Restore sessions` stays `tmux`)
- Create: `tests/test_herdr_app.py` (fixture + first tests)

**Interfaces:**
- Produces: `wb_backend` prints `herdr-app` when `HC_TERMINAL_ID` is set and `TMUX` and `HERDR_ENV` are not. `wb_host_match <hosts>` is true when the list contains `all` or the backend. `help.current_host()` returns `'herdr-app'` under the same condition; `help.applies(row, host)` splits on commas. `HerdrAppFixture` in the new test module: env with `HC_TERMINAL_ID=t3`, `HERDR_APP_HOME=<scratch>/herdr-app`, `TMUX_*` dirs as `HerdrFixture`, no `TMUX`/`HERDR_ENV`; `fake_hc(body)` and `fake_app(body)` write logging stubs named `hc` and `herdr-app` on PATH; `calls()` returns the lines logged as `hc …` / `herdr-app …`.

- [ ] **Step 1: Write the failing tests** in `tests/test_herdr_app.py`:

```python
class BackendTests(HerdrAppFixture):
    def test_backend_is_herdr_app_inside_an_hc_terminal(self):
        out = self.bash('source scripts/lib.sh; wb_backend; wb_host_match herdr-app && echo yes; wb_host_match herdr && echo no; wb_host_match "herdr,herdr-app" && echo both')
        self.assertEqual(out.split(), ['herdr-app', 'yes', 'both'])
    def test_help_renders_the_app_host(self):
        text = help_layout.render(120, host='herdr-app')
        self.assertIn('Agents: state, jump, read, prompt', text)       # herdr,herdr-app
        self.assertNotIn('Restore sessions', text)                      # tmux only
        self.assertIn('HERDR APP SHORTCUTS', text)
    def test_actions_list_under_the_app_includes_shared_and_app_rows(self):
        out = self.run_script('scripts/actions.sh', 'list').stdout
        self.assertIn('\tC-a w', out); self.assertIn('\tC-a g', out)
```
and in `tests/test_herdr.py::RenderTests` add `test_rows_for_both_herdr_hosts_are_still_rendered_for_the_tui` asserting `run agents"` is in the rendered TUI config, and in `tests/test_workflows.py` a check that `actions.sh bind` (with the fake tmux) binds no `w` and no `C-r`.

- [ ] **Step 2: Run them to see them fail**: `python3 -m unittest tests.test_herdr_app -v` → FAIL (`herdr-app` not printed; `HERDR APP SHORTCUTS` missing).
- [ ] **Step 3: Implement.** `wb_backend`: third branch on `HC_TERMINAL_ID`. `wb_host_match`: `case ",$hosts," in *,all,*|*,"$backend",*) return 0;; esac`. `help.py`: `current_host()` returns `'herdr-app'` on `HC_TERMINAL_ID`; `applies` → `host in [h.strip() for h in row.get('hosts','all').split(',')] or 'all' in …`; the title line for the host comes from a dict `{'tmux': 'TMUX', 'herdr': 'HERDR', 'herdr-app': 'HERDR APP'}`. `actions.sh bind`: skip when the list has neither `all` nor `tmux`. `herdr-config.sh`: render a popup when the list has `all` or `herdr`. `actions.tsv`/`help.tsv` edits as listed. Every `read -r key id label tool hosts _` keeps working because the new column is last.
- [ ] **Step 4: Run the whole suite**: `python3 -m unittest discover -s tests` → all pass; `shellcheck -S warning -x scripts/lib.sh scripts/actions.sh scripts/herdr-config.sh` clean.
- [ ] **Step 5: Commit** `feat(herdr-app): third backend, host lists, where column`.

### Task 2: The target pane: `WB_TARGET_*` and `wb_target_read`

**Files:**
- Modify: `scripts/lib.sh` (new `wb_target_read`), `scripts/pick.sh:15-20` (`pane_text`), `scripts/actions.sh` (`history` branch)
- Test: `tests/test_herdr_app.py`

**Interfaces:**
- Consumes: Task 1's backend.
- Produces: `wb_target_read [lines]` (default 2000) prints the target pane's recent text: tmux `capture-pane -pJS -N -t ${TMUX_SOURCE_PANE:-$TMUX_PANE}`, TUI `herdr pane read $(herdr_active_pane) --source recent-unwrapped --lines N`, app `hc read "${WB_TARGET_TERMINAL:-$HC_TERMINAL_ID}" --lines N`. The mod sets `WB_TARGET_TERMINAL` (full address, `dune/t7`), `WB_TARGET_CWD`, `WB_TARGET_SPACE`, `WB_TARGET_TAB`, `WB_TARGET_MACHINE` (empty for this computer) in the popup's environment.

- [ ] **Step 1: Failing tests**: `test_pick_reads_the_target_terminal_through_hc_and_copies` (fake `hc` prints `https://a.example/x and /tmp/f.txt` for `read`, fake `fzf` picks line 1, assert `hc read dune/t7 --lines 2000` in calls and clipboard stub got the URL); `test_history_search_reads_through_hc` (calls contain `hc read t3 --lines 10000`).
- [ ] **Step 2: Run → FAIL** (`hc` never called).
- [ ] **Step 3: Implement** `wb_target_read` and use it in `pick.sh` and the `history` branch; the TUI and tmux branches move into the helper unchanged.
- [ ] **Step 4: Full suite green; shellcheck clean.**
- [ ] **Step 5: Commit** `feat(herdr-app): target pane reading through hc`.

### Task 3: App branches of the actions

**Files:**
- Modify: `scripts/actions.sh` (`editor`, `ssh`, `ssh-split`, `new-session`, `rename-session`, `rename-window`, `open`), `scripts/editor.sh:27-33` (`open_beside`), `scripts/popup.sh` (no change expected; test only), `scripts/reload-agents.sh` (app rows from `hc ls --json`), `scripts/agent-send.sh` (app: `hc send`), `scripts/review.sh` (uses agent-send; verify)
- Test: `tests/test_herdr_app.py`

**Interfaces:**
- Consumes: `WB_TARGET_*`, `wb_editor`.
- Produces: under the app, `actions.sh open <id>` behaves as `run` (the mod made the popup). `editor` → `herdr-app do pane.split --direction right --argv '["<editor>","."]'`; `ssh` → `herdr-app do space.new --machine <host>` when `<host>` is a name in `hc machine ls --json`, else `tab.new --name "ssh <host>" --argv '["ssh","<host>"]'`; `ssh-split` → `pane.split --direction right --argv '["ssh","<host>"]'`; `new-session` → `space.new --name <q> --folder "$PWD"`; `rename-session` → `space.rename --id "$WB_TARGET_SPACE" --name <q>`; `rename-window` → `tab.rename --id "$WB_TARGET_TAB" --name <q>`. `agent-send.sh` under the app: the agent terminal of the target's space from `herdr-app ls` (first terminal with non-null `status` in the space of `WB_TARGET_SPACE`, else the target itself), text via `hc send <address> "<text>"`. `reload-agents.sh` under the app: idle Claude terminals = `hc ls --json` terminals with `agent == "claude-code"` and `status == "idle"`.

- [ ] **Step 1: Failing tests** (fake `herdr-app` logs and prints `{}`; fake `hc` answers `machine ls --json` with `{"machines":[{"name":"dune"}]}`):
  - `test_editor_splits_beside_the_target_pane_in_the_app`: calls contain `herdr-app do pane.split --direction right --argv ["hx","."]` (fake `hx` on PATH, no `editor` option).
  - `test_ssh_to_a_known_machine_opens_a_space_there_and_otherwise_a_tab`: input `dune\n` → `space.new --machine dune`; input `other.example\n` → `tab.new … ["ssh","other.example"]`.
  - `test_session_and_window_prompts_use_app_commands`: `space.new --name work --folder`, `space.rename --id sp1 --name x`, `tab.rename --id tb1 --name y` with `WB_TARGET_SPACE=sp1 WB_TARGET_TAB=tb1`.
  - `test_agent_send_types_into_the_agent_of_the_target_space`: fake `herdr-app ls` JSON with one space holding `t3` (status null) and `t4` (status "working"); `agent-send.sh "hello"` → `hc send t4 hello`.
  - `test_reload_agents_targets_idle_claude_terminals_from_hc_ls`: `hc ls --json` with `t5` claude idle and `t6` claude working → `hc send t5 /reload-plugins` only.
  - `test_a_missing_tool_keeps_the_popup_open_with_the_reason` (Review Focus 5): `actions.sh run docker` with no `lazydocker` on PATH → stdout contains `Missing dependency for docker` and `Press any key`.
- [ ] **Step 2: Run → FAIL.**
- [ ] **Step 3: Implement** the branches with `case "$backend" in herdr-app) … ;; herdr) … ;; esac`; JSON argv built with `python3 -c 'import json,sys; print(json.dumps(sys.argv[1:]))'`.
- [ ] **Step 4: Full suite green; shellcheck clean.**
- [ ] **Step 5: Commit** `feat(herdr-app): editor, ssh, sessions and agent send through herdr-app do and hc`.

### Task 4: The agents picker and C-a C-b under the app

**Files:**
- Modify: `scripts/agents.sh` (`rows`, `preview`, `read_pane`, `focus`, `send_prompt`, `last_agent`)
- Test: `tests/test_herdr_app.py`

**Interfaces:**
- Produces: `herdr_app_rows()` prints the same eight tab-separated columns as `herdr_rows` with host `herdr-app` and the terminal address as the pane column; rows come from `herdr-app ls` (spaces in order, then tabs, then terminals with a non-null `status` or `app`), `sub_agents` listed under their parent indented with `  ↳`; state from `status`; `where` = `space.name/tab.name` (machine-prefixed as `dune:name/1` for remote spaces); cwd from `hc ls --json` by address. `preview herdr-app <t>` = `context_trend <t>` then `hc read <t> --lines 60`; `read_pane` = `hc read <t> --lines 400 | less -KR`; `focus` = `herdr-app do agent.focus --terminal <t>`; `send_prompt` = `hc send <t> "<text>"`; `last_agent` verifies the address against `hc ls --json`.

- [ ] **Step 1: Failing tests**:
  - `test_agents_picker_lists_app_terminals_in_sidebar_order_and_focuses_the_pick`: fake `herdr-app ls` with two spaces (local `workbench` with `t3` working app `claude-code`; `dune:api` with `dune/t2` blocked) and a plain shell `t1`; `agents.sh --list` has exactly two rows, `t3` first; fake `fzf` picks the second → calls contain `herdr-app do agent.focus --terminal dune/t2` and `last-agent` file reads `herdr-app\tdune/t2`.
  - `test_agent_preview_reads_the_terminal_and_shows_the_trend`: journal lines for `t3` with sizes → `agents.sh --preview herdr-app t3` starts with `Context ` and calls contain `hc read t3 --lines 60`.
  - `test_a_terminal_that_closed_is_reported_not_blank` (Review Focus 4): fake `hc read` exits 3 with `{"error":{"kind":"not_found"}}` on stderr → preview output contains `t3 is no longer running`.
  - `test_last_agent_goes_back_through_the_app`: `last-agent` = `herdr-app\tt3`, `hc ls --json` lists `t3` → `agent.focus --terminal t3`; without `t3` → output `no longer running`.
- [ ] **Step 2: Run → FAIL.**
- [ ] **Step 3: Implement** in `agents.sh`; the Python for rows reads `herdr-app ls` JSON from stdin and `hc ls --json` from a second chunk, as `herdr_rows` does with two commands.
- [ ] **Step 4: Full suite green; shellcheck clean.**
- [ ] **Step 5: Commit** `feat(herdr-app): agents picker and last-agent over herdr-app ls and hc`.

### Task 5: The renderer: `scripts/herdr-app-config.sh`, `herdr-app/keys.tsv`, `keys.json` merge, layout, notes

**Files:**
- Create: `scripts/herdr-app-config.sh`, `herdr-app/keys.tsv`, `herdr-app/AGENTS.local.md`, `herdr-app/layout-preview.svg`
- Test: `tests/test_herdr_app.py`

**Interfaces:**
- Consumes: `actions.tsv` columns (key id label tool hosts size where), `wb_host_match` semantics, `row_available` from `actions.sh` (reuse via `actions.sh list`, which prints `[ready]` or `[missing …]`).
- Produces:
  - `herdr-app/keys.tsv` columns `key label command args repeat`: `c tab.new`, `x pane.close`, `| pane.split {"direction":"right"}`, `- pane.split {"direction":"down"}`, `p tab.prev`, `] tab.next`, `1`–`9` `tab.select {"index":N}`, `z pane.zoom`, `h j k l`/arrows `pane.go` (repeat), `H J K L pane.resize` (repeat), `{ } pane.swap` (repeat), `< > tab.move {"by":-1|1}`, `, tab.rename`, `. space.rename`, `N space.new`, `S mod.open {"name":"picker"}`, `W mod.open {"name":"picker"}`, `Q space.close`, `BSpace space.prev`, `b layout.toggle {"id":"sidebar"}`, `C-n agent.next`, `C-p agent.prev`, `Tab pane.go {"direction":"right"}`, `[ terminal.scroll {"pages":-1}`, `: app.palette`, `F1 app.help`, `q window.minimize`, `C-g overlay {"mod":"worktree","props":{"action":"new"}}`, `r wb.reload`.
  - `herdr-app-config.sh --print-bindings` writes to stdout `export default {…}` JS: `{scripts: "<abs scripts dir>", remoteScripts: "~/.config/tmux/scripts", popupSize: "<@popup_size or 85%>", rows: [{key, id, label, kind: "popup"|"app"|"reload", where: "local"|"target", size: "WxH"|"", missing: "<tools>"|"", command, args, repeat}]}`, one row per `actions.tsv` row whose hosts include `all` or `herdr-app`, then every `keys.tsv` row; `help` rows for `?` come from the same list. Key names are tmux spellings (`C-v`, `Space`, `BSpace`, `F1`).
  - `herdr-app-config.sh` (no flag): `mkdir -p $HERDR_APP_HOME/mods`; copy `herdr-app/mods/wb-*` there (rsync-free: `rm -rf` the `wb-*` targets then `cp -R`); write `mods/wb-prefix/bindings.js`; merge `keys.json` (Python: load or `{}`, set `global["ctrl-a"]="mod.open:wb-prefix"`, `terminal["ctrl-a"]="mod.open:wb-prefix"`, `"mod:wb-prefix"["ctrl-a"]="wb-prefix.send-prefix"`, write only if changed); write `layouts/workbench.json` when absent (copy of the shipped `layouts/main.json` with `"title": "Workbench"` and `"preview": "layouts/workbench.svg"`, the svg copied beside it; `cloned_from: {name:"main"}`); write `AGENTS.local.md` from `herdr-app/AGENTS.local.md` only if absent; run `herdr-app check` on each copied mod when `herdr-app` is on PATH (failures abort with the message); on first install (layout just written) `herdr-app do layout.switch --name workbench`. `--check`: render and validate only, write nothing.

- [ ] **Step 1: Failing tests**:
  - `test_bindings_cover_every_app_row_and_the_native_keys`: `--print-bindings` output parsed after stripping `export default`; rows include `{"key":"g","id":"git","kind":"popup","where":"target"}`, `{"key":"w","id":"agents","kind":"popup","where":"local"}`, `{"key":"c","kind":"app","command":"tab.new"}`, `{"key":"1","command":"tab.select","args":{"index":1}}`; no row with id `reload-agents` is `missing` when a fake `python3`… (skip: just assert `missing` is `""` for `shell`).
  - `test_keys_json_merge_keeps_personal_entries_and_is_idempotent` (Review Focus 2): pre-write `keys.json` with `{"global":{"cmd-t":"tab.new","ctrl-a":"something"},"mod:editor":{"ctrl-s":"editor.save"}}`; run; assert `cmd-t` and `mod:editor` kept, `ctrl-a` now `mod.open:wb-prefix`; mtime unchanged after a second run.
  - `test_install_copies_mods_writes_layout_once_and_notes_once`: after run, `mods/wb-prefix/main.js` and `bindings.js` exist; `layouts/workbench.json` has `"title": "Workbench"`; editing `AGENTS.local.md` and `layouts/workbench.json` then rerunning keeps the edits; calls contain `herdr-app check …/mods/wb-prefix` and `herdr-app do layout.switch --name workbench` exactly once across both runs.
  - `test_a_failing_mod_check_aborts_the_install`: fake `herdr-app check` exits 1 with `SyntaxError` → script exits 1, message on stderr, `keys.json` untouched.
- [ ] **Step 2: Run → FAIL** (no script).
- [ ] **Step 3: Implement** the script (Bash orchestrating one Python heredoc for the JSON work, as `herdr-config.sh` does) and the two data files. The shipped `layouts/main.json` is read from `$HERDR_APP_HOME/layouts/main.json`; when absent (tests) a minimal `{"id":"root","type":"row","children":[]}` is used.
- [ ] **Step 4: Full suite green; shellcheck clean.**
- [ ] **Step 5: Commit** `feat(herdr-app): renderer for bindings, keys.json, layout and notes`.

### Task 6: The prefix mod: `herdr-app/mods/wb-prefix`

**Files:**
- Create: `herdr-app/mods/wb-prefix/main.js`, `herdr-app/mods/wb-prefix/mod.json`
- Test: `tests/test_herdr_app.py` (`herdr-app check` when installed, else skipped) and a live check by hand

**Interfaces:**
- Consumes: `./bindings.js` (Task 5), `WB_TARGET_*` contract (Task 2).
- Produces: `mod.json`: `{"place":"none","title":"Workbench prefix","overlay":{"kind":"popup","at":"top","offset":64,"width":560,"height":440},"palette":[…one entry per popup row: {"title":"<label>","command":"wb-prefix.<id>","group":"Workbench","words":"<key>"}…]}` (the palette list is written by Task 5's renderer into `mod.json` next to `bindings.js`; keep a static `mod.json` in the repo without `palette`). `main.js`: the gallery Ctrl-B mod's structure with: `BINDINGS` from `bindings.js`; `send-prefix` → `run("terminal.send_key", {keys: "ctrl-a"})`; `wb-prefix.<id>` commands from the palette open that row; kinds: `app` → `run(command, args)` or `openOverlay(args)` when `command === "overlay"`; `reload` → `exec("bash", [scripts + "/herdr-app-config.sh"])` then `notify({title: "Workbench reloaded"})`; `popup` → see below. `?` toggles the full list; repeatable rows keep a 500 ms window.
  - Popup: `f = focused()`; machine = the focused space's `machine` (null here); if `where === "target"` and machine: check once per machine and cache in `localStorage` for 10 minutes `exec("sh", ["-c", "test -x ~/.config/tmux/scripts/actions.sh"], {on: machine})`; failure → `notify({title: "Workbench is not installed on " + machine, body: "ssh " + machine + " 'curl -sL https://raw.githubusercontent.com/irlm/workbench/main/install.sh | bash -s -- --server'", level: "warning"})` and return. Else `hc(["run","--bg","--json","--rm","--no-notify","--no-parent",...(on ? ["--on", machine] : []),"--cwd", f.cwd,"--","env", `WB_TARGET_TERMINAL=${f.terminal}`, `WB_TARGET_CWD=${f.cwd}`, `WB_TARGET_SPACE=${f.space}`, `WB_TARGET_TAB=${f.tab}`, `WB_TARGET_MACHINE=${machine ?? ""}`, "bash", `${dir}/actions.sh`, "run", id])` where `dir` is `scripts` locally and `remoteScripts` on a machine; parse `address` from stdout; if `missing` is non-empty the script shows its own message (no special path). Size: `size` `WxH` in cells → px with `cellW = (settings().font_size ?? 14) * 0.62`, `cellH = (settings().font_size ?? 14) * 1.3`; otherwise `popupSize` percent of `window().size`; then `openOverlay({kind: "dialog", modal: false, width, height, layout: {type: "block", content: {terminal: address}}})` and `run("pane.focus", {terminal: address})`.
- [ ] **Step 1: Write the check test**: `test_the_prefix_mod_passes_herdr_app_check` runs `herdr-app check <repo>/herdr-app/mods/wb-prefix` with a rendered `bindings.js` beside it (render into a temp copy), skipped when `herdr-app` is not on PATH. Run → FAIL (no mod).
- [ ] **Step 2: Implement** `main.js` and `mod.json`.
- [ ] **Step 3: Check passes**; then live: run `bash scripts/herdr-app-config.sh`, in the app press C-a g (lazygit opens in a dialog and closes on q), C-a w (picker), C-a c (new tab), C-a C-a (a literal Ctrl-A reaches the shell), C-a ? (list). Fix until all five work; note anything the app rejected in the commit message.
- [ ] **Step 4: Commit** `feat(herdr-app): the C-a prefix mod`.

### Task 7: Themes for the app

**Files:**
- Modify: `scripts/appearance.py` (new `herdr_app_theme(identifier, theme) -> dict`, `apply_herdr_app(directory, root)`, called from `select_theme`), `scripts/themes.sh` (no change expected)
- Test: `tests/test_appearance.py`, `tests/test_herdr_app.py`

**Interfaces:**
- Produces: `herdr_app_theme` returns `{"background","foreground","selection","cursor","ansi":[16],"colors":{"surface","chrome","popover","raised","hover","border","input","muted","dim","accent","accent_foreground","working","blocked","done","idle","unknown"}}` from the palette: ansi 0 = selection, 1 red, 2 green, 3 yellow, 4 blue, 5 magenta, 6 cyan, 7 foreground, 8 muted, 9–15 = 1–7; `working` yellow, `blocked` red, `done` green, `idle` muted, `unknown` muted, `accent` accent, `accent_foreground` background, `surface`/`chrome`/`popover` background, `raised`/`hover`/`border`/`input` selection, `muted` muted, `dim` muted. `apply_herdr_app` writes `$HERDR_APP_HOME/themes/wb-<id>.json` for every palette (atomic write) and, when `herdr-app` is on PATH, runs `herdr-app do app.theme --name wb-<identifier>` ignoring a non-zero exit (no window open).
- [ ] **Step 1: Failing tests**: `test_every_palette_renders_an_app_theme_with_sixteen_ansi_colours` (all ids, `len(ansi)==16`, `colors.blocked == palette red`); `test_applying_a_theme_under_the_app_selects_it_in_the_window` (fixture: `themes.sh apply nord` → file `themes/wb-nord.json` exists, calls contain `herdr-app do app.theme --name wb-nord`).
- [ ] **Step 2: Run → FAIL.**  **Step 3: Implement.**  **Step 4: Suite green.**
- [ ] **Step 5: Commit** `feat(herdr-app): palettes as app themes, C-a C-t applies in the window`.

### Task 8: Install, update, doctor

**Files:**
- Modify: `install.sh` (`--herdr-app` / `--no-herdr-app` flags, default on when `herdr-app` is on PATH or the machine is a macOS/Linux desktop install), `scripts/install-lib.sh` (new `install_herdr_app_workbench <assets> <want>`), `update.sh` (step `── Herdr app ──`), `scripts/doctor.sh`
- Test: `tests/test_herdr_app.py`, `tests/test_install_modes.py`

**Interfaces:**
- Produces: `install_herdr_app_workbench`: when `herdr-app` missing and want=1, `curl -fsSL https://releases.herdr.dev/app/install.sh | sh`; then `bash "$assets/scripts/herdr-app-config.sh"`. `update.sh`: when `herdr-app` is on PATH and `$HERDR_APP_HOME/mods/wb-prefix` exists, `run_logged herdr-app-config bash …/herdr-app-config.sh`; in full mode also `run_logged hc-update hc update` unless `HC_TERMINAL_ID` is set (then a `skip` note). `doctor.sh`: lines `herdr-app <ver> · hc <ver>`, `fail` when `keys.json` lacks `mod.open:wb-prefix` or any `mods/wb-*` fails `herdr-app check`, `warn` listing machines from `hc machine ls --json` without `~/.config/tmux/scripts/actions.sh` (checked with `hc exec --on`, 5 s timeout each, skipped when `hc` is absent).
- [ ] **Step 1: Failing tests**: `test_update_refreshes_the_app_files_when_configured` (fixture with `mods/wb-prefix` present, fake `herdr-app`, run `update.sh --quick` with the repo as `TMUX_DIR` → log shows `herdr-app-config`); `test_doctor_reports_missing_prefix_binding` (empty `keys.json` → doctor output contains `wb-prefix` and exits non-zero); `test_install_configures_the_app_when_present` in `test_install_modes.py` following its existing pattern.
- [ ] **Step 2: Run → FAIL.**  **Step 3: Implement.**  **Step 4: Suite green; shellcheck clean.**
- [ ] **Step 5: Commit** `feat(herdr-app): install, dotup and doctor cover the app`.

### Task 9: Documentation and changelog

**Files:**
- Create: `docs/herdr-app.md` (what differs from the TUI; the key table from `keys.tsv` and `actions.tsv`; where popups run; `AGENTS.local.md`; the audit's keep/port/new lists)
- Modify: `docs/herdr.md` (first line: this is Herdr TUI; link to herdr-app.md), `README.md` (one paragraph and the install flag), `docs/features.md` (host list), `docs/customization.md` (`where`, host lists, `HERDR_APP_HOME`), `docs/installation.md` (`--herdr-app`), `CHANGELOG.md`
- [ ] **Step 1: Write the docs.**  **Step 2: `python3 scripts/help.py --width 100 --plain > cheatsheet.txt` regenerated if the help changed.**  **Step 3: Commit** `docs(herdr-app): the app as a host`.

### Task 10: Deploy to this machine

- [ ] **Step 1:** `git -C ~/.config/tmux pull --ff-only /Users/irlm/Projects/GitHub/workbench main`.
- [ ] **Step 2:** `bash ~/.config/tmux/scripts/herdr-app-config.sh`; `tmux source-file ~/.config/tmux/tmux.conf`; `bash ~/.config/tmux/scripts/herdr-config.sh`.
- [ ] **Step 3:** Verify: `herdr-app status` shows layout `workbench` and no errors; `python3 -m unittest discover -s tests` green from the clone; tmux `C-a w` still the window tree (`tmux list-keys | grep 'bind-key -T prefix w '`).
- [ ] **Step 4:** Push `main`.
