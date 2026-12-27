#!/usr/bin/env bash
# C-a B: build the project the pane is in, in the work pane below it.
# Configures first when the build folder is missing.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/cpp/lib.sh
source "$SCRIPT_DIR/lib.sh"
root=$(cpp_need_root "${1:-$PWD}") || { [ "$(wb_backend)" != tmux ] || tmux display-message 'No CMake project in this folder.'; exit 1; }
cpp_run_in_pane "$root" "$(cpp_quote bash "$SCRIPT_DIR/work.sh" "$root" build)"
