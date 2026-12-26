#!/usr/bin/env bash
# From the editor: open a .ui file in Qt Designer, the one of the project's
# Qt (Helix: - u).   designer.sh <file.ui>
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/cpp/lib.sh
source "$SCRIPT_DIR/lib.sh"
file=${1:?file}
case "$file" in *.ui) ;; *) echo 'Not a .ui file.'; exit 1 ;; esac
[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || [ "$(uname -s)" = Darwin ] || { echo 'Qt Designer needs a display: none here (over SSH, connect with ssh -X).'; exit 1; }
build=""; root=$(cpp_root "$(dirname "$file")") && build=$(cpp_build_dir "$root")
major=$(cpp_qt_major "$build")
designer=$(cpp_qt_tool "$major" designer "$build") || designer=$(cpp_qt_tool "$((11 - major))" designer) ||
    { echo "Qt Designer is not installed (Qt $major tools)."; exit 1; }
nohup "$designer" "$file" >/dev/null 2>&1 &
printf 'Designer: %s\n' "$(basename "$file")"
