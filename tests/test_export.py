"""The cpp export: the tree export/export-cpp.py writes holds no AI part of
this repository, still parses, and is the same for the same commit."""
import importlib.util
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def load(name):
    spec = importlib.util.spec_from_file_location(name.replace('-', '_'), ROOT / 'export' / f'{name}.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


exporter = load('export-cpp')
checker = load('check-clean')


def tree(root):
    return {p.relative_to(root).as_posix(): p.read_bytes() for p in sorted(Path(root).rglob('*')) if p.is_file()}


class MarkerTests(unittest.TestCase):
    def test_ai_passages_go_and_cpp_passages_are_uncommented(self):
        text = 'a\n# ai:begin\nsecret\n# ai:end\nb\n    # cpp:begin\n    #cpp: only here\n    # cpp:end\nc'
        self.assertEqual(exporter.strip_markers(text, 'x.sh'), 'a\nb\n    only here\nc')

    def test_markdown_and_indented_markers(self):
        text = 'one\n<!-- ai:begin -->\ntwo\n<!-- ai:end -->\nthree\n        # ai:begin\n        four\n        # ai:end'
        self.assertEqual(exporter.strip_markers(text, 'x.md'), 'one\nthree')

    def test_unbalanced_markers_stop_the_export(self):
        for text in ('# ai:begin\nx', 'x\n# ai:end', '# ai:begin\n# cpp:begin\n# cpp:end\n# ai:end', '# ai:begin\n# cpp:end'):
            with self.subTest(text=text), self.assertRaises(SystemExit):
                exporter.strip_markers(text, 'x.sh')


class RegistryTests(unittest.TestCase):
    def test_main_only_rows_and_dropped_hosts(self):
        text = ('key\tid\tlabel\ttool\thosts\tsize\twhere\tflavour\n'
                'a\tone\tOne\t-\tall\t\t\tall\n'
                'b\ttwo\tTwo\t-\tall\t\t\tai\n'
                'c\tthree\tThree\t-\ttmux,herdr\t\t\tall\n'
                'd\tfour\tFour\t-\therdr,herdr-app\t\t\tall\n'
                'e\tfive\tFive\t-\tall\t\t\tmain\n'
                'f\tsix\tSix\t-\ttmux\t\t\tcpp\n')
        rows = exporter.filter_registry(text, 'actions.tsv').split('\n')
        self.assertEqual([row.split('\t')[1] for row in rows[1:] if row], ['one', 'three', 'six'])
        self.assertEqual(rows[2].split('\t')[4], 'tmux')

    def test_themes_lose_their_host_keys(self):
        cleaned = exporter.strip_themes('{"x": {"name": "X", "herdr": "nord", "description": "Plain. From Herdr\'s set."}}')
        self.assertNotIn('herdr', cleaned.lower())
        self.assertIn('"description": "Plain."', cleaned)


class CleanCheckTests(unittest.TestCase):
    def check(self, files, deny='secret\n\\bAI\\b\n', allow='not-a-secret\twhy\n'):
        with tempfile.TemporaryDirectory() as scratch:
            scratch = Path(scratch)
            (scratch / 'deny').write_text(deny); (scratch / 'allow').write_text(allow)
            root = scratch / 'tree'; root.mkdir()
            for name, text in files.items():
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                (root / name).write_text(text)
            return list(checker.findings(root, checker.patterns(scratch / 'deny'), checker.patterns(scratch / 'allow', split_reason=True)))

    def test_a_denied_term_is_found_in_text_and_in_a_path(self):
        found = self.check({'a.txt': 'fine\nthe Secret\n', 'secret/b.txt': 'fine\n', 'c.txt': 'ask ai now\n'})
        self.assertEqual([(f[0], f[1]) for f in found], [('a.txt', 2), ('c.txt', 1), ('secret/b.txt', 0)])

    def test_an_allowed_phrase_passes_but_not_the_rest_of_its_line(self):
        self.assertEqual(self.check({'a.txt': 'a not-a-secret here\n'}), [])
        self.assertEqual(len(self.check({'a.txt': 'a not-a-secret and a secret\n'})), 1)

    def test_a_surviving_marker_is_a_finding(self):
        self.assertEqual([f[2] for f in self.check({'a.sh': '# cpp:end\n'})], ['marker'])


class ExportedTreeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.scratch = tempfile.TemporaryDirectory(prefix='wb-export-')
        cls.out = Path(cls.scratch.name) / 'one'
        exporter.export(cls.out)

    @classmethod
    def tearDownClass(cls):
        cls.scratch.cleanup()

    def test_the_tree_is_clean(self):
        found = list(checker.findings(self.out, checker.patterns(ROOT / 'export/deny.txt'),
                                      checker.patterns(ROOT / 'export/allow.txt', split_reason=True),
                                      checker.exempt_paths(ROOT / 'export/allow.txt')))
        self.assertEqual(found, [], '\n'.join(f'{f[0]}:{f[1]}: {f[2]}: {f[3]}' for f in found[:40]))

    def test_the_same_commit_gives_the_same_tree(self):
        second = Path(self.scratch.name) / 'two'
        exporter.export(second)
        self.assertEqual(tree(self.out), tree(second))

    def test_it_says_which_flavour_it_is(self):
        self.assertEqual((self.out / 'FLAVOUR').read_text(), 'cpp\n')
        self.assertIn('BRANCH=cpp', (self.out / 'update.sh').read_text())
        self.assertIn('--branch cpp --single-branch', (self.out / 'scripts/install-lib.sh').read_text())
        self.assertNotIn('workbench/main/', '\n'.join(p.read_text(errors='ignore') for p in self.out.rglob('*.sh')))

    def test_the_installer_of_the_export_is_the_cpp_one(self):
        install = (self.out / 'install.sh').read_text()
        self.assertIn('WANT_CPP=1', install.split('for arg in')[0])
        self.assertIn('install_cpp_workbench "$INSTALL_ASSETS" "$WANT_QT5"', install)
        for gone in ('--full', '--nvim', '--router', 'setup.sh', 'gh extension', 'cli/cli'):
            self.assertNotIn(gone, install, gone)
        self.assertFalse((self.out / 'setup.sh').exists())
        tools = (self.out / 'tools.tsv').read_text()
        self.assertNotIn('\ngh\t', tools)
        self.assertIn('\ncmake\t', tools)
        doctor = (self.out / 'scripts/doctor.sh').read_text()
        self.assertIn('forbidden-tools.txt', doctor)
        self.assertTrue((self.out / 'scripts/forbidden-tools.txt').is_file())

    def test_the_health_check_of_the_export_names_what_is_not_allowed(self):
        import os
        with tempfile.TemporaryDirectory() as scratch:
            scratch = Path(scratch); (scratch / 'bin').mkdir(); (scratch / 'home/.config').mkdir(parents=True)
            tool = scratch / 'bin' / next(line[5:] for line in (self.out / 'scripts/forbidden-tools.txt').read_text().splitlines() if line.startswith('tool:'))
            env = dict(os.environ, HOME=str(scratch / 'home'), TMUX_CONFIG_DIR=str(self.out), TMUX_THEME_DIR=str(scratch / 'user'),
                       PATH=f"{scratch / 'bin'}:/usr/bin:/bin")
            run = lambda: subprocess.run(['bash', str(self.out / 'scripts/doctor.sh')], env=env, capture_output=True, text=True)
            self.assertIn('Clean: none of the listed tools', run().stdout)
            tool.write_text('#!/bin/sh\n'); tool.chmod(0o755)
            result = run()
            self.assertIn(f'Not allowed here: {tool}', result.stdout)
            self.assertNotIn('Clean: none', result.stdout)
            self.assertNotEqual(result.returncode, 0)

    def test_every_script_still_parses(self):
        for path in sorted(self.out.rglob('*.sh')):
            with self.subTest(path=path.name):
                result = subprocess.run(['bash', '-n', str(path)], capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)
        for path in sorted(self.out.rglob('*.py')):
            with self.subTest(path=path.name):
                compile(path.read_text(), str(path), 'exec')

    def test_no_main_only_row_is_left_and_every_action_has_its_script(self):
        rows = [line.split('\t') for line in (self.out / 'actions.tsv').read_text().split('\n')[1:] if line]
        self.assertTrue(rows)
        self.assertFalse([row[1] for row in rows if row[7] in ('ai', 'main')])
        ids = {row[1] for row in rows}
        self.assertFalse(ids & {'ai', 'llm', 'agents', 'last-agent', 'reload-agents', 'github'})
        for name in ('agents.sh', 'agent-send.sh', 'llm_usage.py', 'ai-ask.sh'):
            self.assertFalse((self.out / 'scripts' / name).exists(), name)
        actions = (self.out / 'scripts/actions.sh').read_text()
        for script in set(__import__('re').findall(r'\$SCRIPT_DIR/([a-z_-]+\.(?:sh|py))', actions)):
            self.assertTrue((self.out / 'scripts' / script).is_file(), script)

    def test_the_help_of_the_export_renders(self):
        result = subprocess.run([sys.executable, str(self.out / 'scripts/help.py'), '--plain', '--width', '100', '--host', 'tmux'],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Review changes', result.stdout)
        self.assertEqual(result.stdout, (self.out / 'cheatsheet.txt').read_text())


if __name__ == '__main__':
    unittest.main()
