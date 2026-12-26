#!/usr/bin/env python3
"""Write the cpp flavour of the workbench: this tree without its AI parts.

    export/export-cpp.py <out-dir>

Files git tracks are copied (untracked ones never), then: the paths in cpp.exclude are left out,
registry rows of flavour "ai" are dropped, passages between ai:begin and
ai:end marker lines are removed (cpp:begin/cpp:end passages are kept and
uncommented), the Herdr hosts leave the hosts columns, themes.json loses its
Herdr keys, repository URLs point at the cpp branch, cpp.overlay is copied
over the result and FLAVOUR is written. The same commit gives the same tree.
"""
import fnmatch
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
REGISTRIES = {'actions.tsv', 'help.tsv', 'tools.tsv'}
DROPPED_HOSTS = {'herdr', 'herdr-app'}
# Registry flavours the export leaves out: "ai", and "main" for rows that are
# not AI themselves but rest on something the cpp flavour does not install.
MAIN_ONLY = {'ai', 'main'}
MARKER = re.compile(r'^\s*(?:#|//|<!--|;|--)\s*(ai|cpp):(begin|end)\b')
CPP_PREFIX = re.compile(r'^(\s*)(?:#|//)cpp: ?')


def excluded(path, patterns):
    for pattern in patterns:
        if pattern.endswith('/'):
            if path.startswith(pattern):
                return True
        elif fnmatch.fnmatchcase(path, pattern):
            return True
    return False


def read_list(name):
    lines = (HERE / name).read_text(encoding='utf-8').splitlines()
    return [line.strip() for line in lines if line.strip() and not line.startswith('#')]


def strip_markers(text, path):
    """Drop ai passages; keep cpp passages, uncommenting their "#cpp: " lines."""
    out, inside = [], None
    for number, line in enumerate(text.split('\n'), 1):
        match = MARKER.match(line)
        if match:
            kind, edge = match.groups()
            if edge == 'begin':
                if inside:
                    raise SystemExit(f'{path}:{number}: {kind}:begin inside a {inside} passage')
                inside = kind
            else:
                if inside != kind:
                    raise SystemExit(f'{path}:{number}: {kind}:end without {kind}:begin')
                inside = None
            continue
        if inside == 'ai':
            continue
        if inside == 'cpp':
            line = CPP_PREFIX.sub(r'\1', line)
        out.append(line)
    if inside:
        raise SystemExit(f'{path}: {inside}:begin is never closed')
    return '\n'.join(out)


def filter_registry(text, name):
    """Drop the main-only rows and the Herdr hosts; a row left without a host goes."""
    lines = text.split('\n')
    header = lines[0].split('\t')
    flavour = header.index('flavour') if 'flavour' in header else None
    hosts = header.index('hosts') if 'hosts' in header else None
    out = [lines[0]]
    for line in lines[1:]:
        if not line:
            out.append(line)
            continue
        cells = line.split('\t')
        if flavour is not None and len(cells) > flavour and cells[flavour].strip() in MAIN_ONLY:
            continue
        if hosts is not None and len(cells) > hosts:
            names = [h.strip() for h in (cells[hosts] or 'all').split(',')]
            kept = [h for h in names if h not in DROPPED_HOSTS]
            if not kept:
                continue
            cells[hosts] = ','.join(kept)
        out.append('\t'.join(cells))
    return '\n'.join(out)


def strip_themes(text):
    """themes.json cannot hold markers: drop every key and sentence naming Herdr."""
    def clean(value):
        if isinstance(value, dict):
            return {k: clean(v) for k, v in value.items() if 'herdr' not in k.lower()}
        if isinstance(value, list):
            return [clean(v) for v in value]
        if isinstance(value, str) and 'herdr' in value.lower():
            parts = re.split(r'(?<=[.;])\s+', value)
            return ' '.join(p for p in parts if 'herdr' not in p.lower()).strip()
        return value
    return json.dumps(clean(json.loads(text)), indent=2, ensure_ascii=False) + '\n'


def rewrite_urls(text):
    text = text.replace('irlm/workbench/main/', 'irlm/workbench/cpp/')
    return text


def export(out):
    out = Path(out)
    if out.exists() and any(out.iterdir()):
        raise SystemExit(f'{out} is not empty')
    out.mkdir(parents=True, exist_ok=True)
    patterns = read_list('cpp.exclude')
    # Only what git tracks: a stray local file must never reach a published branch.
    tracked = subprocess.run(['git', '-C', str(ROOT), 'ls-files', '-z', '--cached'],
                             check=True, capture_output=True).stdout.decode().split('\0')
    for rel in sorted(p for p in tracked if p):
        source = ROOT / rel
        if excluded(rel, patterns) or not source.is_file():
            continue
        if source.is_symlink() and ROOT not in source.resolve().parents:
            raise SystemExit(f'{rel}: a link that leaves the repository is not exported')
        dest = out / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        data = source.read_bytes()
        try:
            text = data.decode('utf-8')
        except UnicodeDecodeError:
            dest.write_bytes(data)
            shutil.copymode(source, dest)
            continue
        if rel in REGISTRIES:
            text = filter_registry(text, rel)
        elif rel == 'themes.json':
            text = strip_themes(text)
        text = rewrite_urls(strip_markers(text, rel))
        dest.write_bytes(text.encode('utf-8'))
        shutil.copymode(source, dest)
    overlay = HERE / 'cpp.overlay'
    for source in sorted(p for p in overlay.rglob('*') if p.is_file()):
        dest = out / source.relative_to(overlay)
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, dest)
        shutil.copymode(source, dest)
    (out / 'FLAVOUR').write_text('cpp\n', encoding='utf-8')
    # The printed cheatsheet is generated from the registries: generate the export's own.
    env = {k: v for k, v in os.environ.items() if k not in ('TMUX', 'TMUX_THEME_DIR')}
    env['TMUX_THEME_DIR'] = str(out / '.no-user-settings')
    sheet = subprocess.run([sys.executable, str(out / 'scripts' / 'help.py'), '--width', '100', '--plain', '--host', 'tmux'],
                           check=True, capture_output=True, env=env).stdout
    (out / 'cheatsheet.txt').write_bytes(sheet)


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    export(sys.argv[1])
