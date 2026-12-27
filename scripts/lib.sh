#!/usr/bin/env bash
# Shared runtime paths. All overrides are optional and useful for isolated tests.
TMUX_CONFIG_DIR="${TMUX_CONFIG_DIR:-$HOME/.config/tmux}"
TMUX_DATA_DIR="${TMUX_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/tmux}"
TMUX_CACHE_DIR="${TMUX_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/tmux}"
TMUX_PROFILE="${TMUX_PROFILE:-desktop}"
# User-owned settings live outside the checkout, beside the saved theme.
TMUX_USER_DIR="${TMUX_THEME_DIR:-$HOME/.config/tmux-user}"

# Windows (Git Bash) installs Python as python.exe only.
if ! command -v python3 >/dev/null 2>&1 && command -v python >/dev/null 2>&1; then
    python3() { python "$@"; }
fi
# Windows Python ends every line it prints with CRLF, and a bash `read` keeps
# the CR in the last field ("idle\r" is not idle; a path ends in \r). Into a
# pipe or a capture the CRs are dropped here; on a terminal (the usage card,
# curses) Python writes directly.
case "$(uname -s 2>/dev/null)" in
    MINGW*|MSYS*|CYGWIN*)
        if command -v python3 >/dev/null 2>&1; then _wb_python=python3; else _wb_python=python; fi
        python3() {
            if [ -t 1 ]; then command "$_wb_python" "$@"
            else ( set -o pipefail; command "$_wb_python" "$@" | tr -d '\r' ); fi
        }
        ;;
esac
# Python reads and writes UTF-8 in every script. On Windows a pipe or a file
# is cp1252 by default: JSON with pane titles in it does not always decode,
# and a state icon cannot be written to a picker at all.
export PYTHONUTF8=1

# Which flavour of the workbench this checkout is: "cpp" in the exported C++
# tree (a FLAVOUR file at its root), "main" everywhere else.
wb_flavour() {
    local flavour=""
    [ ! -r "$TMUX_CONFIG_DIR/FLAVOUR" ] || IFS= read -r flavour < "$TMUX_CONFIG_DIR/FLAVOUR"
    printf '%s\n' "${flavour:-main}"
}

# Are the C++ actions on? Always in the cpp flavour; elsewhere when
# install.sh --cpp recorded cpp=on in options.env.
wb_cpp_enabled() {
    [ "$(wb_flavour)" = cpp ] || [ "$(wb_user_option cpp)" = on ]
}

# Does a registry row of this flavour apply here? "cpp" rows need the C++
# actions on; every other row applies (the export removes what it must not carry).
wb_flavour_match() {
    case "${1:-all}" in cpp) wb_cpp_enabled ;; *) return 0 ;; esac
}

# Which multiplexer started this script. "none" covers a plain shell, cron,
# or a test that runs a script by hand.
wb_backend() {
    if [ -n "${TMUX:-}" ]; then printf 'tmux\n'
    else printf 'none\n'; fi
}

# Option lookup. Under tmux the value is the @option; everywhere else it is a
# line "name=value" in ~/.config/tmux-user/options.env (the @ dropped). The
# second argument is the default.
tmux_option() {
    local name=${1#@} value=""
    case "$(wb_backend)" in
        *)
            # Also from a plain shell or a hook: a reachable tmux server answers.
            value=$(tmux show-option -gqv "@$name" 2>/dev/null) || value="" ;;
    esac
    printf '%s' "${value:-${2:-}}"
}

# A line of ~/.config/tmux-user/options.env, on either host: the machine's
# own settings, where tmux's @options live only in the running server.
wb_user_option() {
    [ -r "$TMUX_USER_DIR/options.env" ] || return 0
    awk -F '=' -v key="$1" '$1 == key { sub(/^[^=]*=/, ""); print; exit }' "$TMUX_USER_DIR/options.env"
}

# Keep name=value in options.env (replacing the line) and, under tmux, set
# the @option in the running server too so the next press sees it.
wb_set_user_option() {
    local name=$1 value=$2 file="$TMUX_USER_DIR/options.env" tmp
    mkdir -p "$TMUX_USER_DIR" || return 1
    tmp=$(mktemp "$file.XXXXXX") || return 1
    if ! { [ ! -r "$file" ] || grep -v "^$name=" "$file"; printf '%s=%s\n' "$name" "$value"; } > "$tmp" || ! mv "$tmp" "$file"; then
        rm -f "$tmp"; return 1
    fi
    [ "$(wb_backend)" != tmux ] || tmux set -g "@$name" "$value" 2>/dev/null || true
}

# The editor the keys open (C-a v, C-a C-f, C-a C-d, notes): @editor set by
# C-a C-v (the running tmux, or options.env on either host), else $EDITOR,
# else the first of Helix, Neovim, Vim, vi installed. A name that is not
# installed is skipped.
wb_editor() {
    local candidate
    for candidate in "$(tmux_option @editor "")" "$(wb_user_option editor)" "${EDITOR:-}" hx nvim vim vi; do
        [ -n "$candidate" ] || continue
        if command -v "${candidate%% *}" >/dev/null 2>&1; then printf '%s\n' "$candidate"; return 0; fi
    done
    printf 'hx\n'
}

# The recent text of the pane an action was opened over: tmux captures the
# source pane. The argument is the number of lines of history, 2000 by default.
wb_target_read() {   # [lines]
    local lines=${1:-2000}
    case "$(wb_backend)" in
        *) tmux capture-pane -pJS "-$lines" -t "${TMUX_SOURCE_PANE:-${TMUX_PANE:-}}" ;;
    esac
}


private_dir() {
    [ ! -L "$1" ] || return 1
    if [ -e "$1" ]; then [ -d "$1" ] && [ -O "$1" ] || return 1; fi
    (umask 077; mkdir -p "$1") || return 1
    chmod 700 "$1"
}

pause_close() {
    printf '\nPress any key to close...'
    IFS= read -rsn1 _ || true
}

# A server install writes ~/.config/tmux-user/profile = server (older installs
# only had Neovim's .server marker, which still counts).
wb_server_install() {
    [ "$(cat "$TMUX_USER_DIR/profile" 2>/dev/null)" = server ] || [ -f "${NVIM_CONFIG_DIR:-$HOME/.config/nvim}/.server" ]
}

# tools.tsv scopes: all (every profile), desktop (not servers), nvim (only
# when the optional Neovim config is checked out on a desktop), cpp (only
# where the C++ actions are on, never on servers).
tool_scope_filter() {
    local profile=${1:-desktop} nvim=0 cpp=0
    [ "$profile" = server ] || [ ! -f "${NVIM_CONFIG_DIR:-$HOME/.config/nvim}/init.lua" ] || nvim=1
    [ "$profile" = server ] || ! wb_cpp_enabled || cpp=1
    printf -- '-v profile=%s -v nvim=%s -v cpp=%s' "$profile" "$nvim" "$cpp"
}

managed_tools() {
    # shellcheck disable=SC2046
    awk -F '\t' $(tool_scope_filter "$1") 'NR > 1 && ($4 == "all" || (profile != "server" && $4 == "desktop") || (nvim && $4 == "nvim") || (cpp && $4 == "cpp")) {print $1}' "$TMUX_CONFIG_DIR/tools.tsv"
}

brew_tools() {
    # shellcheck disable=SC2046
    awk -F '\t' $(tool_scope_filter "$1") 'NR > 1 && $2 != "-" && ($4 == "all" || (profile != "server" && $4 == "desktop") || (nvim && $4 == "nvim") || (cpp && $4 == "cpp")) {print $2}' "$TMUX_CONFIG_DIR/tools.tsv"
}

# version_at_least 0.9.5 0.9.10 -> true when the second is not older.
version_at_least() {
    local want=$1 have=$2 a b
    [ -n "$have" ] || return 0   # unknown (a test stub): do not block
    IFS=. read -r a1 a2 a3 <<< "$want"; IFS=. read -r b1 b2 b3 <<< "$have"
    for pair in "${b1:-0}:${a1:-0}" "${b2:-0}:${a2:-0}" "${b3:-0}:${a3:-0}"; do
        b=${pair%%:*}; a=${pair#*:}
        [ "$b" -gt "$a" ] 2>/dev/null && return 0
        [ "$b" -lt "$a" ] 2>/dev/null && return 1
    done
    return 0
}
# Does a registry row with this hosts field apply to the running backend?
# The field is a comma-separated list of host names, or all. A plain shell
# counts as tmux for the help text.
wb_host_match() {
    local hosts=${1:-all} backend
    backend=$(wb_backend); [ "$backend" != none ] || backend=tmux
    case ",${hosts// /}," in *,all,*|*,"$backend",*) return 0 ;; esac
    return 1
}
