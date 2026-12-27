# C++ and Qt

CMake, Ninja and gdb on the `C-a` keys, under tmux. The keys work on the project the current pane is in: the Git checkout when CMake starts at its top, else the highest folder above the pane with a `CMakeLists.txt` or a `CMakePresets.json`.

They are on in the `cpp` flavour of the workbench, and anywhere else after `install.sh --cpp`.

## Keys

| Key | What it does |
|-----|--------------|
| `C-a B` | Build, in a pane below the current one. Configures first when the build folder is missing. The pane stays with the result and is reused by the next build, run or test. |
| `C-a C-p` | Choose the preset or build type and configure. `C-e` edits extra configure arguments, `C-v` the environment for run and debug. |
| `C-a C-e` | The errors and warnings of the last build, with the source beside each one. Enter opens the editor at that line and comes back to the list. |
| `C-a R` | Pick an executable, build it, run it in the pane below. The last one picked is first. |
| `C-a y` | Pick tests (`Tab` marks several), build, run them with `ctest`. The first row runs them all; after a failure, a row above it reruns the ones that failed. |
| `C-a C-x` | Pick an executable, build it, start gdb on it in a pane beside the editor, with gdb's source view. |
| `C-a C-q` | The Qt documentation installed on the machine, for the project's Qt. |

In Helix, under the `-` leader:

| Key | What it does |
|-----|--------------|
| `- b` | A breakpoint at the cursor line, typed into the gdb pane that `C-a C-x` opened. |
| `- u` | Open the current `.ui` file in Qt Designer. |

## Configure

With a `CMakePresets.json` (or `CMakeUserPresets.json`), `C-a C-p` lists its configure presets and runs `cmake --preset <name>`. Without one it offers Debug, Release and RelWithDebInfo, configured with Ninja in `build/<type>`.

Every configure asks for `compile_commands.json` and links it into the project root, so clangd reads the real flags. A `compile_commands.json` of your own in the root is left alone. Without presets, `ccache` is the compiler launcher when it is installed.

A project that needs more, such as a Qt from the Qt installer, gets it once through `C-e` in the picker:

```
-DCMAKE_PREFIX_PATH=/opt/Qt/6.8.0/gcc_64
```

These lines, the choice, the last target and the last build log are kept per project in `~/.local/state/workbench/cpp/`, outside the checkout.

## Qt 5 and Qt 6

The Qt version belongs to the project, not to the machine. After a configure, the project's Qt is read from its CMake cache, and the documentation, Designer and the gdb printers follow it. A Qt 5 tree and its Qt 6 rewrite can be open in two windows, each with its own tools. Before the first configure, Qt 6 is assumed.

A project written for both (`find_package(QT NAMES Qt6 Qt5 ...)`) gets a row per installed version in `C-a C-p`, each with its own build folder (`build/Debug-qt6`, `build/Debug-qt5`).

`install.sh --cpp` installs Qt 6 from the distribution when no Qt 6 is found; `--qt5` adds Qt 5. A Qt that is already installed is not touched.

## Debugging

`C-a C-x` starts `gdb -tui` with the executable loaded; type `run` (or `start`) there. `- b` in Helix sets breakpoints from the editor; it needs the program stopped or not yet started, as typing in gdb does.

`QString`, `QByteArray`, `QChar`, `QLatin1String`, `QList` (Qt 6) and `QVector` print as their contents (`scripts/cpp/qt_printers.py`). The printers read Qt's private members, so gdb needs Qt's debug information: on Fedora and RHEL gdb offers to fetch it through debuginfod, or install it with `dnf debuginfo-install qt6-qtbase`. Other Qt containers print as plain structs.

Use a Debug or RelWithDebInfo build; the key says so when the build has no debug information.

In a Linux virtual machine on a Mac with an M4-class chip, gdb stops at `run` with `Unable to fetch SVE/SSVE vector length: Invalid argument`: the processor reports SME without SVE, which gdb does not expect. Boot the kernel without SME: `sudo grubby --update-kernel=ALL --args=arm64.nosme`, then reboot. `update.sh --check` warns when the machine is in this state. Seen on Fedora 44 aarch64 under Parallels with gdb 18.1; x86_64 machines are not affected.

## A display

Running a GUI program and Qt Designer need a display: the machine's own screen, or SSH with X forwarding (`ssh -X`). Without one, command-line targets still run and debug, and `- u` says that Designer cannot open.

## The editor

`helix/languages.toml` is linked where the C++ keys are on: clangd with clang-tidy's checks, `clang-format` as the formatter for C and C++ (the project's `.clang-format`), and `qmlls` for QML. Distributions install `qmlls` under several names; the installer links the one it finds as `~/.local/bin/qmlls`.

## Settings

| Option (`~/.config/tmux-user/options.env`, or `set -g @name` in tmux) | Meaning |
|---|---|
| `cpp=on` | The C++ keys are bound (written by `install.sh --cpp`; always on in the `cpp` flavour). |
| `cpp_pane_size=30%` | Height of the pane the build, run and tests use. |

## Install notes

The command-line tools (Helix, fzf, ripgrep, fd, bat, btop, zoxide, delta, difftastic) come from their GitHub releases. When a release cannot be fetched, the installer takes the distribution's package instead and says so. GitHub limits unsigned release lookups per address and hour; behind a shared address, `WB_GITHUB_TOKEN=<a read-only token>` in front of the install command lifts that limit. The token is used for those lookups only.

A package the distribution does not have is named at the end of the install (`Packages that could not be installed: ...`) and the rest goes on.

## Health check

`update.sh --check` reports a missing gdb, clang-format, clang-tidy, ctest or qmlls, which Qt versions CMake will find, and whether Helix's language settings are linked.
