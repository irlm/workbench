#!/usr/bin/env python3
"""Fail when a tree holds a term of deny.txt outside what allow.txt permits,
or a flavour marker that the export should have removed.

    export/check-clean.py <dir> [--deny FILE] [--allow FILE]
"""
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
MARKER = re.compile(r'\b(ai|cpp):(begin|end)\b')


def patterns(path, split_reason=False):
    result = []
    for line in Path(path).read_text(encoding='utf-8').splitlines():
        if not line.strip() or line.startswith('#') or line.startswith('path:'):
            continue
        result.append(re.compile(line.split('\t')[0] if split_reason else line.strip(), re.IGNORECASE))
    return result


def exempt_paths(path):
    """allow.txt lines of the form path:<file> exempt that one file's content."""
    lines = Path(path).read_text(encoding='utf-8').splitlines()
    return {line.split('\t')[0][5:] for line in lines if line.startswith('path:')}


def findings(root, deny, allow, exempt=()):
    root = Path(root)
    for path in sorted(p for p in root.rglob('*') if p.is_file() and '.git' not in p.relative_to(root).parts):
        rel = path.relative_to(root).as_posix()
        try:
            lines = [] if rel in exempt else path.read_text(encoding='utf-8').splitlines()
        except UnicodeDecodeError:
            lines = []
        for number, line in [(0, rel)] + list(enumerate(lines, 1)):
            permitted = [m.span() for rule in allow for m in rule.finditer(line)]
            for rule in deny:
                for match in rule.finditer(line):
                    if any(a <= match.start() and match.end() <= b for a, b in permitted):
                        continue
                    yield rel, number, match.group(0), line.strip()
            if number and MARKER.search(line):
                yield rel, number, 'marker', line.strip()


def main(argv):
    args = [a for a in argv if not a.startswith('--')]
    deny = HERE / 'deny.txt'
    allow = HERE / 'allow.txt'
    for index, arg in enumerate(argv):
        if arg == '--deny': deny = argv[index + 1]; args.remove(argv[index + 1])
        if arg == '--allow': allow = argv[index + 1]; args.remove(argv[index + 1])
    if len(args) != 1:
        raise SystemExit(__doc__)
    found = list(findings(args[0], patterns(deny), patterns(allow, split_reason=True), exempt_paths(allow)))
    for rel, number, term, line in found:
        print(f'{rel}:{number}: {term}: {line[:160]}')
    if found:
        print(f'{len(found)} finding(s) in {len({f[0] for f in found})} file(s).', file=sys.stderr)
        return 1
    print('Clean: no denied term and no marker.')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
