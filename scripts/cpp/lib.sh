#!/usr/bin/env bash
# Shared by the C++ actions (scripts/cpp/*.sh): the project a pane is in, what
# was chosen for it, its build folder, its Qt, and the pane the work runs in.
CPP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$CPP_DIR/../lib.sh"

# The project root: the Git checkout when CMake starts there, else the
# highest folder from here up (not above the checkout) with a CMakeLists.txt
# or a CMakePresets.json.
cpp_root() {   # [dir]
    local dir=${1:-$PWD} top found=""
    dir=$(cd "$dir" 2>/dev/null && pwd -P) || return 1
    top=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || top=""
    if [ -n "$top" ] && { [ -f "$top/CMakeLists.txt" ] || [ -f "$top/CMakePresets.json" ]; }; then printf '%s\n' "$top"; return 0; fi
    while :; do
        if [ -f "$dir/CMakeLists.txt" ] || [ -f "$dir/CMakePresets.json" ]; then found=$dir; fi
        if [ "$dir" = / ] || [ "$dir" = "$top" ]; then break; fi
        dir=$(dirname "$dir")
    done
    [ -n "$found" ] || return 1
    printf '%s\n' "$found"
}

# cpp_root, or the reason on the screen.
cpp_need_root() {
    cpp_root "${1:-$PWD}" || { printf 'No CMake project here: no CMakeLists.txt or CMakePresets.json in %s or above it.\n' "${1:-$PWD}" >&2; return 1; }
}

# Where a project's choices are kept: the preset or build type, the build
# folder, the last target, extra configure arguments, the environment for
# run and debug, the last build log.
cpp_state() {   # <root>
    local sum dir
    sum=$(printf '%s' "$1" | cksum); sum=${sum%% *}
    dir="${XDG_STATE_HOME:-$HOME/.local/state}/workbench/cpp/$(basename "$1")-$sum"
    mkdir -p "$dir" || return 1
    printf '%s\n' "$dir"
}

cpp_presets() { python3 "$CPP_DIR/presets.py" "$1" 2>/dev/null; }

# The current choice as "kind<TAB>name<TAB>qt": a preset, or a build type
# (with the Qt major it was pinned to, if any). Without one: the first preset,
# else Debug.
cpp_choice() {   # <root>
    local state first
    state=$(cpp_state "$1") || return 1
    if [ -s "$state/choice" ]; then head -1 "$state/choice"; return; fi
    first=$(cpp_presets "$1" | head -1)
    if [ -n "$first" ]; then printf 'preset\t%s\t\n' "${first%%$'\t'*}"; else printf 'type\tDebug\t\n'; fi
}

cpp_build_dir() {   # <root>: the build folder of the current choice
    local kind name qt row
    IFS=$'\t' read -r kind name qt < <(cpp_choice "$1")
    if [ "$kind" = preset ]; then
        row=$(cpp_presets "$1" | awk -F '\t' -v name="$name" '$1 == name {print $2; exit}')
        printf '%s\n' "${row:-$1/build/$name}"
    else
        printf '%s/build/%s%s\n' "$1" "$name" "${qt:+-qt$qt}"
    fi
}

# The Qt major a configured build uses (6 or 5), from its CMake cache; 6
# before the first configure and outside a Qt project.
cpp_qt_major() {   # [build dir]
    local cache="${1:-}/CMakeCache.txt"
    if [ -f "$cache" ]; then
        if grep -Eq '^Qt6_DIR:[A-Z]+=.*[^D]$' "$cache" && ! grep -Eq '^Qt6_DIR:[A-Z]+=.*-NOTFOUND$' "$cache"; then printf '6\n'; return; fi
        if grep -Eq '^Qt5_DIR:[A-Z]+=.' "$cache" && ! grep -Eq '^Qt5_DIR:[A-Z]+=.*-NOTFOUND$' "$cache"; then printf '5\n'; return; fi
    fi
    printf '6\n'
}

# The install prefix of the Qt a build was configured against ("" when it
# has none): Qt6_DIR is <prefix>/lib*/cmake/Qt6. Programs are run from that
# prefix, so the cache is believed only when the configure step here wrote
# this build folder (its record is kept outside the checkout), and never
# when the prefix lies inside the project: a cache that came with a
# repository must not choose what gets executed.
cpp_qt_prefix() {   # <build dir> <major>
    local dir root state prefix
    root=$(cpp_root "$1" 2>/dev/null) || return 0
    state=$(cpp_state "$root") || return 0
    [ "$(cat "$state/build-dir" 2>/dev/null)" = "$1" ] || return 0
    dir=$(sed -n "s/^Qt$2_DIR:[A-Z]*=//p" "$1/CMakeCache.txt" 2>/dev/null | head -1)
    case "$dir" in /*) ;; *) return 0 ;; esac
    prefix=$(cd "$dir/../../.." 2>/dev/null && pwd -P) || return 0
    case "$prefix/" in "$root"/*) return 0 ;; esac
    printf '%s\n' "$prefix"
}

# A Qt install path by its qmake name (QT_INSTALL_DOCS, QT_INSTALL_BINS,
# QT_INSTALL_LIBS, QT_INSTALL_LIBEXECS), asked of the project's own Qt first,
# then of the system's tools for that major.
cpp_qt_query() {   # <major> <variable> [build dir]
    local major=$1 variable=$2 prefix="" tool value
    [ -z "${3:-}" ] || prefix=$(cpp_qt_prefix "$3" "$major")
    local -a tools=()
    if [ -n "$prefix" ]; then tools+=("$prefix/bin/qtpaths$major" "$prefix/bin/qtpaths" "$prefix/bin/qmake$major" "$prefix/bin/qmake"); fi
    tools+=("qtpaths$major" "qtpaths-qt$major" "qmake$major" "qmake-qt$major" "/usr/lib64/qt$major/bin/qmake" "/usr/lib/qt$major/bin/qmake" qmake)
    for tool in "${tools[@]}"; do
        command -v "$tool" >/dev/null 2>&1 || continue
        case "$tool" in *qtpaths*) value=$("$tool" --query "$variable" 2>/dev/null) ;; *) value=$("$tool" -query "$variable" 2>/dev/null) ;; esac || continue
        [ -n "$value" ] || continue
        # A bare "qmake" may belong to the other major.
        case "$("$tool" -query QT_VERSION 2>/dev/null || "$tool" --query QT_VERSION 2>/dev/null)" in "$major".*) printf '%s\n' "$value"; return 0 ;; esac
    done
    return 1
}

# Is this Qt major installed (for CMake to find)?
cpp_qt_installed() { cpp_qt_query "$1" QT_INSTALL_LIBS >/dev/null 2>&1; }

# A Qt program for a major (designer, qmlls, assistant): the project's Qt,
# then the names distributions give it.
cpp_qt_tool() {   # <major> <name> [build dir]
    local major=$1 name=$2 dir candidate
    for dir in "$(cpp_qt_query "$major" QT_INSTALL_BINS "${3:-}")" "$(cpp_qt_query "$major" QT_INSTALL_LIBEXECS "${3:-}")"; do
        [ -n "$dir" ] && [ -x "$dir/$name" ] && { printf '%s\n' "$dir/$name"; return 0; }
    done
    for candidate in "$name$major" "$name-qt$major" "$name"; do
        command -v "$candidate" >/dev/null 2>&1 && { command -v "$candidate"; return 0; }
    done
    return 1
}

# Lines of a state file that are not blank or comments.
cpp_state_lines() { [ ! -r "$1" ] || grep -Ev '^[[:space:]]*(#|$)' "$1" || true; }

# The pane the work runs in: the one marked for it in the window the action
# was opened over, made below the source pane the first time. The command
# replaces whatever ran there before; the pane stays when it ends, with its
# exit status, until the next run.
cpp_work_pane() {   # prints the pane id, or nothing
    local source=${TMUX_SOURCE_PANE:-${TMUX_PANE:-}}
    tmux list-panes -t "$source" -F '#{pane_id} #{@wb_cpp_role}' 2>/dev/null | awk '$2 == "work" {print $1; exit}'
}

cpp_run_in_pane() {   # <cwd> <shell command>
    local cwd=$1 command=$2 source=${TMUX_SOURCE_PANE:-${TMUX_PANE:-}} pane
    if [ "$(wb_backend)" != tmux ]; then (cd "$cwd" && bash -c "$command"); return; fi
    pane=$(cpp_work_pane)
    if [ -n "$pane" ]; then
        tmux respawn-pane -k -t "$pane" -c "$cwd" "$command"
    else
        # One command sequence: the options are set before the command can end.
        tmux split-window -v -l "$(tmux_option @cpp_pane_size 30%)" -t "$source" -c "$cwd" "$command" \; \
            set-option -p remain-on-exit on \; set-option -p @wb_cpp_role work \; select-pane -t "$source"
    fi
}

# "a b 'c d'": words quoted for a shell command line.
# An arm64 CPU that reports SME without SVE (Apple M4-class chips, seen from a
# Linux guest): gdb cannot start a program there until the kernel is booted
# with arm64.nosme.
cpp_sme_without_sve() {   # [cpuinfo file]
    local features
    features=$(grep -m1 -i '^Features' "${1:-/proc/cpuinfo}" 2>/dev/null) || return 1
    case " ${features#*:} " in *" sme "*) ;; *) return 1 ;; esac
    case " ${features#*:} " in *" sve "*) return 1 ;; esac
    return 0
}
cpp_quote() { local out="" word; for word in "$@"; do out="$out $(printf '%q' "$word")"; done; printf '%s' "${out# }"; }
