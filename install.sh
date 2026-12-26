#!/usr/bin/env bash
# ─── Workbench installer (macOS / Linux) ─────────────────
# Default:        curl -sL .../install.sh | bash
# ai:begin
# Full setup:     bash install.sh --full
# ai:end
# Server (light): bash install.sh --server
#
# default:  the workbench: tmux, Helix, the tools and popups, the shell
#           integration, the font
# ai:begin
# --full:   also the dev toolchains (Rust, Go, Node, Java, Scala), Docker and
#           the complete shell setup; multi-distro (setup.sh)
# ai:end
# --server: minimal — tmux, Helix, fzf, bat, btop, ripgrep
# ai:begin
# Desktops also get Herdr (herdr.dev) with this repo's keys, popups, plugin
# and agent keys (--agent names this default); --no-herdr skips it, --herdr
# adds it to a server install. An already installed Herdr is configured
# either way.
# --nvim:   also install Neovim with the irlm/nvim config (optional second editor;
#           an existing ~/.config/nvim checkout keeps being updated without the flag)
# ai:end
set -euo pipefail

MODE="default"
WANT_NVIM=0
# The C++ and Qt tools and keys: on request here, always in the cpp flavour.
WANT_CPP=0; WANT_QT5=0
# cpp:begin
#cpp: WANT_CPP=1
# cpp:end
# ai:begin
WANT_HERDR=""
WANT_HERDR_APP=""
WANT_ROUTER=0
# ai:end
# ai:begin
[ ! -f "${NVIM_CONFIG_DIR:-$HOME/.config/nvim}/init.lua" ] || WANT_NVIM=1
# ai:end
for arg in "$@"; do
    case "$arg" in
        # ai:begin
        --full|-f)   MODE="full" ;;
        # ai:end
        # ai:begin
        --agent|-a)  MODE="default" ;;  # the default, named
        # ai:end
        --server|-s) MODE="server" ;;
        --cpp)       WANT_CPP=1 ;;     # the C++ toolchain, Qt 6 and the C++ keys
        --qt5)       WANT_CPP=1; WANT_QT5=1 ;;   # Qt 5 beside Qt 6
        # ai:begin
        --herdr)     WANT_HERDR=1 ;;   # install Herdr even on a server
        --no-herdr)  WANT_HERDR=0 ;;   # desktop without Herdr (tmux only)
        --herdr-app)    WANT_HERDR_APP=1 ;;   # install the Herdr desktop app even on a server
        --no-herdr-app) WANT_HERDR_APP=0 ;;   # desktop without the Herdr app
        --nvim)      WANT_NVIM=1 ;;    # also install Neovim and its config
        --router)    WANT_ROUTER=1 ;;  # also install the model-router plugin for Claude Code
        # ai:end
    esac
done
# ai:begin
# Herdr is the desktop multiplexer; servers keep tmux unless --herdr says otherwise.
if [ -z "$WANT_HERDR" ]; then [ "$MODE" = server ] && WANT_HERDR=0 || WANT_HERDR=1; fi
# The Herdr app is a desktop default too; wherever it is already installed it is configured.
if [ -z "$WANT_HERDR_APP" ]; then if [ "$MODE" = server ] && ! command -v herdr-app >/dev/null 2>&1; then WANT_HERDR_APP=0; else WANT_HERDR_APP=1; fi; fi
export TMUX_WANT_HERDR="$WANT_HERDR" TMUX_WANT_HERDR_APP="$WANT_HERDR_APP" TMUX_WANT_ROUTER="$WANT_ROUTER"
# ai:end
export WANT_NVIM WANT_CPP

# ─── Helper: bootstrap curl ──────────────────────────────
ensure_curl() {
    if command -v curl &>/dev/null; then return; fi
    if command -v wget &>/dev/null; then return; fi
    if command -v apt-get &>/dev/null; then
        sudo apt-get update -qq && sudo apt-get install -y -qq curl
    elif command -v dnf &>/dev/null; then
        sudo dnf install -y -q curl
    elif command -v pacman &>/dev/null; then
        sudo pacman -S --noconfirm curl
    elif command -v zypper &>/dev/null; then
        sudo zypper install -y curl
    fi
}

# ─── Helper: download ────────────────────────────────────
download() {
    local url="$1" dest="$2"
    if command -v curl &>/dev/null; then
        curl -fsSL --connect-timeout 10 "$url" -o "$dest"
    else
        wget -qO "$dest" "$url"
    fi
}

# ─── Helper: install binary from GitHub release ─────────
# Usage: install_gh_binary <repo> <binary> <pattern>
# Installs to ~/.local/bin. Returns 0 on success.
install_gh_binary() {
    local repo="$1" binary="$2" pattern="$3"
    command -v "$binary" &>/dev/null && return 0
    echo "  Installing $binary from GitHub ($repo)..."
    local url
    # GITHUB_TOKEN, when set, lifts the hourly limit GitHub puts on unsigned requests from one address.
    url=$(curl -fsSL ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} "https://api.github.com/repos/$repo/releases/latest" \
        | grep "browser_download_url" \
        | grep -i "$pattern" \
        | grep -vi "sha256\|\.sig\|\.asc" \
        | head -1 | cut -d '"' -f 4) || true
    [ -z "$url" ] && echo "    Could not find release for $binary" && return 1
    local tmp; tmp=$(mktemp -d)
    if [[ "$url" == *.tbz ]] || [[ "$url" == *.tar.bz2 ]]; then
        curl -fsSL "$url" | tar xj -C "$tmp"
    elif [[ "$url" == *.zip ]]; then
        curl -fsSL "$url" -o "$tmp/archive.zip" && unzip -qo "$tmp/archive.zip" -d "$tmp"
    else
        curl -fsSL "$url" | tar xz -C "$tmp"
    fi
    local found
    found=$(find "$tmp" -name "$binary" -type f 2>/dev/null | head -1)
    if [ -n "$found" ]; then
        chmod +x "$found"
        mkdir -p "$HOME/.local/bin"
        mv "$found" "$HOME/.local/bin/$binary"
        echo "    $binary installed to ~/.local/bin"
    else
        echo "    Binary '$binary' not found in release archive"
        rm -rf "$tmp"
        return 1
    fi
    rm -rf "$tmp"
}

# Load shared assets locally, or bootstrap them for the curl one-liner.
# Piped into bash there is no script path ($0 is "bash", or "-bash" under WSL).
INSTALL_ASSETS="${TMUX_INSTALL_ASSETS:-$(cd "$(dirname -- "${BASH_SOURCE[0]:-$0}" 2>/dev/null || echo /)" 2>/dev/null && pwd)}"
if [ ! -f "$INSTALL_ASSETS/scripts/install-lib.sh" ] || [ ! -f "$INSTALL_ASSETS/tools.tsv" ]; then
    ensure_curl
    INSTALL_ASSETS=$(mktemp -d)
    trap 'rm -rf -- "$INSTALL_ASSETS"' EXIT
    mkdir -p "$INSTALL_ASSETS/scripts"
    download "https://raw.githubusercontent.com/irlm/workbench/main/scripts/install-lib.sh" "$INSTALL_ASSETS/scripts/install-lib.sh"
    download "https://raw.githubusercontent.com/irlm/workbench/main/scripts/lib.sh" "$INSTALL_ASSETS/scripts/lib.sh"
    download "https://raw.githubusercontent.com/irlm/workbench/main/tools.tsv" "$INSTALL_ASSETS/tools.tsv"
fi
# shellcheck source=scripts/install-lib.sh
source "$INSTALL_ASSETS/scripts/install-lib.sh"
install_target_shell >/dev/null

# ai:begin
# ─── Full setup mode ─────────────────────────────────────
if [ "$MODE" = "full" ]; then
    echo "=== Full setup mode ==="
    echo ""
    ensure_curl
    TMPSCRIPT=$(mktemp)
    download "https://raw.githubusercontent.com/irlm/workbench/main/setup.sh" "$TMPSCRIPT"
    TMUX_INSTALL_ASSETS="$INSTALL_ASSETS" TMUX_WANT_NVIM="$WANT_NVIM" bash "$TMPSCRIPT"
    rm -f -- "$TMPSCRIPT"
    exit 0
fi
# ai:end

# ─── Server (light) mode ─────────────────────────────────
if [ "$MODE" = "server" ]; then
    echo "=== Server (light) install ==="
    echo ""
    OS="$(uname -s)"

    # Ensure basics (only essentials from package managers)
    if [ "$OS" = "Linux" ]; then
        if command -v apt-get &>/dev/null; then
            sudo apt-get update -qq
            sudo apt-get install -y -qq curl git tmux htop jq build-essential w3m python3 fd-find xz-utils
            # neovim (apt version is too old for LazyVim on Ubuntu < 24.04)
            if [ "$WANT_NVIM" = 1 ] && { ! command -v nvim &>/dev/null || [ "$(nvim --version 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+' | head -1 | cut -d. -f2)" -lt 10 ] 2>/dev/null; }; then
                echo "  Installing neovim via appimage..."
                sudo apt-get remove -y neovim neovim-runtime 2>/dev/null || true
                NVIM_ARCH=$(uname -m); [ "$NVIM_ARCH" = "aarch64" ] && NVIM_ARCH="arm64"
                curl -fsSL "https://github.com/neovim/neovim/releases/latest/download/nvim-linux-${NVIM_ARCH}.appimage" -o /tmp/nvim.appimage
                chmod +x /tmp/nvim.appimage
                sudo mv /tmp/nvim.appimage /usr/local/bin/nvim
            fi
        elif command -v dnf &>/dev/null; then
            sudo dnf install -y -q curl git tmux jq gcc make w3m python3 fd-find xz
            [ "$WANT_NVIM" != 1 ] || sudo dnf install -y -q neovim
        elif command -v pacman &>/dev/null; then
            sudo pacman -S --noconfirm --needed curl git tmux jq base-devel w3m python fd xz
            [ "$WANT_NVIM" != 1 ] || sudo pacman -S --noconfirm --needed neovim
        elif command -v zypper &>/dev/null; then
            sudo zypper install -y curl git tmux jq gcc make w3m python3 xz
            [ "$WANT_NVIM" != 1 ] || sudo zypper install -y neovim
        fi
        install_helix_linux || true

        # GitHub-first installs (latest versions, package manager fallback)
        ARCH=$(uname -m)
        [ "$ARCH" = "aarch64" ] && GH_ARCH_GO="arm64" || GH_ARCH_GO="amd64"
        mkdir -p "$HOME/.local/bin"
        export PATH="$HOME/.local/bin:$PATH"

        install_gh_binary "junegunn/fzf" "fzf" "linux_${GH_ARCH_GO}.*\\.tar\\.gz" || true
        install_gh_binary "BurntSushi/ripgrep" "rg" "${ARCH}.*linux.*\\.tar\\.gz" || true
        install_gh_binary "sharkdp/fd" "fd" "${ARCH}.*linux.*musl.*\\.tar\\.gz" || true
        install_gh_binary "sharkdp/bat" "bat" "${ARCH}.*linux.*musl.*\\.tar\\.gz" || true
        install_gh_binary "aristocratos/btop" "btop" "${ARCH}.*linux.*musl.*\\.tbz" || true
        # fastfetch names x86_64 assets "amd64" but keeps "aarch64" for arm
        [ "$ARCH" = "x86_64" ] && FF_ARCH="amd64" || FF_ARCH="$ARCH"
        install_gh_binary "fastfetch-cli/fastfetch" "fastfetch" "linux-${FF_ARCH}[^-]*\\.tar\\.gz" || true
        # C-a g is a headline binding; one static binary is worth it on a server.
        # lazygit/lazydocker assets: Linux_x86_64 and Linux_arm64
        [ "$ARCH" = "aarch64" ] && LZ_ARCH="arm64" || LZ_ARCH="$ARCH"
        install_gh_binary "jesseduffield/lazygit" "lazygit" "Linux_${LZ_ARCH}\\.tar\\.gz" || true

    elif [ "$OS" = "Darwin" ]; then
        if ! command -v brew &>/dev/null; then
            /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
            eval "$(/opt/homebrew/bin/brew shellenv 2>/dev/null || /usr/local/bin/brew shellenv 2>/dev/null)"
        fi
        install_brew_tools server "$INSTALL_ASSETS"
    fi

    if ! command -v fd >/dev/null 2>&1 && command -v fdfind >/dev/null 2>&1; then
        mkdir -p "$HOME/.local/bin"
        ln -sf "$(command -v fdfind)" "$HOME/.local/bin/fd"
    fi

    # zoxide (official install script)
    if ! command -v zoxide &>/dev/null; then
        curl -sSfL https://raw.githubusercontent.com/ajeetdsouza/zoxide/main/install.sh | sh
    fi

    # tlrc (architecture-matched release; Homebrew on macOS)
    if ! command -v tldr &>/dev/null && ! command -v tlrc &>/dev/null; then
        ARCH=$(uname -m)
        if [ "$OS" = Darwin ]; then
            brew install tlrc
        elif [ "$OS" = Linux ]; then
            install_gh_binary "tldr-pages/tlrc" "tldr" "${ARCH}.*linux.*musl.*\\.tar\\.gz" || true
        elif command -v cargo &>/dev/null; then
            echo "  Installing tlrc via cargo (no binary for $ARCH)..."
            cargo install tlrc 2>/dev/null || true
        fi
    fi

    clone_config workbench "$HOME/.config/tmux"
    install_helix_config "$HOME/.config/tmux/helix/config.toml"
    install_clangd_config "$HOME/.config/tmux/clangd/config.yaml"
    # The profile marker keeps tmux, the updater and the doctor in server mode.
    mkdir -p "$HOME/.config/tmux-user"
    printf 'server\n' > "$HOME/.config/tmux-user/profile"
    # ai:begin
    if [ "$WANT_NVIM" = 1 ]; then
        clone_config nvim "$HOME/.config/nvim"
        # Mark nvim as server mode (disables LSPs, heavy treesitter, Mason packages)
        touch "$HOME/.config/nvim/.server"
    fi
    # ai:end

    install_tmux_plugins "$HOME/.config/tmux"

    install_shell_integration server

    # Data dirs
    mkdir -p "$HOME/.local/share/tmux" "$HOME/.local/bin"
    export PATH="$HOME/.local/bin:$PATH"

    # ai:begin
    # --herdr installs Herdr here too; an already installed one is configured.
    install_herdr_workbench "$INSTALL_ASSETS" "$WANT_HERDR" || echo "  Herdr setup incomplete; rerun: bash install.sh --server --herdr"
    install_herdr_app_workbench "$INSTALL_ASSETS" "$WANT_HERDR_APP" || echo "  Herdr app setup incomplete; rerun: bash install.sh --server --herdr-app"
    # ai:end

    echo ""
    check_install_tools server "$INSTALL_ASSETS"
    echo "=== Server install complete! ==="
    echo ""
    echo "Config installed. Run ~/.config/tmux/update.sh --check to verify all tools."
    echo ""
    echo "Next steps:"
    echo "  1. Start tmux: tmux"
    echo "  2. Install tmux plugins: C-a I"
    echo "  3. Edit with hx (Helix: this repo's config, no plugins to install)"
    # ai:begin
    if command -v herdr >/dev/null 2>&1; then echo "     Or herdr, configured with the same keys"; fi
    # ai:end
    if [ "$WANT_NVIM" = 1 ]; then
        echo "  4. Open nvim (plugins auto-install on first launch)"
        echo "     Note: LSPs won't install without dev toolchains — that's expected on servers."
    fi
    echo ""
    exit 0
fi

# ─── Default install mode ────────────────────────────────
echo "=== dotfiles installer ==="
if grep -qi microsoft /proc/version 2>/dev/null; then
    echo "Running inside WSL: this installs the Linux workbench (tmux, Helix, the tools) in this distribution."
    # ai:begin
    echo "For Windows itself, run in PowerShell: irm https://raw.githubusercontent.com/irlm/workbench/main/install.ps1 | iex"
    # ai:end
    echo ""
fi
# ai:begin
echo "    --full    multi-distro setup with shell config, nerd font, dev toolchain"
# ai:end
echo "    --server  lightweight server install (tmux, hx, fzf, bat, btop)"
echo "    --cpp     the C++ tools (cmake, ninja, gdb, clangd), Qt 6 and the C++ keys; --qt5 adds Qt 5"
# ai:begin
echo "    --no-herdr  tmux only; by default Herdr is installed and configured too"
echo "    --no-herdr-app  skip the Herdr desktop app; by default it is installed and configured too"
echo "    --nvim    also install Neovim with the irlm/nvim config"
echo "    --router  also install the model-router plugin for Claude Code"
# ai:end
echo ""

# Detect OS
OS="$(uname -s)"
echo "OS: $OS"

# Ensure curl and git are available (a fresh image may not have them)
if [ "$OS" = "Linux" ]; then
    for dep in curl git; do
        if ! command -v "$dep" &>/dev/null; then
            echo "Installing $dep..."
            if command -v apt-get &>/dev/null; then sudo apt-get update -qq; fi
            linux_install "$dep"
        fi
    done
fi

# ─── Backup existing configs ─────────────────────────────
BACKUP_DIR="$HOME/.config/dotfiles-backup/$(date +%Y%m%d-%H%M%S)"

# Backup the shell config this run will append to, if it exists
RC_TO_BACKUP="$(shell_rc_file)"
if [ -f "$RC_TO_BACKUP" ]; then
    mkdir -p "$BACKUP_DIR"
    cp "$RC_TO_BACKUP" "$BACKUP_DIR/$(basename "$RC_TO_BACKUP")"
    echo "Backed up $(basename "$RC_TO_BACKUP") to $BACKUP_DIR/"
fi

# ─── Install dependencies ────────────────────────────────
echo ""
echo "Installing dependencies..."

if [ "$OS" = "Darwin" ]; then
    if ! command -v brew &>/dev/null; then
        echo "Installing Homebrew..."
        /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
        eval "$(/opt/homebrew/bin/brew shellenv 2>/dev/null || /usr/local/bin/brew shellenv 2>/dev/null)"
    fi
    install_brew_tools desktop "$INSTALL_ASSETS"
elif [ "$OS" = "Linux" ]; then
    # From the distribution (apt, dnf, pacman or zypper; on RHEL with CRB and
    # EPEL): unzip for the oh-my-posh installer, curl and git for a bare image.
    install_linux_base
    # Neovim compiles its treesitter parsers here.
    [ "$WANT_NVIM" != 1 ] || ! command -v apt-get &>/dev/null || sudo apt-get install -y build-essential
    install_helix_linux || true
    # neovim via appimage (apt version is too old for LazyVim, needs 0.10+)
    install_nvim=false
    if [ "$WANT_NVIM" != 1 ]; then
        :
    elif ! command -v nvim &>/dev/null; then
        install_nvim=true
    else
        nvim_ver=$(nvim --version | head -1 | grep -oE '[0-9]+\.[0-9]+' | head -1)
        nvim_major=$(echo "$nvim_ver" | cut -d. -f1)
        nvim_minor=$(echo "$nvim_ver" | cut -d. -f2)
        if [ "$nvim_major" -eq 0 ] && [ "$nvim_minor" -lt 10 ]; then
            echo "Found neovim $nvim_ver (too old, need 0.10+). Upgrading..."
            install_nvim=true
        fi
    fi
    if $install_nvim; then
        echo "Installing neovim via appimage..."
        sudo apt-get remove -y neovim neovim-runtime 2>/dev/null || true
        NVIM_ARCH=$(uname -m); [ "$NVIM_ARCH" = "aarch64" ] && NVIM_ARCH="arm64"
        curl -fsSL "https://github.com/neovim/neovim/releases/latest/download/nvim-linux-${NVIM_ARCH}.appimage" -o /tmp/nvim.appimage
        chmod +x /tmp/nvim.appimage
        sudo mv /tmp/nvim.appimage /usr/local/bin/nvim
    fi

    # GitHub-first installs (latest versions)
    ARCH=$(uname -m)
    [ "$ARCH" = "aarch64" ] && GH_ARCH_GO="arm64" || GH_ARCH_GO="amd64"
    mkdir -p "$HOME/.local/bin"
    export PATH="$HOME/.local/bin:$PATH"

    install_gh_binary "junegunn/fzf" "fzf" "linux_${GH_ARCH_GO}.*\\.tar\\.gz" || true
    install_gh_binary "BurntSushi/ripgrep" "rg" "${ARCH}.*linux.*\\.tar\\.gz" || true
    install_gh_binary "sharkdp/fd" "fd" "${ARCH}.*linux.*musl.*\\.tar\\.gz" || true
    install_gh_binary "sharkdp/bat" "bat" "${ARCH}.*linux.*musl.*\\.tar\\.gz" || true
    install_gh_binary "aristocratos/btop" "btop" "${ARCH}.*linux.*musl.*\\.tbz" || true
    [ "$ARCH" = "x86_64" ] && FF_ARCH="amd64" || FF_ARCH="$ARCH"   # fastfetch: amd64 but aarch64
    install_gh_binary "fastfetch-cli/fastfetch" "fastfetch" "linux-${FF_ARCH}[^-]*\\.tar\\.gz" || true
    [ "$ARCH" = "aarch64" ] && LZ_ARCH="arm64" || LZ_ARCH="$ARCH"   # lazygit/lazydocker: x86_64 / arm64
    install_gh_binary "jesseduffield/lazygit" "lazygit" "Linux_${LZ_ARCH}\\.tar\\.gz" || true
    install_gh_binary "jesseduffield/lazydocker" "lazydocker" "Linux_${LZ_ARCH}\\.tar\\.gz" || true
    # ai:begin
    install_gh_binary "cli/cli" "gh" "linux_${GH_ARCH_GO}.*\\.tar\\.gz" || true
    # ai:end
    # delta ships musl builds for x86_64 only; arm64 has the gnu one.
    install_gh_binary "dandavison/delta" "delta" "${ARCH}.*linux.*musl.*\\.tar\\.gz" ||
        install_gh_binary "dandavison/delta" "delta" "${ARCH}.*linux.*gnu.*\\.tar\\.gz" || true
    install_gh_binary "Wilfred/difftastic" "difft" "${ARCH}.*linux-gnu\\.tar\\.gz" || true
    case "$(linux_pm || true)" in apt|dnf) FD_PACKAGE=fd-find ;; *) FD_PACKAGE=fd ;; esac
    install_linux_fallbacks hx:helix fzf:fzf rg:ripgrep "fd:$FD_PACKAGE" bat:bat btop:btop delta:git-delta difft:difftastic
    if ! command -v fd >/dev/null 2>&1 && command -v fdfind >/dev/null 2>&1; then ln -sf "$(command -v fdfind)" "$HOME/.local/bin/fd"; fi

    # zoxide (official install script)
    command -v zoxide &>/dev/null || curl -sSfL https://raw.githubusercontent.com/ajeetdsouza/zoxide/main/install.sh | sh || echo "  zoxide: its installer failed; trying the distribution's package"
    install_linux_fallbacks zoxide:zoxide
    # oh-my-posh (official install script)
    command -v oh-my-posh &>/dev/null || curl -s https://ohmyposh.dev/install.sh | bash -s || echo "  Skipped oh-my-posh (install it later: curl -s https://ohmyposh.dev/install.sh | bash -s)"
    # tlrc (GitHub release)
    if ! command -v tldr &>/dev/null; then
        install_gh_binary "tldr-pages/tlrc" "tldr" "${ARCH}.*linux.*musl.*\\.tar\\.gz" || true
    fi
fi

# ai:begin
# ─── gh extensions ────────────────────────────────────────
# `gh dash` (the C-a G popup) ships as an extension, not with gh itself —
# installing the GitHub CLI alone leaves that binding dead.
if command -v gh &>/dev/null; then
    if gh extension list 2>/dev/null | grep "dlvhdr/gh-dash" >/dev/null; then
        echo "  gh-dash already installed"
    else
        echo "  Installing gh-dash extension..."
        if ! gh extension install dlvhdr/gh-dash; then
            echo "    Failed to install gh-dash. Run 'gh auth login', then:"
            echo "      gh extension install dlvhdr/gh-dash"
        fi
    fi
fi

install_quota_axi
# ai:end

# ─── Clone configs ────────────────────────────────────────
# Done early — so configs land even if later optional installs fail
# (Docker cask, rust-analyzer, etc. often fail for non-admin users).
echo ""
echo "Setting up configs..."


clone_config workbench "$HOME/.config/tmux"
install_helix_config "$HOME/.config/tmux/helix/config.toml"
install_clangd_config "$HOME/.config/tmux/clangd/config.yaml"
rm -f -- "$HOME/.config/tmux-user/profile"
# ai:begin
if [ "$WANT_NVIM" = 1 ]; then
    clone_config nvim "$HOME/.config/nvim"
    rm -f -- "$HOME/.config/nvim/.server"
fi
# ai:end

# ─── TPM plugins ──────────────────────────────────────────
echo ""
echo "Installing tmux plugins..."
install_tmux_plugins "$HOME/.config/tmux"

# ─── Nerd Font ───────────────────────────────────────────
echo ""
ensure_nerd_font || true
configure_terminal_font

# ─── Shell config ─────────────────────────────────────────
install_shell_integration desktop

# ai:begin
# ─── Herdr (optional) ────────────────────────────────────
install_herdr_workbench "$INSTALL_ASSETS" "$WANT_HERDR" || echo "  Herdr setup incomplete; rerun: bash install.sh"
install_herdr_app_workbench "$INSTALL_ASSETS" "$WANT_HERDR_APP" || echo "  Herdr app setup incomplete; rerun: bash install.sh"
[ "$WANT_ROUTER" != 1 ] || install_model_router
# ai:end

# ─── C++ and Qt ──────────────────────────────────────────
[ "$WANT_CPP" != 1 ] || install_cpp_workbench "$INSTALL_ASSETS" "$WANT_QT5"

# ─── Create data dirs ─────────────────────────────────────
mkdir -p "$HOME/.local/share/tmux"
mkdir -p "$HOME/.local/bin"

# ─── Done ─────────────────────────────────────────────────
echo ""
check_install_tools desktop "$INSTALL_ASSETS"
echo "=== Install complete! ==="
echo ""
echo "Next steps:"
echo "  1. Open a new terminal (its font should be 'JetBrainsMono Nerd Font'; Ghostty was set up for it)"
echo "  2. Run: tmux"
echo "  3. Press C-a I to install tmux plugins"
echo "  4. Edit with hx (Helix, configured from this repo; hx --tutor teaches the keys)"
[ "$WANT_NVIM" != 1 ] || echo "     Or nvim (plugins + LSPs auto-install on first launch)"
# ai:begin
if command -v herdr >/dev/null 2>&1; then echo "  5. Run: herdr (the desktop multiplexer: same keys, agent sidebar; see docs/herdr.md)"; fi
if command -v herdr-app >/dev/null 2>&1; then echo "  6. Open the Herdr app: C-a is the prefix there too, C-a ? lists the keys (see docs/herdr-app.md)"; fi
# ai:end
echo ""
# ai:begin
echo "Toolchains (Rust, Go, Node, Java, Scala), Docker and the complete shell setup: bash install.sh --full"
echo ""
# ai:end
