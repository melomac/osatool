"""
Finds the words that the compiler does not give back, among those a
script can use outside a `tell` block: the words of the language table
and of Standard Additions.

    python3 Scripts/compiler-words.py Terminology/language.json \\
        Terminology/applications.json <work folder> .build/debug/osatool [--write]

The language table comes from the terminology of the system, which still
lists words of old suites: `ADB address`, `row`, `USB`. The compiler
refuses some of them, and reads others as the name of a variable. A few
words of Standard Additions are hidden by a word of the language:
`properties` is read as `every property`. The tool must not print such
a word: its text would not compile back to the same script.

Every class, property and enumerator is written in small scripts of
ours, one word on each line, with no `tell` block:

    set t12 to <word>                 as a value
    set t12 to 1 as <word>            as a type            (not an enumerator)
    set t12 to every <word> of x      as a class of items  (not an enumerator)

The plural name of a class of Standard Additions is written in one
form, in which only a plural name is every object of the class:

    set t12 to <plural> of x

The scripts are compiled, never run. Lines the compiler refuses are
taken out one by one. The listing of the tool then shows what each word
was compiled to, and a word is kept only when one of the forms gives its
own code back:

    a class or a property      the code as a class               string
                               the code as a property of `it`    name
                               the code as a global property     pi
                               the code as a type                1 as styled text
                               the code as a class of items      every item of x
    an enumerator              the code as a constant of 8 bytes yes
                               `true` and `false`, which have their own
                               instructions and are stored as the
                               constants `boovtrue` and `boovfals`
    a plural name              the code as a class of items      web pages of x

The definition file of Standard Additions gives no plural name to
`URL` and to `POSIX file`, and the tool then makes one with an "s".
The compiler reads the words of a scripting addition in another file
of the bundle, its `aete` resource, which has only the plural names
that are written there. So it refuses `POSIX files of x`, and it reads
`URLs of x` as a variable.

With --write, the words that are not kept are taken out of the two
files. The file of applications is written by the tool itself, so it
keeps its layout. Its `system` line stays as it was: it names the
system that the dictionaries were read from, and they are not read
again here. Run Scripts/embed-terminology.sh after it.

Scripts/update-terminology.sh reads the words of Standard Additions
again from the system: run this script after it.

It calls osacompile, so it works only with OSATOOL_APPLE_TOOLS set,
like the tests that call Apple's tools.
"""
import json
import os
import re
import subprocess
import sys

if not os.environ.get('OSATOOL_APPLE_TOOLS'):
    sys.exit('compiler-words.py: set OSATOOL_APPLE_TOOLS=1 to let osacompile run')

language_path, store_path, work = sys.argv[1:4]
tool = os.path.abspath(sys.argv[4])
language = json.load(open(language_path, encoding='utf-8'))
store = json.load(open(store_path, encoding='utf-8'))
additions = next(d for d in store['dictionaries'] if d['name'] == 'StandardAdditions')
os.makedirs(work, exist_ok=True)
# Dates and numbers are compiled the same way on every Mac with these two
# arguments. osacompile takes them as files to compile too, so they exist.
for name in ('-AppleLocale', 'en_US_POSIX'):
    open(os.path.join(work, name), 'w').close()



def letters(code):
    """
    The characters of a code of the two files. A code with a control
    byte is written there in hexadecimal: `0x7374696300000000` is the
    eight bytes of `stop`, the code `stic` and four bytes of zero.
    """
    if code.startswith('0x') and len(code) in (10, 18):
        return bytes.fromhex(code[2:]).decode('mac_roman')
    return code


# Each item: where it is from, its kind, its four-letter code, its name.
items = [('language', 'term', letters(term['code']), term['name']) for term in language['terms']]
items += [('language', 'enumerator', letters(term['code']), term['name']) for term in language['enumerations']]
items += [('Standard Additions', 'term', letters(term['code']), term['name']) for term in additions.get('terms', [])]
items += [('Standard Additions', 'enumerator', letters(term['code'])[4:], term['name']) for term in additions.get('constants', [])]
items += [('Standard Additions', 'plural', letters(term['code']), term['name']) for term in additions.get('plurals', [])]


def compiled(form, only=None):
    """
    Compiles one line `set tN to <form with the word>` for each item
    of one of the kinds `only`. Returns what each line pushes before
    its `set`, as a list of (first byte, instruction, constant), and
    the answer of the compiler for each line it refuses.
    """
    lines = {'t%d' % index: 'set t%d to %s' % (index, form % item[3])
             for index, item in enumerate(items) if item[1] in only}
    refused = {}
    while True:
        order = list(lines)
        with open(os.path.join(work, 'words.applescript'), 'w', encoding='utf-8') as source:
            source.write('\n'.join(lines[key] for key in order) + '\n')
        done = subprocess.run(['osacompile', '-x', '-o', 'words.scpt', 'words.applescript', '-AppleLocale', 'en_US_POSIX'],
                              capture_output=True, text=True, cwd=work)
        if done.returncode == 0:
            break
        found = re.search(r'words\.applescript:(\d+):', done.stderr)
        if not found or not order:
            sys.exit('compiler-words.py: osacompile: ' + done.stderr.strip()[:300])
        key = order[min(int(found.group(1)) - 1, len(order) - 1)]
        refused[key] = done.stderr.strip().split('error: ')[-1]
        del lines[key]
    listing = subprocess.run([tool, 'disassemble', 'words.scpt'], capture_output=True, text=True, cwd=work)
    if listing.returncode != 0:
        sys.exit('compiler-words.py: ' + listing.stderr.strip()[:300])
    pushed, steps = {}, []
    for line in listing.stdout.split('\n'):
        found = re.match(r'\s+[0-9a-f]+\s+([0-9a-f]+)\s+(\w+)\s*(.*)$', line)
        if not found:
            continue
        code, name, rest = found.groups()
        target = re.search(r'; "(t\d+)"', rest)
        if name.startswith('PopGlobal') and target:
            pushed[target.group(1)] = steps
            steps = []
        elif name not in ('GetData', 'StoreResult'):
            constant = re.search(r'; constant\(0x([0-9a-f]+)\)', rest)
            steps.append((code[:2], name, constant.group(1) if constant else None))
    return pushed, refused


def stored(value):
    """The code of a constant of the listing: four letters, or eight."""
    number = int(value, 16)
    return number.to_bytes(8 if number > 0xffffffff else 4, 'big').decode('mac_roman')


def as_value(steps):
    """What `set t to <word>` pushed: (what it is, its code)."""
    if len(steps) == 1 and steps[0][2] and steps[0][1].startswith('PushLiteral'):
        code = stored(steps[0][2])
        return ('an enumerator' if len(code) == 8 else 'a class'), code
    if len(steps) == 1 and steps[0][1] in ('PushTrue', 'PushFalse'):
        return 'an enumerator', 'boovtrue' if steps[0][1] == 'PushTrue' else 'boovfals'
    if len(steps) == 1 and steps[0][2] and steps[0][1].startswith('PushGlobal'):
        return 'a global property', stored(steps[0][2])
    if len(steps) == 1 and steps[0][1].startswith('PushGlobal'):
        return 'a variable', None
    if len(steps) == 3 and steps[0][1] == 'PushIt' and steps[1][2] and steps[2][0] == '2c':
        return 'a property of it', stored(steps[1][2])
    if len(steps) == 3 and steps[0][1] == 'PushIt' and steps[1][2] and steps[2][0] == '2d':
        return 'every item of a class', stored(steps[1][2])
    return 'something else', None


def as_type(steps):
    """What `set t to 1 as <word>` pushed."""
    if len(steps) == 3 and steps[1][2] and steps[1][1].startswith('PushLiteral') and steps[2][1] == 'Coerce':
        return 'a type', stored(steps[1][2])
    return 'something else', None


def as_class(steps):
    """What `set t to every <word> of x` pushed, or `set t to <plural> of x`."""
    if len(steps) == 3 and steps[1][2] and steps[1][1].startswith('PushLiteral') and steps[2][0] == '2d':
        return 'a class of items', stored(steps[1][2])
    return 'something else', None


forms = [('%s', ('term', 'enumerator'), as_value), ('1 as %s', ('term',), as_type),
         ('every %s of x', ('term',), as_class), ('%s of x', ('plural',), as_class)]
runs = [(read,) + compiled(form, only) for form, only, read in forms]

dropped = []
reasons = {}
for index, item in enumerate(items):
    origin, kind, code, name = item
    key = 't%d' % index
    wanted = {'enumerator': ('an enumerator',), 'plural': ('a class of items',)}.get(
        kind, ('a class', 'a global property', 'a property of it', 'a type', 'a class of items'))
    kept, first = False, None
    for read, pushed, refused in runs:
        if key in refused:
            why = 'the compiler refuses it'
        elif key not in pushed:
            continue
        else:
            what, found = read(pushed[key])
            kept = kept or (what in wanted and found is not None and found[-4:] == code)
            why = 'it is compiled to ' + what
            if found is not None and found[-4:] != code:
                why += ', with another code'
        first = first or why
    if not kept:
        dropped.append(item)
        reasons.setdefault((origin, kind, first), []).append('%s %r' % (name, code))

for (origin, kind, why), names in sorted(reasons.items()):
    print('%4d  %-18s %-10s %s, %s' % (len(names), origin, kind, 'before `of`' if kind == 'plural' else 'as a value', why))
    print('          ' + '; '.join(names))
for origin in ('language', 'Standard Additions'):
    for kind in ('term', 'enumerator', 'plural'):
        total = sum(1 for item in items if item[:2] == (origin, kind))
        gone = sum(1 for item in dropped if item[:2] == (origin, kind))
        if total:
            print('%s, %ss: %d in the file, %d kept, %d not kept' % (origin, kind, total, total - gone, gone))

if '--write' in sys.argv:
    def gone(origin, kind, code, name):
        return (origin, kind, letters(code), name) in dropped

    language['terms'] = [t for t in language['terms'] if not gone('language', 'term', t['code'], t['name'])]
    language['enumerations'] = [t for t in language['enumerations'] if not gone('language', 'enumerator', t['code'], t['name'])]
    # The same layout as Scripts/reserved-words.py writes.
    text = json.dumps(language, indent=2, ensure_ascii=False)
    text = text.replace('<', '\\u003c').replace('>', '\\u003e').replace('&', '\\u0026')
    with open(language_path, 'w', encoding='utf-8') as out:
        out.write(text + '\n')
    print('written:', language_path)

    origin = 'Standard Additions'
    additions['terms'] = [t for t in additions.get('terms', []) if not gone(origin, 'term', t['code'], t['name'])]
    additions['constants'] = [t for t in additions.get('constants', []) if not gone(origin, 'enumerator', letters(t['code'])[4:], t['name'])]
    # An enumerator is also listed without its group: it stays while a constant still has its name.
    left = {(letters(t['code'])[4:], t['name']) for t in additions['constants']}
    additions['enumerators'] = [t for t in additions.get('enumerators', [])
                                if (letters(t['code']), t['name']) in left or not gone(origin, 'enumerator', t['code'], t['name'])]
    # A class that has no name any more has no plural name.
    named = {t['code'] for t in additions['terms']}
    additions['plurals'] = [t for t in additions.get('plurals', [])
                            if t['code'] in named and not gone(origin, 'plural', t['code'], t['name'])]
    # A code that has no name any more names no class and no property.
    additions['classes'] = [t for t in additions.get('classes', []) if t['code'] in named]
    additions['properties'] = [code for code in additions.get('properties', []) if code in named]
    # A second code of a word goes with its word.
    additions['second_codes'] = [code for code in additions.get('second_codes', []) if code in named]
    kept = {t['code'] for t in additions['constants']}
    additions['second_constants'] = [code for code in additions.get('second_constants', []) if code in kept]
    edited = os.path.join(work, 'applications.json')
    with open(edited, 'w', encoding='utf-8') as out:
        json.dump(store, out, ensure_ascii=False)
    system_line = re.compile(r'^\s*"system"\s*:.*$', re.MULTILINE)
    before = system_line.search(open(store_path, encoding='utf-8').read())
    done = subprocess.run([tool, 'terminology', 'learn', '--output', os.path.abspath(store_path), edited], capture_output=True, text=True)
    if done.returncode != 0:
        sys.exit('compiler-words.py: ' + done.stderr.strip()[:300])
    # The tool writes the version of this system, as for dictionaries that it has just read.
    if before:
        text = open(store_path, encoding='utf-8').read()
        with open(store_path, 'w', encoding='utf-8') as out:
            out.write(system_line.sub(lambda _: before.group(0), text, count=1))
    print('written:', store_path)
