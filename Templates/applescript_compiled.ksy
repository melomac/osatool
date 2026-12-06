# applescript_compiled.ksy
#
# Copyright (c) Melomac 2026
# https://codeberg.org/melomac/osatool/
#
# A compiled AppleScript (.scpt), editable or run-only, and a compiled
# JavaScript for Automation script, with its magic or without it.
#
# This file is a description for Kaitai Struct 0.11 or newer. The
# compiler of Kaitai Struct makes a parser from it, in Python, in
# JavaScript and in other languages. The Kaitai Web IDE shows a file
# with it: https://ide.kaitai.io/
#
# The template for Hex Fiend, "AppleScript Compiled.tcl", shows the same
# files as the loader of the system reads them, with each object inside
# the object that holds it. A description for Kaitai Struct has no
# variable, so it cannot keep the table of references of the loader:
# see `objects`.

meta:
  id: applescript_compiled
  title: Compiled AppleScript
  application:
    - AppleScript
    - Script Editor
  file-extension: scpt
  license: GPL-3.0-only
  ks-version: 0.11
  endian: be
  # A code of four characters is given in this encoding, so that every
  # byte has a character. The system reads a code as MacRoman: the two
  # encodings give the same characters for the ASCII bytes.
  encoding: ISO-8859-1

doc: |
  A compiled AppleScript, editable or run-only, and a compiled
  JavaScript for Automation script.

  The end of the file says what the file is, as for the system. A file
  is a compiled script when it ends with a trailer. The trailer names
  the component that reads the file: "ascr" for AppleScript, "jscr" for
  JavaScript. A file whose trailer names "jscr" is JavaScript, whatever
  its first bytes are.

  A compiled AppleScript is a tree of objects. This description gives
  the objects as a flat list, in the order of the file: see `objects`.

doc-ref: https://codeberg.org/melomac/osatool/ INTERNALS.md, section 1

seq:
  - id: shell_line
    terminator: 0x0a
    include: true
    if: has_shell_line
    doc: |
      A line for the shell, as "#!/usr/bin/osascript", with the byte
      that ends it. The system does not count this line in the size of
      the script.
  - id: script
    size: 'len_data - (has_trailer ? 12 : 0)'
    type:
      switch-on: is_javascript
      cases:
        true: javascript
        false: applescript
    doc: The bytes between the shell line and the trailer.

instances:
  shell_marker:
    pos: 0
    type: u2
    if: _io.size >= 2
    doc: The first two bytes of the file. They are "#!" for a shell line.
  has_shell_line:
    value: _io.size >= 2 and shell_marker == 0x2321
  ofs_data:
    value: 'has_shell_line ? shell_line.length : 0'
    doc: The place of the first byte after the shell line.
  len_data:
    value: _io.size - ofs_data
    doc: The size of the file without its shell line.
  head:
    pos: ofs_data
    type: str
    size: 8
    if: len_data >= 8
    doc: |
      The first eight bytes after the shell line: "FasdUAS ",
      "JsOsaDAS", "bplist00", or the start of a text.
  trailer_magic:
    pos: _io.size - 4
    type: u4
    if: len_data >= 12
    doc: The last four bytes of the file. A trailer ends with fa de de ad.
  has_trailer:
    value: len_data >= 12 and trailer_magic == 0xfadedead
  trailer:
    pos: _io.size - 12
    type: trailer
    if: has_trailer
    doc: The last twelve bytes of a compiled script.
  names_javascript:
    value: has_trailer and trailer.component == "jscr"
    doc: |
      True when the trailer names the JavaScript component. The system
      then gives the file to that component.
  is_javascript:
    value: names_javascript or (len_data >= 28 and head == "JsOsaDAS")
    doc: |
      True when the file is read here as JavaScript for Automation. A
      file that has the magic "JsOsaDAS" and a trailer for another
      component is read as JavaScript too. The system does not give
      such a file to the JavaScript component.
  is_compiled_script:
    value: has_trailer and trailer.version == 1 and len_data % 2 == 0
    doc: |
      True when the system reads the file as a compiled script: the
      file ends with a trailer, the version of the trailer is 1, and
      the size of the file without its shell line is even. The system
      reads any other file as source text.

types:
  trailer:
    doc: |
      The end of a compiled script of any language. The system looks at
      these bytes first, to know which component reads the file.
    seq:
      - id: component
        type: str
        size: 4
        doc: |
          The scripting component that reads the file: "ascr" for
          AppleScript, "jscr" for JavaScript.
      - id: version
        type: u2
        doc: The version of the trailer. The system needs 1.
      - id: len_trailer
        type: u2
        doc: |
          The size of the trailer, with the padding before it: 12, or
          13 with one byte of padding. The JavaScript component removes
          this number of bytes from the end of the file. The loader of
          AppleScript does not use this number.
      - id: magic
        contents: [0xfa, 0xde, 0xde, 0xad]

  version:
    doc: |
      A version of four characters, as "1.10". The system compares the
      four bytes as one signed number.
    seq:
      - id: text
        type: str
        size: 4
    instances:
      number:
        pos: 0
        type: s4
        doc: |
          The number that the loader of AppleScript compares: the first
          byte is the most significant. "1.10" is 0x312e3130.
      number_le:
        pos: 0
        type: s4le
        doc: |
          The number that the JavaScript component compares: the last
          byte is the most significant. "1.00" is 0x30302e31.

  applescript:
    doc: |
      A compiled AppleScript: a magic, one or two versions, then the
      objects.
    seq:
      - id: magic
        contents: "FasdUAS "
      - id: version
        size: 4
        type: version
      - id: second_version
        size: 4
        type: version
        if: version.number >= 0x312e3130
        doc: The file has a second version when the first one is "1.10" or more.
      - id: objects
        type: stored_object(_index)
        repeat: until
        repeat-until: _io.size - _io.pos < 5 or not _.is_object
        if: _io.size - _io.pos >= 5
        doc: |
          The objects of the script, in the order of the file. The
          first object is the root, with the reference 0.

          The loader of the system reads the root object and what it
          holds: an object follows the object that first refers to it.
          The loader keeps a table of the objects that it has read. A
          reference that is in the table reads no object from the file.

          This description has no such table. It reads one object after
          the other. For a file that a compiler wrote, the two ways
          give the same objects.

          A file can also hold other bytes between its root object and
          its trailer, which the loader of the system never reads. This
          description cannot know where the root object ends. So the
          list ends where fewer than five bytes are left, or with a
          byte that is not a kind: that byte is then the last item of
          the list, and `is_object` is false for it. Other bytes that
          start as an object are read as objects.
      - id: padding
        size-eos: true
        doc: |
          The bytes between the last item of the list and the trailer.
          A compiler writes one zero byte here when the size of the
          file would be odd. When the list ends with a byte that is not
          a kind, these are the bytes after it.
    instances:
      is_version_accepted:
        value: >-
          version.number > 0x302e3937 and
          (version.number >= 0x312e3130 ? second_version.number : version.number) <= 0x312e3130
        doc: |
          False when the system refuses the file for its versions. The
          first version must be more than "0.97". The second version
          must be at most "1.10".

  stored_object:
    doc: |
      One object of the file: a header of five bytes (a kind, a
      reference and a size), then a body for most kinds.
    params:
      - id: index
        type: s4
        doc: The place of this object in the list of objects, from 0.
    seq:
      - id: kind
        type: u1
        enum: kind
      - id: reference
        type: s2
        if: is_object
        doc: |
          The number that other objects use to refer to this object.
          The loader does not keep an object with a negative reference
          in its table.
      - id: size
        type: u2
        if: is_object
        valid:
          expr: >-
            (kind != kind::nil or _ == 0 or (_ == 4 and _parent.version.number < 0x312e3031)) and
            (kind != kind::list or _ == 0 or _ == 2) and
            (kind != kind::record or _ == 0 or _ == 3) and
            (kind != kind::long_integer or _ == 4) and
            (kind != kind::real or _ == 8)
        doc: |
          A size, a count, or the value itself. It depends on the kind:

              nil                     0, or 4 for a special value of AppleScript 1.0
              list                    0 for the empty list, 2 for a cell
              short integer, boolean  the value
              value block             the number of references
              record                  0 for the empty record, 3 for a binding
              long integer            4
              real                    8
              identifier              the bytes after the first byte of the body
              styled text             the bytes of the body
              statement               the number of references
              data block              the bytes after the byte of the class
              pointer block           the number of references
              byte string             the number of bytes
              long block, long string not used: the size is in the body
      - id: body
        if: has_body
        type:
          switch-on: kind
          cases:
            'kind::nil': old_special
            'kind::list': list_cell
            'kind::value_block_4': value_block
            'kind::record': record_binding
            'kind::long_integer': long_integer
            'kind::real': real
            'kind::code_identifier': code_identifier
            'kind::user_identifier': user_identifier
            'kind::styled_text': styled_text
            'kind::statement': statement
            'kind::value_block_14': value_block
            'kind::data_block': data_block
            'kind::pointer_block': pointer_block
            'kind::byte_string': byte_string
            'kind::long_data_block': long_data_block
            'kind::long_byte_string': long_byte_string
    instances:
      is_object:
        value: >-
          kind == kind::nil or kind == kind::list or kind == kind::short_integer or
          kind == kind::value_block_4 or kind == kind::record or kind == kind::long_integer or
          kind == kind::real or kind == kind::boolean or kind == kind::code_identifier or
          kind == kind::user_identifier or kind == kind::styled_text or kind == kind::statement or
          kind == kind::value_block_14 or kind == kind::data_block or kind == kind::pointer_block or
          kind == kind::byte_string or kind == kind::long_data_block or kind == kind::long_byte_string
        doc: |
          False for a byte that is not a kind. The system refuses an
          object of an unknown kind. Here, such a byte ends the list of
          objects: it has no reference, no size and no body.
      has_body:
        value: >-
          is_object and
          kind != kind::short_integer and kind != kind::boolean and
          not ((kind == kind::nil or kind == kind::list or kind == kind::record) and size == 0)
        doc: |
          False for nil, a short integer, a boolean, the empty list and
          the empty record: the header is the whole object.
      integer_value:
        value: 'size > 32767 ? size - 65536 : size'
        if: kind == kind::short_integer
        doc: The value of a short integer, which is the size as a signed number.
      boolean_value:
        value: (size & 0xff) != 0
        if: kind == kind::boolean
        doc: The value of a boolean. The system reads the low byte only.
      previous:
        value: _parent.objects[index - 1]
        if: index > 0
        doc: The object before this one in the file.
      is_text:
        value: >-
          index > 0 and
          (kind == kind::byte_string or kind == kind::long_byte_string) and
          (previous.kind == kind::value_block_4 or previous.kind == kind::value_block_14) and
          previous.body.as<value_block>.value_class == value_class::text and
          previous.body.as<value_block>.num_references > 0 and
          previous.body.as<value_block>.references[0] == reference
        doc: |
          True when this byte string holds a text of the script in
          UTF-16. Nothing in a byte string says what its bytes are. The
          object that refers to it says so: a value block of class 177,
          whose slot 1 holds this reference. A compiler writes the byte
          string immediately after that block, and this description
          looks at the object before this one only.

  old_special:
    doc: |
      A special value of the runtime, as AppleScript 1.0 wrote it: an
      object of the kind nil, with a size of four bytes. The file has a
      version below "1.01".

      The four bytes are the value as it was in memory: the number of
      the value, three bits to the left, and the tag 1. A later compiler
      writes the name of the run handler as the event `aevt` `oapp`,
      and no value as an empty script. The system no longer reads this
      form: it refuses the file.
    seq:
      - id: word
        type: u4
        valid:
          expr: _ & 7 == 1
    instances:
      number:
        value: word >> 3
        enum: old_special_value

  list_cell:
    doc: |
      One cell of a list. The tail refers to the next cell, which is
      the next object of the file with the kind `list`. The empty list
      ends the chain.
    seq:
      - id: head
        type: s2
        doc: The reference of the item.
      - id: tail
        type: s2
        doc: The reference of the rest of the list.

  record_binding:
    doc: |
      One binding of a record. The empty record ends the chain, as the
      empty list ends a list.
    seq:
      - id: key
        type: s2
      - id: value
        type: s2
      - id: next
        type: s2

  long_integer:
    seq:
      - id: value
        type: s4

  real:
    seq:
      - id: value
        type: f8

  value_block:
    doc: A block of references with a class.
    seq:
      - id: value_class
        type: u1
        enum: value_class
      - id: references
        type: s2
        repeat: expr
        repeat-expr: num_references
        doc: |
          The slots of the block, from slot 1: slot 0 holds no
          reference, so `references[0]` is slot 1.
    instances:
      num_references:
        value: '_parent.size + 1 > 32767 ? 0 : _parent.size'
        doc: |
          The system counts the slots of a block as a signed 16-bit
          number, with slot 0. It reads a block with more slots as
          empty.

  pointer_block:
    doc: A block of references with no class.
    seq:
      - id: references
        type: s2
        repeat: expr
        repeat-expr: num_references
        doc: The slots of the block, from slot 0.
    instances:
      num_references:
        value: '_parent.size > 32767 ? 0 : _parent.size'
        doc: The system reads a block with more slots as empty.

  statement:
    doc: |
      A piece of the stored source: a line, a statement or an
      expression. An editable script keeps its source in this form.
    seq:
      - id: tag
        type: u1
        enum: statement_tag
        doc: What the piece is.
      - id: type
        type: u2
        doc: |
          For a line, what the line adds: 0 is a comment in "(* *)" at
          its end, 1 a comment after "--", 2 nothing, 256 the word
          "the". For `if` and `tell`, 1 when the statement is on one
          line.
      - id: ofs_start
        type: u2
        doc: Where the code of this piece starts in its function.
      - id: ofs_end
        type: u2
        doc: Where the code of this piece ends in its function.
      - id: references
        type: s2
        repeat: expr
        repeat-expr: num_references
        doc: |
          The slots of the piece, from slot 3: the first three slots
          hold no reference, so `references[0]` is slot 3.
    instances:
      num_references:
        value: '_parent.size + 3 > 32767 ? 0 : _parent.size'
        doc: The system reads a statement with more slots as empty.

  code_identifier:
    doc: |
      A word of a dictionary: `'pnam'` for `name`. The first byte of
      the body gives its form.
    seq:
      - id: form
        type: u1
        valid:
          expr: >-
            ((_ == 10 or _ == 47) and _parent.size == 4) or
            (_ == 11 and _parent.size == 8) or
            (_ == 46 and _parent.size == 24)
        doc: |
          10 or 47: one code. 11: two codes, a class and a member. 46:
          an event, the name of a command.
      - id: class_code
        type: str
        size: 4
        if: form == 11
      - id: code
        type: str
        size: 4
        if: form != 46
        doc: The code, or the member for the form 11.
      - id: event
        type: event_identifier
        if: form == 46

  event_identifier:
    doc: |
      The name of a command: its event class, its event identifier,
      and four fields that describe the command as its dictionary
      does. The file stores the six fields in the order 1, 2, 3, 4, 6,
      5.
    seq:
      - id: event_class
        type: str
        size: 4
      - id: event_id
        type: str
        size: 4
      - id: field_3
        type: str
        size: 4
      - id: field_4
        type: u4
      - id: field_6
        type: u4
      - id: field_5
        type: str
        size: 4

  user_identifier:
    doc: |
      A name that the script defines: a variable, a handler, a
      property. The key is the name in lower case. The value is the
      name as its author typed it. When the value is empty, the key is
      the name. The system knows a name by its key only: in a file
      changed by hand, the value can be another name.
    seq:
      - id: marker
        contents: [48]
      - id: len_key
        type: u2
        valid:
          max: 255
      - id: key
        size: len_key
      - id: len_value
        type: u2
        valid:
          expr: _ <= 255 and len_key + _ + 4 == _parent.size
      - id: value
        size: len_value
    instances:
      key_str:
        value: key.to_s("UTF-8")
      value_str:
        value: value.to_s("UTF-8")

  styled_text:
    doc: |
      A text as bytes, with a table of styles. Old versions of Script
      Editor stored a text of the script in this form. A current
      compiler stores the bytes of a comment in this form, with an
      empty table.
    seq:
      - id: len_text
        type: u2
      - id: text
        size: len_text
        doc: |
          The text in the MacRoman encoding. Kaitai Struct has no name
          for this encoding that every language knows. So the
          description gives the bytes, and no text: an ASCII byte is
          its character.
      - id: len_style_table
        type: u2
        valid:
          expr: _ >= 2 and len_text + _ + 4 == _parent.size
        doc: The size of the table of styles, with its count.
      - id: num_styles
        type: u2
        valid:
          expr: >-
            len_style_table == 2 + 20 * _ or
            len_style_table == 2 + 20 * (((_ & 0xff) << 8) | (_ >> 8))
        doc: |
          The number of styles. The system also accepts a count whose
          two bytes are in the other order, when only that order gives
          the size of the table.
      - id: styles
        size: 20
        repeat: expr
        repeat-expr: (len_style_table - 2) / 20

  data_block:
    doc: A block of bytes with a class.
    seq:
      - id: data_class
        type: u1
        enum: data_class
      - id: data
        size: _parent.size
        type:
          switch-on: data_class
          cases:
            'data_class::descriptor': descriptor
    instances:
      data_str:
        value: data.as<bytes>.to_s("UTF-16BE")
        if: data_class == data_class::unicode_text
        doc: The text of a block of class 177.

  long_data_block:
    doc: A data block with a size of four bytes.
    seq:
      - id: data_class
        type: u1
        enum: data_class
      - id: len_data
        type: u4
      - id: data
        size: len_data
    instances:
      data_str:
        value: data.to_s("UTF-16BE")
        if: data_class == data_class::unicode_text
        doc: The text of a block of class 177.

  descriptor:
    doc: |
      An Apple event descriptor: an application, an alias or a date.
      The content of a date, type 'ldt ', is a signed 64-bit number of
      seconds since 1 January 1904.
    seq:
      - id: unknown_1
        size: 82
      - id: creator
        type: str
        size: 4
        doc: The creator code of the application, or zero.
      - id: unknown_2
        size: 4
      - id: descriptor_type
        type: str
        size: 4
        doc: The type of the content, as 'alis' or 'ldt '.
      - id: content
        size-eos: true

  byte_string:
    doc: |
      Bytes: a name, a text in UTF-16, an old text, or the code of a
      function.
    seq:
      - id: data
        size: _parent.size
    instances:
      data_str:
        value: data.to_s("UTF-16BE")
        if: _parent.is_text
        doc: The text, when the object before this one says that it is a text.

  long_byte_string:
    doc: A byte string with a size of four bytes.
    seq:
      - id: len_data
        type: u4
      - id: data
        size: len_data
    instances:
      data_str:
        value: data.to_s("UTF-16BE")
        if: _parent.is_text
        doc: The text, when the object before this one says that it is a text.

  javascript:
    doc: |
      A JavaScript for Automation script. It has no code: it holds its
      source text. The system removes the trailer, with the size that
      the trailer gives, and it reads what is left in one of three
      forms:

          more than 16 bytes that start with "JsOsaDAS"   two versions, then a property list
          bytes that start with "bplist00"                the property list alone
          any other bytes                                 the source text itself, in UTF-8

      The source text is under the key `script` of the property list.
    seq:
      - id: magic
        contents: "JsOsaDAS"
        if: has_magic
      - id: version
        size: 4
        type: version
        if: has_magic
      - id: second_version
        size: 4
        type: version
        if: has_magic
      - id: property_list
        size: _io.size - _io.pos - len_padding
        if: has_magic or is_property_list
        doc: A property list, in the binary format when a compiler wrote it.
      - id: source
        size: _io.size - len_padding
        if: not has_magic and not is_property_list
        doc: The source text.
      - id: padding
        size-eos: true
        doc: |
          Zero bytes before the trailer: they make the size of the file
          even.
    instances:
      len_padding:
        value: >-
          _root.has_trailer and _root.trailer.len_trailer >= 12 and
          _root.trailer.len_trailer - 12 <= _io.size ? _root.trailer.len_trailer - 12 : 0
        doc: |
          The bytes that the trailer counts before itself. A size that
          the file cannot have is read as 12: no padding.
      len_body:
        value: _io.size - len_padding
        doc: The size of what the system reads after it removes the trailer.
      has_magic:
        value: >-
          _root.len_data >= 8 and _root.head == "JsOsaDAS" and
          (len_body > 16 or not _root.names_javascript)
      is_property_list:
        value: not has_magic and len_body >= 8 and _root.head == "bplist00"
      is_version_accepted:
        value: >-
          not has_magic or
          ((version.number_le < 0 or version.number_le >= 0x30302e31) and
          second_version.number_le <= 0x30302e31)
        doc: |
          False when the system refuses the file for its versions. The
          first version must be "1.00" or more. The second version must
          be "1.00" or less.
      source_str:
        value: source.to_s("UTF-8")
        if: not has_magic and not is_property_list

enums:
  kind:
    1: nil
    2: list
    3: short_integer
    4: value_block_4
    6: record
    7: long_integer
    8: real
    9: boolean
    10: code_identifier
    11: user_identifier
    12: styled_text
    13: statement
    14:
      id: value_block_14
      doc: The kind of value block that a current compiler writes.
    15: data_block
    16: pointer_block
    17: byte_string
    18: long_data_block
    19: long_byte_string

  value_class:
    0:
      id: items
      doc: The block of items of a list of class 4.
    4:
      id: list
      doc: A list given as a count and a block of items.
    15:
      id: script
      doc: A script, or a script object.
    16: function
    17:
      id: function_17
      doc: A function, when a function nested in it uses one of its names.
    19: it
    20:
      id: reference_to
      doc: '`a reference to`: slot 1 holds a stored reference.'
    21:
      id: reference_property
      doc: 'A stored reference: `name of x`.'
    22:
      id: reference_every
      doc: 'A stored reference: `every item of x`. Also the line `use scripting additions`.'
    23:
      id: reference_some
      doc: 'A stored reference: `some item of x`.'
    24:
      id: reference_index
      doc: 'A stored reference: `item 3 of x`. Also a script library or a framework of a `use` line.'
    25:
      id: reference_key
      doc: 'A stored reference: `window id 7 of x`. Also the line `use application id`.'
    27:
      id: reference_range
      doc: 'A stored reference: `items 1 thru 2 of x`.'
    32:
      id: reference_middle
      doc: 'A stored reference: `middle item of x`.'
    123:
      id: parameter
      doc: A parameter with a type or a default value.
    177:
      id: text
      doc: 'A text: slot 1 holds a byte string, the text in UTF-16.'

  old_special_value:
    58:
      id: run_handler
      doc: The name of the run handler.
    123:
      id: no_value
      doc: 'No value: the parent of a script that has no `property parent`.'

  data_class:
    0: byte_string
    2:
      id: special_value
      doc: 'A special value of the runtime: 0 nil, 0x79 false, 0x7a true.'
    6:
      id: integer
      doc: An integer, up to 64 bits.
    8:
      id: descriptor
      doc: An Apple event descriptor.
    11:
      id: constant
      doc: 'A constant: a code of four characters, or of eight (class, member).'
    13:
      id: raw_data
      doc: 'Raw data, as `«data …»` in the source: a type of four bytes, then the content.'
    177: unicode_text

  statement_tag:
    50: every
    52: element
    72:
      id: logical_not
      doc: The word `not` before a test.
    79: tell
    90:
      id: if_statement
      doc: An `if` statement.
    101: get
    102: me
    103: it
    104: script_object
    105: handler
    106: property
    107: block
    108: line
    110: part_of_container
    114: set
    115: copy
    119: using_terms_from
    120: use
