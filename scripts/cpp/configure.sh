#!/usr/bin/env bash
# C-a C-p: choose the preset or build type of the project the pane is in and
# configure it. C-e edits the extra configure arguments (one per line, such
# as -DCMAKE_PREFIX_PATH=/opt/Qt/6.8.0/gcc_64), C-v the environment for run
# and debug (NAME=value lines).
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/cpp/lib.sh
source "$SCRIPT_DIR/lib.sh"
root=$(cpp_need_root "${1:-$PWD}") || { pause_close; exit 1; }
state=$(cpp_state "$root") || exit 1
command -v fzf >/dev/null 2>&1 || { "$SCRIPT_DIR/../popup.sh" fzf; exit $?; }

rows() {   # kind<TAB>name<TAB>qt<TAB>shown
    local current name dir shown type qt both=0
    current=$(cpp_choice "$root")
    mark() { if [ "$1" = "$current" ]; then printf '●'; else printf ' '; fi; }
    while IFS=$'\t' read -r name dir shown; do
        [ -n "$name" ] || continue
        printf 'preset\t%s\t\t%s preset  %-24s %s\n' "$name" "$(mark "$(printf 'preset\t%s\t' "$name")")" "$shown" "${dir#"$root"/}"
    done < <(cpp_presets "$root")
    # A project written for both Qt majors gets a row for each one installed.
    if grep -Eqs 'find_package\( *QT +NAMES +Qt[56] +Qt[56]' "$root/CMakeLists.txt" && cpp_qt_installed 6 && cpp_qt_installed 5; then both=1; fi
    for type in Debug Release RelWithDebInfo; do
        if [ "$both" = 1 ]; then
            for qt in 6 5; do printf 'type\t%s\t%s\t%s type    %-24s build/%s-qt%s\n' "$type" "$qt" "$(mark "$(printf 'type\t%s\t%s' "$type" "$qt")")" "$type (Qt $qt)" "$type" "$qt"; done
        else
            printf 'type\t%s\t\t%s type    %-24s build/%s\n' "$type" "$(mark "$(printf 'type\t%s\t' "$type")")" "$type" "$type"
        fi
    done
}

while :; do
    picked=$(rows | fzf --delimiter=$'\t' --with-nth=4.. --no-sort --expect=ctrl-e,ctrl-v \
        --prompt="Configure $(basename "$root") > " \
        --header='Enter: configure with it · C-e: extra configure arguments · C-v: environment for run and debug') || exit 0
    key=${picked%%$'\n'*}; row=${picked#*$'\n'}
    case "$key" in
        ctrl-e) [ -f "$state/args" ] || printf '# Extra arguments for cmake when configuring, one per line. Example:\n# -DCMAKE_PREFIX_PATH=/opt/Qt/6.8.0/gcc_64\n' > "$state/args"
                $(wb_editor) "$state/args"; continue ;;
        ctrl-v) [ -f "$state/env" ] || printf '# Environment for run and debug, one NAME=value per line. Example:\n# QT_QPA_PLATFORM=xcb\n' > "$state/env"
                $(wb_editor) "$state/env"; continue ;;
    esac
    IFS=$'\t' read -r kind name qt _ <<< "$row"
    [ -n "${name:-}" ] || exit 0
    printf '%s\t%s\t%s\n' "$kind" "$name" "$qt" > "$state/choice"
    cpp_run_in_pane "$root" "$(cpp_quote bash "$SCRIPT_DIR/work.sh" "$root" configure)"
    exit 0
done
