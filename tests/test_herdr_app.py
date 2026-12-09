"""The Herdr app side: the herdr-app backend, the prefix mod's bindings, popups and themes.

Everything here runs without the app or herdr-core. Fake `hc` and
`herdr-app` binaries on PATH record what the scripts ask of them; the real
`herdr-app`, when installed, only validates the mods (`herdr-app check`).
"""
import json
import os
from pathlib import Path
import shlex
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


if __name__ == '__main__':
    unittest.main()
