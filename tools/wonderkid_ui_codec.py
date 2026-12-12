"""Conservative FL27 menu texture reader/writer.

The menu file is a one-entry little-endian archive containing big-endian TXP2.
Changed texture payloads are appended; existing AFP, GE2D geometry, region maps,
strings, original texture payloads and their offsets are retained byte-for-byte.
Only the changed texture descriptors and the two container lengths are patched.
No game installation writes are performed by this module.

The TXP2/PMAN, legacy LZSS and TDXT readers below are explicitly adapted from
DragonMinded/bemaniutils revision 1e66fcd780afb3088ce8e78c88615a143db492ee
(Unlicense), bemani/format/afp/container.py and bemani/format/tdxt.py.
The current adoption and per-function changes are recorded in
docs/reader-converter-provenance.md; the complete license is distributed in
licenses/bemaniutils-Unlicense.txt. This attribution does not claim that this
was the unidentified revision consulted during the earlier implementation.

The LZSS encoder emits valid literal groups. WESYS zlib compresses the resulting
file. Changed images are stored losslessly in the game's existing ARGB format;
this avoids recompressing protected icons through a lossy DXT encoder.
"""
from __future__ import annotations

from dataclasses import dataclass
from functools import cached_property
from pathlib import Path
import argparse
import json
import struct
import zlib

from PIL import Image

MAX_BYTES = 256 * 1024 * 1024
WESYS_PREFIX = b'\x00\x01\x01WESYS'


def require(condition, message):
    if not condition:
        raise ValueError(message)


def texture_name_crc(value: bytes) -> int:
    """Port TXP2File.crc32's six-bit ASCII-name checksum for PMAN entries."""
    result = 0
    for byte in value:
        for bit in range(6):
            result = ((0x4c11db7 if result & 0x80000000 else 0)
                      ^ (((result << 1) | ((byte >> bit) & 1)) & 0xffffffff))
    return result


def unwrap_wesys(blob: bytes) -> bytes:
    """Return unwrapped bytes; reject malformed or oversized WESYS envelopes."""
    require(0 < len(blob) <= MAX_BYTES, 'Menu file size is invalid')
    if blob[3:8] != b'WESYS':
        return blob
    require(len(blob) > 16, 'Truncated WESYS envelope')
    packed, inflated = struct.unpack_from('<II', blob, 8)
    require(packed == len(blob) - 16 and 0 < inflated <= MAX_BYTES,
            'Invalid WESYS lengths')
    decoder = zlib.decompressobj()
    raw = decoder.decompress(blob[16:], inflated + 1)
    require(len(raw) == inflated and decoder.eof and not decoder.unused_data,
            'WESYS data does not match its envelope')
    return raw


def wrap_wesys(raw: bytes, prefix: bytes = WESYS_PREFIX) -> bytes:
    """Encode a raw menu in a WESYS envelope, preserving a supplied 8-byte prefix."""
    require(0 < len(raw) <= MAX_BYTES, 'Menu file size is invalid')
    require(len(prefix) == 8 and prefix[3:] == b'WESYS', 'Invalid WESYS prefix')
    packed = zlib.compress(raw, 9)
    return prefix + struct.pack('<II', len(packed), len(raw)) + packed


def lzss_decode(data: bytes, expected: int) -> bytes:
    """Port TXP2File.decompress_legacy, with strict bounds and literal fast path.

    Upstream's incomplete-stream return and four-byte size rounding are not
    used: the validated FL27 descriptor supplies the exact output byte count.
    """
    require(0 < expected <= MAX_BYTES, 'Invalid LZSS output size')
    window = bytearray(4096)
    comp_i, window_i = 0, 4078
    decomp = bytearray()
    while comp_i < len(data) and len(decomp) < expected:
        control = data[comp_i]
        comp_i += 1
        # Wonderkid's literal-only encoder permits this equivalent fast path.
        if control == 255:
            count = min(8, expected - len(decomp))
            require(comp_i + count <= len(data), 'Truncated LZSS literal group')
            literals = data[comp_i:comp_i + count]
            decomp.extend(literals)
            for value in literals:
                window[window_i] = value
                window_i = (window_i + 1) & 0xFFF
            comp_i += count
            continue
        i = 0
        while i < 8 and len(decomp) < expected:
            if control & 0x01:
                require(comp_i < len(data), 'Truncated LZSS literal')
                decomp.append(data[comp_i])
                window[window_i] = data[comp_i]
                window_i = (window_i + 1) & 0xFFF
                comp_i += 1
            else:
                require(comp_i + 2 <= len(data), 'Truncated LZSS reference')
                slide_off = (((data[comp_i + 1] & 0xF0) << 4) | data[comp_i]) & 0xFFF
                slide_len = min((data[comp_i + 1] & 0x0F) + 3, expected - len(decomp))
                comp_i += 2
                while slide_len > 0:
                    decomp.append(window[slide_off])
                    window[window_i] = window[slide_off]
                    window_i = (window_i + 1) & 0xFFF
                    slide_off = (slide_off + 1) & 0xFFF
                    slide_len -= 1
            control >>= 1
            i += 1
    require(len(decomp) == expected, 'LZSS output length mismatch')
    require(comp_i == len(data), 'Trailing LZSS payload')
    return bytes(decomp)


def lzss_encode_literals(raw: bytes) -> bytes:
    """A complete conservative encoder; zlib subsequently handles compression."""
    require(0 < len(raw) <= MAX_BYTES, 'Invalid LZSS input size')
    # Slice interleaving is substantially faster than a Python byte loop.
    groups = (len(raw) + 7) // 8
    out = bytearray(len(raw) + groups)
    for i in range(8):
        out[i + 1::9] = raw[i::8]
    out[0::9] = b'\xff' * groups
    return bytes(out)


def decode_tdxt(raw: bytes) -> Image.Image:
    """Port TDXT.fromBytes/_rawToImg for the supported FL27 texture formats.

    DXT block decoding uses Pillow's licensed BCN decoder, not bemani's DXT
    implementation. Its big-endian pair swap follows the pinned TDXT reader.
    """
    require(len(raw) >= 64 and raw[:4] in (b'TXDT', b'TDXT'), 'Invalid TDXT header')
    endian = '>' if raw[:4] == b'TXDT' else '<'
    magic, header_flags1, header_flags2, size, width, height, flags, zero1, zero2 = struct.unpack_from(
        endian + '4sIIIHHIII', raw)
    require(size in (len(raw), len(raw) - 64), 'Invalid TDXT length')
    require((zero1 | zero2) == 0 and raw[32:44] == bytes(12) and raw[48:64] == bytes(16),
            'Unexpected reserved TDXT header data')
    require(0 < width <= 8192 and 0 < height <= 8192, 'Invalid texture dimensions')
    kind = flags & 255
    pixels = raw[64:]
    if kind == 0x15:
        require(len(pixels) == width * height * 4, 'Invalid ARGB pixel length')
        return Image.frombytes('RGBA', (width, height), pixels, 'raw', 'ARGB')
    if kind in (0x16, 0x1a):
        require(len(pixels) == ((width + 3) // 4) * ((height + 3) // 4) * (8 if kind == 0x16 else 16),
                'Unsupported DXT pixel or mipmap layout')
        if endian == '>':
            swapped = bytearray(len(pixels))
            swapped[0::2], swapped[1::2] = pixels[1::2], pixels[0::2]
            pixels = bytes(swapped)
        return Image.frombytes('RGBA', (width, height), pixels, 'bcn',
                               (1, 'DXT1') if kind == 0x16 else (3, 'DXT5'))
    if kind == 0x01:
        return Image.frombytes('L', (width, height), pixels).convert('RGBA')
    if kind == 0x0e:
        return Image.frombytes('RGB', (width, height), pixels).convert('RGBA')
    if kind in (0x10, 0x20):
        return Image.frombytes('RGBA', (width, height), pixels, 'raw', 'BGRA')
    raise ValueError(f'Unsupported pixel format: {kind:#x}')


def encode_tdxt_argb(template: bytes, image: Image.Image) -> bytes:
    original = decode_tdxt(template)
    require(image.size == original.size, 'Replacement dimensions must remain unchanged')
    endian = '>' if template[:4] == b'TXDT' else '<'
    header = bytearray(template[:64])
    flags = struct.unpack_from(endian + 'I', header, 20)[0]
    rgba = image.convert('RGBA').tobytes()
    argb = bytearray(len(rgba))
    argb[0::4], argb[1::4], argb[2::4], argb[3::4] = rgba[3::4], rgba[0::4], rgba[1::4], rgba[2::4]
    pixels = bytes(argb)
    struct.pack_into(endian + 'I', header, 12, len(pixels) + 64)
    struct.pack_into(endian + 'I', header, 20, (flags & 0xffffff00) | 0x15)
    return bytes(header) + pixels


@dataclass(frozen=True)
class Texture:
    menu: 'MenuFile'
    index: int
    name: str
    descriptor_offset: int
    offset: int
    length: int

    @cached_property
    def tdxt(self) -> bytes:
        data = self.menu.txp
        expected, packed = struct.unpack_from('>II', data, self.offset)
        require(packed == self.length - 8, 'Texture descriptor length mismatch')
        require(0 < expected <= MAX_BYTES, 'Invalid inflated texture length')
        payload = data[self.offset + 8:self.offset + self.length]
        if self.menu.features & 4:
            return lzss_decode(payload, expected)
        require(len(payload) == expected, 'Raw texture length mismatch')
        return payload

    @cached_property
    def image(self) -> Image.Image:
        return decode_tdxt(self.tdxt)

    @property
    def size(self):
        return self.image.size

    @property
    def format(self):
        return struct.unpack_from('>I', self.tdxt, 20)[0] & 255


@dataclass(frozen=True)
class Region:
    index: int
    name: str
    texture_index: int
    texture_name: str
    raw_bounds: tuple[int, int, int, int]

    @property
    def box(self):
        return tuple(value / 2 for value in self.raw_bounds)


class MenuFile:
    def __init__(self, blob: bytes):
        self.blob = blob
        self.raw = unwrap_wesys(blob)
        self.wrapped = blob[3:8] == b'WESYS'
        raw = self.raw
        require(len(raw) >= 48, 'Truncated menu archive')
        count, table, self.txp_offset, size, name_offset = struct.unpack_from('<5I', raw)
        require(count == 1 and table == 8 and name_offset == 20,
                'Only validated singleton menu archives are supported')
        data_end = self.txp_offset + size
        require(self.txp_offset >= 32 and data_end <= len(raw)
                and len(raw) - data_end < 16 and not any(raw[data_end:]),
                'Invalid menu archive data bounds')
        require(raw[self.txp_offset:self.txp_offset + 4] == b'TXP2', 'Expected big-endian TXP2')
        self.txp = raw[self.txp_offset:]
        require(len(self.txp) >= 108, 'Truncated TXP2 header')
        header_size, self.features = struct.unpack_from('>II', self.txp, 16)
        require(header_size == 108 and self.features == 0x37fdf,
                'Only the validated FL27 TXP2 feature layout is supported')
        n, self.texture_table = struct.unpack_from('>II', self.txp, 24)
        self.check_span(self.texture_table, n * 12)
        require(n <= 256, 'Too many textures')
        textures = []
        for i in range(n):
            descriptor = self.texture_table + 12 * i
            name, length, offset = struct.unpack_from('>III', self.txp, descriptor)
            self.check_span(offset, length)
            require(length >= 8, 'Invalid texture length')
            textures.append(Texture(self, i, self.read_string(name), descriptor, offset, length))
        self.textures = tuple(textures)

    def check_span(self, start, length):
        require(0 <= start <= len(self.txp) and 0 <= length <= len(self.txp) - start,
                'TXP2 reference is out of bounds')

    def read_string(self, offset):
        self.check_span(offset, 1)
        end = self.txp.find(b'\0', offset, min(offset + 1024, len(self.txp)))
        require(end >= offset, 'Invalid TXP2 string')
        return self.txp[offset:end].decode('ascii')

    def pman_names(self, offset):
        """Port TXP2File.descramble_pman; return names in native entry order.

        This bounded read-only subset omits upstream write-order metadata and
        optional obfuscation/CRC handling; the FL27 names are clear ASCII.
        """
        self.check_span(offset, 28)
        magic, expect_zero, flags1, flags2, numentries, flags3, data_offset = struct.unpack_from(
            '>4sIIIIII', self.txp, offset)
        require(magic == b'NAMP' and expect_zero == 0 and numentries <= 65536, 'Invalid PMAN')
        self.check_span(data_offset, numentries * 12)
        names = [None] * numentries
        for i in range(numentries):
            file_offset = data_offset + i * 12
            name_crc, entry_no, nameoffset = struct.unpack_from('>III', self.txp, file_offset)
            require(nameoffset != 0 and entry_no < numentries and names[entry_no] is None,
                    'Invalid PMAN ordering')
            names[entry_no] = self.read_string(nameoffset)
        require(all(name is not None for name in names), 'Incomplete PMAN mapping')
        return names

    @cached_property
    def regions(self):
        texturemap = self.pman_names(struct.unpack_from('>I', self.txp, 32)[0])
        count, offset, names_offset = struct.unpack_from('>III', self.txp, 36)
        names = self.pman_names(names_offset)
        require(len(names) == count, 'Region map count mismatch')
        self.check_span(offset, count * 10)
        by_name = {texture.name: texture.index for texture in self.textures}
        result = []
        for i in range(count):
            t, left, top, right, bottom = struct.unpack_from('>5H', self.txp, offset + i * 10)
            require(t < len(texturemap) and texturemap[t] in by_name, 'Unknown region texture')
            require(left <= right and top <= bottom, 'Invalid region bounds')
            name = texturemap[t]
            result.append(Region(i, names[i], by_name[name], name, (left, top, right, bottom)))
        return tuple(result)


def load_menu(blob: bytes) -> MenuFile:
    return MenuFile(blob)


def replace_textures(blob: bytes, replacements: dict[int, Image.Image], *, wrapped=None) -> bytes:
    """Replace images without relocating or rewriting any original geometry.

    `wrapped=None` preserves the source envelope. `wrapped=True` always produces
    WESYS for an extracted unwrapped menu. Empty replacements return the source
    bytes exactly unless an envelope change was explicitly requested.
    """
    menu = load_menu(blob)
    use_wrapper = menu.wrapped if wrapped is None else bool(wrapped)
    require(all(isinstance(i, int) and 0 <= i < len(menu.textures) for i in replacements),
            'Unknown replacement texture index')
    if not replacements:
        if use_wrapper == menu.wrapped:
            return blob
        return wrap_wesys(menu.raw, blob[:8] if menu.wrapped else WESYS_PREFIX) if use_wrapper else menu.raw
    raw = bytearray(menu.raw)
    for index in sorted(replacements):
        texture = menu.textures[index]
        tdxt = encode_tdxt_argb(texture.tdxt, replacements[index])
        encoded = lzss_encode_literals(tdxt)
        payload = struct.pack('>II', len(tdxt), len(encoded)) + encoded
        # Align relative to the TXP2 start, as all internal offsets are relative.
        while (len(raw) - menu.txp_offset) % 16:
            raw.append(0)
        offset = len(raw) - menu.txp_offset
        raw.extend(payload)
        require(len(raw) <= MAX_BYTES, 'Patched menu exceeds size limit')
        struct.pack_into('>II', raw, menu.txp_offset + texture.descriptor_offset + 4,
                         len(payload), offset)
    struct.pack_into('<I', raw, 12, len(raw) - menu.txp_offset)
    struct.pack_into('>I', raw, menu.txp_offset + 12, len(raw) - menu.txp_offset)
    result = bytes(raw)
    # Every byte in the original prefix except bounded descriptors/lengths stays.
    allowed = {12, 13, 14, 15, *range(menu.txp_offset + 12, menu.txp_offset + 16)}
    for index in replacements:
        begin = menu.txp_offset + menu.textures[index].descriptor_offset + 4
        allowed.update(range(begin, begin + 8))
    require(all(a == b or i in allowed for i, (a, b) in enumerate(zip(menu.raw, result))),
            'Unexpected change outside the texture descriptors')
    return wrap_wesys(result, blob[:8] if menu.wrapped else WESYS_PREFIX) if use_wrapper else result


def describe(menu: MenuFile, *, include_dimensions=False):
    return {
        'wrapped': menu.wrapped,
        'txpOffset': menu.txp_offset,
        'textures': [dict(index=t.index, name=t.name, length=t.length,
                          **({'size': t.size, 'format': hex(t.format)} if include_dimensions else {}))
                     for t in menu.textures],
        'regions': [dict(index=r.index, name=r.name, textureIndex=r.texture_index,
                         textureName=r.texture_name, box=r.box) for r in menu.regions],
    }


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('--dimensions', action='store_true')
    args = parser.parse_args()
    print(json.dumps(describe(load_menu(args.source.read_bytes()), include_dimensions=args.dimensions), indent=2))
