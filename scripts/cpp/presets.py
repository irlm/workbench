#!/usr/bin/env python3
"""The configure presets of a CMake project, one per line:

    name<TAB>build folder<TAB>display name

    presets.py <source dir>

Reads CMakePresets.json and CMakeUserPresets.json with their includes,
follows `inherits`, leaves hidden presets out and expands the macros CMake
allows in binaryDir. A preset without a binaryDir gets build/<name>, where
CMake itself would refuse or use the current folder.
"""
import json
import os
import platform
import re
import sys
from pathlib import Path


def load(path, seen):
    path = path.resolve()
    if path in seen or not path.is_file():
        return []
    seen.add(path)
    try:
        data = json.loads(path.read_text(encoding='utf-8-sig'))
    except (OSError, ValueError):
        return []
    presets = []
    for include in data.get('include', []):
        presets += load(path.parent / include, seen)
    return presets + [p for p in data.get('configurePresets', []) if isinstance(p, dict) and p.get('name')]


def resolved(name, by_name, field, trail=()):
    """The first value of `field` up the inherits chain, as CMake resolves it."""
    preset = by_name.get(name)
    if preset is None or name in trail:
        return None
    if preset.get(field) is not None:
        return preset[field]
    parents = preset.get('inherits') or []
    for parent in [parents] if isinstance(parents, str) else parents:
        value = resolved(parent, by_name, field, trail + (name,))
        if value is not None:
            return value
    return None


def expand(text, source, name, generator):
    macros = {
        'sourceDir': str(source), 'sourceParentDir': str(source.parent), 'sourceDirName': source.name,
        'presetName': name, 'generator': generator or '', 'hostSystemName': platform.system(),
        'dollar': '$', 'pathListSep': os.pathsep,
    }
    text = re.sub(r'\$\{(\w+)\}', lambda m: macros.get(m.group(1), m.group(0)), text)
    return re.sub(r'\$(?:penv|env)\{(\w+)\}', lambda m: os.environ.get(m.group(1), ''), text)


def presets(source):
    source = Path(source).resolve()
    seen = set()
    found = load(source / 'CMakePresets.json', seen) + load(source / 'CMakeUserPresets.json', seen)
    by_name = {p['name']: p for p in found}
    rows = []
    for preset in found:
        if preset.get('hidden'):
            continue
        name = preset['name']
        binary = resolved(name, by_name, 'binaryDir')
        generator = resolved(name, by_name, 'generator')
        binary = Path(expand(binary, source, name, generator)) if binary else source / 'build' / name
        if not binary.is_absolute():
            binary = source / binary
        rows.append((name, os.path.normpath(binary), preset.get('displayName') or name))
    return rows


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    for row in presets(sys.argv[1]):
        print('\t'.join(row))
