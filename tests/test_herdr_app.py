"""The Herdr app side: the herdr-app backend, the prefix mod's bindings, popups and themes.

Everything here runs without the app or herdr-core. Fake `hc` and
`herdr-app` binaries on PATH record what the scripts ask of them; the real
`herdr-app`, when installed, only validates the mods (`herdr-app check`).
"""
import csv
import io
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[1]
BASH = '/bin/bash'
sys.path.insert(0, str(REPO / 'scripts'))
import help as help_layout  # noqa: E402


class HerdrAppFixture(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory(prefix='herdr-app-test-')
        self.addCleanup(self.scratch.cleanup)
        self.root = Path(self.scratch.name).resolve()
        self.bin = self.root / 'bin'; self.bin.mkdir()
        self.user = self.root / 'user'; self.user.mkdir()
        self.app_home = self.root / 'herdr-app'
        self.log = self.root / 'calls'
        env = {key: value for key, value in os.environ.items()
               if not key.startswith(('HERDR', 'HC_', 'WB_')) and key != 'TMUX'}
        self.env = dict(env, PATH=f'{self.bin}:' + env['PATH'], TMUX_CONFIG_DIR=str(REPO),
                        TMUX_DATA_DIR=str(self.root / 'data'), TMUX_CACHE_DIR=str(self.root / 'cache'),
                        TMUX_THEME_DIR=str(self.user), HC_TERMINAL_ID='t3', HERDR_APP_HOME=str(self.app_home),
                        HELIX_CONFIG_HOME=str(self.root / 'helix'), NVIM_CONFIG_DIR=str(self.root / 'no-nvim'))

    def fake(self, name, body='exit 0'):
        path = self.bin / name
        path.write_text(f'#!/bin/bash\nprintf "{name} %s\\n" "$*" >> ' + shlex.quote(str(self.log)) + '\n' + body + '\n')
        path.chmod(0o755)
        return path

    def fake_hc(self, body='exit 0'):
        return self.fake('hc', body)

    def fake_app(self, body='exit 0'):
        return self.fake('herdr-app', body)

    def calls(self):
        return self.log.read_text().splitlines() if self.log.exists() else []

    def started_app(self):
        """The app home after a first start: the app writes layouts/main.json every time it starts."""
        (self.app_home / 'layouts').mkdir(parents=True, exist_ok=True)
        (self.app_home / 'layouts/main.json').write_text('{"id":"root","type":"row","preview":"mods/sheet-tabs/preview.svg","children":[]}')

    def run_script(self, name, *args, input='', env=None):
        return subprocess.run([BASH, str(REPO / name), *args], env=env or self.env, input=input,
                              text=True, capture_output=True, timeout=30)

    def bash(self, snippet, env=None):
        result = subprocess.run([BASH, '-c', snippet], cwd=REPO, env=env or self.env,
                                text=True, capture_output=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout


class BackendTests(HerdrAppFixture):
    def test_backend_is_herdr_app_inside_an_hc_terminal(self):
        out = self.bash('source scripts/lib.sh; wb_backend; wb_host_match herdr-app && echo yes; '
                        'wb_host_match herdr && echo no; wb_host_match "herdr,herdr-app" && echo both')
        self.assertEqual(out.split(), ['herdr-app', 'yes', 'both'])

    def test_help_renders_the_app_host(self):
        text = help_layout.render(120, host='herdr-app')
        self.assertIn('Agents: state, jump, read, prompt', text)      # hosts herdr,herdr-app
        self.assertNotIn('Restore sessions', text)                     # tmux only
        self.assertIn('HERDR APP SHORTCUTS', text)

    def test_options_come_from_options_env_under_the_app(self):
        self.fake('tmux', 'exit 1')   # whatever tmux server runs on this machine stays out of it
        (self.user / 'options.env').write_text('popup_size=70%\nproject_depth=3\n')
        out = self.bash('source scripts/lib.sh; tmux_option @popup_size 85%; echo; tmux_option @project_depth 6; echo; tmux_option @ai_command claude',
                        env=dict(self.env, TMUX_USER_DIR=str(self.user)))
        self.assertEqual(out.split(), ['70%', '3', 'claude'])

    def test_actions_list_under_the_app_includes_shared_and_app_rows(self):
        out = self.run_script('scripts/actions.sh', 'list').stdout
        self.assertIn('\tC-a w', out)
        self.assertIn('\tC-a g', out)


class TargetPaneTests(HerdrAppFixture):
    def test_pick_reads_the_target_terminal_through_hc_and_copies(self):
        self.fake_hc('case "$*" in read*) printf "open https://a.example/x and /tmp/f.txt at 4f3a2b1c\\n" ;; esac')
        (self.bin / 'fzf').write_text('#!/bin/bash\ncat | head -1\n'); (self.bin / 'fzf').chmod(0o755)
        (self.bin / 'pbcopy').write_text('#!/bin/bash\ncat > "$TMUX_DATA_DIR/clip"\n'); (self.bin / 'pbcopy').chmod(0o755)
        (self.root / 'data').mkdir()
        result = self.run_script('scripts/pick.sh', 'hints', env=dict(self.env, WB_TARGET_TERMINAL='dune/t7'))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('hc read dune/t7 --lines 2000', self.calls())
        self.assertEqual((self.root / 'data/clip').read_text(), 'https://a.example/x')

    def test_history_search_reads_the_target_terminal_through_hc(self):
        self.fake_hc('case "$*" in read*) printf "one\\ntwo\\n" ;; esac')
        (self.bin / 'fzf').write_text('#!/bin/bash\ncat | head -1\n'); (self.bin / 'fzf').chmod(0o755)
        result = self.run_script('scripts/actions.sh', 'run', 'history')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('hc read t3 --lines 10000', self.calls())   # no WB_TARGET_TERMINAL: the terminal itself


SPACE_LS = '{"spaces":[{"id":"sp1","name":"workbench","folder":"/w","machine":null,"active":true,"tabs":[{"id":"tb1","name":"1","active":true,"terminals":[{"terminal":"t3","status":null,"app":null,"sub_agents":[]},{"terminal":"t4","status":"working","app":"claude-code","sub_agents":[]}]}]}]}'


class AppActionTests(HerdrAppFixture):
    def setUp(self):
        super().setUp()
        self.fake_app('case "$*" in ls*) printf %s \'' + SPACE_LS + '\' ;; *) echo "{}" ;; esac')
        self.fake_hc('case "$*" in "machine ls --json") echo \'{"machines":[{"name":"dune"}]}\' ;; *) echo "{}" ;; esac')
        (self.root / 'data').mkdir()

    def test_editor_splits_beside_the_target_pane_in_the_app(self):
        (self.bin / 'hx').write_text('#!/bin/bash\nexit 0\n'); (self.bin / 'hx').chmod(0o755)
        result = self.run_script('scripts/actions.sh', 'run', 'editor', env=dict(self.env, EDITOR=''))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('herdr-app do pane.split --direction right --argv ["hx","."]', self.calls())

    def test_ssh_to_a_known_machine_opens_a_space_there_and_otherwise_a_tab(self):
        (self.bin / 'ssh').write_text('#!/bin/bash\nexit 0\n'); (self.bin / 'ssh').chmod(0o755)
        self.run_script('scripts/actions.sh', 'run', 'ssh', input='dune\n')
        self.assertIn('herdr-app do space.new --machine dune', self.calls())
        self.run_script('scripts/actions.sh', 'run', 'ssh', input='other.example\n')
        self.assertIn('herdr-app do tab.new --name ssh other.example --argv ["ssh","other.example"]', self.calls())
        self.run_script('scripts/actions.sh', 'run', 'ssh-split', input='other.example\n')
        self.assertIn('herdr-app do pane.split --direction right --argv ["ssh","other.example"]', self.calls())

    def test_session_and_window_prompts_use_app_commands(self):
        env = dict(self.env, WB_TARGET_SPACE='sp1', WB_TARGET_TAB='tb1')
        self.run_script('scripts/actions.sh', 'run', 'new-session', input='work\n', env=env)
        self.run_script('scripts/actions.sh', 'run', 'rename-session', input='x\n', env=env)
        self.run_script('scripts/actions.sh', 'run', 'rename-window', input='y\n', env=env)
        calls = self.calls()
        self.assertTrue(any(c.startswith('herdr-app do space.new --name work --folder ') for c in calls), calls)
        self.assertIn('herdr-app do space.rename --id sp1 --name x', calls)
        self.assertIn('herdr-app do tab.rename --id tb1 --name y', calls)

    def test_agent_send_types_into_the_agent_of_the_target_space(self):
        result = self.run_script('scripts/agent-send.sh', input='hello', env=dict(self.env, WB_TARGET_SPACE='sp1'))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('hc send t4 hello', self.calls())
        self.assertEqual((self.root / 'data/last-agent').read_text(), 'herdr-app\tt4\n')

    def test_agent_send_falls_back_to_hc_ls_where_the_app_is_not_running(self):
        # A target row on a remote machine: no herdr-app there, hc lists that machine's terminals.
        self.fake_app('exit 127')
        self.fake_hc('case "$*" in "ls --json") echo \'{"terminals":[{"address":"t1","agent":"zsh","cwd":"/w"},{"address":"t4","agent":"claude-code","cwd":"/w","status":"idle"}]}\' ;; *) echo "{}" ;; esac')
        result = self.run_script('scripts/agent-send.sh', input='hello', env=dict(self.env, WB_TARGET_SPACE='sp2'))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('hc send t4 hello', self.calls())

    def test_projects_picker_opens_a_space_for_a_project_and_selects_an_existing_one(self):
        project = self.root / 'proj'; (project / '.git').mkdir(parents=True)
        # the fake reads all of its input: an early exit would SIGPIPE the list under pipefail
        (self.bin / 'fzf').write_text('#!/bin/bash\nawk \'/^project/ && !done { print; done = 1 }\'\n'); (self.bin / 'fzf').chmod(0o755)
        env = dict(self.env, TMUX_PROJECT_ROOTS=str(self.root), TMUX_PROJECT_DEPTH='2')
        result = self.run_script('scripts/sessionizer.sh', env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f'herdr-app do space.new --name proj --folder {project.resolve()}', self.calls())
        self.assertFalse(any(c.startswith('tmux') for c in self.calls()), self.calls())
        (self.bin / 'fzf').write_text('#!/bin/bash\nawk \'/^session/ && !done { print; done = 1 }\'\n')
        result = self.run_script('scripts/sessionizer.sh', env=env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('herdr-app do space.select --id sp1', self.calls())
        self.assertIn(str(project.resolve()), (self.root / 'data/recent-projects').read_text())

    def test_reload_agents_targets_idle_claude_terminals_from_hc_ls(self):
        self.fake_hc('case "$*" in "ls --json") echo \'{"terminals":[{"address":"t5","agent":"claude-code","status":"idle"},{"address":"t6","agent":"claude-code","status":"working"},{"address":"t7","agent":"codex","status":"idle"}]}\' ;; *) echo "{}" ;; esac')
        result = self.run_script('scripts/reload-agents.sh')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('hc send t5 /reload-plugins', self.calls())
        self.assertNotIn('hc send t6 /reload-plugins', self.calls())
        self.assertNotIn('hc send t7 /reload-plugins', self.calls())
        self.assertIn('t6 (working)', result.stdout)

    def test_a_missing_tool_keeps_the_popup_open_with_the_reason(self):
        env = dict(self.env, PATH=f'{self.bin}:/usr/bin:/bin')   # no Homebrew: no lazydocker
        result = self.run_script('scripts/actions.sh', 'run', 'docker', env=env)
        self.assertIn('Missing dependency for docker', result.stdout)
        self.assertIn('Press any key', result.stdout)


TWO_SPACES = ('{"spaces":['
  '{"id":"sp1","name":"workbench","folder":"/w","machine":null,"active":true,"tabs":[{"id":"tb1","name":"1","active":true,"terminals":['
    '{"terminal":"t1","status":null,"app":null,"sub_agents":[]},'
    '{"terminal":"t3","status":"working","app":"claude-code","name":null,"sub_agents":[]}]}]},'
  '{"id":"dune/sp2","name":"api","folder":"","machine":"dune","active":false,"tabs":[{"id":"dune/tb2","name":"tests","active":true,"terminals":['
    '{"terminal":"dune/t2","status":"blocked","app":"codex","name":null,"sub_agents":[]}]}]}]}')
HC_LS = '{"terminals":[{"address":"t1","agent":"zsh","cwd":"/w"},{"address":"t3","agent":"claude-code","cwd":"/w","status":"working"},{"address":"dune/t2","agent":"codex","cwd":"/home/irlm/api","status":"blocked"}]}'


class AgentsPickerTests(HerdrAppFixture):
    def setUp(self):
        super().setUp()
        self.fake_app('case "$*" in ls*) printf %s \'' + TWO_SPACES + '\' ;; *) echo "{}" ;; esac')
        self.fake_hc('case "$*" in "ls --json") printf %s \'' + HC_LS + '\' ;; read*) echo "screen of $2" ;; *) echo "{}" ;; esac')
        (self.root / 'data').mkdir()

    def test_agents_picker_lists_app_terminals_in_sidebar_order_and_focuses_the_pick(self):
        rows = self.run_script('scripts/agents.sh', '--list').stdout.splitlines()
        self.assertEqual([r.split('\t')[:2] for r in rows], [['herdr-app', 't3'], ['herdr-app', 'dune/t2']])
        self.assertIn('workbench/1', rows[0]); self.assertIn('dune:api/tests', rows[1]); self.assertIn('~/api', rows[1])
        (self.bin / 'fzf').write_text('#!/bin/bash\ncat | tail -1\n'); (self.bin / 'fzf').chmod(0o755)
        result = self.run_script('scripts/agents.sh')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('herdr-app do agent.focus --terminal dune/t2', self.calls())
        self.assertEqual((self.root / 'data/last-agent').read_text(), 'herdr-app\tdune/t2\n')

    def test_agent_preview_reads_the_terminal_and_shows_the_trend(self):
        (self.root / 'data/agent-journal.tsv').write_text('1700000000\tsp1\tt3\tclaude\tworking\t60\n1700003000\tsp1\tt3\tclaude\tidle\t197\n')
        result = self.run_script('scripts/agents.sh', '--preview', 'herdr-app', 't3')
        self.assertTrue(result.stdout.startswith('Context 197k'), result.stdout)
        self.assertIn('screen of t3', result.stdout)
        self.assertIn('hc read t3 --lines 60', self.calls())

    def test_a_terminal_that_closed_is_reported_not_blank(self):
        self.fake_hc('case "$*" in read*) echo \'{"error":{"kind":"not_found","message":"no terminal t3"}}\' >&2; exit 3 ;; esac')
        result = self.run_script('scripts/agents.sh', '--preview', 'herdr-app', 't3')
        self.assertIn('t3 is no longer running', result.stdout)

    def test_last_agent_goes_back_through_the_app(self):
        (self.root / 'data/last-agent').write_text('herdr-app\tt3\n')
        self.run_script('scripts/agents.sh', '--last')
        self.assertIn('herdr-app do agent.focus --terminal t3', self.calls())
        (self.root / 'data/last-agent').write_text('herdr-app\tt9\n')
        result = self.run_script('scripts/agents.sh', '--last')
        self.assertIn('no longer running', result.stdout)
        self.assertNotIn('herdr-app do agent.focus --terminal t9', self.calls())


class RendererTests(HerdrAppFixture):
    def bindings(self):
        result = self.run_script('scripts/herdr-app-config.sh', '--print-bindings')
        self.assertEqual(result.returncode, 0, result.stderr)
        text = result.stdout.strip()
        self.assertTrue(text.startswith('export default '), text[:60])
        return json.loads(text[len('export default '):].rstrip(';'))

    def test_bindings_cover_every_app_row_and_the_native_keys(self):
        b = self.bindings()
        self.assertTrue(b['scripts'].endswith('/scripts'))
        self.assertEqual(b['remoteScripts'], '.config/tmux/scripts')   # under $HOME on that machine; hc exec has no shell to expand ~
        self.assertEqual(b['popupSize'], '85%')
        rows = {(r['key'], r.get('id') or r.get('command')): r for r in b['rows']}
        self.assertEqual(rows[('g', 'git')]['kind'], 'popup'); self.assertEqual(rows[('g', 'git')]['where'], 'target')
        self.assertEqual(rows[('w', 'agents')]['where'], 'local')
        self.assertEqual(rows[('C-v', 'editor-pick')]['size'], '60x12')
        self.assertEqual(rows[('shell' if False else 'f', 'shell')]['missing'], '')
        self.assertEqual(rows[('c', 'tab.new')]['kind'], 'app')
        self.assertEqual(rows[('1', 'tab.select')]['args'], {'index': 1})
        self.assertTrue(rows[('h', 'pane.go')]['repeat'])
        self.assertEqual(rows[('r', 'wb.reload')]['kind'], 'reload')
        self.assertNotIn(('C-s', 'save-sessions'), rows)   # tmux-only rows stay out

    def test_no_key_is_bound_twice_in_the_app(self):
        keys = [r['key'] for r in self.bindings()['rows']]
        doubled = sorted({k for k in keys if keys.count(k) > 1})
        self.assertEqual(doubled, [], f'bound twice: {doubled}')

    def test_help_renders_the_app_title_on_request(self):
        result = subprocess.run([sys.executable, str(REPO / 'scripts/help.py'), '--plain', '--width', '100', '--host', 'herdr-app'],
                                text=True, capture_output=True, env=self.env)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('HERDR APP SHORTCUTS', result.stdout)
        self.assertIn('Minimise the window', result.stdout)

    def test_keys_json_merge_keeps_personal_entries_and_is_idempotent(self):
        self.fake_app()
        self.started_app(); (self.app_home / 'mods').mkdir()
        keys = self.app_home / 'keys.json'
        keys.write_text('{"global":{"cmd-t":"tab.new","ctrl-a":"something"},"mod:editor":{"ctrl-s":"editor.save"}}')
        self.assertEqual(self.run_script('scripts/herdr-app-config.sh').returncode, 0)
        merged = json.loads(keys.read_text())
        self.assertEqual(merged['global']['cmd-t'], 'tab.new')
        self.assertEqual(merged['mod:editor'], {'ctrl-s': 'editor.save'})
        self.assertEqual(merged['global']['ctrl-a'], 'mod.open:wb-prefix')
        self.assertEqual(merged['terminal']['ctrl-a'], 'mod.open:wb-prefix')
        self.assertEqual(merged['mod:wb-prefix']['ctrl-a'], 'wb-prefix.send-prefix')
        stamp = keys.stat().st_mtime_ns
        self.assertEqual(self.run_script('scripts/herdr-app-config.sh').returncode, 0)
        self.assertEqual(keys.stat().st_mtime_ns, stamp)

    def test_install_copies_mods_writes_layout_once_and_notes_once(self):
        self.fake_app('case "$1" in --version) echo "herdr-app 0.1.21" ;; *) echo "{}" ;; esac')
        self.started_app()
        self.assertEqual(self.run_script('scripts/herdr-app-config.sh').returncode, 0)
        self.assertTrue((self.app_home / 'mods/wb-prefix/main.js').is_file())
        self.assertTrue((self.app_home / 'mods/wb-prefix/bindings.js').is_file())
        layout = json.loads((self.app_home / 'layouts/workbench.json').read_text())
        self.assertEqual(layout['title'], 'Workbench'); self.assertEqual(layout['preview'], 'layouts/workbench.svg')
        # the app refuses a clone record without the version it was cloned from (seen on 2026-12-09)
        self.assertEqual(layout['cloned_from'], {'name': 'main', 'version': '0.1.21'})
        self.assertTrue((self.app_home / 'layouts/workbench.svg').is_file())
        self.assertIn('AGENTS.local.md', [p.name for p in self.app_home.iterdir()])
        self.assertTrue((self.app_home / 'themes/wb-nord.json').is_file())
        self.assertIn('herdr-app do app.theme --name wb-nord', self.calls())
        (self.app_home / 'AGENTS.local.md').write_text('mine\n')
        (self.app_home / 'layouts/workbench.json').write_text('{"title":"Mine"}')
        self.assertEqual(self.run_script('scripts/herdr-app-config.sh').returncode, 0)
        self.assertEqual((self.app_home / 'AGENTS.local.md').read_text(), 'mine\n')
        self.assertEqual((self.app_home / 'layouts/workbench.json').read_text(), '{"title":"Mine"}')
        checks = [c for c in self.calls() if c.startswith('herdr-app check ')]
        self.assertTrue(any(c.endswith('/mods/wb-prefix') for c in checks), checks)
        self.assertEqual(self.calls().count('herdr-app do layout.switch --name workbench'), 1)

    def test_before_the_apps_first_start_nothing_is_written_and_the_note_says_so(self):
        # A fresh desktop install runs this before the app ever started: keys.json would
        # otherwise be created with three entries and count as edited (no default shortcuts).
        self.fake_app()
        result = self.run_script('scripts/herdr-app-config.sh')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('open it once', result.stdout)
        self.assertFalse((self.app_home / 'keys.json').exists())
        self.assertFalse((self.app_home / 'layouts/workbench.json').exists())
        self.assertFalse(any(c.startswith('herdr-app do') for c in self.calls()), self.calls())

    def test_a_later_run_leaves_the_apps_own_theme_pick_alone(self):
        self.fake_app('case "$1" in --version) echo "herdr-app 0.1.21" ;; *) echo "{}" ;; esac')
        self.started_app()
        self.assertEqual(self.run_script('scripts/herdr-app-config.sh').returncode, 0)
        self.assertIn('herdr-app do app.theme --name wb-nord', self.calls())   # the first install selects ours
        self.log.unlink()
        self.assertEqual(self.run_script('scripts/herdr-app-config.sh').returncode, 0)
        self.assertFalse(any(c.startswith('herdr-app do app.theme') for c in self.calls()), self.calls())
        self.assertTrue((self.app_home / 'themes/wb-nord.json').is_file())   # the theme files are still refreshed

    def test_a_malformed_keys_json_is_left_alone_and_reported(self):
        self.fake_app()
        self.started_app()
        keys = self.app_home / 'keys.json'
        keys.write_text('{"global": {"cmd-t": "tab.new",}}')
        result = self.run_script('scripts/herdr-app-config.sh')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('keys.json', result.stderr); self.assertIn('not valid JSON', result.stderr)
        self.assertEqual(keys.read_text(), '{"global": {"cmd-t": "tab.new",}}')

    def test_a_failing_mod_check_aborts_the_install(self):
        self.fake_app('case "$*" in check*) echo "SyntaxError: unexpected token" >&2; exit 1 ;; esac')
        self.started_app()
        result = self.run_script('scripts/herdr-app-config.sh')
        self.assertEqual(result.returncode, 1)
        self.assertIn('SyntaxError', result.stderr)
        self.assertFalse((self.app_home / 'keys.json').exists())


class PrefixModTests(HerdrAppFixture):
    def test_the_prefix_mod_reads_the_rendered_bindings_and_passes_herdr_app_check(self):
        source = (REPO / 'herdr-app/mods/wb-prefix/main.js').read_text()
        self.assertIn('from "./bindings.js"', source)
        for word in ('send-prefix', 'terminal.send_key', 'hc run', 'openOverlay', 'not installed on'):
            self.assertIn(word, source.replace('["run",', 'hc run'))
        if not shutil.which('herdr-app'):
            self.skipTest('herdr-app is not installed: the mod cannot be checked here')
        staged = self.root / 'mods' / 'wb-prefix'
        shutil.copytree(REPO / 'herdr-app/mods/wb-prefix', staged)
        rendered = self.run_script('scripts/herdr-app-config.sh', '--print-bindings')
        (staged / 'bindings.js').write_text(rendered.stdout)
        result = subprocess.run(['herdr-app', 'check', str(staged)], text=True, capture_output=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


class PrefixModBehaviourTests(HerdrAppFixture):
    """main.js driven by tests/wb_prefix_harness.mjs with stubbed app modules."""
    def press(self, keys, **scenario):
        if not shutil.which('node'):
            self.skipTest('node is not installed: the mod cannot be driven here')
        stage = self.root / 'stage'; stage.mkdir(exist_ok=True)
        shutil.copy(REPO / 'herdr-app/mods/wb-prefix/main.js', stage / 'main.js')
        rendered = self.run_script('scripts/herdr-app-config.sh', '--print-bindings')
        self.assertEqual(rendered.returncode, 0, rendered.stderr)
        (stage / 'bindings.js').write_text(rendered.stdout)
        (self.root / 'scenario.json').write_text(json.dumps(dict(scenario, keys=keys)))
        result = subprocess.run(['node', str(REPO / 'tests/wb_prefix_harness.mjs'), str(stage), str(self.root / 'scenario.json')],
                                text=True, capture_output=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    REMOTE = dict(focused={'space': 'dune/sp2', 'tab': 'dune/tb2', 'terminal': 'dune/t7', 'cwd': '/home/irlm/api'},
                  spaces=[{'id': 'dune/sp2', 'machine': 'dune'}])

    def test_a_target_row_on_a_remote_space_runs_from_that_machines_home(self):
        out = self.press(['g'], exec={'code': 0, 'stdout': '/home/irlm\n', 'stderr': ''}, **self.REMOTE)
        probe = [c for c in out['calls'] if c[0] == 'exec'][0]
        self.assertEqual(probe[1], 'sh'); self.assertIn('$HOME', ' '.join(probe[2])); self.assertEqual(probe[3]['on'], 'dune')
        started = [c for c in out['calls'] if c[0] == 'hc'][0][1]
        self.assertIn('--on', started); self.assertIn('dune', started)
        self.assertIn('/home/irlm/.config/tmux/scripts/actions.sh', started)
        self.assertNotIn('~', ' '.join(started))
        # ids on that machine are bare: the scripts there ask hc about t7, not dune/t7
        self.assertIn('WB_TARGET_TERMINAL=t7', started); self.assertIn('WB_TARGET_SPACE=sp2', started)
        self.assertIn('WB_TARGET_TAB=tb2', started); self.assertIn('WB_TARGET_MACHINE=dune', started)
        self.assertTrue(any(c[0] == 'openOverlay' for c in out['calls']), out['calls'])

    def test_a_machine_without_the_checkout_gets_the_install_note_and_no_terminal(self):
        out = self.press(['g'], exec={'code': 1, 'stdout': '', 'stderr': ''}, **self.REMOTE)
        self.assertFalse(any(c[0] == 'hc' for c in out['calls']), out['calls'])
        notes = [c[1] for c in out['calls'] if c[0] == 'notify']
        self.assertIn('not installed on dune', notes[0]['title'])

    def test_a_local_popup_is_a_share_of_the_window(self):
        out = self.press(['g'], focused={'space': 'sp1', 'tab': 'tb1', 'terminal': 't3', 'cwd': '/w'}, spaces=[{'id': 'sp1', 'machine': None}])
        overlay = [c[1] for c in out['calls'] if c[0] == 'openOverlay'][0]
        self.assertEqual((overlay['width'], overlay['height']), (0.85, 0.85))
        self.assertEqual(overlay['layout']['content'], {'terminal': 't9'})
        started = [c for c in out['calls'] if c[0] == 'hc'][0][1]
        self.assertNotIn('--on', started); self.assertIn('--cwd', started)

    def test_question_mark_lists_every_key_and_again_opens_the_reference(self):
        out = self.press([{'key': '/', 'key_char': '?', 'modifiers': {'shift': True}}],
                         focused={'space': 'sp1', 'tab': 'tb1', 'terminal': 't3', 'cwd': '/w'}, spaces=[])
        self.assertTrue(out['all']); self.assertFalse(any(c[0] == 'hc' for c in out['calls']))
        out = self.press([{'key': '/', 'key_char': '?', 'modifiers': {'shift': True}}] * 2,
                         focused={'space': 'sp1', 'tab': 'tb1', 'terminal': 't3', 'cwd': '/w'}, spaces=[])
        started = [c for c in out['calls'] if c[0] == 'hc'][0][1]
        self.assertEqual(started[-2:], ['run', 'help'])


class ThemeTests(HerdrAppFixture):
    def test_applying_a_theme_under_the_app_selects_it_in_the_window(self):
        self.fake_app()
        self.fake('tmux', 'exit 1')   # no tmux server: the live one must not be re-themed by a test
        self.app_home.mkdir()
        env = dict(self.env, HERDR_CONFIG_PATH=str(self.root / 'absent.toml'))
        result = subprocess.run(['python3', str(REPO / 'scripts/appearance.py'), 'apply', 'nord'], env=env, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        written = json.loads((self.app_home / 'themes/wb-nord.json').read_text())
        self.assertEqual(written['background'], '#2e3440')
        self.assertTrue((self.app_home / 'themes/wb-dracula.json').is_file())
        self.assertIn('herdr-app do app.theme --name wb-nord', self.calls())

    def test_without_the_app_installed_no_theme_folder_is_created(self):
        self.fake('tmux', 'exit 1')
        env = dict(self.env, HERDR_CONFIG_PATH=str(self.root / 'absent.toml'))
        result = subprocess.run(['python3', str(REPO / 'scripts/appearance.py'), 'apply', 'nord'], env=env, text=True, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.app_home.exists())


class InstallUpdateTests(HerdrAppFixture):
    """dotup and dotcheck against an installed checkout double, with the app configured from this repo."""
    def installed_checkout(self, keys='{"global":{"ctrl-a":"mod.open:wb-prefix"},"terminal":{"ctrl-a":"mod.open:wb-prefix"},"mod:wb-prefix":{"ctrl-a":"wb-prefix.send-prefix"}}'):
        installed = self.root / 'installed'; (installed / '.git').mkdir(parents=True)
        shutil.copy(REPO / 'tools.tsv', installed / 'tools.tsv')
        (installed / 'tmux.conf').write_text("set -g @plugin 'tmux-plugins/tpm'\n")
        plugins = installed / 'plugins/tpm/bin'; plugins.mkdir(parents=True)
        for path in [plugins.parent / 'tpm', *(plugins / n for n in ('install_plugins', 'update_plugins', 'clean_plugins'))]:
            path.write_text('#!/bin/sh\nexit 0\n'); path.chmod(0o755)
        for row in csv.DictReader(io.StringIO((REPO / 'tools.tsv').read_text()), delimiter='\t'):
            if row['command'] not in ('tmux', 'git', 'python3', 'curl'):
                self.fake(row['command'])
        self.fake('git', 'if [ "$3" = remote ]; then echo https://github.com/irlm/workbench.git; fi; exit 0')
        self.fake('tmux', 'if [ "$1" = -V ]; then echo "tmux 3.8"; elif [ "$1" = list-sessions ]; then exit 1; fi')
        for name in ('gh', 'infocmp', 'claude', 'brew'): self.fake(name, 'echo dlvhdr/gh-dash')
        self.fake('herdr', 'exit 1')
        self.fake_app('case "$1" in --version) echo "herdr-app 0.1.21" ;; check) exit "${TEST_CHECK_RC:-0}" ;; *) echo "{}" ;; esac')
        self.fake_hc('case "$*" in --version) echo "hc 0.1.23" ;; "machine ls --json") echo \'{"machines":[{"name":"dune"},{"name":"reef"}]}\' ;; exec*) case "$*" in *reef*) exit 0 ;; *) exit 1 ;; esac ;; *) echo "{}" ;; esac')
        (self.app_home / 'mods/wb-prefix').mkdir(parents=True); self.started_app()
        (self.app_home / 'keys.json').write_text(keys)
        home = self.root / 'home'; home.mkdir()
        self.env.update(HOME=str(home), TMUX_CONFIG_DIR=str(installed), HERDR_CONFIG_PATH=str(self.root / 'absent.toml'),
                        CLANGD_CONFIG_HOME=str(self.root / 'clangd'), CLAUDE_CONFIG_DIR=str(self.root / 'claude'))
        return installed

    def test_update_refreshes_the_app_files_when_configured(self):
        self.installed_checkout()
        result = self.run_script('update.sh', '--quick')
        self.assertIn('── Herdr app ──', result.stdout)
        self.assertIn('OK: herdr-app-config', result.stdout)
        self.assertTrue((self.root / 'data/update-logs/herdr-app-config.log').is_file())
        self.assertTrue((self.app_home / 'mods/wb-prefix/bindings.js').is_file())
        self.assertNotIn('hc-update', result.stdout)   # --quick leaves herdr-core alone

    def test_doctor_reports_missing_prefix_binding(self):
        self.installed_checkout(keys='{}')
        result = self.run_script('scripts/doctor.sh')
        self.assertEqual(result.returncode, 1, result.stdout)
        failures = [line for line in result.stdout.splitlines() if 'FAIL:' in line and 'wb-prefix' in line]
        self.assertTrue(failures, result.stdout)
        self.assertRegex(result.stdout, r'WARN: .*not installed on.*dune')
        self.assertNotRegex(result.stdout, r'WARN: .*not installed on.*reef')
        self.assertIn('Herdr app 0.1.21 · hc 0.1.23', result.stdout)
        (self.app_home / 'keys.json').write_text('{"global":{"ctrl-a":"mod.open:wb-prefix"},"terminal":{"ctrl-a":"mod.open:wb-prefix"},"mod:wb-prefix":{"ctrl-a":"wb-prefix.send-prefix"}}')
        result = self.run_script('scripts/doctor.sh')
        self.assertNotRegex(result.stdout, r'FAIL: .*wb-prefix')
        result = self.run_script('scripts/doctor.sh', env=dict(self.env, TEST_CHECK_RC='1'))
        self.assertRegex(result.stdout, r'FAIL: .*wb-prefix.*herdr-app check')


if __name__ == '__main__':
    unittest.main()
