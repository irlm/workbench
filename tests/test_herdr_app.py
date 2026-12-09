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


if __name__ == '__main__':
    unittest.main()
