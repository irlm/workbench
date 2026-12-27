#!/usr/bin/env bash
# C-a C-q: the Qt documentation installed on this machine, for the Qt of the
# project the pane is in: pick a class or a page, read it in the popup.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/cpp/lib.sh
source "$SCRIPT_DIR/lib.sh"
build=""; root=$(cpp_root "${1:-$PWD}") && build=$(cpp_build_dir "$root")
major=$(cpp_qt_major "$build")
docs=$(cpp_qt_query "$major" QT_INSTALL_DOCS "$build") || docs=""
pages() { find "$docs" -name '*.html' 2>/dev/null | head -1; }
if [ -z "$docs" ] || [ -z "$(pages)" ]; then
    printf 'The Qt %s documentation is not installed%s.\n' "$major" "${docs:+ (nothing in $docs)}"
    case "$major" in 6) echo 'Fedora and RHEL: sudo dnf install qt6-doc-html   ·   Debian and Ubuntu: sudo apt install qt6-documentation-tools qt6-base-doc-html' ;;
                     *) echo 'Fedora and RHEL: sudo dnf install qt5-qtbase-doc   ·   Debian and Ubuntu: sudo apt install qtbase5-doc-html' ;; esac
    pause_close; exit 1
fi
command -v fzf >/dev/null 2>&1 || { "$SCRIPT_DIR/../popup.sh" fzf; exit $?; }
command -v w3m >/dev/null 2>&1 || { "$SCRIPT_DIR/../popup.sh" w3m; exit $?; }
# Class pages are q<name>.html; member lists and obsolete lists are left out.
list=$(find "$docs" -name '*.html' ! -name '*-members.html' ! -name '*-obsolete.html' ! -name '*-compat.html' 2>/dev/null |
    awk -F / '{ name = $NF; sub(/\.html$/, "", name); printf "%s\t%-44s %s\n", $0, name, $(NF - 1) }' | sort -t $'\t' -k2)
while :; do
    picked=$(printf '%s\n' "$list" | fzf --delimiter=$'\t' --with-nth=2.. --prompt="Qt $major docs > " \
        --header='Enter: read (q comes back to the list) · Esc: quit') || exit 0
    [ -n "$picked" ] || exit 0
    w3m "${picked%%$'\t'*}"
done
