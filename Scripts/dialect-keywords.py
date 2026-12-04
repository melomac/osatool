"""
Reads the keywords of the language, as the compiler has them.

    python3 Scripts/dialect-keywords.py Terminology/language.json [--write]

The compiler looks for a word among its keywords before it looks in a
dictionary (TASLexer::CheckIdentifier). So an application cannot give
one of these words another meaning: Finder has a type named
`property`, and the compiler reads the keyword.

The keywords are the texts of the resource `TERM`, number 129, of the
dialect (TASKeywordHash::Init). The resource is in the data fork of

    /System/Library/Components/AppleScript.component/Contents/Resources/AppleScript.rsrc

It is a count on two bytes, then each text with its length on one byte
before it. A keyword can be several words: `a reference`,
`using terms from`.

With --write, the list goes into the language table as `keywords`, in
the order of the resource; run Scripts/embed-terminology.sh after it.

Another file can be read: give its path after the language table.
"""
import json
import struct
import sys

RESOURCE_FILE = '/System/Library/Components/AppleScript.component/Contents/Resources/AppleScript.rsrc'


def resource(data, kind, number):
    """The bytes of one resource of a resource file, or None when the file has no such resource."""
    data_start, map_start = struct.unpack('>II', data[:8])
    types = map_start + struct.unpack('>H', data[map_start + 24:map_start + 26])[0]
    count = struct.unpack('>H', data[types:types + 2])[0] + 1
    for index in range(count):
        entry = types + 2 + 8 * index
        name, last, references = struct.unpack('>4sHH', data[entry:entry + 8])
        if name != kind:
            continue
        for place in range(last + 1):
            reference = types + references + 12 * place
            identifier = struct.unpack('>h', data[reference:reference + 2])[0]
            if identifier != number:
                continue
            start = data_start + struct.unpack('>I', b'\0' + data[reference + 5:reference + 8])[0]
            length = struct.unpack('>I', data[start:start + 4])[0]
            return data[start + 4:start + 4 + length]
    return None


arguments = [argument for argument in sys.argv[1:] if argument != '--write']
if not arguments:
    sys.exit(__doc__)
language = arguments[0]
path = arguments[1] if len(arguments) > 1 else RESOURCE_FILE
texts = resource(open(path, 'rb').read(), b'TERM', 129)
if texts is None:
    sys.exit(f'dialect-keywords.py: {path} has no resource TERM 129')
keywords = []
position = 2
for _ in range(struct.unpack('>H', texts[:2])[0]):
    length = texts[position]
    keywords.append(texts[position + 1:position + 1 + length].decode('mac_roman'))
    position += 1 + length
print(f'{len(keywords)} keywords')
print(', '.join(keywords))
if '--write' in sys.argv:
    table = json.load(open(language))
    table['keywords'] = keywords
    text = json.dumps(table, indent=2, ensure_ascii=False)
    text = text.replace('<', '\\u003c').replace('>', '\\u003e').replace('&', '\\u0026')
    open(language, 'w').write(text + '\n')
