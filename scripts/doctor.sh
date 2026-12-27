#!/usr/bin/env bash
# Read-only diagnostics; any temporary parser server uses a separate socket.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$SCRIPT_DIR/lib.sh"
failures=0
fail() { printf '  FAIL: %s\n' "$*"; failures=$((failures + 1)); }
warn() { printf '  WARN: %s\n' "$*"; }
profile=${TMUX_PROFILE:-desktop}
! wb_server_install || profile=server
printf 'Health check (%s)\n' "$profile"
[ -r "$TMUX_CONFIG_DIR/tools.tsv" ] || fail "Tool manifest missing — update or reinstall $TMUX_CONFIG_DIR."
_deleted=$(git -C "$TMUX_CONFIG_DIR" ls-files --deleted 2>/dev/null | tr '\n' ' ')
[ -z "$_deleted" ] || fail "Files missing from the checkout: ${_deleted% } — run: git -C $TMUX_CONFIG_DIR checkout -- ."
unset _deleted
while IFS= read -r tool; do
    case "$tool:$(uname -s)" in tmux:MINGW*|tmux:MSYS*|tmux:CYGWIN*) continue ;; esac   # tmux has no build on Windows
    command -v "$tool" >/dev/null 2>&1 || fail "$tool missing — run $TMUX_CONFIG_DIR/update.sh --fix"
done < <(managed_tools "$profile")
if command -v tmux >/dev/null 2>&1; then
    version=$(tmux -V | sed -E 's/^[^0-9]*([0-9]+)\.([0-9]+).*/\1 \2/')
    read -r major minor <<< "$version"
    if ! [[ "$major" =~ ^[0-9]+$ && "$minor" =~ ^[0-9]+$ ]] ||
       [ "$major" -lt 3 ] || { [ "$major" -eq 3 ] && [ "$minor" -lt 2 ]; }; then
        fail 'tmux 3.2 or newer is required for popups; upgrade tmux.'
    fi
    config="$TMUX_CONFIG_DIR/tmux.conf"
    if [ ! -f "$config" ]; then
        fail "Config missing: $config — run install.sh."
    else
        scratch=$(mktemp -d)
        trap 'tmux -S "$scratch/socket" kill-server >/dev/null 2>&1 || true; rm -rf -- "$scratch"' EXIT
        if tmux -S "$scratch/socket" -f /dev/null new-session -d -s doctor 'sleep 30' >/dev/null 2>&1; then
            if ! tmux -S "$scratch/socket" source-file -n "$config"; then fail 'tmux config has syntax errors.'; fi
        else
            fail 'Unable to start an isolated config parser; check tmux socket permissions.'
        fi
        while IFS= read -r plugin; do
            [ -d "$TMUX_CONFIG_DIR/plugins/${plugin##*/}" ] || fail "Plugin $plugin missing — press C-a I."
        done < <(sed -n "s/^set -g @plugin '\([^']*\)'.*/\1/p" "$config")
    fi
    if [ -n "${TMUX:-}" ]; then
        clipboard=$(tmux display-message -p '#{client_termfeatures}' 2>/dev/null) || clipboard=""
        case "$clipboard" in *clipboard*) echo '  Clipboard: terminal advertises clipboard support.' ;;
            *) echo '  Clipboard: run a copy/paste check in your terminal; OSC 52 cannot be verified without an attached capable client.' ;; esac
    else
        echo '  Clipboard: verify OSC 52 after attaching tmux (no active client).'
    fi
fi
if [ "$profile" != server ]; then
    case "$(uname -s)" in
        Darwin) ls "$HOME/Library/Fonts"/JetBrainsMono*Nerd* /Library/Fonts/JetBrainsMono*Nerd* >/dev/null 2>&1 || brew list --cask font-jetbrains-mono-nerd-font >/dev/null 2>&1 || warn 'JetBrains Mono Nerd Font missing — run install.sh (status icons need it).' ;;
        *) if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && command -v fc-list >/dev/null 2>&1 && ! grep -qi microsoft /proc/version 2>/dev/null; then
               fc-list | grep -qi 'JetBrainsMono Nerd' || warn 'JetBrains Mono Nerd Font missing — run install.sh (status icons need it).'
           fi ;;
    esac
fi
# A managed shell file plus the older inline block in the rc file runs the
# banner and the prompt twice.
for _rc in "${ZDOTDIR:-$HOME}/.zshrc" "$HOME/.bashrc"; do
    case "$_rc" in *.zshrc) _managed=shell.zsh ;; *) _managed=shell.bash ;; esac
    [ -f "$HOME/.config/tmux-user/$_managed" ] && [ -f "$_rc" ] || continue
    _lines=$(grep -nE 'fastfetch -l small|oh-my-posh init|zoxide init' "$_rc" | cut -d: -f1 | tr '\n' ' ')
    [ -z "$_lines" ] || warn "$_rc line(s) ${_lines% }: older inline shell setup; the managed shell file provides it now, so remove those lines (banner and prompt load twice)."
done
unset _rc _lines _managed
# ai:begin
if command -v herdr >/dev/null 2>&1 && [ -f "$TMUX_CONFIG_DIR/herdr/config.toml" ]; then
    if _message=$(herdr_too_old); then fail "$_message (the rendered config is rejected and C-a stays unbound in Herdr)"; fi
    unset _message
    _linked=$(herdr plugin list --json 2>/dev/null | python3 -c '
import json, sys
try:
    plugins = json.load(sys.stdin)["result"]["plugins"]
except Exception:
    sys.exit(0)
print(next((p.get("plugin_root", "") for p in plugins if p.get("plugin_id") == "irlm.workbench"), ""), end="")')
    if [ -n "$_linked" ] && [ "$_linked" != "$TMUX_USER_DIR/herdr-plugin" ]; then
        fail "Herdr plugin irlm.workbench is linked from $_linked, not $TMUX_USER_DIR/herdr-plugin — run scripts/herdr-config.sh."
    elif [ -n "$_linked" ] && [ ! -f "$_linked/herdr-plugin.toml" ]; then
        fail "Herdr plugin manifest missing in $_linked — run scripts/herdr-config.sh."
    fi
    unset _linked
fi
# ai:end
if command -v hx >/dev/null 2>&1 && [ -f "$TMUX_CONFIG_DIR/helix/config.toml" ]; then
    helix_config="${HELIX_CONFIG_HOME:-${XDG_CONFIG_HOME:-$HOME/.config}/helix}/config.toml"
    if [ -L "$helix_config" ] && [ "$(readlink "$helix_config")" = "$TMUX_CONFIG_DIR/helix/config.toml" ]; then
        echo '  Helix: config linked from this repo.'
    else
        fail "Helix config not linked from $TMUX_CONFIG_DIR/helix — run update.sh."
    fi
fi
if command -v clangd >/dev/null 2>&1 && [ -f "$TMUX_CONFIG_DIR/clangd/config.yaml" ]; then
    if [ -n "${CLANGD_CONFIG_HOME:-}" ]; then clangd_config="$CLANGD_CONFIG_HOME/config.yaml"
    elif [ "$(uname -s)" = Darwin ]; then clangd_config="$HOME/Library/Preferences/clangd/config.yaml"
    else clangd_config="${XDG_CONFIG_HOME:-$HOME/.config}/clangd/config.yaml"
    fi
    if [ -L "$clangd_config" ] && [ "$(readlink "$clangd_config")" = "$TMUX_CONFIG_DIR/clangd/config.yaml" ]; then
        echo '  clangd: config linked from this repo (C++23 where a folder has no compile flags).'
    else
        fail "clangd config not linked from $TMUX_CONFIG_DIR/clangd — run update.sh."
    fi
fi
# The C++ actions: what each key needs, and the Qt the project tools look for.
if [ "$profile" != server ] && wb_cpp_enabled; then
    for _tool in gdb clang-format clang-tidy ctest; do
        command -v "$_tool" >/dev/null 2>&1 || warn "$_tool missing — its C++ key or editor feature will say so (install.sh --cpp installs it)."
    done
    # shellcheck source=scripts/cpp/lib.sh
    source "$SCRIPT_DIR/cpp/lib.sh"
    _qt=""
    for _major in 6 5; do
        if _version=$(cpp_qt_query "$_major" QT_VERSION); then _qt="$_qt Qt $_version"; fi
    done
    if [ -n "$_qt" ]; then printf '  C++:%s found for CMake.\n' "$_qt"; else warn 'No Qt found through qmake or qtpaths; a Qt from the Qt installer is named per project (C-a C-p, then C-e).'; fi
    if cpp_sme_without_sve; then warn 'This CPU reports SME without SVE: gdb cannot start a program ("Unable to fetch SVE/SSVE vector length"). Boot the kernel with arm64.nosme — sudo grubby --update-kernel=ALL --args=arm64.nosme, then reboot.'; fi
    command -v qmlls >/dev/null 2>&1 || warn 'qmlls missing — QML files open without their language server.'
    _languages="${HELIX_CONFIG_HOME:-${XDG_CONFIG_HOME:-$HOME/.config}/helix}/languages.toml"
    [ -L "$_languages" ] && [ "$(readlink "$_languages")" = "$TMUX_CONFIG_DIR/helix/languages.toml" ] || fail "Helix languages.toml not linked from $TMUX_CONFIG_DIR/helix — run update.sh."
    unset _tool _qt _major _version _languages
fi
# cpp:begin
#cpp: # This flavour carries none of the tooling it was exported without. The check fails when the checkout follows
#cpp: # another branch, when a copy of another branch was left beside it, or when a
#cpp: # program or folder from scripts/forbidden-tools.txt is on this machine.
#cpp: _branch=$(git -C "$TMUX_CONFIG_DIR" rev-parse --abbrev-ref HEAD 2>/dev/null) || _branch=""
#cpp: [ -z "$_branch" ] || [ "$_branch" = cpp ] || fail "The checkout follows the branch '$_branch', not cpp — reinstall from the cpp branch."
#cpp: for _copy in "$TMUX_CONFIG_DIR".backup.*; do
#cpp:     [ -e "$_copy" ] && fail "A saved copy of an earlier checkout is still on disk: $_copy — delete it."
#cpp: done
#cpp: _found=0
#cpp: while IFS=: read -r _kind _name; do
#cpp:     case "$_kind" in
#cpp:         tool) if command -v "$_name" >/dev/null 2>&1; then fail "Not allowed here: $(command -v "$_name")"; _found=1; fi ;;
#cpp:         dir) if [ -e "$HOME/$_name" ]; then fail "Not allowed here: $HOME/$_name"; _found=1; fi ;;
#cpp:     esac
#cpp: done < "$SCRIPT_DIR/forbidden-tools.txt"
#cpp: [ "$_found" = 1 ] || echo '  Clean: none of the listed tools or their folders is on this machine.'
#cpp: unset _branch _copy _found _kind _name
# cpp:end
if command -v infocmp >/dev/null 2>&1 && ! infocmp tmux-256color >/dev/null 2>&1; then
    fail 'tmux-256color terminfo is missing — install your tmux/terminfo package.'
fi
# ai:begin
if [ "$profile" != server ] && command -v gh >/dev/null 2>&1; then
    if ! gh extension list 2>/dev/null | grep -F 'dlvhdr/gh-dash' >/dev/null; then
        fail 'gh-dash missing — run gh extension install dlvhdr/gh-dash.'
    fi
fi
if command -v herdr >/dev/null 2>&1; then
    herdr_config="${HERDR_CONFIG_PATH:-$HOME/.config/herdr/config.toml}"
    if head -3 "$herdr_config" 2>/dev/null | grep -qE 'Generated by irlm/(workbench|tmux)'; then
        report=$(herdr config check 2>&1) || fail "Herdr config rejected: $report"
        case "$report" in *"issues found"*) fail "Herdr config has issues: $(printf '%s' "$report" | tail -n +2 | tr '\n' ' ')" ;; esac
        # plain grep, not -q: under pipefail an early exit would look like no match
        herdr plugin list 2>/dev/null | grep 'irlm.workbench' >/dev/null || fail 'Herdr plugin irlm.workbench not linked — run scripts/herdr-config.sh.'
        for agent in claude codex; do
            command -v "$agent" >/dev/null 2>&1 || continue
            herdr integration status 2>/dev/null | grep -E "^$agent: current" >/dev/null || fail "Herdr integration for $agent missing or outdated — run herdr integration install $agent."
        done
        echo '  Herdr: managed config, plugin and integrations checked.'
    else
        echo '  Herdr: installed but not configured from this repo (run scripts/herdr-config.sh).'
    fi
fi
# The Herdr app: this repo's prefix mod and keys in its home, and the
# machines it knows (hc machine ls) that have no checkout for the
# actions that run on the target machine.
if command -v herdr-app >/dev/null 2>&1; then
    _app_home="${HERDR_APP_HOME:-$HOME/.config/herdr-app}"
    if [ -d "$_app_home/mods/wb-prefix" ]; then
        printf '  Herdr app %s · hc %s\n' "$(herdr-app --version 2>/dev/null | sed 's/^herdr-app //')" "$(hc --version 2>/dev/null | sed 's/^hc //')"
        python3 -c 'import json, sys
keys = json.load(open(sys.argv[1], encoding="utf-8"))
sys.exit(0 if keys.get("global", {}).get("ctrl-a") == "mod.open:wb-prefix" and keys.get("terminal", {}).get("ctrl-a") == "mod.open:wb-prefix" else 1)' "$_app_home/keys.json" 2>/dev/null ||
            fail 'Herdr app keys.json does not open wb-prefix on ctrl-a — run scripts/herdr-app-config.sh.'
        for _mod in "$_app_home"/mods/wb-*; do
            [ -d "$_mod" ] || continue
            _report=$(herdr-app check "$_mod" 2>&1) || fail "Herdr app mod ${_mod##*/} fails herdr-app check: $(printf '%s' "$_report" | head -3 | tr '\n' ' ')"
        done
        if command -v hc >/dev/null 2>&1; then
            _missing=""
            while IFS= read -r _machine; do
                [ -n "$_machine" ] || continue
                hc exec --on "$_machine" --timeout 5 sh -c 'test -x "$HOME/.config/tmux/scripts/actions.sh"' >/dev/null 2>&1 || _missing="$_missing $_machine"
            done < <(hc machine ls --json 2>/dev/null | python3 -c 'import json, sys
try:
    for m in json.load(sys.stdin).get("machines", []): print(m.get("name", ""))
except Exception:
    pass')
            [ -z "$_missing" ] || warn "Workbench is not installed on:${_missing} — git, docker, top and the shell open there; install with: curl -sL https://raw.githubusercontent.com/irlm/workbench/main/install.sh | bash -s -- --server"
            unset _missing _machine
        fi
        echo '  Herdr app: prefix mod, keys and machines checked.'
    else
        echo '  Herdr app: installed but not configured from this repo (run scripts/herdr-app-config.sh).'
    fi
    unset _app_home _mod _report
fi
# ai:end
# The popups' Python: UTF-8 through a pipe (scripts/lib.sh sets PYTHONUTF8; without it a picker breaks on a
# pane title).
if python3 -c 'pass' >/dev/null 2>&1; then
    _spin=$'\xe2\x97\x90'
    _enc=$(printf '{"t":"%s"}' "$_spin" | python3 -c 'import json, sys; print(json.load(sys.stdin)["t"] == "◐")' 2>/dev/null)
    [ "$_enc" = True ] || fail 'Python does not read UTF-8 from a pipe (PYTHONUTF8 not in effect): open a new terminal, or check scripts/lib.sh is sourced.'
    # ai:begin
    python3 -c 'import curses' >/dev/null 2>&1 || warn 'Python has no curses: C-a $ shows the plain usage report (Windows: python -m pip install windows-curses).'
    command -v quota-axi >/dev/null 2>&1 || warn 'quota-axi missing: C-a $ has no live window data (npm install -g quota-axi).'
    # ai:end
    unset _spin _enc
else
    fail 'Python 3 missing (python3, or python on Windows): every picker needs it.'
fi
# ai:begin
if command -v claude >/dev/null 2>&1; then
    if command -v herdr >/dev/null 2>&1 && [ ! -f "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills/herdr/SKILL.md" ]; then
        warn 'Herdr skill for Claude Code not installed — run update.sh (install_herdr_skill).'
    fi
    # plain grep, not -q: under pipefail an early exit would look like no match
    if claude plugin list 2>/dev/null | grep 'model-router@' >/dev/null; then echo '  model-router: installed; dotup updates it and reloads the idle sessions.'; fi
fi
# ai:end
if [ "$failures" -gt 0 ]; then printf 'Health check: %s failure(s).\n' "$failures"; exit 1; fi
printf 'Health check: required tools and configuration passed.\n'
