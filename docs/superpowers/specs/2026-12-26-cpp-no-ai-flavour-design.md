# The C++/Qt flavour without AI: design

2026-12-26

## Intent

The workbench is built around coding agents. One of the owner's machines is a
Linux box for C++/Qt work where AI tools are not allowed: nothing AI-related
may be installed there, and that has to be demonstrable to someone who checks.
Today the work on that machine is done in Qt Creator with CMake, Ninja and gdb.

This adds a second flavour of the workbench: tmux on Linux, no AI anywhere on
disk, and the daily C++/Qt loop (configure, build, jump to the error, run,
test, debug) on the same `C-a` keys as everything else. It is produced from
the same source as the main workbench, so the shared parts (popups, pickers,
themes, SSH, Helix, shell) are reused and not forked.

## Goals

- A published branch, `cpp`, that holds the workbench with every AI file, key,
  doc passage and test removed. The restricted machine installs and updates
  from that branch only and never receives an AI-related byte, in the working
  tree or in git history.
- A CI check that proves the branch is clean, and a `doctor` check that proves
  the machine is.
- C++/Qt actions for CMake + Ninja + gdb that can stand in for Qt Creator's
  daily loop.
- One source. A fix to a shared script on `main` reaches `cpp` at the next
  export with no hand work.
- `main` behaves exactly as before for existing installs.

## Non-goals

- Windows and macOS for the `cpp` branch. It supports Linux with tmux. (The
  C++ actions themselves are plain shell and also run from `main` on macOS.)
- qmake or Meson projects, lldb, a graphical debugger front end.
- An offline installer. The exported tree is self-contained, but tools are
  still downloaded at install time as today.
- Herdr or the Herdr app in any form on the `cpp` branch.

## Anti-goals

- An AI term reaching the `cpp` branch, including through a commit message,
  the changelog, a test fixture or a URL.
- C++ scripts that exist in two copies, one per flavour.
- A `cpp` branch that needs manual merges or conflict resolution.

## Constraints

- **Target systems, named by the owner**: Fedora in a Parallels VM on a Mac
  (aarch64 on Apple silicon) for testing, and RHEL on x86_64. Both must work,
  on both architectures: every tool the installer fetches as a release binary
  needs an aarch64 and an x86_64 build, and every package needs a source on
  RHEL as well as Fedora. On RHEL several are outside the base repositories
  (ninja-build is in CRB; Helix, lazygit, btop and others are in EPEL or
  nowhere), so the installer enables CRB and EPEL when it may, falls back to
  release binaries in `~/.local/bin` otherwise, and says plainly which tool it
  could not provide. It must not require a subscription-only repository. The
  other distros `setup.sh` handles keep working but are not the test targets.
- The checkout stays at `~/.config/tmux`; personal settings stay in
  `~/.config/tmux-user/`.
- The existing registries drive everything: `actions.tsv` (keys, hosts) and
  `tools.tsv` (tools, scope). New behaviour goes through them.
- `b`, `D`, `T`, `Q`, `m`, `S`, `W`, `X`, `Y` are bound in `tmux.conf`; every
  key in `actions.tsv` is taken.
- Shared files mention AI in places (`lib.sh`, `tmux.conf`, `install.sh`,
  `update.sh`, `doctor.sh`, `status_right.sh`, `review.sh`, `helix/config.toml`,
  `help.tsv`, the cheatsheets, most docs and tests). Whole-file removal is not
  enough.

## Approaches

1. **A profile inside the same checkout.** `--cpp` records a profile and the
   registries hide AI rows. Smallest job, but the AI scripts remain on disk,
   unused. Rejected: "nothing AI installed" cannot be shown.
2. **One source, a clean published copy.** Tags in the source, an export step
   that writes a stripped tree to a `cpp` branch, CI that verifies it.
   **Chosen by the owner**: only this lets them say the files are not there.
3. **A hand-maintained fork.** Dropped: it drifts and loses the reuse.

## Part 1: tagging and the export

### Tags in the source

- **Whole files** are listed in a manifest, `export/cpp.exclude` (one path or
  glob per line). At least: `herdr/`, `herdr-app/`, `scripts/agent*.sh`,
  `scripts/agents.sh`, `scripts/ai-ask.sh`, `scripts/llm_usage.py`,
  `scripts/reload-agents.sh`, `scripts/herdr-*`, `docs/herdr*.md`,
  `docs/superpowers/`, `CHANGELOG.md`, `install.ps1`, `setup-windows.ps1`,
  `scripts/*.ps1`, the Herdr and Windows tests, `export/` itself.
- **Registry rows**: `actions.tsv` gains a last column, `flavour`, with `all`
  (default when empty), `ai` (dropped by the export) or `cpp` (see Part 3).
  `tools.tsv` gains the scope `cpp`. `help.tsv` rows are tagged the same way.
- **Passages in shared files** sit between marker lines: `# ai:begin` /
  `# ai:end` in shell, Python, TOML and tmux files, `<!-- ai:begin -->` /
  `<!-- ai:end -->` in Markdown. The export deletes the markers and what is
  between them. An optional `# cpp:begin` / `# cpp:end` pair holds text that
  exists only in the export (the markers are removed, the content kept; on
  `main` such a block is commented out or skipped by the reader).
- **Replacements**: `export/cpp.overlay/` holds files copied over the tree
  last, for text that differs wholesale: `README.md`, `cheatsheet.txt` header,
  a short `CHANGELOG.md`.

Code on `main` must stay correct with the markers in place; a marked block is
always a self-contained unit (a function, a case arm, a row, a paragraph).

### The export script

`export/export-cpp.sh <out-dir>` builds the tree from the current checkout:
copy tracked files, drop the manifest's files, drop `ai` rows, strip marked
passages, rewrite the repository URLs and branch (`.../workbench/main/` to
`.../workbench/cpp/`, clones become `--branch cpp --single-branch`), apply the
overlay, write `FLAVOUR` containing `cpp` at the tree's root. It is
deterministic: the same commit gives the same tree.

Scripts read the flavour through one function in `lib.sh` (`wb_flavour`:
the `FLAVOUR` file, else `main`).

### The clean check

`export/check-clean.sh <dir>` fails when any file name or content in the tree
matches a deny-list (`export/deny.txt`, case-insensitive): at least `claude`,
`codex`, `anthropic`, `openai`, `herdr`, `copilot`, `gemini`, `llm`,
`\bAI\b`, `agent` as a word. Legitimate hits (`ssh-agent`, `User-Agent`) are
listed in `export/allow.txt`, one pattern per line with the reason beside it.
The check also fails if a marker line survives.

### Publishing

A CI job on every push to `main`:

1. runs the export,
2. runs the clean check on the result,
3. runs the exported tree's own tests inside it,
4. commits the tree to the `cpp` branch if it changed.

`cpp` is an orphan branch: it shares no history with `main`, so a
single-branch clone carries no AI object. Each export is one new commit on top
of the previous export, so `git pull --ff-only` always works on the machine.
The commit message is fixed text plus the date and the source commit's short
hash; it never copies a message from `main`. A failed check publishes nothing.

## Part 2: install, update, doctor

- **Install on the restricted machine**:
  `curl -sL https://raw.githubusercontent.com/irlm/workbench/cpp/install.sh | bash`.
  In the export the installer has one mode: tmux, Helix, the light tool set and
  the `cpp` tool scope. Herdr, the Herdr app, `--router`, `--agent` and
  `--herdr*` flags do not exist there (they were in marked passages).
- **`--cpp` on `main`**: installs the `cpp` tool scope and records
  `cpp=on` in `~/.config/tmux-user/options.env`, so the C++ actions are also
  available beside the AI ones on an unrestricted machine. This is how the
  C++ part is developed and tested without the restricted machine.
- **Tools in scope `cpp`**: cmake, ninja, gdb, clangd, clang-format,
  clang-tidy, ccache. Distro package names are the builder's to map
  (apt, dnf, pacman, zypper as `setup.sh` does today).
- **Update**: `dotup` on the machine pulls `cpp` and reruns the same steps as
  today minus the marked ones.
- **`C-a s` from that machine** installs the `cpp` branch on the server it
  connects to (the URL rewrite covers it).
- **Doctor, in the export**, adds an "AI-free" section and exits non-zero on
  any finding: the checkout's branch is `cpp`; `check-clean` data is not
  needed on the machine, so the section instead reports any of a fixed list of
  AI CLIs found on `PATH` and any of their known config directories in the
  home folder. The list is kept in the export under a neutral file name and
  is the one allow-listed place those names appear.

## Part 3: the C++/Qt actions

New scripts under `scripts/cpp/`, one row each in `actions.tsv` with flavour
`cpp`. A `cpp` row is bound when the tree's flavour is `cpp` or `cpp=on` is
set. Hosts: `tmux` on the export; `all` is acceptable on `main` where the
script only needs a pane and a popup.

Shared ground for all of them:

- **Project root**: the nearest ancestor of the pane's folder holding
  `CMakePresets.json` or a top-level `CMakeLists.txt` (the git root wins when
  both it and a subfolder have one).
- **State per project** in `${XDG_STATE_HOME:-~/.local/state}/workbench/cpp/<hash of root>/`:
  the chosen preset or build type, the build folder, the last target, the last
  build log.
- **No preset file**: build types Debug, Release, RelWithDebInfo in
  `build/<type>`, generator Ninja.
- Configure always sets `CMAKE_EXPORT_COMPILE_COMMANDS=ON` and links
  `compile_commands.json` into the root so clangd reads the real flags.
  `ccache` is used as the compiler launcher when present and not already set.

| Key (proposed) | Action | What it does |
|---|---|---|
| `C-a B` | build | `cmake --build` on the current choice in a bottom pane (reused if open), output kept in the log. Configures first if the build folder is missing. Ends with a one-line summary: targets built, errors, warnings. |
| `C-a C-p` | configure | Picker over presets or build types; Enter configures and makes it current. |
| `C-a C-e` | errors | Picker over the last build's errors and warnings (gcc and clang `file:line:col`, ninja `FAILED:`, moc and uic messages), message previewed with the source beside it; Enter opens the editor there through the existing file:line opener. |
| `C-a R` | run | Picker over executable targets (from the CMake File API, not by scanning the folder); builds it, runs it in the bottom pane. Remembers the last one. |
| `C-a y` | tests | Picker over `ctest` tests (`--show-only=json-v1`), multi-select; a row reruns the failed ones with `--output-on-failure`. |
| `C-a C-x` | debug | Picker over executable targets; builds, then starts gdb in a split beside the editor with its source view and the Qt pretty-printers loaded. The gdb pane is marked with a tmux pane option so other actions can find it. |
| `C-a C-q` | Qt docs | Picker over the classes in the locally installed Qt documentation (`qtpaths --query QT_INSTALL_DOCS`), opened in `w3m` in a popup. Says which package is missing when the docs are not installed. |

The keys are the designer's call from what is free; the builder confirms each
against `tmux.conf` and tmux's defaults and may move one, keeping `B` for
build. The keys the AI actions held (`a`, `$`, `C-r`, `C-b`) stay unbound in
the export, so muscle memory from the main workbench never triggers something
else.

In Helix (`helix/config.toml`, and a new `helix/languages.toml`):

- a key sets a breakpoint at the cursor line in the marked gdb pane (a script
  that sends `break file:line`), and says so when no gdb pane is open;
- a key opens the current `.ui` file in Qt Designer (whichever of `designer6`,
  `designer-qt5`, `designer` exists), with a message when there is no display;
- QML with `qmlls` (the binary's name varies by Qt version and distro),
  clang-format as the C and C++ formatter, clang-tidy through clangd.
- The existing "send selection to the agent" key is in a marked passage.

Qt pretty-printers: gdb must show `QString`, `QByteArray`, `QList`, `QMap`,
`QVariant` readably on the machine's Qt (5 or 6, detected with `qtpaths`).
The builder chooses the printer set and whether it is vendored or installed
from the distro; it must be loadable without network at debug time and must
pass the clean check.

Review (`C-a C-d`) and worktrees (`C-a C-g`) stay; the half of review that
sends a hunk to an agent is in a marked passage.

## Docs

- The export's `README.md` (overlay) describes only the C++/Qt flavour.
- `docs/cpp.md` on `main`: the C++/Qt guide, flavour-neutral, shipped in both.
- `docs/installation.md` and `docs/features.md` on `main` gain a section on
  the flavour and how the export works; those sections are AI-marked so they
  do not ship (they describe what was removed).
- The cheatsheet and `C-a ?` are generated from the registries, so they follow
  the flavour.

## Tests

- Export tests on `main`: the script is deterministic; a fixture tree with one
  of each tag kind exports as expected; the real tree passes the clean check;
  every shell and Python file in the export still parses; `actions.sh` in the
  export binds no `ai` row and all `cpp` rows.
- C++ action tests run in both trees against a small fixture CMake project
  with fake `cmake`, `ninja`, `ctest` and `gdb` on `PATH`, in the style of the
  existing workflow tests: root detection, preset choice, the error parser on
  recorded gcc, clang, moc and ninja output, target listing from a recorded
  File API reply, the breakpoint key.
- Mixed test files are split so AI tests live in excluded files.
- CI installs the exported tree in a Fedora container and a RHEL-compatible
  one (UBI or a rebuild such as Rocky or Alma) on x86_64, and runs `doctor`
  there. aarch64 is covered by the owner's Fedora VM, with a CI job if the
  runner offers that architecture.

## Left to the builder

- The exact marker syntax per file type and how `main` skips `cpp:` blocks.
- The export script's language (shell or Python; Python is already required).
- Distro package names, the `qmlls` and Designer binary names.
- The Qt pretty-printer source.
- The final keys, within the rule above.
- The order of work. A sensible one: tags, export and clean check first
  (shippable alone as a no-AI tmux workbench), then install and doctor, then
  the C++ actions one at a time.

## Settled after the builder's read (the designer's calls)

- **The export's one mode** is today's desktop default minus the AI parts:
  tmux, Helix, the tools of scopes `all` and `desktop`, the shell integration,
  the font, plus scope `cpp`. `--server` stays for the machines `C-a s`
  reaches. `--full` stays (toolchains, Docker). `--nvim` is removed in the
  export: it clones a separate repository the clean check never sees.
- **The installer on Linux is dnf-aware in its default mode**, not only in
  `--server` and `--full`; today's default path assumes apt.
- **`themes.json`** cannot hold markers; the export strips the Herdr key and
  rewrites the descriptions with a JSON-aware step.
- **Host names** `herdr` and `herdr-app` in the `hosts` columns are removed by
  the export; a row left with no host is dropped.
- **Labels** that name the removed half of an action (review's "send") get a
  neutral wording through the `cpp:` block or the overlay.
- **`.github/workflows/check.yml`** is excluded from the export; the `cpp`
  branch carries its own small workflow from the overlay. The publish job
  needs write permission to the repository's contents.
- **Per-project configure arguments**: the project state holds extra
  arguments for configure (`CMAKE_PREFIX_PATH`, a toolchain file, cache
  variables) and environment for run and debug, edited from the configure
  picker, so a project built against a Qt outside the system paths works
  without a preset file. The Qt tools (`qtpaths`, `qmlls`, Designer, docs)
  are looked up in that Qt first, then on `PATH`.

## Qt 5 and Qt 6 (the owner's answers)

The owner does not know yet whether the code is Qt 5 or Qt 6; the work is a
rewrite to a new version, so Qt 6 is the default, and both must be supported.
Qt is installed by the installer when it is missing.

- **Install**: `--cpp` (and the export's installer) installs the Qt 6
  development packages from the distro when no Qt 6 is found: base,
  declarative (QML), tools (Designer, `qmlls`, linguist), the documentation
  and the debug-info needed by the pretty-printers. `--qt5` adds the Qt 5
  equivalents; both can be installed side by side. A Qt that is already there
  (distro or the Qt installer's `~/Qt`, `/opt/Qt`) is used and nothing is
  installed over it. The builder maps the package names for Fedora and RHEL
  and states what each RHEL major offers (Qt 5 and Qt 6 come from different
  repositories there); where a version has no package source the installer
  says so and does not fail the rest.
- **Per project, not per machine**: after configure, the project's Qt is read
  from its CMake cache (`Qt6_DIR` / `Qt5_DIR`). The docs picker, Designer,
  `qmlls` and the pretty-printers all follow that version, so a Qt 5 tree and
  its Qt 6 rewrite can be open side by side in two tmux windows. Before the
  first configure, or outside a project, Qt 6 is assumed.
- A project that supports both (`find_package(QT NAMES Qt6 Qt5)`) gets a row
  per installed version in the configure picker, each with its own build
  folder.

## Defaults the owner has not confirmed

Asked and not answered; built this way unless corrected:

- The installer has sudo and can reach the distro repositories and GitHub.
  Without sudo it installs what it can into `~/.local` and lists the rest.
- `gh` and the GitHub dashboard key (`C-a G`) are left out of the clean copy,
  because `gh` carries AI commands of its own and the branch's history cannot
  be cleaned later. The deny-list is the designer's, not an official one.
- Run, debug and Designer need a display. With `DISPLAY` or `WAYLAND_DISPLAY`
  set (the machine's own screen, or SSH with X forwarding) they work; with
  neither, run and debug still start for non-GUI targets and Designer refuses
  with a message.

## The designer's calls (not decided by the owner)

Everything in Part 3 beyond "cmake, ninja, gdb, replaces Qt Creator" was
proposed and accepted as a whole, not item by item. Also the designer's:
`--cpp` existing on `main`; the orphan branch with append-only commits; Linux
only; freed AI keys left unbound; doctor failing on AI CLIs found on `PATH`
even when the workbench did not install them; no offline installer.

## Changed while building

- `--full` and `setup.sh` are not in the export (the design kept them): `setup.sh` installs the GitHub CLI, Neovim and five language toolchains this flavour has no use for, and marking it would have doubled the marked surface. The export has the default mode and `--server`.
- The long guides (`docs/installation.md`, `features.md`, `usage.md`, `customization.md`, `docs/README.md`) are left out of the export instead of being marked; it ships its own `README.md` and `docs/cpp.md`.
- The export copies only files git tracks, and refuses a link that leaves the repository.
- The Qt pretty-printers are this repository's own small set (`scripts/cpp/qt_printers.py`: QString, QByteArray, QChar, QLatin1String, Qt 6 QList, QVector). No packaged Qt 6 printers were found for Fedora or RHEL. QMap and QVariant, named in the design, are not covered.
- Publishing waits for the repository variable `CPP_PUBLISH`.
- Registry flavour `main` joins `ai`: rows that are not AI themselves but are left out (the GitHub dashboard).
- `gdb` is not set up by `--cpp` on macOS.
