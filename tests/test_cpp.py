"""The C++ actions (scripts/cpp): the project root, presets, the choice and
its build folder, the error parser, the target list, and the configure and
build steps against a fake cmake."""
import importlib.util
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
CPP = REPO / 'scripts' / 'cpp'
BASH = shutil.which('bash')


def module(name):
    spec = importlib.util.spec_from_file_location(name, CPP / f'{name}.py')
    loaded = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(loaded)
    return loaded


presets, targets, errors = module('presets'), module('targets'), module('errors')

GCC = '''[3/9] Building CXX object CMakeFiles/app.dir/src/mainwindow.cpp.o
FAILED: CMakeFiles/app.dir/src/mainwindow.cpp.o
/usr/bin/c++ -o CMakeFiles/app.dir/src/mainwindow.cpp.o -c /p/src/mainwindow.cpp
/p/src/mainwindow.cpp: In member function 'void MainWindow::save()':
/p/src/mainwindow.cpp:42:17: error: 'ext' was not declared in this scope
   42 |     auto path = m_title + ext;
/p/src/mainwindow.cpp:50:9: warning: unused variable 'n' [-Wunused-variable]
In file included from /p/src/main.cpp:1:
/p/src/mainwindow.h:12:10: fatal error: QtWidgets/QMainWindow: No such file or directory
ninja: build stopped: subcommand failed.
'''
CLANG = '''\x1b[1m../src/util.cpp:7:3: \x1b[0m\x1b[0;1;31merror: \x1b[0m\x1b[1muse of undeclared identifier 'foo'\x1b[0m
../src/util.cpp:9:1: warning: non-void function does not return a value [-Wreturn-type]
1 warning and 1 error generated.
'''
MOC = '''/p/src/widget.h:14: Error: Class declaration lacks Q_OBJECT macro.
/p/src/widget.h:20: Warning: Property declaration name has no READ accessor function or associated MEMBER variable.
/p/src/other.h:3:1: error: Parse error at "class"
'''
LINK = '''/usr/bin/ld: CMakeFiles/app.dir/src/main.cpp.o: in function `main':
main.cpp:(.text+0x1f): undefined reference to `Widget::Widget()'
/p/src/main.cpp:12: undefined reference to `helper()'
collect2: error: ld returned 1 exit status
'''
UIC = '''AutoUic error
uic: Error in line 3, column 5 : Unexpected element nope
File '/p/src/form.ui' is not valid
'''
CMAKE = '''CMake Error at CMakeLists.txt:7 (find_package):
  By not providing "FindQt6.cmake" in CMAKE_MODULE_PATH this project has
  asked CMake to find a package configuration file provided by "Qt6"
'''


class ErrorParserTests(unittest.TestCase):
    def rows(self, text, *folders):
        return errors.diagnostics(text.splitlines(True), folders)

    def test_gcc_errors_warnings_and_the_failed_edge(self):
        rows = self.rows(GCC)
        self.assertIn(('/p/src/mainwindow.cpp', '42', '17', 'error', "'ext' was not declared in this scope"), rows)
        self.assertIn(('/p/src/mainwindow.cpp', '50', '9', 'warning', "unused variable 'n' [-Wunused-variable]"), rows)
        self.assertIn(('/p/src/mainwindow.h', '12', '10', 'error', 'QtWidgets/QMainWindow: No such file or directory'), rows)
        # ninja's FAILED line is dropped where the compiler explains the failure...
        self.assertFalse([row for row in rows if row[4].startswith('failed: ')])
        self.assertEqual(errors.summary(rows), '2 errors, 1 warning')
        # ...and is all there is to show where nothing does.
        self.assertEqual(self.rows('FAILED: [code=1] gen/version.h\nninja: build stopped: subcommand failed.\n'),
                         [('', '', '', 'error', 'failed: [code=1] gen/version.h')])
        self.assertFalse([row for row in rows if 'In member function' in row[4] or 'In file included' in row[4]])

    def test_clang_colours_are_stripped_and_relative_paths_resolved(self):
        with tempfile.TemporaryDirectory() as scratch:
            source = Path(scratch).resolve() / 'src'; source.mkdir()
            build = Path(scratch).resolve() / 'build'; build.mkdir()
            (source / 'util.cpp').write_text('x\n')
            rows = self.rows(CLANG, str(build), str(source.parent))
            self.assertEqual(rows[0], (str(source / 'util.cpp'), '7', '3', 'error', "use of undeclared identifier 'foo'"))
            self.assertEqual(rows[1][3], 'warning')
            self.assertEqual(len(rows), 2)

    def test_moc_uic_linker_and_cmake_messages(self):
        moc = self.rows(MOC)
        self.assertEqual([(r[1], r[3]) for r in moc], [('14', 'error'), ('20', 'warning'), ('3', 'error')])
        link = self.rows(LINK)
        self.assertIn(('/p/src/main.cpp', '12', '', 'error', "undefined reference to `helper()'"), link)
        self.assertTrue(any('ld returned 1 exit status' in r[4] for r in link))
        self.assertTrue(any(r[0] == 'main.cpp' and 'Widget::Widget' in r[4] for r in link))
        uic = self.rows(UIC)
        self.assertTrue(any(r[1] == '3' and r[2] == '5' and 'Unexpected element' in r[4] for r in uic), uic)
        cmake = self.rows(CMAKE)
        self.assertEqual(cmake[0][:4], ('CMakeLists.txt', '7', '', 'error'))
        self.assertIn('FindQt6.cmake', cmake[0][4])

    def test_a_clean_build_has_nothing(self):
        self.assertEqual(self.rows('[1/2] Building CXX object a.o\n[2/2] Linking CXX executable app\n'), [])
        self.assertEqual(errors.summary([]), '0 errors, 0 warnings')


class PresetTests(unittest.TestCase):
    def test_inherits_hidden_macros_includes_and_the_default_folder(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch).resolve()
            (root / 'CMakePresets.json').write_text(json.dumps({'version': 6, 'include': ['more.json'], 'configurePresets': [
                {'name': 'base', 'hidden': True, 'generator': 'Ninja', 'binaryDir': '${sourceDir}/out/${presetName}'},
                {'name': 'debug', 'inherits': 'base', 'displayName': 'Debug build'},
                {'name': 'rel', 'inherits': ['base'], 'binaryDir': 'rel-${sourceDirName}'},
                {'name': 'bare'}]}))
            (root / 'more.json').write_text(json.dumps({'version': 6, 'configurePresets': [{'name': 'shared', 'binaryDir': '/abs/x'}]}))
            (root / 'CMakeUserPresets.json').write_text(json.dumps({'version': 6, 'configurePresets': [{'name': 'mine', 'inherits': 'debug'}]}))
            rows = {name: (folder, shown) for name, folder, shown in presets.presets(root)}
            self.assertNotIn('base', rows)
            self.assertEqual(rows['debug'], (str(root / 'out/debug'), 'Debug build'))
            self.assertEqual(rows['rel'][0], str(root / f'rel-{root.name}'))
            self.assertEqual(rows['bare'][0], str(root / 'build/bare'))
            self.assertEqual(rows['shared'][0], '/abs/x')
            self.assertEqual(rows['mine'][0], str(root / 'out/mine'))

    def test_a_folder_without_presets_or_with_a_broken_file_has_none(self):
        with tempfile.TemporaryDirectory() as scratch:
            self.assertEqual(presets.presets(scratch), [])
            (Path(scratch) / 'CMakePresets.json').write_text('{ not json')
            self.assertEqual(presets.presets(scratch), [])


def write_reply(build, items):
    """A File API reply: items are (name, type, artifact path or None)."""
    reply = Path(build) / '.cmake/api/v1/reply'; reply.mkdir(parents=True, exist_ok=True)
    entries = []
    for name, kind, path in items:
        (reply / f'target-{name}.json').write_text(json.dumps({'name': name, 'type': kind, 'artifacts': [{'path': path}] if path else []}))
        entries.append({'name': name, 'jsonFile': f'target-{name}.json'})
    (reply / 'codemodel-v2-1.json').write_text(json.dumps({'configurations': [{'name': 'Debug', 'targets': entries}]}))
    (reply / 'index-2026.json').write_text(json.dumps({'objects': [{'kind': 'codemodel', 'jsonFile': 'codemodel-v2-1.json'}]}))


class TargetTests(unittest.TestCase):
    def test_only_executables_with_their_paths(self):
        with tempfile.TemporaryDirectory() as build:
            self.assertIsNone(targets.executables(build))
            write_reply(build, [('app', 'EXECUTABLE', 'bin/app'), ('core', 'STATIC_LIBRARY', 'libcore.a'),
                                ('tool', 'EXECUTABLE', '/abs/tool'), ('all_docs', 'UTILITY', None)])
            self.assertEqual(targets.executables(build), [('app', str(Path(build) / 'bin/app')), ('tool', '/abs/tool')])


class ShellTests(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory(prefix='wb-cpp-')
        self.addCleanup(self.scratch.cleanup)
        self.root = Path(self.scratch.name).resolve()
        self.bin = self.root / 'bin'; self.bin.mkdir()
        self.project = self.root / 'project'; (self.project / 'src').mkdir(parents=True)
        (self.project / 'CMakeLists.txt').write_text('project(x)\n')
        self.env = {k: v for k, v in os.environ.items() if not k.startswith(('TMUX', 'HERD', 'HC_'))}   # no multiplexer of the session running the tests
        self.env.update(PATH=f'{self.bin}:' + os.environ['PATH'], XDG_STATE_HOME=str(self.root / 'state'),
                        TMUX_CONFIG_DIR=str(REPO), TMUX_THEME_DIR=str(self.root / 'user'), HOME=str(self.root / 'home'),
                        CALLS=str(self.root / 'calls'), GIT_CEILING_DIRECTORIES=str(self.root))
        (self.root / 'home').mkdir()

    def executable(self, name, body):
        path = self.bin / name
        path.write_text('#!/bin/bash\n' + body + '\n'); path.chmod(0o755)
        return path

    def lib(self, snippet, cwd=None):
        return subprocess.run([BASH, '-c', f'source "{CPP}/lib.sh"; {snippet}'], env=self.env, cwd=cwd or self.project,
                              capture_output=True, text=True, timeout=20)

    def test_sme_without_sve_is_recognized(self):
        info = self.root / 'cpuinfo'
        for features, expected in (('fp asimd sme sme2 smei16i64', 0), ('fp asimd sve sme', 1), ('fp asimd', 1), ('fp smefa64', 1)):
            info.write_text(f'processor\t: 0\nFeatures\t: {features}\n')
            self.assertEqual(self.lib(f'cpp_sme_without_sve "{info}"').returncode, expected, features)
        self.assertEqual(self.lib(f'cpp_sme_without_sve "{self.root}/absent"').returncode, 1)

    def fake_cmake(self):
        # Records its arguments; a configure writes a cache and the File API reply the query asks for.
        self.executable('cmake', r'''printf '%s\n' "$*" >> "$CALLS"
if [ "$1" = --build ]; then
    [ -z "${BUILD_OUTPUT:-}" ] || printf '%s\n' "$BUILD_OUTPUT"
    exit "${BUILD_STATUS:-0}"
fi
build=""; while [ $# -gt 0 ]; do case "$1" in -B) build=$2; shift ;; --preset) build="$PWD/out/$2"; shift ;; esac; shift; done
mkdir -p "$build" && printf 'CMAKE_BUILD_TYPE:STRING=Debug\n%s\n' "${CACHE_EXTRA:-}" > "$build/CMakeCache.txt"
echo '[]' > "$build/compile_commands.json"
[ ! -f "$build/.cmake/api/v1/query/codemodel-v2" ] || python3 - "$build" <<'PY'
import json, sys
from pathlib import Path
reply = Path(sys.argv[1]) / '.cmake/api/v1/reply'; reply.mkdir(parents=True, exist_ok=True)
(reply / 'target-app.json').write_text(json.dumps({'name': 'app', 'type': 'EXECUTABLE', 'artifacts': [{'path': 'app'}]}))
(reply / 'codemodel-v2-1.json').write_text(json.dumps({'configurations': [{'targets': [{'name': 'app', 'jsonFile': 'target-app.json'}]}]}))
(reply / 'index-1.json').write_text(json.dumps({'objects': [{'kind': 'codemodel', 'jsonFile': 'codemodel-v2-1.json'}]}))
PY
echo "-- Build files have been written to: $build"''')

    def work(self, *args, **extra):
        return subprocess.run([BASH, str(CPP / 'work.sh'), str(self.project), *args], env=dict(self.env, **extra),
                              cwd=self.project, capture_output=True, text=True, timeout=30)

    def calls(self):
        path = Path(self.env['CALLS'])
        return path.read_text().splitlines() if path.exists() else []

    def test_the_root_is_the_highest_cmake_folder_or_the_checkout(self):
        sub = self.project / 'src' / 'deep'; sub.mkdir()
        (self.project / 'src' / 'CMakeLists.txt').write_text('add_library(a a.cpp)\n')
        self.assertEqual(self.lib('cpp_root', cwd=sub).stdout.strip(), str(self.project))
        plain = self.root / 'plain'; plain.mkdir()
        self.assertNotEqual(self.lib('cpp_root', cwd=plain).returncode, 0)
        self.assertIn('No CMake project here', self.lib('cpp_need_root', cwd=plain).stderr)
        # Inside a checkout whose top has no CMake file, the search stops at the checkout.
        repo = self.root / 'repo'; (repo / 'cpp' / 'lib').mkdir(parents=True)
        subprocess.run(['git', 'init', '-q', str(repo)], check=True, env=dict(self.env, GIT_CEILING_DIRECTORIES=''))
        (repo / 'cpp' / 'CMakeLists.txt').write_text('project(y)\n')
        (self.root / 'CMakeLists.txt').write_text('project(outside)\n')
        env = dict(self.env, GIT_CEILING_DIRECTORIES='')
        found = subprocess.run([BASH, '-c', f'source "{CPP}/lib.sh"; cpp_root'], env=env, cwd=repo / 'cpp' / 'lib', capture_output=True, text=True)
        self.assertEqual(found.stdout.strip(), str(repo / 'cpp'))

    def test_the_default_choice_and_its_build_folder(self):
        self.assertEqual(self.lib('cpp_choice "$PWD"').stdout, 'type\tDebug\t\n')
        self.assertEqual(self.lib('cpp_build_dir "$PWD"').stdout.strip(), str(self.project / 'build/Debug'))
        (self.project / 'CMakePresets.json').write_text(json.dumps({'version': 6, 'configurePresets': [
            {'name': 'dev', 'binaryDir': '${sourceDir}/out/dev'}, {'name': 'rel'}]}))
        self.assertEqual(self.lib('cpp_choice "$PWD"').stdout, 'preset\tdev\t\n')
        self.assertEqual(self.lib('cpp_build_dir "$PWD"').stdout.strip(), str(self.project / 'out/dev'))
        self.lib('printf "type\\tRelease\\t5\\n" > "$(cpp_state "$PWD")/choice"')
        self.assertEqual(self.lib('cpp_build_dir "$PWD"').stdout.strip(), str(self.project / 'build/Release-qt5'))

    def test_the_qt_major_comes_from_the_cache(self):
        build = self.root / 'b'; build.mkdir()
        self.assertEqual(self.lib(f'cpp_qt_major "{build}"').stdout.strip(), '6')
        (build / 'CMakeCache.txt').write_text('Qt6_DIR:PATH=Qt6_DIR-NOTFOUND\nQt5_DIR:PATH=/usr/lib64/cmake/Qt5\n')
        self.assertEqual(self.lib(f'cpp_qt_major "{build}"').stdout.strip(), '5')
        (build / 'CMakeCache.txt').write_text('Qt6_DIR:PATH=/opt/Qt/6.8.0/gcc_64/lib/cmake/Qt6\n')
        self.assertEqual(self.lib(f'cpp_qt_major "{build}"').stdout.strip(), '6')

    def test_a_cache_this_tool_did_not_write_never_names_the_qt_to_run(self):
        build = self.project / 'build/Debug'; build.mkdir(parents=True)
        outside = self.root / 'opt/Qt/6.8.0/gcc_64'; (outside / 'lib/cmake/Qt6').mkdir(parents=True)
        inside = self.project / 'vendor/qt'; (inside / 'lib/cmake/Qt6').mkdir(parents=True)
        (build / 'CMakeCache.txt').write_text(f'Qt6_DIR:PATH={outside}/lib/cmake/Qt6\n')
        prefix = lambda: self.lib(f'cpp_qt_prefix "{build}" 6').stdout.strip()
        self.assertEqual(prefix(), '')                      # a cache that came with the checkout
        self.lib(f'printf "%s\\n" "{build}" > "$(cpp_state "$PWD")/build-dir"')
        self.assertEqual(prefix(), str(outside))            # configured here
        (build / 'CMakeCache.txt').write_text(f'Qt6_DIR:PATH={inside}/lib/cmake/Qt6\n')
        self.assertEqual(prefix(), '')                      # a Qt inside the project is not run
        (build / 'CMakeCache.txt').write_text('Qt6_DIR:PATH=../../opt\n')
        self.assertEqual(prefix(), '')

    def test_qt_paths_are_asked_of_the_tool_of_that_major(self):
        self.executable('qmake6', 'case "$2" in QT_VERSION) echo 6.8.1 ;; QT_INSTALL_DOCS) echo /usr/share/doc/qt6 ;; QT_INSTALL_LIBS) echo /usr/lib64 ;; esac')
        self.executable('qmake', 'case "$2" in QT_VERSION) echo 5.15.2 ;; QT_INSTALL_DOCS) echo /usr/share/doc/qt5 ;; QT_INSTALL_LIBS) echo /usr/lib64 ;; esac')
        self.env['PATH'] = f'{self.bin}:/usr/bin:/bin'
        self.assertEqual(self.lib('cpp_qt_query 6 QT_INSTALL_DOCS').stdout.strip(), '/usr/share/doc/qt6')
        self.assertEqual(self.lib('cpp_qt_query 5 QT_INSTALL_DOCS').stdout.strip(), '/usr/share/doc/qt5')
        self.assertEqual(self.lib('cpp_qt_installed 6 && cpp_qt_installed 5 && echo both').stdout.strip(), 'both')

    def test_configure_asks_for_ninja_compile_commands_the_query_and_the_extra_arguments(self):
        self.fake_cmake()
        self.executable('ccache', 'exit 0')
        self.lib('printf "# note\\n-DCMAKE_PREFIX_PATH=/opt/Qt/6.8.0/gcc_64\\n" > "$(cpp_state "$PWD")/args"')
        result = self.work('configure')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        call = self.calls()[0]
        build = self.project / 'build/Debug'
        for part in (f'-S {self.project} -B {build} -G Ninja', '-DCMAKE_BUILD_TYPE=Debug', '-DCMAKE_EXPORT_COMPILE_COMMANDS=ON',
                     '-DCMAKE_CXX_COMPILER_LAUNCHER=ccache', '-DCMAKE_PREFIX_PATH=/opt/Qt/6.8.0/gcc_64'):
            self.assertIn(part, call)
        self.assertNotIn('# note', call)
        self.assertTrue((build / '.cmake/api/v1/query/codemodel-v2').is_file())
        self.assertEqual(os.readlink(self.project / 'compile_commands.json'), str(build / 'compile_commands.json'))
        self.assertIn('✓ configured', result.stdout)

    def test_a_projects_own_compile_commands_file_is_left_alone(self):
        self.fake_cmake()
        (self.project / 'compile_commands.json').write_text('mine')
        self.assertEqual(self.work('configure').returncode, 0)
        self.assertEqual((self.project / 'compile_commands.json').read_text(), 'mine')

    def test_a_preset_is_configured_by_name_from_the_root(self):
        self.fake_cmake()
        (self.project / 'CMakePresets.json').write_text(json.dumps({'version': 6, 'configurePresets': [{'name': 'dev', 'binaryDir': '${sourceDir}/out/dev'}]}))
        result = self.work('configure')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(self.calls()[0].startswith('--preset dev -DCMAKE_EXPORT_COMPILE_COMMANDS=ON'))
        self.assertNotIn('-G Ninja', self.calls()[0])
        self.assertTrue((self.project / 'out/dev/CMakeCache.txt').is_file())

    def test_build_configures_once_keeps_the_log_and_sums_up(self):
        self.fake_cmake()
        output = '/p/a.cpp:3:1: warning: unused\n[2/2] Linking CXX executable app'
        first = self.work('build', BUILD_OUTPUT=output)
        self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
        self.assertIn('✓ built · 0 errors, 1 warning', first.stdout)
        second = self.work('build', BUILD_OUTPUT=output)
        self.assertEqual(second.returncode, 0)
        calls = self.calls()
        self.assertEqual(len([c for c in calls if not c.startswith('--build')]), 1)
        self.assertEqual(calls[-1], f'--build {self.project}/build/Debug')
        log = Path(self.lib('cpp_state "$PWD"').stdout.strip()) / 'build.log'
        self.assertIn('warning: unused', log.read_text())

    def test_a_failed_build_keeps_its_status_and_points_at_the_list(self):
        self.fake_cmake()
        result = self.work('build', BUILD_OUTPUT="/p/a.cpp:3:1: error: no", BUILD_STATUS='1')
        self.assertEqual(result.returncode, 1)
        self.assertIn('✗ build failed · 1 error, 0 warnings', result.stdout)

    def test_run_builds_the_target_and_starts_it_with_the_kept_environment(self):
        self.fake_cmake()
        self.assertEqual(self.work('configure').returncode, 0)
        app = self.project / 'build/Debug/app'
        app.write_text('#!/bin/sh\necho "ran with $GREETING in $PWD"\nexit 7\n'); app.chmod(0o755)
        self.lib('printf "GREETING=hello\\n" > "$(cpp_state "$PWD")/env"')
        result = self.work('run', 'app')
        self.assertEqual(result.returncode, 7, result.stdout + result.stderr)
        self.assertIn(f'ran with hello in {self.project}', result.stdout)
        self.assertIn('app exited with status 7', result.stdout)
        self.assertIn(f'--build {self.project}/build/Debug --target app', self.calls())

    def test_tests_run_through_ctest_in_the_build_folder(self):
        self.fake_cmake()
        self.executable('ctest', 'printf "ctest %s\\n" "$*"')
        result = self.work('test', '-R', '^one$|^two$')
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(f'ctest --test-dir {self.project}/build/Debug --output-on-failure -R ^one$|^two$', result.stdout)

    def test_the_breakpoint_key_types_into_the_marked_gdb_pane(self):
        self.executable('tmux', r'''printf '%s\n' "$*" >> "$CALLS"
case "$1" in
  list-panes) printf '%%1 \n%%7 gdb\n' ;;
  display-message) echo 0 ;;
esac''')
        env = dict(self.env, TMUX='/tmp/fake,1,0', TMUX_PANE='%1')
        (self.project / 'src/a.cpp').write_text('int main() {}\n')
        result = subprocess.run([BASH, str(CPP / 'breakpoint.sh'), 'src/a.cpp', '42'], env=env, cwd=self.project, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(f'send-keys -t %7 -l break {self.project}/src/a.cpp:42', self.calls())
        self.assertIn('send-keys -t %7 Enter', self.calls())
        self.assertEqual(subprocess.run([BASH, str(CPP / 'breakpoint.sh'), 'a.cpp', '4;rm'], env=env, capture_output=True).returncode, 2)

    def test_without_a_gdb_pane_the_breakpoint_key_says_how_to_start_one(self):
        self.executable('tmux', 'exit 0')
        env = dict(self.env, TMUX='/tmp/fake,1,0', TMUX_PANE='%1')
        (self.project / 'a.cpp').write_text('x\n')
        result = subprocess.run([BASH, str(CPP / 'breakpoint.sh'), 'a.cpp', '1'], env=env, cwd=self.project, capture_output=True, text=True)
        self.assertEqual(result.returncode, 1)
        self.assertIn('C-a C-x starts the debugger', result.stdout)

    def test_packages_install_one_by_one_and_the_missing_ones_are_named(self):
        self.executable('sudo', '"$@"')
        self.executable('dnf', 'printf "dnf %s\\n" "$*" >> "$CALLS"; case "$*" in *ccache*) exit 1 ;; esac')
        self.env['PATH'] = f'{self.bin}:/usr/bin:/bin'
        result = subprocess.run([BASH, '-c', f'source "{REPO}/scripts/install-lib.sh"; linux_pm() {{ echo dnf; }}; linux_sudo() {{ echo sudo; }}; '
                                 'linux_package_present() { [ "$2" = make ]; }; linux_install make cmake ccache gdb; printf "missing:%s\n" "$WB_PACKAGES_MISSING"'],
                                env=self.env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls(), ['dnf install -y -q cmake', 'dnf install -y -q ccache', 'dnf install -y -q gdb'])
        self.assertIn('Not installed: ccache', result.stdout)
        self.assertIn('missing: ccache', result.stdout)

    def test_an_installed_qt_is_left_as_it_is(self):
        self.executable('qmake6', 'exit 0')
        self.env['PATH'] = f'{self.bin}:/usr/bin:/bin'
        result = subprocess.run([BASH, '-c', f'source "{REPO}/scripts/install-lib.sh"; linux_install() {{ echo "INSTALL $*"; }}; install_qt 6; qt_present 5 || echo no-qt5'],
                                env=self.env, capture_output=True, text=True)
        self.assertIn('Qt 6: already installed', result.stdout)
        self.assertNotIn('INSTALL', result.stdout)
        self.assertIn('no-qt5', result.stdout)

    def test_cpp_rows_show_only_where_the_actions_are_on(self):
        listing = lambda: subprocess.run([BASH, str(REPO / 'scripts/actions.sh'), 'list'], env=self.env, capture_output=True, text=True).stdout
        off = listing()
        if (REPO / 'FLAVOUR').exists():
            self.assertIn('cpp-build', off)
            return
        self.assertNotIn('cpp-build', off)
        (self.root / 'user').mkdir(); (self.root / 'user/options.env').write_text('cpp=on\n')
        self.assertIn('cpp-build', listing())
        self.assertIn('cpp-qtdocs', listing())


if __name__ == '__main__':
    unittest.main()
