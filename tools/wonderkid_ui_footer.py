"""Expose the existing first native footer rectangle as an opaque ink backing.

No child is moved or added. The first `size` child stays at depth 1, before the
seven native button children. AP2's existing visibility-property value is set
true; the native FL27 decoder at 0x10c5c9 passes bit 0x400000 to 0x31b10 when
bit 0x200000 is present. The setter clears the runtime hidden bit 0x20000;
the drawing paths at 0x3c29a and 0x2e835 skip objects with that bit set.
Native visual acceptance remains external to this deterministic byte patch.
"""
from __future__ import annotations

import hashlib
import struct

from wonderkid_ui_codec import load_menu, require, wrap_wesys
from wonderkid_ui_common import shape_records
from wonderkid_ui_selection import SIZES, byte_swap, swap_ranges, strings

ORIGINAL_AFP = 'd3afde8567c9ab2bfa615db55822e11a33c86a6f88a67220fd6bfe065b2fe98b'
TAG = 3684
ORIGINAL = (0x200526, 1, 1, 4, 1076, 17510, 512, 480, -60)
PATCHED = (0x600526, *ORIGINAL[1:])
ORIGINAL_COLOR, INK = 0x7f7f7f00, 0x15181bff
FOOTER_BOUNDS = dict(x=105, y=980, width=17510 / 1024 * 100, height=50)


def footer_part(menu):
    position = 24
    for bit, size in SIZES.items():
        if menu.features & bit:
            if bit == 2048:
                count, table = struct.unpack_from('>II', menu.txp, position)
            if bit == 131072:
                bsi_table = struct.unpack_from('>I', menu.txp, position)[0]
            position += size
    require(count == 12, 'Expected twelve composite AFP members')
    found = []
    for index in range(count):
        name, length, offset = struct.unpack_from('>III', menu.txp, table + 12 * index)
        if menu.read_string(name) != 'cmnFooter':
            continue
        zero, info_length, info_offset = struct.unpack_from('>III', menu.txp, bsi_table + 12 * index)
        require(zero == 0, 'Unexpected footer BSI descriptor')
        menu.check_span(offset, length)
        menu.check_span(info_offset, info_length)
        info = menu.txp[info_offset:info_offset + info_length]
        ranges = swap_ranges(info, length)
        data = byte_swap(menu.txp[offset:offset + length], ranges)
        found.append(dict(data=data, offset=menu.txp_offset + offset, bsi=info, ranges=ranges))
    require(len(found) == 1, 'Expected exactly one native footer')
    return found[0]


def patch_footer_background(blob, *, restore=False, wrapped=True):
    """Return (BIN, audit), changing only five bytes; repeat/restore are exact."""
    menu = load_menu(blob)
    part = footer_part(menu)
    data = part['data']
    record = struct.unpack_from('<IHHHH4i', data, TAG)
    require(record in (ORIGINAL, PATCHED), 'Unreviewed footer background placement')
    active = record == PATCHED
    normalized = bytearray(data)
    struct.pack_into('<I', normalized, TAG, ORIGINAL[0])
    require(hashlib.sha256(normalized).hexdigest() == ORIGINAL_AFP,
            'Unreviewed footer structure, glyph, fade, placement or frame')
    names = strings(data)
    require(names[1076] == 'size' and struct.unpack_from('<IHHHH2i', data, 3884)
            == (0x426, 1, 53, 6, 180, 1620, 19660), 'Footer parent geometry changed')
    require(names[180] == 'footer', 'Native footer name changed')
    # These exact original placements prove the backing precedes every button.
    require(struct.unpack_from('<IHHHH2i', data, 3716) == (0x426, 3, 1, 5, 1084, 480, 20),
            'First native footer button changed')
    require(names[1084] == 'button_0', 'First footer button binding changed')
    shapes = [s for s in shape_records(menu.raw) if s['name'] == 'cmnFooter_shape3']
    require(len(shapes) == 1, 'Expected one footer background shape')
    shape = shapes[0]
    require((shape['render'], shape['mode'], shape['flags']) == (0, 4, 9)
            and shape['color'] == (INK if active else ORIGINAL_COLOR), 'Unreviewed footer fill or mixed state')
    edited = bytearray(data)
    struct.pack_into('<I', edited, TAG, ORIGINAL[0] if restore else PATCHED[0])
    raw = bytearray(menu.raw)
    start = part['offset']
    raw[start:start + len(edited)] = byte_swap(edited, part['ranges'])
    struct.pack_into('>I', raw, shape['color_offset'], ORIGINAL_COLOR if restore else INK)
    changed = [i for i, (a, b) in enumerate(zip(menu.raw, raw)) if a != b]
    allowed = {*range(start + TAG, start + TAG + 4), *range(shape['color_offset'], shape['color_offset'] + 4)}
    require(len(raw) == len(menu.raw) and set(changed) <= allowed
            and len(changed) == (0 if active == (not restore) else 5), 'Unreviewed footer byte delta')
    use_wrapper = menu.wrapped if wrapped is None else wrapped
    result = (blob if not changed and bool(use_wrapper) == menu.wrapped else
              wrap_wesys(bytes(raw), blob[:8] if menu.wrapped else b'\0\1\1WESYS')
              if use_wrapper else bytes(raw))
    checked = load_menu(result)
    after = footer_part(checked)
    require(checked.raw == bytes(raw) and checked.regions == menu.regions, 'Footer roundtrip/UV mismatch')
    require(after['bsi'] == part['bsi'] and after['ranges'] == part['ranges']
            and after['data'] == bytes(edited), 'Footer AFP/BSI mismatch')
    require(len(checked.textures) == len(menu.textures) and all(
        a.tdxt == b.tdxt for a, b in zip(menu.textures, checked.textures)), 'Native texture payload changed')
    return result, dict(operation='restore' if restore else 'native-footer-ink-backing',
                        nativeBytesChanged=len(changed), nativeChangedOffsets=changed,
                        addedAfpBytes=0, addedTags=0, allDepthOrderNamesGeometryExact=True,
                        originalBsiBytesExact=True, texturePayloadsExact=True,
                        footerBounds=FOOTER_BOUNDS, canvas=dict(width=1920, height=1080),
                        nativeButtonDepths=[3, 7, 11, 15, 19, 23, 27], backgroundDepth=1,
                        nativeIconTextFadesExact=True, allOtherMembersExact=True,
                        runtimeVerified=False,
                        sourceRawSha256=hashlib.sha256(menu.raw).hexdigest(),
                        resultRawSha256=hashlib.sha256(checked.raw).hexdigest())
