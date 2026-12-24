"""Add the check mark and block drawing characters to an 8x16 PSF1 font."""

import gzip
import struct
import sys
from pathlib import Path


def decode(data):
    # PSF1, 512 glyphs, Unicode aliases, no multi-codepoint sequences.
    if data[:4] != b"\x36\x04\x03\x10":
        raise ValueError("Expected a 512-glyph Unicode PSF1 font at 8x16")
    glyphs = [data[i:i + 16] for i in range(4, 4 + 512 * 16, 16)]
    codes = iter(struct.iter_unpack("<H", data[4 + 512 * 16:]))
    aliases = []
    for _ in glyphs:
        row = []
        while (value := next(codes)[0]) != 0xFFFF:
            row.append(value)
        aliases.append(row)
    if next(codes, None) is not None:
        raise ValueError("Unexpected trailing font data")
    return glyphs, aliases


def mapping(glyphs, aliases):
    return {code: bitmap for bitmap, row in zip(glyphs, aliases) for code in row}


def extend(data):
    glyphs, aliases = decode(data)
    original = mapping(glyphs, aliases)
    extra = {
        ord("▀"): b"\xff" * 8 + b"\x00" * 8,
        ord("▄"): b"\x00" * 8 + b"\xff" * 8,
        ord("✓"): bytes.fromhex("00 00 00 00 01 03 06 8c d8 70 20 00 00 00 00 00"),
    }
    # The kernel limit is 512 slots. Reuse only upper-bank duplicates,
    # leaving the first 256 glyphs and every existing Unicode mapping intact.
    free = (i for i in range(511, 255, -1) if glyphs[i] in glyphs[:i])
    for code, bitmap in extra.items():
        if code in original:
            continue
        i = next(free, None)
        if i is None:
            raise ValueError("No duplicate slots left in the console font")
        aliases[glyphs.index(glyphs[i])].extend(aliases[i])
        aliases[i] = [code]
        glyphs[i] = bitmap

    table = b"".join(struct.pack("<H", code) for row in aliases for code in [*row, 0xFFFF])
    result = data[:4] + b"".join(glyphs) + table
    if mapping(*decode(result)) != {**extra, **original}:
        raise ValueError("Console font mapping changed during conversion")
    return result


if __name__ == "__main__":
    with gzip.open(sys.argv[1], "rb") as source:
        Path(sys.argv[2]).write_bytes(extend(source.read()))
