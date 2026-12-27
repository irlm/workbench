#!/usr/bin/env bash
# C-a y: the project's ctest tests. Tab marks several, Enter builds and runs
# the marked ones (or the one under the cursor). The first row runs them
# all; when some failed last time, a row that reruns those comes first.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/cpp/lib.sh
source "$SCRIPT_DIR/lib.sh"
root=$(cpp_need_root "${1:-$PWD}") || { pause_close; exit 1; }
build=$(cpp_build_dir "$root")
command -v fzf >/dev/null 2>&1 || { "$SCRIPT_DIR/../popup.sh" fzf; exit $?; }
[ -f "$build/CMakeCache.txt" ] || { bash "$SCRIPT_DIR/work.sh" "$root" configure || { pause_close; exit 1; }; }
names=$(ctest --test-dir "$build" --show-only=json-v1 2>/dev/null | python3 -c 'import json, sys
try:
    for test in json.load(sys.stdin).get("tests", []): print(test["name"])
except Exception:
    pass')
[ -n "$names" ] || { printf 'No tests in %s (build once, or the project has no add_test).\n' "$build"; pause_close; exit 0; }
picked=$({ [ ! -s "$build/Testing/Temporary/LastTestsFailed.log" ] || printf '%s\n' '(rerun failed)'; printf '%s\n' '(all)'; printf '%s\n' "$names"; } |
    fzf --multi --no-sort --prompt='Test > ' --header='Tab: mark several · Enter: build and run · Esc: quit') || exit 0
[ -n "$picked" ] || exit 0
args=()
case "$picked" in
    *'(rerun failed)'*) args=(--rerun-failed) ;;
    *'(all)'*) ;;
    *) # ctest -R takes one regular expression: the names, escaped and joined.
       regex=$(printf '%s\n' "$picked" | sed -e 's/[][\\.^$*+?(){}|]/\\&/g' -e 's/.*/^&$/' | paste -sd '|' -)
       args=(-R "$regex") ;;
esac
cpp_run_in_pane "$root" "$(cpp_quote bash "$SCRIPT_DIR/work.sh" "$root" test ${args[@]+"${args[@]}"})"
