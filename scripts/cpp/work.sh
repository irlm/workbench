#!/usr/bin/env bash
# What runs inside the work pane: configure when the build folder is not
# there yet, build, then optionally run a target or the tests.
#
#   work.sh <root> configure
#   work.sh <root> build
#   work.sh <root> run <target>
#   work.sh <root> test [ctest arguments]
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/cpp/lib.sh
source "$SCRIPT_DIR/lib.sh"
root=$1; step=${2:-build}; shift 2 2>/dev/null || shift $#
state=$(cpp_state "$root") || exit 1
build=$(cpp_build_dir "$root")
log="$state/build.log"
export CLICOLOR_FORCE=1 CMAKE_COLOR_DIAGNOSTICS=ON
say() { printf '\033[1m%s\033[0m\n' "$*"; }

configure() {
    local kind name qt dir
    IFS=$'\t' read -r kind name qt < <(cpp_choice "$root")
    local -a command=(cmake)
    if [ "$kind" = preset ]; then
        command+=(--preset "$name")
    else
        command+=(-S "$root" -B "$build" -G Ninja "-DCMAKE_BUILD_TYPE=$name")
        if command -v ccache >/dev/null 2>&1 && ! grep -q COMPILER_LAUNCHER < <(cpp_state_lines "$state/args"); then
            command+=(-DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache)
        fi
        if [ -n "$qt" ]; then
            # find_package(QT NAMES Qt6 Qt5) takes the first it finds; QT_DIR names the one wanted.
            dir=$(cpp_qt_query "$qt" QT_INSTALL_LIBS) && command+=("-DQT_DIR=$dir/cmake/Qt$qt")
        fi
    fi
    command+=(-DCMAKE_EXPORT_COMPILE_COMMANDS=ON)
    while IFS= read -r arg; do command+=("$arg"); done < <(cpp_state_lines "$state/args")
    # The File API query: the reply lists the executables (run, debug).
    mkdir -p "$build/.cmake/api/v1/query" && : > "$build/.cmake/api/v1/query/codemodel-v2"
    say "configure: ${command[*]}"
    (cd "$root" && "${command[@]}") 2>&1 | tee "$log"
    local rc=${PIPESTATUS[0]}
    if [ "$rc" -eq 0 ]; then
        printf '%s\n' "$build" > "$state/build-dir"
        # clangd reads the real flags from the root; a file that is not a link is the project's own.
        if [ -f "$build/compile_commands.json" ] && { [ -L "$root/compile_commands.json" ] || [ ! -e "$root/compile_commands.json" ]; }; then
            ln -sfn "$build/compile_commands.json" "$root/compile_commands.json"
        fi
    fi
    return "$rc"
}

build() {
    local started=$SECONDS rc
    if [ ! -f "$build/CMakeCache.txt" ]; then configure || { say "✗ configure failed · $(python3 "$SCRIPT_DIR/errors.py" --summary "$log")"; return 1; }; fi
    local -a command=(cmake --build "$build")
    [ $# -eq 0 ] || command+=(--target "$@")
    say "build: ${command[*]}"
    "${command[@]}" 2>&1 | tee "$log"
    rc=${PIPESTATUS[0]}
    if [ "$rc" -eq 0 ]; then say "✓ built · $(python3 "$SCRIPT_DIR/errors.py" --summary "$log") · $((SECONDS - started))s"
    else say "✗ build failed · $(python3 "$SCRIPT_DIR/errors.py" --summary "$log") · C-a C-e lists them"; fi
    return "$rc"
}

# The environment kept for run and debug (state/env, NAME=value lines).
with_env() {
    local -a pairs=()
    while IFS= read -r pair; do pairs+=("$pair"); done < <(cpp_state_lines "$state/env")
    env ${pairs[@]+"${pairs[@]}"} "$@"
}

case "$step" in
    configure)
        configure; rc=$?
        if [ "$rc" -eq 0 ]; then say "✓ configured · $build"; else say "✗ configure failed · $(python3 "$SCRIPT_DIR/errors.py" --summary "$log")"; fi
        exit "$rc" ;;
    build) build; exit $? ;;
    run)
        target=${1:?target}
        build "$target" || exit $?
        binary=$(python3 "$SCRIPT_DIR/targets.py" "$build" | awk -F '\t' -v name="$target" '$1 == name {print $2; exit}')
        [ -n "$binary" ] && [ -x "$binary" ] || { say "✗ $target has no executable in $build"; exit 1; }
        say "run: $binary"
        cd "$root" && with_env "$binary"; rc=$?
        say "$target exited with status $rc"; exit "$rc" ;;
    test)
        build || exit $?
        say "test: ctest --test-dir $build --output-on-failure $*"
        with_env ctest --test-dir "$build" --output-on-failure "$@"; exit $? ;;
    *) printf 'Unknown step: %s\n' "$step" >&2; exit 2 ;;
esac
