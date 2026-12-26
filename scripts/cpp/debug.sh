#!/usr/bin/env bash
# C-a C-x: pick an executable, build it and start gdb on it in a pane beside
# the source pane, with gdb's source view and the Qt pretty-printers of the
# project's Qt. The pane is marked so the editor's breakpoint key finds it.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/cpp/lib.sh
source "$SCRIPT_DIR/lib.sh"
root=$(cpp_need_root "${1:-$PWD}") || { pause_close; exit 1; }
command -v gdb >/dev/null 2>&1 || { "$SCRIPT_DIR/../popup.sh" gdb; exit $?; }
state=$(cpp_state "$root") || exit 1
build=$(cpp_build_dir "$root")
target=$(bash "$SCRIPT_DIR/run.sh" --pick "$root") || exit $?
[ -n "$target" ] || exit 0
bash "$SCRIPT_DIR/work.sh" "$root" build "$target" || { pause_close; exit 1; }
binary=$(python3 "$SCRIPT_DIR/targets.py" "$build" | awk -F '\t' -v name="$target" '$1 == name {print $2; exit}')
[ -n "$binary" ] && [ -x "$binary" ] || { printf '%s has no executable in %s\n' "$target" "$build"; pause_close; exit 1; }
if ! grep -Eq '^CMAKE_BUILD_TYPE:[A-Z]+=(Debug|RelWithDebInfo)$' "$build/CMakeCache.txt" 2>/dev/null; then
    printf 'Note: this build type has no debug information; C-a C-p offers Debug.\n'; sleep 1.5
fi
command=(env)
while IFS= read -r pair; do command+=("$pair"); done < <(cpp_state_lines "$state/env")
command+=(gdb -q -tui -x "$SCRIPT_DIR/gdbinit" -ex "source $SCRIPT_DIR/qt_printers.py" --args "$binary")
source_pane=${TMUX_SOURCE_PANE:-${TMUX_PANE:-}}
if [ "$(wb_backend)" != tmux ]; then cd "$root" && exec "${command[@]}"; fi
# An earlier gdb pane of this window is replaced, not stacked.
old=$(tmux list-panes -t "$source_pane" -F '#{pane_id} #{@wb_cpp_role}' | awk '$2 == "gdb" {print $1; exit}')
if [ -n "$old" ]; then
    tmux respawn-pane -k -t "$old" -c "$root" "$(cpp_quote "${command[@]}")" \; select-pane -t "$old"
else
    tmux split-window -h -t "$source_pane" -c "$root" "$(cpp_quote "${command[@]}")" \; set-option -p @wb_cpp_role gdb
fi
