#!/usr/bin/env bash
# Put the text on stdin into the coding agent's input, without pressing Enter,
# so you can add a word before sending. The text goes as one bracketed paste,
# so its newlines do not submit anything. Helix: `\a` on a selection. Shell:
# `git diff | agent-send.sh`. The agent is the first Claude or Codex pane in
# the current workspace (Herdr TUI), space (Herdr app) or session (tmux).
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$SCRIPT_DIR/lib.sh"
text=$(cat)
[ -n "$text" ] || exit 0
case "$(wb_backend)" in
    herdr)
        pane=$(herdr agent list 2>/dev/null | python3 -c '
import json, os, sys
agents = json.load(sys.stdin)["result"]["agents"]
here = os.environ.get("HERDR_WORKSPACE_ID") or os.environ.get("HERDR_ACTIVE_WORKSPACE_ID")
agents.sort(key=lambda a: (a.get("workspace_id") != here, a.get("pane_id")))
print(agents[0]["pane_id"] if agents else "", end="")')
        [ -n "$pane" ] || { echo 'No agent pane in Herdr.' >&2; exit 1; }
        herdr pane send-text "$pane" "$(printf '\033[200~%s\033[201~' "$text")" >/dev/null && { wb_remember_agent herdr "$pane"; echo "Sent to $pane"; } ;;
    herdr-app)
        # The first agent of the target's space (herdr-app ls), else of the
        # first space with one; the text goes through hc send as one paste.
        pane=$(herdr-app ls 2>/dev/null | python3 -c '
import json, os, sys
spaces = json.load(sys.stdin).get("spaces", [])
here = os.environ.get("WB_TARGET_SPACE", "")
spaces.sort(key=lambda s: s.get("id") != here)
for space in spaces:
    for tab in space.get("tabs", []):
        for t in tab.get("terminals", []):
            if t.get("status") or t.get("app"):
                print(t["terminal"], end=""); sys.exit(0)' 2>/dev/null)
        if [ -z "$pane" ]; then
            # No app here (a target row on another machine): hc lists this machine's
            # terminals and marks the agents with a status.
            pane=$(hc ls --json 2>/dev/null | python3 -c '
import json, sys
try:
    agents = [t for t in json.load(sys.stdin).get("terminals", []) if t.get("status")]
except Exception:
    agents = []
agents.sort(key=lambda t: "/" in t.get("address", ""))
print(agents[0]["address"] if agents else "", end="")' 2>/dev/null)
        fi
        [ -n "$pane" ] || { echo 'No agent in the Herdr app.' >&2; exit 1; }
        hc send "$pane" "$text" >/dev/null && { wb_remember_agent herdr-app "$pane"; echo "Sent to $pane"; } ;;
    tmux)
        pane=$(tmux list-panes -s -F '#{pane_id} #{pane_current_command}' 2>/dev/null | awk '$2 ~ /^(claude|codex|node)$/ || $2 ~ /^[0-9]+\.[0-9]+\.[0-9]+$/ {print $1; exit}')
        [ -n "$pane" ] || { echo 'No agent pane in this tmux session.' >&2; exit 1; }
        printf '%s' "$text" | tmux load-buffer -b wb-agent-send - && tmux paste-buffer -p -d -b wb-agent-send -t "$pane" && { wb_remember_agent tmux "$pane"; echo "Sent to $pane"; } ;;
    *) echo 'Not inside Herdr, the Herdr app or tmux.' >&2; exit 1 ;;
esac
