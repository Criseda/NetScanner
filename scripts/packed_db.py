"""
packed_db.py - The file layout of the lookup tables NetScanner embeds
(oui.bin, ports.bin), shared by generate_oui.py and generate_ports.py.
src/core/packed_db.zig reads it.

Layout (little-endian):
- Header (24 bytes):
    magic: [4]u8
    version: u32
    entry_count: u32
    table_offset: u32
    strings_offset: u32
    strings_len: u32
- Table: entry_count fixed-size records, sorted by key; each
  generator defines its own record.
- Strings: strings_len bytes the records point into.
"""

import struct

HEADER_FORMAT = "<4sIIIII"
HEADER_SIZE = struct.calcsize(HEADER_FORMAT)


def pack(magic: bytes, version: int, entry_count: int, table: bytes, strings: bytes) -> bytes:
    """The whole file: header, then the records, then the string pool."""
    header = struct.pack(
        HEADER_FORMAT,
        magic,
        version,
        entry_count,
        HEADER_SIZE,
        HEADER_SIZE + len(table),
        len(strings),
    )
    return header + bytes(table) + bytes(strings)


def unpack_header(data: bytes, magic: bytes, version: int):
    """(entry_count, table_offset, strings_offset, strings_len), or None if
    `data` is not a table with this magic and version."""
    if len(data) < HEADER_SIZE:
        return None
    found_magic, found_version, *rest = struct.unpack_from(HEADER_FORMAT, data)
    if found_magic != magic or found_version != version:
        return None
    return tuple(rest)
