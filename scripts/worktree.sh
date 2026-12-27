#!/usr/bin/env bash
# A worktree per task: pick an existing worktree of this repository, or type
# a branch name to create one, and land in it as its own tmux session, under
# <worktree_dir>/<repo>/<branch>. C-a C-g.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/lib.sh
source "$SCRIPT_DIR/lib.sh"
backend=$(wb_backend)
root=$(git -C "${1:-$PWD}" rev-parse --show-toplevel 2>/dev/null) || { echo 'Not a Git repository.'; pause_close; exit 1; }
root=$(git -C "$root" worktree list --porcelain | sed -n '1s/^worktree //p')   # the main checkout
repo=$(basename "$root")
default_base="$HOME/worktrees"
base=$(tmux_option @worktree_dir "$default_base"); base=${base/#\~/$HOME}
command -v fzf >/dev/null 2>&1 || { "$SCRIPT_DIR/popup.sh" fzf; exit $?; }
expect_keys=""; start_hint=""

existing() {   # path<TAB>branch   path (the main checkout first)
    git -C "$root" worktree list --porcelain | awk -v home="$HOME" '
        /^worktree / { path = substr($0, 10) }
        /^branch / { branch = substr($0, 8); sub("^refs/heads/", "", branch) }
        /^detached/ { branch = "(detached)" }
        /^$/ && path != "" { shown = path; sub("^" home, "~", shown); printf "%s\t%-28s %s\n", path, branch, shown; path = ""; branch = "" }
        END { if (path != "") { shown = path; sub("^" home, "~", shown); printf "%s\t%-28s %s\n", path, branch, shown } }'
}

picked=$(existing | fzf --delimiter=$'\t' --with-nth=2.. --tabstop=1 --no-sort --print-query \
    --prompt="Worktree of $repo > " --expect="$expect_keys" \
    --header="Enter: open$start_hint · type a new branch name to create it")
rc=$?
[ "$rc" -ne 130 ] || exit 0
# --print-query and --expect: the query, then the key (empty for Enter), then the row.
query=""; key=""; selection=""
# shellcheck disable=SC2034  # key is read by the passages a flavour may leave out
{ IFS= read -r query; IFS= read -r key; IFS= read -r selection; } <<< "$picked" || true
selection=${selection%%$'\t'*}
if [ -n "$selection" ] && [ "$rc" -eq 0 ]; then
    path=$selection; branch=$(git -C "$path" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "$(basename "$path")")
else
    branch=$query
    [ -n "$branch" ] || exit 0
    case "$branch" in -*|*[[:space:]]*|*..*) echo "Not a branch name: $branch"; pause_close; exit 1 ;; esac
    path=""
fi

case "$backend" in
    tmux)
        if [ -z "$path" ]; then
            slug=$(printf '%s' "$branch" | tr '/' '-')
            path="$base/$repo/$slug"
            if git -C "$root" show-ref --verify --quiet "refs/heads/$branch"; then
                git -C "$root" worktree add "$path" "$branch" || { pause_close; exit 1; }
            else
                git -C "$root" worktree add -b "$branch" "$path" || { pause_close; exit 1; }
            fi
        fi
        session=$(printf '%s' "$repo-$(basename "$path")" | tr '.:' '__')
        if ! tmux has-session -t "=$session" 2>/dev/null; then
            tmux new-session -d -s "$session" -c "$path"
        fi
        tmux switch-client -t "=$session" ;;
    *) echo 'Not inside a multiplexer the workbench knows.' >&2; exit 1 ;;
esac
