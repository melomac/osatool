"""
Finds the words that the compiler reads as the name of a variable.

    python3 Scripts/variable-words.py Terminology/language.json \\
        Terminology/applications.json <work folder> .build/debug/osatool [--write]

A script can name a parameter with a word of the language or of
Standard Additions. The compiler stores such a name as a code, and
what it makes depends on the word:

    on join(quote)      `quote` names a property: the parameter is a variable
    on join(text)       `text` names a class: the parameter is the class, and
                        the handler has no variable

The dictionaries do not say which word is which. So every class and
property name of the language table and of Standard Additions is the
parameter of a small handler of ours:

    on t(<word>)
        return (<word>)
    end t

Each script is compiled alone, never run. The listing of the tool then
shows what `return (<word>)` reads. A word is kept when it reads a
variable that has no name as text, and the file holds the code of the
word.

The parentheses keep the word apart from `return`. The lexer of the
compiler takes the longest word that it knows, and `return key` is one
word, an enumerator of the language. Without the parentheses, `key`
and `key kind` were not found.

With --write, the list goes into the language table as
`variable_words`; run Scripts/embed-terminology.sh after it.

Run it after Scripts/compiler-words.py, which takes out the words that
the compiler does not give back.

It calls osacompile, so it works only with OSATOOL_APPLE_TOOLS set,
like the tests that call Apple's tools.
"""
import json
import os
import subprocess
import sys

if not os.environ.get('OSATOOL_APPLE_TOOLS'):
    sys.exit('variable-words.py: set OSATOOL_APPLE_TOOLS=1 to let osacompile run')

language_path, store_path, work = sys.argv[1:4]
tool = os.path.abspath(sys.argv[4])
language = json.load(open(language_path, encoding='utf-8'))
store = json.load(open(store_path, encoding='utf-8'))
additions = next(d for d in store['dictionaries'] if d['name'] == 'StandardAdditions')
os.makedirs(work, exist_ok=True)

# The words of the language come first: a code keeps the first word it gets.
terms = {}
for term in language['terms'] + additions.get('terms', []):
    terms.setdefault(term['code'], term['name'])


def reads_variable(code, name):
    """True when `name`, as a parameter, is a variable whose name is stored as `code`."""
    source = os.path.join(work, 'word.applescript')
    output = os.path.join(work, 'word.scpt')
    with open(source, 'w', encoding='utf-8') as out:
        out.write('on t(%s)\n\treturn (%s)\nend t\n' % (name, name))
    if subprocess.run(['osacompile', '-x', '-o', output, source], capture_output=True).returncode != 0:
        return False
    done = subprocess.run([tool, 'disassemble', '--json', '--builtin-terminology', output], capture_output=True, text=True)
    if done.returncode != 0:
        sys.exit('variable-words.py: ' + done.stderr.strip()[:300])
    first = json.loads(done.stdout)['functions'][0]['instructions'][0]
    # A name stored as text is shown after the instruction.
    if first['mnemonic'] != 'PushVariable' or first.get('annotations'):
        return False
    return code.encode('mac_roman') in open(output, 'rb').read()


found = [{'code': code, 'name': name} for code, name in sorted(terms.items()) if reads_variable(code, name)]
print(f'{len(terms)} words tried, {len(found)} name a variable')
print(', '.join(item['name'] for item in found))
if '--write' in sys.argv:
    language['variable_words'] = found
    # The same layout as Scripts/reserved-words.py writes.
    text = json.dumps(language, indent=2, ensure_ascii=False)
    text = text.replace('<', '\\u003c').replace('>', '\\u003e').replace('&', '\\u0026')
    with open(language_path, 'w', encoding='utf-8') as out:
        out.write(text + '\n')
    print('written:', language_path)
