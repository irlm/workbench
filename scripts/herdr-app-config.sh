#!/usr/bin/env bash
# Render this repo's files for the Herdr desktop app (herdr-app) and install
# them in its home, ${HERDR_APP_HOME:-~/.config/herdr-app}:
#
#   herdr-app-config.sh                   render, validate, install, switch the layout on first install
#   herdr-app-config.sh --print-bindings  the prefix mod's bindings.js on stdout
#   herdr-app-config.sh --check           render and validate only; write nothing
#
# What goes where: herdr-app/mods/wb-* are copied to mods/; the prefix mod
# gets bindings.js rendered from actions.tsv (rows whose hosts include all
# or herdr-app) and herdr-app/keys.tsv (app commands under the prefix);
# keys.json gets three ctrl-a entries merged in, the rest of the file kept;
# layouts/workbench.json is written once, a clone of the app's main layout;
# AGENTS.local.md is written once. The app reloads mods and keys as the
# files change; nothing restarts.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$SCRIPT_DIR/lib.sh"
REPO="$SCRIPT_DIR/.."
APP_HOME="${HERDR_APP_HOME:-$HOME/.config/herdr-app}"
mode=${1:-install}

# Tool availability per row, as the palette reports it, from the app's point of view.
availability() {
    HC_TERMINAL_ID="${HC_TERMINAL_ID:-render}" TMUX="" HERDR_ENV="" bash "$SCRIPT_DIR/actions.sh" list 2>/dev/null
}

render_bindings() {
    # The program comes from the heredoc on stdin, so the list travels in the environment.
    AVAILABILITY="$(availability)" POPUP_SIZE="$(tmux_option @popup_size 85%)" SCRIPTS="$SCRIPT_DIR" python3 - "$REPO/actions.tsv" "$REPO/herdr-app/keys.tsv" <<'PY'
import csv, json, os, sys
availability = {}
for line in os.environ.get("AVAILABILITY", "").splitlines():
    identifier, _, rest = line.partition("\t")
    state = rest.rsplit("[", 1)[-1].rstrip("]") if "[" in rest else "ready"
    availability[identifier] = "" if state == "ready" else state.replace("missing ", "", 1)
rows = []
with open(sys.argv[1], encoding="utf-8", newline="") as stream:
    for row in csv.DictReader(stream, delimiter="\t"):
        hosts = [h.strip() for h in (row.get("hosts") or "all").split(",")]
        if "all" not in hosts and "herdr-app" not in hosts:
            continue
        rows.append({"key": row["key"], "id": row["id"], "label": row["label"], "kind": "popup",
                     "where": "target" if (row.get("where") or "").strip() == "target" else "local",
                     "size": (row.get("size") or "").strip(), "missing": availability.get(row["id"], ""),
                     "command": "", "args": {}, "repeat": False})
with open(sys.argv[2], encoding="utf-8", newline="") as stream:
    for row in csv.DictReader(stream, delimiter="\t"):
        command = row["command"]
        kind = "reload" if command == "wb.reload" else "app"
        rows.append({"key": row["key"], "id": "", "label": row["label"], "kind": kind, "where": "local", "size": "",
                     "missing": "", "command": command, "args": json.loads(row["args"] or "{}"),
                     "repeat": (row.get("repeat") or "").strip() == "yes"})
size = os.environ.get("POPUP_SIZE") or "85%"
if not size.endswith("%") or not size[:-1].isdigit():
    size = "85%"
print("export default " + json.dumps({"scripts": os.environ["SCRIPTS"], "remoteScripts": ".config/tmux/scripts",
                                      "popupSize": size, "rows": rows}, ensure_ascii=False, indent=2) + ";")
PY
}

case "$mode" in
    --print-bindings) render_bindings; exit ;;
    --check) render_bindings >/dev/null || exit 1; echo 'bindings render'; exit 0 ;;
    install) ;;
    *) echo "usage: $0 [--print-bindings|--check]" >&2; exit 2 ;;
esac

# The app writes layouts/main.json on every start. Before its first start nothing
# is written here: a keys.json the app never saw counts as edited and would start
# it with our three shortcuts and none of its own.
if [ ! -f "$APP_HOME/layouts/main.json" ]; then
    echo "The Herdr app has not started yet ($APP_HOME has no layouts/main.json): open it once, then run bash $SCRIPT_DIR/herdr-app-config.sh (dotup does it)."
    exit 0
fi
mkdir -p "$APP_HOME/mods" "$APP_HOME/themes" || exit 1
# The mods, replaced whole (a removed file must not linger), then the generated bindings.
for mod in "$REPO"/herdr-app/mods/wb-*; do
    [ -d "$mod" ] || continue
    name=$(basename "$mod")
    rm -rf "${APP_HOME:?}/mods/$name" && cp -R "$mod" "$APP_HOME/mods/$name" || { echo "Could not copy $name into $APP_HOME/mods" >&2; exit 1; }
done
render_bindings > "$APP_HOME/mods/wb-prefix/bindings.js" || exit 1
# Validate before touching the keys: a broken mod must not take ctrl-a with it.
if command -v herdr-app >/dev/null 2>&1; then
    for mod in "$APP_HOME"/mods/wb-*; do
        if ! output=$(herdr-app check "$mod" 2>&1); then
            printf 'herdr-app check %s failed:\n%s\n' "$mod" "$output" >&2
            exit 1
        fi
    done
fi

# The palettes as app themes (files only: a theme picked in the app's own
# settings stays until the next C-a C-t; the first install selects ours below).
python3 "$SCRIPT_DIR/appearance.py" herdr-app >/dev/null 2>&1 || echo 'The app themes were not written (python3 scripts/appearance.py herdr-app).' >&2

# keys.json: three entries merged in; everything else, and the file itself, kept as it is.
python3 - "$APP_HOME/keys.json" <<'PY' || exit 1
import json, os, sys
path = sys.argv[1]
try:
    keys = json.load(open(path, encoding="utf-8"))
except OSError:
    keys = {}
except ValueError as error:
    sys.exit(f"{path} is not valid JSON ({error}): fix it, then rerun; nothing was changed.")
before = json.dumps(keys, sort_keys=True)
keys.setdefault("global", {})["ctrl-a"] = "mod.open:wb-prefix"
keys.setdefault("terminal", {})["ctrl-a"] = "mod.open:wb-prefix"
keys.setdefault("mod:wb-prefix", {})["ctrl-a"] = "wb-prefix.send-prefix"
if json.dumps(keys, sort_keys=True) != before:
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as stream:
        json.dump(keys, stream, indent=2)
        stream.write("\n")
    os.replace(tmp, path)
PY

# The layout, once: the app's main layout with our title and preview. A
# personal edit afterwards is never overwritten (herdr-app do layout.reset is the way back).
first_install=0
if [ ! -f "$APP_HOME/layouts/workbench.json" ]; then
    # The clone record needs the version it was cloned from, or the app refuses the file.
    app_version=$(herdr-app --version 2>/dev/null | sed -n 's/^herdr-app \([0-9][0-9.]*\).*/\1/p' | head -1)
    APP_VERSION="${app_version:-0.0.0}" python3 - "$APP_HOME/layouts/main.json" "$APP_HOME/layouts/workbench.json" <<'PY' || exit 1
import json, os, sys
try:
    layout = json.load(open(sys.argv[1], encoding="utf-8"))
except ValueError as error:
    sys.exit(f"{sys.argv[1]} is not valid JSON ({error}); the workbench layout is a clone of it.")
layout["title"] = "Workbench"
layout["preview"] = "layouts/workbench.svg"
layout["cloned_from"] = {"name": "main", "version": os.environ["APP_VERSION"]}
with open(sys.argv[2], "w", encoding="utf-8") as stream:
    json.dump(layout, stream, indent=2)
    stream.write("\n")
PY
    first_install=1
fi
cp "$REPO/herdr-app/layout-preview.svg" "$APP_HOME/layouts/workbench.svg" || exit 1
[ -f "$APP_HOME/AGENTS.local.md" ] || cp "$REPO/herdr-app/AGENTS.local.md" "$APP_HOME/AGENTS.local.md" || exit 1

if [ "$first_install" = 1 ] && command -v herdr-app >/dev/null 2>&1; then
    wb_app_do layout.switch --name workbench >/dev/null 2>&1 || echo 'The workbench layout is written; pick it in the app (Cmd-Shift-L) when a window is open.'
    # Our palette once; afterwards the app's own pick stands until C-a C-t.
    wb_app_do app.theme --name "wb-$(python3 "$SCRIPT_DIR/appearance.py" current 2>/dev/null || echo nord)" >/dev/null 2>&1 || true
fi
echo "Herdr app configured in $APP_HOME (C-a prefix, workbench layout)"
