# This machine: the workbench (irlm/workbench)

The window is configured by the workbench checkout at `~/.config/tmux`, the
same repository that configures tmux and Herdr TUI here. Its files in this
folder are the ones named `wb-*` (mods), `layouts/workbench.json` and
`themes/wb-*.json`, plus three `ctrl-a` entries in `keys.json`. They are
written by `~/.config/tmux/scripts/herdr-app-config.sh`; `dotup` and C-a r
rerun it. Edit the repository, not these copies.

- **C-a is the prefix**, as on tmux: C-a then a key runs a workbench action
  (`actions.tsv` in the checkout) or an app command (`herdr-app/keys.tsv`).
  C-a ? lists every key; a second C-a sends a literal Ctrl-A to the program.
- Script actions run in a floating terminal over the layout. Rows marked
  `target` in `actions.tsv` run on the focused terminal's machine (git, docker,
  the monitor, the floating shell, update, review); everything else runs here.
- `hosts` in `actions.tsv` says where a row applies: `tmux`, `herdr` (the TUI),
  `herdr-app` (this app), or a comma-separated list.
- The default editor, the last agent and the agent journal are shared with
  tmux and the TUI through `~/.config/tmux-user/options.env` and
  `~/.local/share/tmux/`.

When asked to change a key or add an action, change `actions.tsv` or
`herdr-app/keys.tsv` in the checkout and run the renderer; do not edit
`mods/wb-prefix/bindings.js`, it is generated.
