#!/usr/bin/env bash
# Shared installer behavior. Safe to source without installing anything.
# lib.sh (runtime paths, shared helpers) comes along when it is
# beside this file; the curl bootstraps download both.
if ! type wb_backend >/dev/null 2>&1 && [ -f "${BASH_SOURCE[0]%/*}/lib.sh" ]; then
    # shellcheck source=scripts/lib.sh
    source "${BASH_SOURCE[0]%/*}/lib.sh"
fi
install_target_shell() {
    local login_shell=${SHELL:-/bin/bash}
    case "${TMUX_TARGET_SHELL:-${login_shell##*/}}" in
        bash|zsh) printf '%s\n' "${TMUX_TARGET_SHELL:-${login_shell##*/}}" ;;
        *) echo 'Supported target shells: bash, zsh (set TMUX_TARGET_SHELL).' >&2; return 1 ;;
    esac
}

shell_rc_file() {
    local target
    target=$(install_target_shell) || return 1
    if [ "$target" = zsh ]; then
        printf '%s\n' "$HOME/.zshrc"
    else
        # Bash interactive panes read .bashrc, even when a login profile exists.
        printf '%s\n' "$HOME/.bashrc"
    fi
}

# The workbench repository was irlm/tmux until November 2026; checkouts that
# still point at the old name are managed too (GitHub redirects it).
managed_remote() {
    local remote=${1%.git} name=${2%.git} alias
    for alias in "$name" $([ "$name" = workbench ] && echo tmux); do
        case "$remote" in
            "https://github.com/irlm/$alias"|"git@github.com:irlm/$alias"|"ssh://git@github.com/irlm/$alias") return 0 ;;
        esac
    done
    return 1
}

clone_config() {
    local name=${1%.git} dest=$2 remote stage backup
    local -a branch_args=()
    # cpp:begin
    #cpp: branch_args=(--branch cpp --single-branch)
    # cpp:end
    if [ -d "$dest/.git" ] || [ -f "$dest/.git" ]; then
        remote=$(git -C "$dest" remote get-url origin 2>/dev/null) || remote=""
        # cpp:begin
        #cpp: # A checkout of another branch is not this flavour: it is moved aside and cloned anew.
        #cpp: if [ "$(git -C "$dest" rev-parse --abbrev-ref HEAD 2>/dev/null)" != cpp ]; then
        #cpp:     remote=""; printf 'The checkout in %s follows another branch; it is replaced by the cpp branch. Delete the saved copy named below.\n' "$dest"
        #cpp: fi
        # cpp:end
        if managed_remote "$remote" "$name"; then
            git -C "$dest" pull --ff-only
            return
        fi
    fi
    mkdir -p "$(dirname "$dest")"
    stage=$(mktemp -d "${dest}.stage.XXXXXX") || return 1
    # WB_CLONE_SOURCE: another place to clone from, for the checks that install a tree before it is published.
    if ! git clone ${branch_args[@]+"${branch_args[@]}"} "${WB_CLONE_SOURCE:-https://github.com/irlm/$name.git}" "$stage"; then
        rm -rf -- "$stage"
        return 1
    fi
    backup=""
    if [ -e "$dest" ] || [ -L "$dest" ]; then
        backup="${dest}.backup.$(date +%Y%m%d-%H%M%S).${stage##*.}"
        if ! mv -- "$dest" "$backup"; then rm -rf -- "$stage"; return 1; fi
        printf 'Previous config saved to %s\n' "$backup"
    fi
    if ! mv -- "$stage" "$dest"; then
        [ -z "$backup" ] || mv -- "$backup" "$dest"
        return 1
    fi
}

# Emit integration for the chosen shell. User rc files source this managed file.
write_shell_integration() {
    local target=$1 profile=${2:-desktop} dest=$3
    {
        printf '# Managed tmux integration; keep personal settings in your shell rc.\n'
        printf '[ "${__TMUX_SHELL_ENV_LOADED:-}" != "%s" ] || return 0\n__TMUX_SHELL_ENV_LOADED=%s\n' "$profile" "$profile"
        printf 'export PATH="$HOME/.local/bin:$PATH"\n'
        cat <<'PATH_BLOCK'
for _tool_path in /opt/homebrew/opt/openjdk/bin /usr/local/opt/openjdk/bin "$HOME/Library/Application Support/Coursier/bin" "$HOME/.local/share/coursier/bin"; do
    if [ -d "$_tool_path" ]; then
        case ":$PATH:" in *":$_tool_path:"*) ;; *) PATH="$_tool_path:$PATH" ;; esac
    fi
done
unset _tool_path
PATH_BLOCK
        if [ "$profile" = full ]; then
            printf '[ ! -f "$HOME/.config/tmux/shell/full.%s" ] || . "$HOME/.config/tmux/shell/full.%s"\n' "$target" "$target"
        elif [ "$profile" = server ]; then
            if [ "$target" = zsh ]; then
                printf '[ ! -f "$HOME/.config/tmux/scripts/prompt.zsh" ] || . "$HOME/.config/tmux/scripts/prompt.zsh"\n'
            else
                printf '[ ! -f "$HOME/.config/tmux/scripts/prompt.sh" ] || . "$HOME/.config/tmux/scripts/prompt.sh"\n'
            fi
        else
            printf '_tmux_prompt="${TMUX_THEME_DIR:-$HOME/.config/tmux-user}/prompt.omp.json"\n'
            printf '[ -f "$_tmux_prompt" ] || _tmux_prompt="$HOME/.config/tmux/nord.omp.json"\n'
            printf 'command -v oh-my-posh >/dev/null 2>&1 && eval "$(oh-my-posh init %s --config "$_tmux_prompt")"\nunset _tmux_prompt\n' "$target"
        fi
        if [ "$profile" != full ]; then
            printf 'command -v zoxide >/dev/null 2>&1 && eval "$(zoxide init %s)"\n' "$target"
        fi
        printf 'if [ -z "${EDITOR:-}" ]; then for _ed in hx nvim vim vi; do command -v "$_ed" >/dev/null 2>&1 && EDITOR=$_ed && break; done; unset _ed; fi\nexport EDITOR VISUAL="${VISUAL:-$EDITOR}"\n'
        printf "alias dotup='~/.config/tmux/update.sh'\nalias dotcheck='~/.config/tmux/update.sh --check'\n"
        printf '[ ! -f "$HOME/.config/tmux/shell/theme-env.sh" ] || . "$HOME/.config/tmux/shell/theme-env.sh"\n'
        printf 'true\n'
    } > "$dest"
}

append_shell_include() {
    local rc=$1 target=$2 backup
    if ! grep -F 'tmux-user/shell.' "$rc" >/dev/null 2>&1; then
        if [ -f "$rc" ]; then
            backup=$(mktemp "${rc}.backup.XXXXXX")
            cp -p "$rc" "$backup"
        fi
        printf '\n# tmux environment\n[ ! -f "$HOME/.config/tmux-user/shell.%s" ] || . "$HOME/.config/tmux-user/shell.%s"\n' "$target" "$target" >> "$rc"
    fi
}

install_shell_integration() {
    local profile=${1:-desktop} target rc managed login candidate
    target=$(install_target_shell) || return 1
    rc=$(shell_rc_file) || return 1
    mkdir -p "$HOME/.config/tmux-user"
    managed="$HOME/.config/tmux-user/shell.$target"
    write_shell_integration "$target" "$profile" "$managed"
    append_shell_include "$rc" "$target"
    if [ "$target" = bash ]; then
        # Login shells read only the first of these files; don't mask .profile.
        login="$HOME/.bash_profile"
        for candidate in "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile"; do
            if [ -f "$candidate" ]; then login="$candidate"; break; fi
        done
        append_shell_include "$login" bash
    fi
    printf 'Shell integration: %s (%s)\n' "$rc" "$target"
    legacy_shell_lines "$rc" || true
}

# Installs before November 2026 pasted the full shell setup into the rc file
# itself. With the managed include beside it, those lines run twice (two
# fastfetch banners, two prompt inits). Print which lines to remove.
legacy_shell_lines() {
    local rc=$1 lines
    [ -f "$rc" ] || return 0
    lines=$(grep -nE 'fastfetch -l small|oh-my-posh init|zoxide init' "$rc" | cut -d: -f1 | tr '\n' ' ')
    [ -n "$lines" ] || return 0
    printf 'Note: %s still has the older inline setup on line(s) %s; the managed shell file now provides it. Remove those lines to stop the banner and prompt loading twice.\n' "$rc" "${lines% }"
    return 1
}

# tools.tsv scopes: all, desktop (not on servers) and nvim (only when the
# optional Neovim config is wanted or already checked out, never on servers).
tool_in_scope() {
    local profile=$1 scope=$2
    case "$scope" in
        all) return 0 ;;
        desktop) [ "$profile" != server ] ;;
        nvim) [ "$profile" != server ] && { [ "${WANT_NVIM:-0}" = 1 ] || [ -f "${NVIM_CONFIG_DIR:-$HOME/.config/nvim}/init.lua" ]; } ;;
        cpp) [ "$profile" != server ] && [ "${WANT_CPP:-0}" = 1 ] ;;
        *) return 1 ;;
    esac
}

install_brew_tools() {
    local profile=$1 assets=$2 command formula _ scope
    while IFS=$'\t' read -r command formula _ scope _; do
        [ "$command" != command ] || continue
        tool_in_scope "$profile" "${scope%$'\r'}" || continue
        [ "$formula" != - ] || continue
        command -v "$command" >/dev/null 2>&1 || brew install "$formula"
    done < "$assets/tools.tsv"
}

install_tmux_plugins() {
    local dir=$1 tpm="$1/plugins/tpm" action
    if [ ! -x "$tpm/tpm" ]; then
        mkdir -p "$dir/plugins"
        [ ! -e "$tpm" ] || mv -- "$tpm" "$tpm.backup.$(date +%Y%m%d-%H%M%S)"
        git clone --depth 1 https://github.com/tmux-plugins/tpm "$tpm" || return 1
    fi
    if ! tmux list-sessions >/dev/null 2>&1; then
        printf 'TPM is ready. Start tmux and press C-a I to install plugins.\n'
        return 0
    fi
    tmux set-environment -g TMUX_PLUGIN_MANAGER_PATH "$dir/plugins"
    for action in install_plugins update_plugins clean_plugins; do
        if [ "$action" = update_plugins ]; then "$tpm/bin/$action" all || return 1;
        else "$tpm/bin/$action" || return 1; fi
    done
}

check_install_tools() {
    local profile=$1 assets=$2 command _ scope missing=""
    while IFS=$'\t' read -r command _ _ scope _; do
        [ "$command" != command ] || continue
        tool_in_scope "$profile" "${scope%$'\r'}" || continue
        command -v "$command" >/dev/null 2>&1 || missing="$missing $command"
    done < "$assets/tools.tsv"
    if [ -n "$missing" ]; then
        printf 'Install incomplete. Required tools missing:%s\nRun ~/.config/tmux/update.sh --fix after resolving the errors above.\n' "$missing" >&2
        return 1
    fi
}

# A GitHub API reply. WB_GITHUB_TOKEN, when set, lifts the hourly limit
# GitHub puts on unsigned requests from one address (a read-only token is
# enough). It is taken out of the environment here, so no program this
# install starts inherits it, and it reaches curl through a config on a file
# descriptor, never as an argument.
_wb_github_token="${WB_GITHUB_TOKEN:-}"
unset WB_GITHUB_TOKEN
github_api() {   # <path under api.github.com>
    curl -fsSL --config <(if [ -n "$_wb_github_token" ]; then printf 'header = "Authorization: Bearer %s"\n' "$_wb_github_token"; fi) "https://api.github.com/$1"
}

# Helix: the managed editor. One archive carries the binary and its runtime,
# so Linux takes the GitHub release into ~/.local/share/helix; macOS uses brew.
install_helix_linux() {
    command -v hx >/dev/null 2>&1 && return 0
    local arch url tmp
    arch=$(uname -m)
    echo "  Installing Helix from GitHub (helix-editor/helix)..."
    url=$(github_api repos/helix-editor/helix/releases/latest \
        | grep browser_download_url | grep -E "helix-[0-9.]+-${arch}-linux\.tar\.xz\"" | head -1 | cut -d '"' -f 4) || true
    [ -n "$url" ] || { echo "    Could not find a Helix release for $arch" >&2; return 1; }
    tmp=$(mktemp -d)
    if ! curl -fsSL "$url" | tar xJ -C "$tmp" --strip-components=1; then rm -rf "$tmp"; return 1; fi
    [ -x "$tmp/hx" ] || { echo '    Helix archive had no hx binary' >&2; rm -rf "$tmp"; return 1; }
    # A bare account has no ~/.local/share yet.
    mkdir -p "$HOME/.local/share" "$HOME/.local/bin" || { rm -rf "$tmp"; return 1; }
    rm -rf "$HOME/.local/share/helix.new"
    mv "$tmp" "$HOME/.local/share/helix.new" || { echo '    Could not move Helix into ~/.local/share' >&2; rm -rf "$tmp"; return 1; }
    rm -rf "$HOME/.local/share/helix"; mv "$HOME/.local/share/helix.new" "$HOME/.local/share/helix" || return 1
    ln -sfn "$HOME/.local/share/helix/hx" "$HOME/.local/bin/hx"
    echo '    hx installed to ~/.local/bin (runtime in ~/.local/share/helix)'
}

# Link this repo's Helix config; a hand-written one is backed up first.
install_helix_config() {
    local source=$1 dest="${HELIX_CONFIG_HOME:-${XDG_CONFIG_HOME:-$HOME/.config}/helix}/config.toml"
    [ -f "$source" ] || return 0
    mkdir -p "$(dirname "$dest")"
    if [ -L "$dest" ] && [ "$(readlink "$dest")" = "$source" ]; then
        :   # already linked; the language settings below are still looked at
    else
        if [ ! -L "$dest" ] && [ -f "$dest" ] && ! head -3 "$dest" | grep -qE 'Managed by irlm/(workbench|tmux)'; then
            mv -- "$dest" "$dest.backup.$(date +%Y%m%d-%H%M%S)"
            printf 'Previous Helix config saved beside it as a .backup file\n'
        fi
        ln -sfn "$source" "$dest"
    fi
    # The C++ and QML language settings, where the C++ actions are on.
    local languages="${source%/*}/languages.toml" root="${source%/*/*}" target="${dest%/*}/languages.toml"
    [ -f "$languages" ] || return 0
    if [ "$(cat "$root/FLAVOUR" 2>/dev/null)" = cpp ] || grep -qx 'cpp=on' "${TMUX_THEME_DIR:-$HOME/.config/tmux-user}/options.env" 2>/dev/null; then
        if [ -f "$target" ] && [ ! -L "$target" ]; then
            mv -- "$target" "$target.backup.$(date +%Y%m%d-%H%M%S)"
            printf 'Previous Helix languages.toml saved beside it as a .backup file\n'
        fi
        ln -sfn "$languages" "$target"
    fi
}

# Link this repo's clangd user config (the C++ standard for folders without a
# compilation database); a hand-written one is backed up first. clangd reads
# ~/Library/Preferences on macOS and XDG elsewhere.
clangd_config_path() {
    if [ -n "${CLANGD_CONFIG_HOME:-}" ]; then printf '%s/config.yaml\n' "$CLANGD_CONFIG_HOME"
    elif [ "$(uname -s)" = Darwin ]; then printf '%s/Library/Preferences/clangd/config.yaml\n' "$HOME"
    else printf '%s/clangd/config.yaml\n' "${XDG_CONFIG_HOME:-$HOME/.config}"
    fi
}
install_clangd_config() {
    local source=$1 dest; dest=$(clangd_config_path)
    [ -f "$source" ] || return 0
    mkdir -p "$(dirname "$dest")"
    if [ -L "$dest" ]; then
        [ "$(readlink "$dest")" = "$source" ] && return 0
    elif [ -f "$dest" ] && ! head -3 "$dest" | grep -q 'Managed by irlm/workbench'; then
        mv -- "$dest" "$dest.backup.$(date +%Y%m%d-%H%M%S)"
        printf 'Previous clangd config saved beside it as a .backup file\n'
    fi
    ln -sfn "$source" "$dest"
}

# ai:begin
# Herdr: render this repo's config and plugin for it and wire the agent
# integrations. Installs Herdr itself when wanted (desktops by default).
install_herdr_workbench() {
    local assets=$1 want=${2:-0} agent
    if ! command -v herdr >/dev/null 2>&1; then
        [ "$want" = 1 ] || return 0
        echo "Installing Herdr (https://herdr.dev)..."
        if ! curl -fsSL https://herdr.dev/install.sh | sh; then
            echo '  Herdr install failed; see https://herdr.dev/tui/docs/install/' >&2
            return 1
        fi
        [ -d "$HOME/.local/bin" ] && case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) PATH="$HOME/.local/bin:$PATH" ;; esac
        command -v herdr >/dev/null 2>&1 || { echo '  herdr is not on PATH yet; open a new shell and rerun install.sh --herdr' >&2; return 1; }
    fi
    if message=$(herdr_too_old); then
        printf '%s\n  Updating Herdr...\n' "$message"
        herdr update >/dev/null 2>&1 || { echo '  herdr update failed; run it by hand, then rerun install.sh' >&2; return 1; }
        hash -r 2>/dev/null
        if message=$(herdr_too_old); then printf '%s\n' "$message" >&2; return 1; fi
        echo '  A Herdr that was already running keeps the old binary: detach (prefix q) and start herdr again.'
    fi
    bash "$assets/scripts/herdr-config.sh" || return 1
    for agent in claude codex; do
        command -v "$agent" >/dev/null 2>&1 || continue
        herdr integration install "$agent" >/dev/null 2>&1 && printf 'Herdr integration: %s\n' "$agent"
    done
    install_herdr_skill
}

# The Herdr app (herdr.dev, herdr-app + herdr-core): install it when wanted
# (desktops by default) and put this repo's prefix mod, keys, layout and
# themes in its home. An app that is already there is configured either way.
install_herdr_app_workbench() {
    local assets=$1 want=${2:-0}
    if ! command -v herdr-app >/dev/null 2>&1; then
        [ "$want" = 1 ] || return 0
        echo "Installing the Herdr app (https://herdr.dev)..."
        if ! curl -fsSL https://releases.herdr.dev/app/install.sh | sh; then
            echo '  Herdr app install failed; see https://herdr.dev' >&2
            return 1
        fi
        [ -d "$HOME/.local/bin" ] && case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) PATH="$HOME/.local/bin:$PATH" ;; esac
        command -v herdr-app >/dev/null 2>&1 || { echo '  herdr-app is not on PATH yet; open a new shell and rerun install.sh --herdr-app' >&2; return 1; }
    fi
    bash "$assets/scripts/herdr-app-config.sh" || return 1
}

# quota-axi (npm) reads the live rate-limit windows that C-a $ shows beside
# the transcript totals. Node is a --full toolchain, so this only installs
# where npm already exists; the popup says what is missing otherwise.
install_quota_axi() {
    command -v quota-axi >/dev/null 2>&1 && return 0
    if command -v npm >/dev/null 2>&1; then
        echo "  Installing quota-axi (live LLM limits for C-a \$)..."
        npm install -g quota-axi >/dev/null 2>&1 && return 0
        echo "  Skipped quota-axi (npm install -g quota-axi failed)"
    else
        echo "  Live LLM limits (C-a \$) need Node: install it, then npm install -g quota-axi"
    fi
    return 0
}

# model-router (github.com/irlm/model-router): a Claude Code plugin that
# routes agent calls to the model each kind of work needs and shows what a
# session's context costs. Opt-in (--router): it changes how Claude Code
# behaves, so nothing installs it by default.
install_model_router() {
    command -v claude >/dev/null 2>&1 || { echo "  model-router skipped: the claude CLI is not installed"; return 0; }
    if claude plugin list 2>/dev/null | grep -q 'model-router@'; then
        echo "  model-router already installed (update: claude plugin update model-router@model-router)"; return 0
    fi
    echo "  Installing the model-router plugin for Claude Code..."
    claude plugin marketplace add irlm/model-router >/dev/null 2>&1 || true   # already added is fine
    if claude plugin install model-router@model-router --yes >/dev/null 2>&1; then
        echo "  model-router installed: restart Claude Code, then /router"
    else
        echo "  model-router not installed; in a Claude Code session run: /plugin install model-router --marketplace irlm/model-router"
    fi
    return 0
}

# Herdr's own skill file for Claude Code: with it, a Claude running in a
# Herdr pane can split panes, start a helper agent beside itself, prompt it
# and wait for it. Only Herdr's copy is written or refreshed; a file the
# user changed is left alone.
install_herdr_skill() {
    local dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills/herdr" fresh
    command -v claude >/dev/null 2>&1 && command -v herdr >/dev/null 2>&1 || return 0
    fresh=$(herdr --skill 2>/dev/null) && [ -n "$fresh" ] || return 0
    if [ -f "$dir/SKILL.md" ]; then
        [ "$(cat "$dir/SKILL.md")" != "$fresh" ] || return 0
        grep -q 'Control Herdr, a terminal multiplexer' "$dir/SKILL.md" || return 0
    fi
    mkdir -p "$dir" && printf '%s\n' "$fresh" > "$dir/SKILL.md" && printf 'Herdr skill for Claude Code: %s\n' "$dir/SKILL.md"
}

# ai:end

# The Nerd Font every glyph in the status lines, popups and prompts assumes.
# macOS: Homebrew cask, else a per-user copy; Linux: ~/.local/share/fonts;
# WSL: the font belongs to the Windows side. Nothing happens when it exists.
ensure_nerd_font() {
    local version=v3.3.0 dir tmp
    case "$(uname -s)" in
        Darwin)
            if brew list --cask font-jetbrains-mono-nerd-font >/dev/null 2>&1 || ls "$HOME/Library/Fonts"/JetBrainsMono*Nerd* >/dev/null 2>&1; then
                echo "Nerd Font: JetBrains Mono already installed"; return 0
            fi
            echo "Installing JetBrains Mono Nerd Font..."
            brew install --cask font-jetbrains-mono-nerd-font >/dev/null 2>&1 && return 0
            dir="$HOME/Library/Fonts" ;;
        *)
            if grep -qi microsoft /proc/version 2>/dev/null; then
                echo "WSL: install 'JetBrainsMono Nerd Font' on the Windows side and pick it in your terminal."; return 0
            fi
            if fc-list 2>/dev/null | grep -qi 'JetBrainsMono Nerd'; then echo "Nerd Font: JetBrains Mono already installed"; return 0; fi
            echo "Installing JetBrains Mono Nerd Font..."
            dir="$HOME/.local/share/fonts/JetBrainsMonoNerdFont" ;;
    esac
    mkdir -p "$dir" || return 1
    tmp=$(mktemp) || return 1
    if curl -fsSL "https://github.com/ryanoasis/nerd-fonts/releases/download/$version/JetBrainsMono.zip" -o "$tmp" && unzip -qo "$tmp" '*.ttf' -d "$dir"; then
        rm -f "$tmp"; command -v fc-cache >/dev/null 2>&1 && fc-cache -f "$dir" >/dev/null 2>&1
        echo "Nerd Font installed to $dir"
    else
        rm -f "$tmp"; echo "Nerd Font not installed; get JetBrainsMono from https://github.com/ryanoasis/nerd-fonts/releases" >&2; return 1
    fi
}

# Point the terminal at it where the terminal keeps a plain config file and
# has no font of its own yet (Ghostty); other terminals are told.
configure_terminal_font() {
    local ghostty="${XDG_CONFIG_HOME:-$HOME/.config}/ghostty/config"
    if [ -f "$ghostty" ] || [ -d "/Applications/Ghostty.app" ] || command -v ghostty >/dev/null 2>&1; then
        if [ -f "$ghostty" ] && grep -qE '^\s*font-family\s*=' "$ghostty"; then
            echo "Ghostty: keeps its own font ($(grep -E '^\s*font-family\s*=' "$ghostty" | head -1 | sed 's/.*= *//'))"
        else
            mkdir -p "$(dirname "$ghostty")" && printf 'font-family = JetBrainsMono Nerd Font\n' >> "$ghostty" && echo "Ghostty: font set to JetBrains Mono Nerd Font in $ghostty"
        fi
    else
        echo "Set your terminal's font to 'JetBrainsMono Nerd Font' (iTerm2, kitty and WezTerm each in their own settings)."
    fi
}

# ─── Linux packages ──────────────────────────────────────
# The package manager of this Linux: apt, dnf, pacman, zypper, or nothing.
linux_pm() {
    local pm
    for pm in apt-get dnf pacman zypper; do
        command -v "$pm" >/dev/null 2>&1 && { printf '%s\n' "${pm%-get}"; return 0; }
    done
    return 1
}

# root, sudo, or nothing: without either, packages are reported, not installed.
linux_sudo() {
    if [ "$(id -u)" = 0 ]; then return 0; fi
    command -v sudo >/dev/null 2>&1 || return 1
    printf 'sudo\n'
}

# Whether the package database already has this package (by its exact name).
linux_package_present() {   # <package manager> <package>
    case "$1" in
        apt) dpkg -s "$2" >/dev/null 2>&1 ;;
        dnf|zypper) rpm -q "$2" >/dev/null 2>&1 ;;
        pacman) pacman -Qq "$2" >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
}

# Install packages one at a time, so a name this distribution does not have
# costs that package only. A package already present is left alone, so an
# account that cannot use sudo is not told that it is missing. The ones that could not be installed are added to
# WB_PACKAGES_MISSING and named; the status is 0 either way.
WB_PACKAGES_MISSING=""
linux_install() {   # <package>...
    local pm sudo package
    pm=$(linux_pm) || { printf '  No known package manager: install by hand: %s\n' "$*"; WB_PACKAGES_MISSING="$WB_PACKAGES_MISSING $*"; return 0; }
    sudo=$(linux_sudo) || { printf '  No root and no sudo: ask for these packages: %s\n' "$*"; WB_PACKAGES_MISSING="$WB_PACKAGES_MISSING $*"; return 0; }
    for package in "$@"; do
        ! linux_package_present "$pm" "$package" || continue
        case "$pm" in
            apt) $sudo apt-get install -y -qq "$package" >/dev/null 2>&1 ;;
            dnf) $sudo dnf install -y -q "$package" >/dev/null 2>&1 ;;
            pacman) $sudo pacman -S --noconfirm --needed "$package" >/dev/null 2>&1 ;;
            zypper) $sudo zypper --non-interactive install "$package" >/dev/null 2>&1 ;;
        esac || { printf '  Not installed: %s (no such package here, its repository is off, or sudo was refused)\n' "$package"; WB_PACKAGES_MISSING="$WB_PACKAGES_MISSING $package"; }
    done
    return 0
}

# RHEL and its rebuilds keep part of what is needed outside the base
# repositories: CRB (ninja-build, development headers) and EPEL. Both are
# turned on where that is possible without a subscription-only repository;
# where it is not, the packages that needed them are reported as missing.
linux_enable_el_repos() {
    local sudo version
    [ -r /etc/os-release ] || return 0
    # Fedora itself needs neither; "rhel" is the ID, or in ID_LIKE of its rebuilds.
    # (No case inside $( ): the bash 3.2 of macOS cannot parse one.)
    local id like
    id=$(sed -n 's/^ID=//p' /etc/os-release | tr -d '"')
    like=$(sed -n 's/^ID_LIKE=//p' /etc/os-release | tr -d '"')
    version=$(sed -n 's/^VERSION_ID=//p' /etc/os-release | tr -d '"'); version=${version%%.*}
    [ "$id" != fedora ] || return 0
    case " $id $like " in *" rhel "*) ;; *) return 0 ;; esac
    [ -n "$version" ] || return 0
    sudo=$(linux_sudo) || return 0
    echo "  RHEL $version family: enabling CRB and EPEL where available..."
    if ! rpm -q epel-release >/dev/null 2>&1; then
        $sudo dnf install -y -q epel-release >/dev/null 2>&1 ||
            $sudo dnf install -y -q "https://dl.fedoraproject.org/pub/epel/epel-release-latest-$version.noarch.rpm" >/dev/null 2>&1 ||
            echo '    EPEL could not be enabled; some tools will come as release binaries or be reported missing.'
    fi
    $sudo dnf config-manager --set-enabled crb >/dev/null 2>&1 ||
        $sudo dnf config-manager --set-enabled powertools >/dev/null 2>&1 ||
        $sudo subscription-manager repos --enable "codeready-builder-for-rhel-$version-$(uname -m)-rpms" >/dev/null 2>&1 ||
        echo '    CRB could not be enabled (it needs dnf-plugins-core, or a registered system); ninja-build may be reported missing.'
    return 0
}

# What the desktop install needs from the distribution; the rest comes as
# release binaries (install.sh).
install_linux_base() {
    local pm; pm=$(linux_pm) || { echo '  No known package manager: install curl, git, tmux, python3, w3m, jq, xz and unzip by hand.'; return 0; }
    case "$pm" in
        apt) sudo apt-get update -qq; linux_install git tmux python3 w3m jq xz-utils unzip ;;
        dnf) linux_enable_el_repos; linux_install git tmux python3 w3m jq xz unzip tar bzip2 fontconfig ;;
        pacman) linux_install git tmux python w3m jq xz unzip ;;
        zypper) linux_install git tmux python3 w3m jq xz unzip ;;
    esac
    # Only when there is none: RHEL images carry curl-minimal, which the curl package conflicts with.
    command -v curl >/dev/null 2>&1 || linux_install curl
}

# A tool its GitHub release did not provide (the API's hourly limit for
# unsigned requests, an asset that was renamed) comes from the distribution
# where that packages it.
install_linux_fallbacks() {   # <command:package>...
    local pair
    for pair in "$@"; do
        command -v "${pair%%:*}" >/dev/null 2>&1 && continue
        echo "  ${pair%%:*}: no release binary; trying the distribution's ${pair#*:} package..."
        linux_install "${pair#*:}"
    done
}

# The C++ toolchain of the cpp scope: compiler, CMake, Ninja, gdb, clangd
# with clang-format and clang-tidy, ccache.
install_cpp_tools() {
    echo "Installing the C++ tools (cmake, ninja, gdb, clangd, clang-format, clang-tidy, ccache)..."
    if [ "$(uname -s)" = Darwin ]; then
        local formula
        for formula in cmake ninja ccache llvm clang-format; do brew list "$formula" >/dev/null 2>&1 || brew install "$formula" || true; done
        echo '  gdb is not set up on macOS (it needs a signed binary); lldb is there, the debug key needs gdb.'
        return 0
    fi
    case "$(linux_pm || true)" in
        apt) linux_install g++ make cmake ninja-build gdb clangd clang-format clang-tidy ccache ;;
        dnf) linux_install gcc-c++ make cmake ninja-build gdb clang-tools-extra ccache ;;
        pacman) linux_install gcc make cmake ninja gdb clang ccache ;;
        zypper) linux_install gcc-c++ make cmake ninja gdb clang-tools ccache ;;
        *) linux_install cmake ninja gdb clangd ccache ;;
    esac
}

# Is a Qt of this major installed for CMake to find? Distribution packages
# and the Qt installer's default folders are looked at.
qt_present() {   # <5|6>
    local major=$1 tool
    for tool in "qmake$major" "qmake-qt$major" "qtpaths$major" "qtpaths-qt$major" "/usr/lib64/qt$major/bin/qmake" "/usr/lib/qt$major/bin/qmake"; do
        command -v "$tool" >/dev/null 2>&1 && return 0
    done
    ls -d "$HOME/Qt/$major".*/*/lib/cmake/Qt"$major" /opt/Qt/"$major".*/*/lib/cmake/Qt"$major" >/dev/null 2>&1
}

# Qt from the distribution, when none of that major is there: the base and
# QML development files, Designer and the tools, the documentation. A Qt
# that is already installed is used as it is.
install_qt() {   # <5|6>
    local major=$1
    if qt_present "$major"; then echo "Qt $major: already installed, left as it is"; return 0; fi
    echo "Installing Qt $major (development files, tools, documentation)..."
    if [ "$(uname -s)" = Darwin ]; then
        if [ "$major" = 6 ]; then brew install qt || true; else brew install qt@5 || true; fi
        return 0
    fi
    case "$(linux_pm || true):$major" in
        dnf:6) linux_install qt6-qtbase-devel qt6-qtdeclarative-devel qt6-qttools-devel qt6-designer qt6-linguist qt6-doc-html ;;
        dnf:5) linux_install qt5-qtbase-devel qt5-qtdeclarative-devel qt5-qttools-devel qt5-designer qt5-linguist qt5-qtbase-doc ;;
        apt:6) linux_install qt6-base-dev qt6-declarative-dev qt6-tools-dev qt6-tools-dev-tools designer-qt6 qt6-declarative-dev-tools qt6-documentation-tools qt6-base-doc-html ;;
        apt:5) linux_install qtbase5-dev qtdeclarative5-dev qttools5-dev qttools5-dev-tools qtbase5-doc-html ;;
        pacman:6) linux_install qt6-base qt6-declarative qt6-tools qt6-doc ;;
        pacman:5) linux_install qt5-base qt5-declarative qt5-tools qt5-doc ;;
        zypper:6) linux_install qt6-base-devel qt6-declarative-devel qt6-tools-devel qt6-tools qt6-base-docs-html ;;
        zypper:5) linux_install libqt5-qtbase-devel libqt5-qtdeclarative-devel libqt5-qttools-devel libqt5-qttools ;;
        *) echo "  No package list for Qt $major on this system: install it by hand."; return 0 ;;
    esac
    qt_present "$major" || echo "  Qt $major is still not found: this distribution may not package it (see the packages reported above)."
}

# Helix starts the QML language server as "qmlls"; distributions install it
# as qmlls6, qmlls-qt6 or inside Qt's own bin folder. A link in ~/.local/bin
# gives it the one name.
link_qmlls() {
    command -v qmlls >/dev/null 2>&1 && return 0
    local candidate
    for candidate in qmlls6 qmlls-qt6 /usr/lib64/qt6/bin/qmlls /usr/lib/qt6/bin/qmlls /usr/lib64/qt6/libexec/qmlls /usr/lib/qt6/libexec/qmlls; do
        if command -v "$candidate" >/dev/null 2>&1; then
            mkdir -p "$HOME/.local/bin" && ln -sfn "$(command -v "$candidate")" "$HOME/.local/bin/qmlls"
            echo "  qmlls: linked from $(command -v "$candidate")"; return 0
        fi
    done
    echo '  qmlls (the QML language server) was not found; QML files open without it.'
}

# Everything install.sh --cpp adds: the toolchain, Qt 6 (and Qt 5 when asked),
# the switch that turns the C++ keys on, and the editor's language settings.
install_cpp_workbench() {   # <assets> <want qt5: 0|1>
    install_cpp_tools
    install_qt 6
    [ "${2:-0}" != 1 ] || install_qt 5
    link_qmlls
    mkdir -p "$HOME/.config/tmux-user"
    grep -qx 'cpp=on' "$HOME/.config/tmux-user/options.env" 2>/dev/null || printf 'cpp=on\n' >> "$HOME/.config/tmux-user/options.env"
    install_helix_config "$HOME/.config/tmux/helix/config.toml"
    [ -z "$WB_PACKAGES_MISSING" ] || printf 'Packages that could not be installed:%s\n' "$WB_PACKAGES_MISSING"
}
