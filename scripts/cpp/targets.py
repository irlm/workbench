#!/usr/bin/env python3
"""The executables of a configured CMake build folder, from the CMake File
API reply (the folder is never scanned), one per line:

    target name<TAB>path of the executable

    targets.py <build dir>

Exit status 3 means there is no reply yet: the query file is written by the
configure step, so configure again.
"""
import json
import sys
from pathlib import Path


def executables(build):
    build = Path(build)
    reply = build / '.cmake' / 'api' / 'v1' / 'reply'
    indexes = sorted(reply.glob('index-*.json'))
    if not indexes:
        return None
    index = json.loads(indexes[-1].read_text(encoding='utf-8'))
    model = next((o for o in index.get('objects', []) if o.get('kind') == 'codemodel'), None)
    if model is None:
        return None
    codemodel = json.loads((reply / model['jsonFile']).read_text(encoding='utf-8'))
    rows = []
    for configuration in codemodel.get('configurations', [])[:1]:
        for entry in configuration.get('targets', []):
            target = json.loads((reply / entry['jsonFile']).read_text(encoding='utf-8'))
            if target.get('type') != 'EXECUTABLE' or not target.get('artifacts'):
                continue
            path = Path(target['artifacts'][0]['path'])
            rows.append((target['name'], str(path if path.is_absolute() else build / path)))
    return sorted(rows)


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    found = executables(sys.argv[1])
    if found is None:
        sys.exit(3)
    for row in found:
        print('\t'.join(row))
