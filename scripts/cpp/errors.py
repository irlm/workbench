#!/usr/bin/env python3
"""The errors and warnings of a build log, one per line:

    path<TAB>line<TAB>column<TAB>kind<TAB>message

    errors.py <log> [<build dir> [<source dir>]]
    errors.py --summary <log>          "2 errors, 1 warning"

Reads what gcc, clang, the linker, ninja, moc, uic and CMake print. A
relative path is looked up in the build folder, then in the source folder;
a diagnostic that names no file (a linker line, or a failed ninja edge when
nothing else explains the failure) has an empty path and line, and comes last. Kinds: error, warning.
"""
import os
import re
import sys

ANSI = re.compile(r'\x1b\[[0-9;?]*[A-Za-z]')
# gcc and clang: file:line[:col]: [fatal ]error|warning: text. moc prints
# "Error"/"Warning" capitalised and "Parse error"; MSVC-style "file(line)" too.
DIAGNOSTIC = re.compile(
    r'^(?P<file>(?:[A-Za-z]:)?[^:\s(][^:(\n]*?)'
    r'(?::(?P<line>\d+)(?::(?P<col>\d+))?|\((?P<pline>\d+)\))\s*:\s*'
    r'(?P<kind>fatal error|error|warning|Error|Warning|Parse error)\b[^:]*:\s*(?P<text>.*)$')
UIC = re.compile(r'^(?:uic|AutoUic)\b.*?[Ee]rror\b.*$')
UIC_FILE = re.compile(r"""File ['"](?P<file>[^'"]+)['"] is not valid""")
UIC_LINE = re.compile(r'[Ee]rror in line (?P<line>\d+), column (?P<col>\d+)\s*:\s*(?P<text>.*)$')
CMAKE = re.compile(r'^CMake (?P<kind>Error|Warning)(?: \(dev\))? at (?P<file>[^:]+):(?P<line>\d+)\b.*$')
LINKER = re.compile(r'^(?P<file>[^:\s][^:]*?):(?:\((?P<section>[^)]*)\)|(?P<line>\d+)):\s*(?P<text>(?:undefined reference|multiple definition|undefined symbol).*)$')
LD = re.compile(r'^(?:/\S*/)?(?:ld|ld\.lld|ld\.gold|collect2|clang(?:\+\+)?)(?:\.exe)?: (?:error: )?(?P<text>.*(?:undefined|cannot find|ld returned|linker command failed).*)$')
FAILED = re.compile(r'^FAILED: (?P<text>.+)$')
NINJA = re.compile(r'^ninja: (?P<kind>error|build stopped): ?(?P<text>.*)$')


def locate(path, folders):
    if os.path.isabs(path):
        return os.path.normpath(path)
    for folder in folders:
        candidate = os.path.normpath(os.path.join(folder, path))
        if os.path.isfile(candidate):
            return candidate
    return path


def diagnostics(lines, folders=()):
    seen, rows = set(), []

    def add(path, line, col, kind, text):
        kind = 'warning' if kind.lower().startswith('warn') else 'error'
        row = (locate(path, folders) if path else '', line or '', col or '', kind, text.strip())
        if row not in seen:
            seen.add(row)
            rows.append(row)

    lines = [ANSI.sub('', line.rstrip('\r\n')) for line in lines]
    for number, line in enumerate(lines):
        match = DIAGNOSTIC.match(line)
        if match:
            add(match['file'], match['line'] or match['pline'], match['col'], match['kind'], match['text'])
            continue
        match = CMAKE.match(line)
        if match:
            # The message is on the following indented lines.
            text = ' '.join(l.strip() for l in lines[number + 1:number + 4] if l.startswith('  ') and l.strip())
            add(match['file'], match['line'], '', match['kind'], text or line)
            continue
        if UIC.match(line) or UIC_FILE.search(line):
            window = ' '.join(lines[number:number + 2])
            file, where = UIC_FILE.search(window), UIC_LINE.search(window)
            add(file['file'] if file else '', where['line'] if where else '', where['col'] if where else '',
                'error', where['text'] if where else line)
            continue
        match = LINKER.match(line)
        if match:
            add(match['file'], match['line'], '', 'error', match['text'])
            continue
        match = LD.match(line)
        if match:
            add('', '', '', 'error', match['text'])
            continue
        match = FAILED.match(line)
        if match:
            add('', '', '', 'error', 'failed: ' + match['text'])
            continue
        match = NINJA.match(line)
        if match and match['kind'] == 'error':
            add('', '', '', 'error', 'ninja: ' + match['text'])
    # ninja prints "FAILED: <edge>" before the compiler's own lines: it is the
    # only thing to show when nothing else explains the failure, and noise
    # (and a wrong count) when something does. Lines without a file go last.
    explained = any(row[3] == 'error' and not row[4].startswith('failed: ') for row in rows)
    if explained:
        rows = [row for row in rows if not (row[0] == '' and row[4].startswith('failed: '))]
    return [row for row in rows if row[0]] + [row for row in rows if not row[0]]


def summary(rows):
    errors = sum(1 for row in rows if row[3] == 'error')
    warnings = len(rows) - errors
    return f"{errors} error{'' if errors == 1 else 's'}, {warnings} warning{'' if warnings == 1 else 's'}"


def main(argv):
    brief = '--summary' in argv
    args = [a for a in argv if a != '--summary']
    if not args:
        sys.exit(__doc__)
    with open(args[0], encoding='utf-8', errors='replace') as stream:
        rows = diagnostics(stream.readlines(), args[1:])
    if brief:
        print(summary(rows))
    else:
        for row in rows:
            print('\t'.join(row))


if __name__ == '__main__':
    main(sys.argv[1:])
