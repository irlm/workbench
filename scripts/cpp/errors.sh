#!/usr/bin/env bash
# C-a C-e: the errors and warnings of the last build; Enter opens the editor
# at that line and comes back to the list.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/cpp/lib.sh
source "$SCRIPT_DIR/lib.sh"
case "${1:-}" in
    --preview)   # <path> <line>
        [ -f "$2" ] || { echo 'This message names no file.'; exit 0; }
        line=${3:-1}; case "$line" in ''|*[!0-9]*) line=1 ;; esac
        first=$((line > 8 ? line - 8 : 1))
        if command -v bat >/dev/null 2>&1; then bat --color=always --style=numbers --highlight-line "$line" --line-range "$first:$((line + 30))" "$2"
        else awk -v first="$first" -v last="$((line + 30))" -v at="$line" 'NR >= first && NR <= last { printf "%s %5d  %s\n", (NR == at ? ">" : " "), NR, $0 }' "$2"; fi
        exit 0 ;;
esac
root=$(cpp_need_root "${1:-$PWD}") || { pause_close; exit 1; }
state=$(cpp_state "$root") || exit 1
[ -s "$state/build.log" ] || { echo 'No build yet: C-a B builds.'; pause_close; exit 0; }
command -v fzf >/dev/null 2>&1 || { "$SCRIPT_DIR/../popup.sh" fzf; exit $?; }
build=$(cat "$state/build-dir" 2>/dev/null) || build=$(cpp_build_dir "$root")
list=$(python3 "$SCRIPT_DIR/errors.py" "$state/build.log" "$build" "$root")
[ -n "$list" ] || { echo 'The last build has no errors and no warnings.'; pause_close; exit 0; }
shown() { awk -F '\t' -v root="$root/" '{ path = $1; if (index(path, root) == 1) path = substr(path, length(root) + 1)
    where = (path == "" ? "(no file)" : path ($2 == "" ? "" : ":" $2))
    printf "%s\t%s\t%s  %-40s %s\n", $1, $2, ($4 == "error" ? "\033[31merror  \033[0m" : "\033[33mwarning\033[0m"), where, $5 }'; }
editor=$(wb_editor)
while :; do
    picked=$(printf '%s\n' "$list" | shown | fzf --ansi --delimiter=$'\t' --with-nth=3.. --no-sort \
        --prompt="$(python3 "$SCRIPT_DIR/errors.py" --summary "$state/build.log") > " \
        --header='Enter: open at that line · Esc: quit' \
        --preview "bash $(printf '%q' "$0") --preview {1} {2}" --preview-window='down,55%,border-top') || exit 0
    IFS=$'\t' read -r file line _ <<< "$picked"
    [ -n "$file" ] && [ -f "$file" ] || continue
    case "$editor" in
        *hx*) "$editor" "$file${line:+:$line}" ;;
        *) if [ -n "$line" ]; then "$editor" "+$line" "$file"; else "$editor" "$file"; fi ;;
    esac
done
