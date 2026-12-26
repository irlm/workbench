#!/usr/bin/env bash
# Update configs/plugins and report every failed component.
set -uo pipefail
export GIT_TERMINAL_PROMPT=0 GIT_ASKPASS="" SSH_ASKPASS=""
TMUX_DIR="${TMUX_CONFIG_DIR:-$HOME/.config/tmux}"
# ai:begin
NVIM_DIR="${NVIM_CONFIG_DIR:-$HOME/.config/nvim}"
# ai:end
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
MODE=full; AUTO_FIX=0
# The branch this checkout follows.
BRANCH=main
# cpp:begin
#cpp: BRANCH=cpp
# cpp:end
for arg in "$@"; do
    case "$arg" in
        --quick|-q) MODE=quick ;;
        --check|-c) MODE=check ;;
        --fix|-f) AUTO_FIX=1 ;;
        --help|-h)
            printf '%s\n' 'update.sh [--quick | --check] [--fix]' \
                '  default: repos, tmux/Neovim plugins, gh extensions, managed brew upgrades' \
                '  --quick: repos and plugins (including Neovim); skip package upgrades' \
                '  --check: read-only repository and environment diagnostics' \
                '  --fix: repair missing required tools after updating'
            exit 0 ;;
        *) printf 'Unknown option: %s\n' "$arg" >&2; exit 2 ;;
    esac
done
failures=0
failed() { printf '  FAILED: %s\n' "$*" >&2; failures=$((failures + 1)); }
# Steps that did not run here, listed again in the summary so a passing run says what it left out.
skipped=""
skip() { printf '  SKIP: %s\n' "$*"; skipped="$skipped, ${*%%:*}"; }
# ai:begin
# The installed model-router widget's version, from the plugin list ("" when not installed).
router_version() { claude plugin list 2>/dev/null | sed -n '/model-router@/,/Version/s/.*Version: *//p' | head -1; }
# ai:end
update_repo() {
    local name=$1 dir=$2 remote head changes managed alias deleted_files _f _old branch=main
    [ "$name" != workbench ] || branch=$BRANCH
    printf '\n── %s ──\n' "$name"
    if [ ! -d "$dir/.git" ] && [ ! -f "$dir/.git" ]; then failed "$name repo missing — run install.sh"; return; fi
    remote=$(git -C "$dir" remote get-url origin 2>/dev/null) || { failed "$name has no origin remote"; return; }
    # Same rule as managed_remote in install-lib.sh, which is not loaded yet
    # here: the workbench repository was irlm/tmux until November 2026.
    managed=0
    for alias in "$name" $([ "$name" = workbench ] && echo tmux); do
        case "${remote%.git}" in
            "https://github.com/irlm/$alias"|"git@github.com:irlm/$alias"|"ssh://git@github.com/irlm/$alias") managed=1 ;;
        esac
    done
    [ "$managed" -eq 1 ] || { failed "$dir has a custom origin; update it manually"; return; }
    if [ "$MODE" = check ]; then
        head=$(git -C "$dir" -c http.lowSpeedLimit=100 -c http.lowSpeedTime=15 ls-remote origin "refs/heads/$branch" 2>/dev/null) || {
            failed "Cannot check $name origin"; return;
        }
        head=${head%%$'\t'*}
        if [ -z "$head" ]; then failed "$name origin has no $branch branch";
        elif [ "$(git -C "$dir" rev-parse HEAD)" = "$head" ]; then echo '  Up to date.';
        else printf '  Update available or local history differs; run dotup in %s.\n' "$dir"; fi
    else
        if [ "$name" = nvim ]; then
            changes=$(git -C "$dir" status --porcelain --untracked-files=normal) || {
                failed "$name status; existing files preserved"; return;
            }
            case "$changes" in
                ' M lazy-lock.json'|'M  lazy-lock.json'|'MM lazy-lock.json')
                    # Lazy sync rewrites this generated file. Keep both its index
                    # and working versions in Git before taking upstream's lock.
                    # One backup is kept: the earlier dotup stashes go first (22 had piled up by 2026-11-09).
                    while _old=$(git -C "$dir" stash list --format='%gd %gs' 2>/dev/null | awk '/dotup: generated Neovim lock/ {print $1; exit}') && [ -n "$_old" ]; do
                        git -C "$dir" stash drop "$_old" >/dev/null 2>&1 || break
                    done
                    if ! git -C "$dir" stash push -m "dotup: generated Neovim lock $(date -u +%Y%m%dT%H%M%SZ)" -- lazy-lock.json; then
                        failed "$name lock backup; existing files preserved"; return
                    fi
                    printf '  Backed up generated Neovim lock in its Git stash.\n'
                    ;;
            esac
        fi
        # All other local edits retain normal Git merge protection.
        git -C "$dir" -c http.lowSpeedLimit=100 -c http.lowSpeedTime=15 pull --ff-only origin "$branch" || failed "$name pull; resolve local changes in $dir"
        # A tracked file that went missing (a failed rewrite on Windows, a
        # stray delete) breaks every popup; nothing here is edited by hand.
        deleted_files=()
        while IFS= read -r _f; do [ -n "$_f" ] && deleted_files+=("$_f"); done < <(git -C "$dir" ls-files --deleted 2>/dev/null)
        if [ "${#deleted_files[@]}" -gt 0 ] && git -C "$dir" checkout -- "${deleted_files[@]}"; then printf '  Restored missing files: %s\n' "${deleted_files[*]}"; fi
    fi
}

# Re-exec the installed updater after a successful self-update, including curl use.
before=$(cksum "$TMUX_DIR/update.sh" 2>/dev/null) || before=""
update_repo workbench "$TMUX_DIR"
after=$(cksum "$TMUX_DIR/update.sh" 2>/dev/null) || after=""
if [ "$MODE" != check ] && [ "$failures" -eq 0 ] && [ -z "${DOTFILES_UPDATE_REEXEC:-}" ] &&
   { { [ "$SELF" = "$TMUX_DIR/update.sh" ] && [ "$before" != "$after" ]; } || [ ! -f "$0" ]; } &&
   [ -f "$TMUX_DIR/update.sh" ]; then
    DOTFILES_UPDATE_REEXEC=1 exec bash "$TMUX_DIR/update.sh" "$@"
fi
# A dev checkout may be used to repair an older installed copy.
ASSET_DIR=${SELF%/*}
[ -f "$ASSET_DIR/scripts/lib.sh" ] || ASSET_DIR="$TMUX_DIR"
# shellcheck source=scripts/lib.sh
source "$ASSET_DIR/scripts/lib.sh"
export TMUX_CONFIG_DIR="$TMUX_DIR"
for path in "$HOME/.local/bin" "$HOME/.cargo/bin" /opt/homebrew/bin /usr/local/bin \
    /opt/homebrew/opt/openjdk/bin /usr/local/opt/openjdk/bin \
    "$HOME/Library/Application Support/Coursier/bin" "$HOME/.local/share/coursier/bin"; do
    if [ -d "$path" ]; then
        case ":$PATH:" in *":$path:"*) ;; *) PATH="$PATH:$path" ;; esac
    fi
done
export PATH
profile=desktop
! wb_server_install || profile=server
# ai:begin
nvim_repo_ready=0
if [ -f "$NVIM_DIR/init.lua" ]; then
    # Neovim is the optional second editor: only an existing checkout is updated.
    before_nvim=$failures
    update_repo nvim "$NVIM_DIR"
    [ "$failures" -ne "$before_nvim" ] || nvim_repo_ready=1
fi
# ai:end

if [ "$MODE" = check ]; then
    "$ASSET_DIR/scripts/doctor.sh" || failed 'environment health check'
    [ "$failures" -eq 0 ] || exit 1
    echo 'Check complete (nothing changed).'
    exit 0
fi
private_dir "$TMUX_DATA_DIR" || exit 1
LOG_DIR="$TMUX_DATA_DIR/update-logs"
private_dir "$LOG_DIR" || exit 1
# shellcheck source=scripts/install-lib.sh
source "$ASSET_DIR/scripts/install-lib.sh"
printf '\n── Helix ──\n'
if install_helix_config "$ASSET_DIR/helix/config.toml"; then echo '  OK: config linked'; else failed 'Helix config link'; fi
! wb_cpp_enabled || link_qmlls
if install_clangd_config "$ASSET_DIR/clangd/config.yaml"; then echo '  OK: clangd config linked (C++23 where a folder has no compile flags)'; else failed 'clangd config link'; fi
# The managed shell file is generated; regenerate it so new defaults (EDITOR,
# tool paths) reach existing installs. Personal rc files only get the include.
managed_shell="$HOME/.config/tmux-user/shell.$(install_target_shell 2>/dev/null || echo none)"
if [ -f "$managed_shell" ]; then
    printf '\n── Shell integration ──\n'
    shell_profile=$(sed -n 's/^__TMUX_SHELL_ENV_LOADED=//p' "$managed_shell" | head -1)
    case "$shell_profile" in desktop|server|full) ;; *) shell_profile=$profile ;; esac
    if write_shell_integration "${managed_shell##*.}" "$shell_profile" "$managed_shell"; then echo "  OK: managed shell file ($shell_profile)"; else failed 'shell integration refresh'; fi
fi
run_logged() {
    local name=$1; shift
    if "$@" > "$LOG_DIR/$name.log" 2>&1; then printf '  OK: %s\n' "$name";
    else failed "$name (log: $LOG_DIR/$name.log)"; fi
}
printf '\n── tmux plugins ──\n'
TPM_DIR="$TMUX_DIR/plugins/tpm"
if [ ! -x "$TPM_DIR/tpm" ]; then
    mkdir -p "$TMUX_DIR/plugins"
    run_logged tpm-clone git clone --depth 1 https://github.com/tmux-plugins/tpm "$TPM_DIR"
fi
for action in install_plugins update_plugins clean_plugins; do
    if [ ! -x "$TPM_DIR/bin/$action" ]; then failed "$action unavailable — install TPM"; continue; fi
    args=(); [ "$action" != update_plugins ] || args=(all)
    run_logged "tmux-$action" "$TPM_DIR/bin/$action" ${args[@]+"${args[@]}"}
done
if tmux list-sessions >/dev/null 2>&1; then
    run_logged tmux-reload tmux source-file "$TMUX_DIR/tmux.conf"
fi
# ai:begin
if [ -f "$NVIM_DIR/init.lua" ] && command -v nvim >/dev/null 2>&1; then
    if [ "$nvim_repo_ready" -eq 1 ]; then
        run_logged nvim-plugins nvim --headless '+Lazy! sync' +qa
        if grep -F 'You have local changes' "$LOG_DIR/nvim-plugins.log" >/dev/null; then
            failed "Neovim plugins have local changes (log: $LOG_DIR/nvim-plugins.log)"
        fi
    else
        printf '  SKIP: nvim-plugins (repository update failed)\n'
    fi
fi
# Only an installed checkout that ships the Herdr template refreshes a config
# this repo generated; a hand-written Herdr config is left alone.
if [ -f "$TMUX_DIR/herdr/config.toml" ] && command -v herdr >/dev/null 2>&1 &&
   head -3 "${HERDR_CONFIG_PATH:-$HOME/.config/herdr/config.toml}" 2>/dev/null | grep -E 'Generated by irlm/(workbench|tmux)' >/dev/null; then
    printf '\n── Herdr ──\n'
    # The binary first: an old Herdr rejects the config it would be handed.
    # Herdr refuses to update itself from inside one of its panes, so from
    # there this is a note, not a failure.
    if [ "$MODE" = full ] || herdr_too_old >/dev/null; then
        if [ "${HERDR_ENV:-}" = 1 ]; then
            skip "herdr-update: Herdr $(herdr_version) $(herdr_latest_note); run \`herdr update\` from a terminal outside Herdr, a running session keeps its binary"
        else
            run_logged herdr-update herdr update
        fi
    fi
    run_logged herdr-config bash "$ASSET_DIR/scripts/herdr-config.sh"
    install_herdr_skill || printf '  NOTE: the Herdr skill for Claude Code was not installed (claude not on PATH, or ~/.claude not writable)\n'
fi
# The Herdr app: its workbench files are refreshed where this repo put them
# (the prefix mod marks a configured home). herdr-core is updated in a full
# run, from outside the app (a running core keeps its binary).
if command -v herdr-app >/dev/null 2>&1 && [ -d "${HERDR_APP_HOME:-$HOME/.config/herdr-app}/mods/wb-prefix" ]; then
    printf '\n── Herdr app ──\n'
    if [ "$MODE" = full ] && command -v hc >/dev/null 2>&1; then
        if [ -n "${HC_TERMINAL_ID:-}" ]; then
            skip "hc-update: run \`hc update\` from a terminal outside the Herdr app; the app updates itself"
        else
            run_logged hc-update hc update
        fi
    fi
    run_logged herdr-app-config bash "$ASSET_DIR/scripts/herdr-app-config.sh"
fi
if [ "$profile" != server ] && command -v gh >/dev/null 2>&1; then
    if gh extension list 2>/dev/null | grep -F 'dlvhdr/gh-dash' >/dev/null; then
        run_logged gh-extensions gh extension upgrade --all
    else run_logged gh-dash gh extension install dlvhdr/gh-dash; fi
fi
# An installed model-router plugin follows its marketplace in a full update
# (install.sh --router put it there); the new version loads when Claude Code restarts.
if [ "$MODE" = full ] && command -v claude >/dev/null 2>&1 && claude plugin list 2>/dev/null | grep -q 'model-router@'; then
    router_before=$(router_version)
    run_logged model-router-marketplace claude plugin marketplace update model-router
    # Claude Code has reported "Successfully updated" while keeping a stale clone (2026-11-09): the clone's
    # commit is checked against GitHub and fast-forwarded when behind, so the plugin update sees the new version.
    router_clone=$(python3 -c 'import json, os, sys
try:
    print(json.load(open(sys.argv[1], encoding="utf-8-sig"))["model-router"]["installLocation"])
except Exception:
    pass' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/known_marketplaces.json" 2>/dev/null)
    if [ -n "$router_clone" ] && [ -d "$router_clone/.git" ]; then
        upstream=$(git ls-remote https://github.com/irlm/model-router HEAD 2>/dev/null | cut -f1)
        if [ -n "$upstream" ] && [ "$(git -C "$router_clone" rev-parse HEAD 2>/dev/null)" != "$upstream" ]; then
            printf '  model-router marketplace clone is behind GitHub: pulling\n'
            run_logged model-router-clone-pull git -C "$router_clone" pull --ff-only
        fi
    fi
    run_logged model-router-plugin claude plugin update model-router@model-router
    # A new version reaches every idle Claude Code session under Herdr at once (scripts/reload-agents.sh);
    # the busy ones are named in the log, to reload by hand.
    if [ "$(router_version)" != "$router_before" ] && command -v herdr >/dev/null 2>&1; then
        printf '  model-router %s -> %s\n' "${router_before:-none}" "$(router_version)"
        run_logged reload-agents bash "$ASSET_DIR/scripts/reload-agents.sh"
    fi
fi
# ai:end
if [ "$MODE" = full ] && command -v brew >/dev/null 2>&1; then
    run_logged brew-update brew update --quiet
    outdated=$(brew outdated --quiet) || { failed 'brew outdated'; outdated=""; }
    packages=()
    while IFS= read -r pkg; do
        [ -n "$pkg" ] || continue
        if brew_tools "$profile" | grep -Fx "$pkg" >/dev/null; then packages+=("$pkg"); fi
    done <<< "$outdated"
    [ "${#packages[@]}" -eq 0 ] || run_logged brew-upgrade brew upgrade "${packages[@]}"
fi
missing=""
while IFS= read -r tool; do
    command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
done < <(managed_tools "$profile")
if [ -n "$missing" ]; then
    printf 'Required tools missing:%s\n' "$missing"
    answer=n
    if [ "$AUTO_FIX" -eq 1 ]; then answer=y;
    elif [ -t 0 ]; then read -rp 'Repair missing tools now? [y/N] ' answer; fi
    case "$answer" in
        y|Y) args=(); [ "$profile" != server ] || args=(--server)
            run_logged repair bash "$TMUX_DIR/install.sh" ${args[@]+"${args[@]}"} ;;
        *) failed 'missing required tools; run update.sh --fix' ;;
    esac
fi
"$ASSET_DIR/scripts/doctor.sh" || failed 'environment health check'
if [ "$failures" -gt 0 ]; then
    printf '\nUpdate incomplete: %s component(s) failed. Logs: %s\n' "$failures" "$LOG_DIR"
    exit 1
fi
if [ -n "$skipped" ]; then
    printf '\nAll requested updates and required health checks passed; skipped here:%s. Logs: %s\n' "${skipped#,}" "$LOG_DIR"
else
    printf '\nAll requested updates and required health checks passed. Logs: %s\n' "$LOG_DIR"
fi
