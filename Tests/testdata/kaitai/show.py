# /// script
# requires-python = ">=3.9"
# dependencies = ["kaitaistruct==0.11"]
# ///
#
# Reads a file with a parser that the compiler of Kaitai Struct made
# from a description, for the tests:
#
#     kaitai-struct-compiler -t python --debug --outdir out applescript_compiled.ksy
#     uv run --script show.py out/applescript_compiled.py file
#     uv run --script show.py --check
#
# The lines above this comment name the module that the parser needs,
# `kaitaistruct`: `uv` reads them and gets the module. With `--debug`,
# the parser keeps the place of each field that it reads. This file
# prints the tree of what the parser read:
#
#     > name           a structure starts; what it holds is indented
#     name: value      a field: bytes of the file
#     name = value     a value that the description gives from other fields
#     Error: text      the parser stopped: the description refuses the file
#
# A field of a structure is printed in the order of the description.
# A structure that the description reads at a place of its own, as the
# trailer, is printed after the fields of the structure that holds it.
#
# The last line has three numbers:
#
#     *** fields=120 gaps=0 overlaps=0
#
#     fields      the fields of the tree
#     gaps        bytes of the file that no field holds
#     overlaps    bytes of the file that two fields hold
#
# A value that the description reads only to decide something, as the
# magic of the trailer, is not a field here: the same bytes are in a
# field of the tree.
#
# With `--check`, this file reads nothing. It prints the version of the
# module `kaitaistruct`, so a test can know that `uv` has the module.

import enum
import importlib.util
import json
import sys

import kaitaistruct
from kaitaistruct import KaitaiStream, KaitaiStruct, BytesIO

# The bytes of a long field are not printed to their end.
MAX_BYTES = 24


def text(value):
    """What is printed for a value."""
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, enum.Enum):
        return f"{int(value)} ({value.name})"
    if isinstance(value, bytes):
        if len(value) > MAX_BYTES:
            return f"<{value[:MAX_BYTES].hex()}...> ({len(value)} bytes)"
        return f"<{value.hex()}>"
    if isinstance(value, str):
        return json.dumps(value, ensure_ascii=False)
    return str(value)


class Tree:
    def __init__(self, size):
        self.fields = 0
        # How many fields hold each byte of the file.
        self.held = bytearray(size)

    def line(self, depth, content):
        print("  " * depth + content.replace("\n", "\\n").replace("\r", "\\r"))

    def field(self, depth, label, value, start, end):
        self.fields += 1
        for index in range(max(start, 0), min(end, len(self.held))):
            self.held[index] = min(self.held[index] + 1, 2)
        self.line(depth, f"{label}: {text(value)}")

    def item(self, depth, label, value, place, parent, base):
        """One field, or one item of a field that is a list.

        `place` holds where the parser read it, in the stream of
        `parent`. `base` is where that stream starts in the file.
        """
        if isinstance(value, KaitaiStruct):
            # A structure with a size of its own has a stream of its own.
            inner = base if value._io is parent._io else base + place.get("start", 0)
            self.structure(depth, label, value, inner)
        elif "end" in place:
            self.field(depth, label, value, base + place["start"], base + place["end"])

    def structure(self, depth, label, value, base):
        self.line(depth, f"> {label}")
        depth += 1
        for name in getattr(value, "SEQ_FIELDS", []):
            if not hasattr(value, name):
                continue
            content = getattr(value, name)
            place = value._debug.get(name, {})
            if isinstance(content, list):
                for index, (one, where) in enumerate(zip(content, place.get("arr", []))):
                    self.item(depth, f"{name}[{index}]", one, where, value, base)
            else:
                self.item(depth, name, content, place, value, base)
        for name, member in vars(type(value)).items():
            if not isinstance(member, property):
                continue
            try:
                content = getattr(value, name)
            except Exception as error:
                self.line(depth, f"{name} = (no value: {type(error).__name__})")
                continue
            place = value._debug.get("_m_" + name, {})
            if isinstance(content, KaitaiStruct):
                # Read at a place of its own: its bytes are fields. A structure
                # that is only another name for a structure of the tree is not printed.
                if "start" in place:
                    self.structure(depth, name, content, base)
            elif content is not None:
                self.line(depth, f"{name} = {text(content)}")


def main():
    if sys.argv[1:] == ["--check"]:
        print(f"kaitaistruct {kaitaistruct.__version__}")
        return 0
    if len(sys.argv) != 3:
        print("usage: uv run --script show.py parser.py file", file=sys.stderr)
        return 2
    sys.stdout.reconfigure(encoding="utf-8", errors="backslashreplace")
    spec = importlib.util.spec_from_file_location("parser", sys.argv[1])
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    # The parser of the file is the one class of the module itself.
    parsers = [
        member for member in vars(module).values()
        if isinstance(member, type) and issubclass(member, KaitaiStruct) and member.__module__ == module.__name__
    ]
    with open(sys.argv[2], "rb") as file:
        data = file.read()
    root = parsers[0](KaitaiStream(BytesIO(data)))
    error = None
    try:
        root._read()
    except Exception as problem:
        error = f"{type(problem).__name__}: {problem}"
    tree = Tree(len(data))
    tree.structure(0, "file", root, 0)
    if error is not None:
        print(f"Error: {error}".replace("\n", "\\n"))
    gaps = sum(1 for count in tree.held if count == 0)
    overlaps = sum(1 for count in tree.held if count > 1)
    print(f"*** fields={tree.fields} gaps={gaps} overlaps={overlaps}")
    return 0


sys.exit(main())
