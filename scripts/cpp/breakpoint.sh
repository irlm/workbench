#!/usr/bin/env bash
# From the editor: a breakpoint at this file and line in the gdb pane that
# C-a C-x opened (Helix: - b).   breakpoint.sh <file> <line>
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/cpp/lib.sh
source "$SCRIPT_DIR/lib.sh"
file=${1:?file}; line=${2:?line}
case "$line" in *[!0-9]*) echo "Not a line number: $line"; exit 2 ;; esac
case "$file" in /*) ;; *) file="$PWD/$file" ;; esac
# The text is typed into gdb: a name with a control character could type more than a breakpoint.
case "$file" in *[[:cntrl:]]*) echo 'This file name has control characters; no breakpoint was set.'; exit 2 ;; esac
[ -f "$file" ] || { echo "Not a file: $file"; exit 2; }
[ "$(wb_backend)" = tmux ] || { echo 'The breakpoint key needs tmux (the gdb pane is found through it).'; exit 1; }
# This window first, then the rest of the session.
pane=$(tmux list-panes -F '#{pane_id} #{@wb_cpp_role}' | awk '$2 == "gdb" {print $1; exit}')
[ -n "$pane" ] || pane=$(tmux list-panes -s -F '#{pane_id} #{@wb_cpp_role}' | awk '$2 == "gdb" {print $1; exit}')
[ -n "$pane" ] || { echo 'No gdb pane: C-a C-x starts the debugger.'; exit 1; }
[ "$(tmux display-message -p -t "$pane" '#{pane_dead}')" != 1 ] || { echo 'The gdb pane has ended: C-a C-x starts it again.'; exit 1; }
tmux send-keys -t "$pane" -l "break $file:$line"
tmux send-keys -t "$pane" Enter
printf 'Breakpoint at %s:%s\n' "$(basename "$file")" "$line"
