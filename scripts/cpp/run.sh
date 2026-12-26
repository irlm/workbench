#!/usr/bin/env bash
# C-a R: pick an executable of the project, build it and run it in the work
# pane. The last one picked is first in the list.
#   run.sh [dir]            run
#   run.sh --pick [dir]     print the chosen target (debug.sh uses it)
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/cpp/lib.sh
source "$SCRIPT_DIR/lib.sh"
pick_only=0; [ "${1:-}" != --pick ] || { pick_only=1; shift; }
root=$(cpp_need_root "${1:-$PWD}") || { pause_close; exit 1; }
state=$(cpp_state "$root") || exit 1
build=$(cpp_build_dir "$root")
command -v fzf >/dev/null 2>&1 || { "$SCRIPT_DIR/../popup.sh" fzf; exit $?; }
targets=$(python3 "$SCRIPT_DIR/targets.py" "$build" 2>/dev/null); rc=$?
if [ "$rc" -ne 0 ] || [ ! -f "$build/CMakeCache.txt" ]; then
    # Not configured yet (or configured without the query): configure here, where the output is seen.
    bash "$SCRIPT_DIR/work.sh" "$root" configure || { pause_close; exit 1; }
    targets=$(python3 "$SCRIPT_DIR/targets.py" "$build" 2>/dev/null)
fi
[ -n "$targets" ] || { printf 'This project builds no executable (%s).\n' "$build"; pause_close; exit 1; }
last=$(cat "$state/target" 2>/dev/null || true)
target=$(printf '%s\n' "$targets" | awk -F '\t' -v last="$last" -v root="$root/" '
    { path = $2; if (index(path, root) == 1) path = substr(path, length(root) + 1); row = $1 "\t" sprintf("%-28s %s", $1, path) }
    $1 == last { first = row; next } { rest = rest row "\n" }
    END { if (first != "") print first; printf "%s", rest }' |
    fzf --delimiter=$'\t' --with-nth=2.. --no-sort --select-1 --prompt='Target > ' --header='Enter: build and start it · Esc: quit') || exit 0
target=${target%%$'\t'*}
[ -n "$target" ] || exit 0
printf '%s\n' "$target" > "$state/target"
if [ "$pick_only" = 1 ]; then printf '%s\n' "$target"; exit 0; fi
cpp_run_in_pane "$root" "$(cpp_quote bash "$SCRIPT_DIR/work.sh" "$root" run "$target")"
