# Workbench: C++/Qt

A terminal setup for C++ and Qt development on Linux: tmux as the multiplexer, Helix as the editor, CMake, Ninja and gdb on one set of keys, and popups for git, search and the rest.

This branch is generated. It is the `cpp` flavour of [irlm/workbench](https://github.com/irlm/workbench), exported from its `main` branch; changes are made there and arrive here with the next export. Do not commit to this branch.

## Install

Fedora and RHEL are the tested systems, on x86_64 and aarch64.

```bash
curl -sL https://raw.githubusercontent.com/irlm/workbench/cpp/install.sh | bash
```

The checkout lives in `~/.config/tmux`, because tmux reads its config there, and follows this branch only. Personal settings stay in `~/.config/tmux-user/`.

On a server reached over SSH, the light set is enough:

```bash
curl -sL https://raw.githubusercontent.com/irlm/workbench/cpp/install.sh | bash -s -- --server
```

## First run

1. Pick `JetBrainsMono Nerd Font` in your terminal's settings (the installer puts the font in `~/.local/share/fonts`).
2. Start `tmux`, then press `C-a I` once for its session plugins.
3. Edit with `hx` (Helix; `hx --tutor` teaches the keys).
4. `C-a ?` lists every key; `C-a F` searches the commands.

## Update and check

```bash
~/.config/tmux/update.sh           # pull this branch, refresh configs and plugins, run the health check
~/.config/tmux/update.sh --check   # report only; change nothing
```

`dotup` is the alias for the first. The health check also verifies that this checkout follows the `cpp` branch.

## Keys

| Key | What it does |
|-----|--------------|
| `C-a c` | new window |
| `C-a \|` / `C-a -` | split the pane |
| `C-a h j k l` | move between panes |
| `C-a g` | lazygit in a popup |
| `C-a o` | projects and sessions |
| `C-a C-d` | review what changed, with the diff beside each file |
| `C-a C-g` | a worktree per task, in its own session |
| `C-a C-f` | open a `file:line` the pane mentions |
| `C-a v` | the editor in this folder, beside the pane |
| `C-a s` / `C-a P` | SSH to a server, set it up if needed, attach its tmux |
| `C-a C-t` | choose a theme |
| `C-a ?` | every key |

The C++ and Qt guide is in [`docs/cpp.md`](docs/cpp.md).
