"""gdb pretty-printers for the Qt types met most often, for Qt 5 and Qt 6:
QString, QByteArray, QChar, QLatin1String, QList, QVector and QStringList.

Loaded by scripts/cpp/debug.sh. They read Qt's private members, so gdb needs
Qt's debug information (Fedora and RHEL: gdb fetches it through debuginfod,
or `dnf debuginfo-install qt6-qtbase`). Without it the types print raw, as
before. Other Qt containers are printed by gdb as plain structs.
"""
import gdb

LIMIT = 200   # elements or characters shown


def major(value):
    """6 when the value has Qt 6's layout (QArrayDataPointer: d.d, d.ptr, d.size)."""
    try:
        value['d']['ptr']
        return 6
    except gdb.error:
        return 5


def data_and_size(value):
    """The first element and the length of an implicitly shared array."""
    d = value['d']
    if major(value) == 6:
        return d['ptr'], int(d['size'])
    header = d.dereference()
    start = d.cast(gdb.lookup_type('char').pointer()) + int(header['offset'])
    return start, int(header['size'])


class QStringPrinter:
    def __init__(self, value):
        self.value = value

    def to_string(self):
        try:
            data, size = data_and_size(self.value)
            if size <= 0 or int(data) == 0:
                return ''
            shown = min(size, LIMIT)
            raw = gdb.selected_inferior().read_memory(int(data), shown * 2)
            text = bytes(raw).decode('utf-16', errors='replace')
            return text + ('…' if size > shown else '')
        except (gdb.error, gdb.MemoryError):
            return '<unreadable QString>'

    def display_hint(self):
        return 'string'


class QByteArrayPrinter:
    def __init__(self, value):
        self.value = value

    def to_string(self):
        try:
            data, size = data_and_size(self.value)
            if size <= 0 or int(data) == 0:
                return ''
            shown = min(size, LIMIT)
            raw = bytes(gdb.selected_inferior().read_memory(int(data), shown))
            return raw.decode('utf-8', errors='backslashreplace') + ('…' if size > shown else '')
        except (gdb.error, gdb.MemoryError):
            return '<unreadable QByteArray>'

    def display_hint(self):
        return 'string'


class QCharPrinter:
    def __init__(self, value):
        self.value = value

    def to_string(self):
        code = int(self.value['ucs'])
        return f"U+{code:04X} '{chr(code)}'" if code >= 32 else f'U+{code:04X}'


class QLatin1StringPrinter:
    def __init__(self, value):
        self.value = value

    def to_string(self):
        try:
            size = int(self.value['m_size'])
            return self.value['m_data'].string('latin-1', length=min(size, LIMIT))
        except gdb.error:
            return '<unreadable QLatin1String>'

    def display_hint(self):
        return 'string'


class QListPrinter:
    """Qt 6's QList (QVector is the same type) and Qt 5's QVector."""

    def __init__(self, value, name):
        self.value, self.name = value, name

    def elements(self):
        element = self.value.type.strip_typedefs().template_argument(0)
        data, size = data_and_size(self.value)
        return data.cast(element.pointer()), size

    def to_string(self):
        try:
            return f'{self.name} of {self.elements()[1]}'
        except (gdb.error, RuntimeError):
            return self.name

    def children(self):
        try:
            data, size = self.elements()
        except (gdb.error, RuntimeError):
            return
        for index in range(min(size, LIMIT)):
            yield f'[{index}]', (data + index).dereference()

    def display_hint(self):
        return 'array'


def lookup(value):
    kind = value.type.strip_typedefs()
    if kind.code == gdb.TYPE_CODE_REF:
        kind = kind.target().strip_typedefs()
    name = kind.tag or ''
    if name == 'QString':
        return QStringPrinter(value)
    if name == 'QByteArray':
        return QByteArrayPrinter(value)
    if name == 'QChar':
        return QCharPrinter(value)
    if name in ('QLatin1String', 'QLatin1StringView'):
        return QLatin1StringPrinter(value)
    if name == 'QStringList' or name.startswith('QList<') or name.startswith('QVector<'):
        # Qt 5's QList has another layout (an array of pointers): left to gdb.
        if name.startswith('QVector<') or major(value) == 6:
            return QListPrinter(value, name.split('<')[0])
    return None


gdb.pretty_printers.append(lookup)
