// The workbench prefix for the Herdr app: C-a, then one key, as on tmux and
// Herdr TUI. The keys come from bindings.js, rendered by
// scripts/herdr-app-config.sh from actions.tsv (script actions, run in a
// floating terminal over the layout) and herdr-app/keys.tsv (app commands).
// A second C-a sends a literal Ctrl-A to the program; ? lists every key and
// a second ? opens the full reference; Esc cancels. Repeatable keys (focus, resize, swap, spaces) keep a short
// window in which the next key needs no prefix, as tmux's bind -r does.
import { View, div } from "gpui-kit";
import { v_flex, h_flex } from "gpui-base";
import { closeOverlay, exec, focused, hc, nextCommand, notify, openOverlay, props, run, settings, spaces, theme } from "herdr";
import BINDINGS from "./bindings.js";

const REPEAT_MS = 500;
const CHECK_TTL_MS = 10 * 60 * 1000;
// Names GPUI reports for keys that actions.tsv spells the tmux way.
const NAMED = { space: "Space", backspace: "BSpace", tab: "Tab", f1: "F1", left: "Left", right: "Right", up: "Up", down: "Down", enter: "Enter" };

// The tmux spelling of a key event: C-x for control chords, the typed
// character otherwise (so ? and { and uppercase letters match as typed),
// else the named key.
function spell(e) {
  const m = e.modifiers;
  if (m.platform || m.alt) return null;
  if (m.control) return e.key.length === 1 ? `C-${e.key.toLowerCase()}` : null;
  if (NAMED[e.key]) return NAMED[e.key];
  if (e.key_char && e.key_char.length === 1 && e.key_char !== " ") return e.key_char;
  if (e.key.length === 1) return m.shift ? e.key.toUpperCase() : e.key;
  return null;
}

// Cells to px, from the terminal font the window draws with (the layout's size, else 14 px).
function cellSize() {
  const font = Number(settings().font_size) || 14;
  return { w: font * 0.62, h: font * 1.3 };
}

// A popup's size: the row's own WIDTHxHEIGHT in cells, else popup_size as a
// share of the window (an overlay width or height up to 1 is a share).
function popupSize(row) {
  const own = /^(\d+)x(\d+)$/.exec(row.size || "");
  if (own) {
    const cell = cellSize();
    return { width: Math.round(Number(own[1]) * cell.w) + 24, height: Math.round(Number(own[2]) * cell.h) + 24 };
  }
  const share = Math.min(1, Math.max(0.2, Number((BINDINGS.popupSize || "85%").replace("%", "")) / 100 || 0.85));
  return { width: share, height: share };
}

// A remote id as that machine knows it: dune/t7 is t7 there.
function bare(id) {
  return id ? id.slice(id.indexOf("/") + 1) : "";
}

export default class WbPrefix extends View {
  init(_props, cx) {
    this.handle = cx.focus_handle();
    this.handle.focus();
    this.repeat = false;
    this.generation = 0;
    this.all = false;
    this.note = "";
    cx.spawn(async (cx) => {
      for (;;) {
        const command = await nextCommand();
        if (command === "send-prefix") this.sendPrefix(cx);
      }
    });
  }

  dismiss() {
    closeOverlay(props().overlay);
  }

  sendPrefix() {
    const terminal = focused()?.terminal;
    if (terminal) run("terminal.send_key", { keys: "ctrl-a", terminal });
    this.dismiss();
  }

  // The machine of the focused space: null for this computer.
  machineOf(f) {
    const space = spaces().find((s) => s.id === f?.space);
    return space?.machine ?? null;
  }

  // That machine's scripts directory when the checkout is there, else "".
  // hc exec runs argv with no shell, so the home is asked for ($HOME, not ~)
  // and the answer is kept for ten minutes per machine.
  async scriptsOn(machine) {
    const key = `wb-prefix.installed.${machine}`;
    const cached = JSON.parse(localStorage.getItem(key) || "null");
    if (cached && cached.home !== undefined && Date.now() - cached.at < CHECK_TTL_MS) return cached.home && `${cached.home}/${BINDINGS.remoteScripts}`;
    const probe = await exec("sh", ["-c", `test -x "$HOME/${BINDINGS.remoteScripts}/actions.sh" && printf %s "$HOME"`], { on: machine, timeout: 8000 })
      .catch(() => ({ code: 1, stdout: "" }));
    const home = probe.code === 0 ? (probe.stdout || "").trim() : "";
    localStorage.setItem(key, JSON.stringify({ at: Date.now(), home }));
    return home && `${home}/${BINDINGS.remoteScripts}`;
  }

  // A script action: a throwaway herdr-core terminal running actions.sh,
  // shown in a dialog over the layout that closes when the script ends.
  popup(row, cx) {
    const f = focused();
    const machine = this.machineOf(f);
    const onTarget = row.where === "target" && machine;
    this.dismiss();
    cx.spawn(async () => {
      let dir = BINDINGS.scripts;
      if (onTarget) {
        dir = await this.scriptsOn(machine);
        if (!dir) {
          notify({ title: `Workbench is not installed on ${machine}`, level: "warning",
                   body: `ssh ${machine} 'curl -sL https://raw.githubusercontent.com/irlm/workbench/main/install.sh | bash -s -- --server'` });
          return;
        }
      }
      // The scripts run where the terminal is: ids there have no machine prefix.
      const id = (value) => (onTarget ? bare(value) : value ?? "");
      const env = [`WB_TARGET_TERMINAL=${id(f?.terminal)}`, `WB_TARGET_CWD=${f?.cwd ?? ""}`, `WB_TARGET_SPACE=${id(f?.space)}`,
                   `WB_TARGET_TAB=${id(f?.tab)}`, `WB_TARGET_MACHINE=${machine ?? ""}`];
      const args = ["run", "--bg", "--json", "--rm", "--no-notify", "--no-parent", ...(onTarget ? ["--on", machine] : [])];
      if (f?.cwd && (onTarget || !machine)) args.push("--cwd", f.cwd);
      args.push("--", "env", ...env, "bash", `${dir}/actions.sh`, "run", row.id);
      const started = await hc(args);
      let address = null;
      try { address = JSON.parse(started.stdout).address; } catch (_e) { address = null; }
      if (started.code !== 0 || !address) {
        notify({ title: `Could not start ${row.label}`, body: started.stderr || started.stdout, level: "error" });
        return;
      }
      const size = popupSize(row);
      openOverlay({ kind: "dialog", width: size.width, height: size.height, layout: { type: "block", id: `wb-popup-${address}`, content: { terminal: address } } });
      run("pane.focus", { terminal: address });
    });
  }

  reload(cx) {
    this.dismiss();
    cx.spawn(async () => {
      const result = await exec("bash", [`${BINDINGS.scripts}/herdr-app-config.sh`], { timeout: 120000 });
      notify(result.code === 0 ? { title: "Workbench reloaded", body: result.stdout.trim(), level: "success" }
                               : { title: "Workbench reload failed", body: result.stderr || result.stdout, level: "error" });
    });
  }

  app(row) {
    if (row.command === "overlay") {
      const f = focused();
      openOverlay({ mod: row.args.mod, kind: "dialog", props: { ...(row.args.props || {}), space: f?.space } });
    } else {
      run(row.command, row.args || {});
    }
  }

  key(e, cx) {
    cx.stop_propagation();
    if (e.key === "escape") return this.dismiss();
    if (e.modifiers.control && e.key === "a") return this.sendPrefix();
    const pressed = spell(e);
    if (pressed === "?" && !this.all) {   // ? lists every key; ? again is the help row: the full reference
      this.all = true;
      this.repeat = false;
      this.generation++;
      cx.notify();
      return;
    }
    const row = pressed && BINDINGS.rows.find((r) => r.key === pressed);
    if (!row) return this.dismiss();
    if (row.kind === "popup") return this.popup(row, cx);
    if (row.kind === "reload") return this.reload(cx);
    this.app(row);
    if (!row.repeat) return this.dismiss();
    this.repeat = true;
    const generation = ++this.generation;
    cx.timer.after(REPEAT_MS, () => { if (this.generation === generation) this.dismiss(); });
    cx.notify();
  }

  render() {
    const t = theme();
    const rows = this.all ? BINDINGS.rows : BINDINGS.rows.filter((r) => r.kind === "popup" && !r.missing);
    const heading = this.repeat ? `Repeat · ${REPEAT_MS} ms` : "C-a · waiting for a key";
    return v_flex().id("wb-prefix").track_focus(this.handle).on_key_down((e, cx) => this.key(e, cx))
      .p(14).gap(8).bg(t.popover).text_color(t.foreground).text_size(12)
      .child(h_flex().justify_between().child(div().font_semibold().child(heading))
        .child(div().text_color(t.muted).child(this.all ? "Esc cancel · C-a send Ctrl-A · ? the full reference" : "Esc cancel · C-a send Ctrl-A · ? every key")))
      .child(v_flex().h(340).min_h(0).overflow_y_scrollbar().children(rows.map((r) =>
        h_flex().h(20).flex_none().items_center().gap(12)
          .child(div().w(52).text_color(t.accent).child(r.key))
          .child(div().flex_1().truncate().child(r.label))
          .child(div().text_color(t.dim).child(r.missing ? `needs ${r.missing}` : r.where === "target" ? "on its machine" : r.repeat ? "repeat" : "")))))
      .child(div().text_color(t.muted).child(this.all ? "Every key, scripts and app commands alike" : "Workbench actions · ? shows the tab, pane and space keys too"));
  }
}
