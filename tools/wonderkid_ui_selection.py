"""Scope selected-label white to the native Kick Off button's AFP timeline.

The native uirText component owns localized text and its normal/selected palette.
Two existing background color records are repurposed for the itemName label:
cursorOver adds white RGB, cursorOut resets that additive transform to zero.
This changes eight scalar bytes and slightly changes the background transition;
the remaining native records still hide the idle background and show selection.
No tags are inserted. AFP/BSI lengths, offsets, frames and bytecode remain exact.
No executable, gameplay, camera, text contents, coordinates or callbacks change.

The former append-and-relocate implementation is intentionally removed: both
its expanded and compact BSI variants blocked native Kick Off readiness. Only
the zero-insertion variant was verified in the native FL27 menu.

The format readers below are explicitly adapted from DragonMinded/bemaniutils
revision 1e66fcd780afb3088ce8e78c88615a143db492ee (Unlicense),
bemani/format/afp/swf.py and container.py. See the current adoption mapping in
docs/reader-converter-provenance.md and licenses/bemaniutils-Unlicense.txt.
The earlier consulted revision remains historically unknown; this current
rebase does not claim otherwise. FL27 uses AP2 version11; only its verified
sprite and place-object layout is handled here.
"""
from __future__ import annotations

import hashlib
import json
from pathlib import Path
import struct

from wonderkid_ui_codec import load_menu, require, wrap_wesys

SIZES = {1: 8, 2: 4, 4: 0, 8: 8, 16: 4, 32: 0, 64: 8, 128: 4,
         256: 8, 512: 4, 1024: 4, 2048: 8, 4096: 4, 8192: 8,
         16384: 4, 32768: 4, 65536: 4, 131072: 4, 262144: 0}


def swap_ranges(info, length):
    """Port SWF.__descramble's instruction walk, returning spans for reuse.

    Retaining spans lets the original native BSI encode the patched AFP again.
    Odd tables, out-of-bounds spans and nonzero terminator tails are rejected.
    """
    require(len(info) % 2 == 0, 'Invalid BSI table length')
    swap_len = {1: 2, 2: 4, 3: 8}
    ranges = []
    data_offset = 0
    for i in range(0, len(info), 2):
        swapword = struct.unpack_from('<H', info, i)[0]
        if swapword == 0:
            require(not any(info[i:]), 'Unexpected data after BSI terminator')
            return ranges
        offset = (swapword & 0x7F) * 2
        swap_type = (swapword >> 13) & 0x7
        loops = (swapword >> 7) & 0x3F
        data_offset += offset
        if swap_type == 0:
            data_offset += 256 * loops
            require(data_offset <= length, 'BSI jump outside AFP')
            continue
        require(swap_type in swap_len, 'Unknown BSI swap type')
        for _ in range(loops + 1):
            size = swap_len[swap_type]
            require(data_offset + size <= length, 'BSI field outside AFP')
            ranges.append((data_offset, size))
            data_offset += size
    return ranges


def byte_swap(data, ranges):
    result = bytearray(data)
    for at, length in ranges:
        result[at:at + length] = result[at:at + length][::-1]
    return bytes(result)


def encode_bsi(ranges):
    """Encode exact field ranges with native runs of up to 64 equal-width swaps."""
    output = bytearray()
    cursor = 0
    ordered = sorted(ranges)
    index = 0
    while index < len(ordered):
        start, size = ordered[index]
        gap = start - cursor
        require(gap >= 0 and not gap % 2 and size in (2, 4, 8), 'Invalid BSI field sequence')
        while gap > 254:
            loops = min(63, gap // 256)
            require(loops > 0, 'Unencodable BSI gap')
            remainder = min(127, (gap - loops * 256) // 2)
            jump = loops * 256 + remainder * 2
            output.extend(struct.pack('<H', (loops << 7) | remainder))
            cursor += jump
            gap -= jump
        count = 1
        while (count < 64 and index + count < len(ordered)
               and ordered[index + count] == (start + count * size, size)):
            count += 1
        output.extend(struct.pack('<H', ({2: 1, 4: 2, 8: 3}[size] << 13)
                                  | ((count - 1) << 7) | (gap // 2)))
        cursor = start + count * size
        index += count
    output.extend(b'\0\0')
    return bytes(output)


def afp_parts(menu):
    position = 24
    descriptors = {}
    for bit, size in SIZES.items():
        if menu.features & bit:
            descriptors[bit] = position
            position += size
    count, table = struct.unpack_from('>II', menu.txp, descriptors[2048])
    bsi_table = struct.unpack_from('>I', menu.txp, descriptors[131072])[0]
    require(count == 1, 'Expected one matchMenu AFP')
    menu.check_span(table, 12)
    menu.check_span(bsi_table, 12)
    name, length, offset = struct.unpack_from('>III', menu.txp, table)
    zero, info_length, info_offset = struct.unpack_from('>III', menu.txp, bsi_table)
    require(zero == 0 and menu.read_string(name) == 'matchMenu', 'Unexpected AFP member')
    menu.check_span(offset, length)
    menu.check_span(info_offset, info_length)
    ranges = swap_ranges(menu.txp[info_offset:info_offset + info_length], length)
    data = byte_swap(menu.txp[offset:offset + length], ranges)
    require(data[:4] == bytes.fromhex('0bb2d0c1') and struct.unpack_from('<I', data, 4)[0] == len(data),
            'Unexpected AP2 version or length')
    return dict(table=table, bsi_table=bsi_table, offset=offset, data=data, ranges=ranges)


def strings(data):
    """Port SWF.__descramble_stringtable; expose empty strings as before."""
    offset, length = struct.unpack_from('<II', data, 48)
    require(offset + length == len(data), 'Expected final AFP string table')
    require(0 <= offset <= len(data), 'Invalid AFP string table offset')
    values = {}
    current, location, addition = bytearray(), 0, 128
    for index in range(length):
        byte = (data[offset + index] - addition) & 0xFF
        addition += 1
        if byte == 0:
            values[location] = bytes(current).decode('utf-8')
            current.clear()
            location = index + 1
        else:
            current.append(byte)
    require(not current, 'Unterminated AFP string')
    return values


def timeline(data, base):
    """Port SWF.__parse_tags' table walk without instantiating action tags."""
    flags, label_count, frame_count, tag_count, label_rel, frame_rel, tag_rel = struct.unpack_from('<HH5I', data, base)
    require(frame_count < 10000 and tag_count < 10000, 'Invalid AFP timeline count')
    name_reference_offset = base + label_rel
    frame_offset = base + frame_rel
    tags_offset = base + tag_rel
    require(all(0 <= start <= len(data) and 0 <= size <= len(data) - start for start, size in [
        (name_reference_offset, 4 * label_count), (frame_offset, 4 * frame_count), (tags_offset, 0)]),
        'AFP timeline table outside payload')
    frames = []
    for _ in range(frame_count):
        frames.append(struct.unpack_from('<I', data, frame_offset)[0])
        frame_offset += 4
    tags = []
    for _ in range(tag_count):
        header = struct.unpack_from('<I', data, tags_offset)[0]
        kind, size = (header >> 22) & 0x3FF, header & 0x3FFFFF
        require(size <= 0x200000, 'Invalid AFP tag size')
        end = tags_offset + 4 + ((size + 3) & ~3)
        require(end <= len(data), 'AFP tag outside payload')
        tags.append(dict(start=tags_offset, payload=tags_offset + 4, size=size, kind=kind, end=end))
        tags_offset = end
    labels = []
    for _ in range(label_count):
        labels.append(struct.unpack_from('<HH', data, name_reference_offset))
        name_reference_offset += 4
    return dict(base=base, labels=labels, frames=frames, tags=tags, frame_base=base + frame_rel)


def button_timeline(data):
    names = strings(data)
    require(names[4] == 'matchMenu', 'Unexpected AFP name')
    main = timeline(data, struct.unpack_from('<I', data, 36)[0])
    found = []
    for tag in main['tags']:
        if tag['kind'] != 0x79:
            continue
        flags, sprite_id = struct.unpack_from('<HH', data, tag['payload'])
        if sprite_id != 22:
            continue
        require(flags == 1 and struct.unpack_from('<I', data, tag['payload'] + 4)[0] == 8,
                'Unexpected c_button sprite format')
        sub = timeline(data, tag['payload'] + 8)
        labels = {names[string]: frame for frame, string in sub['labels']}
        require(labels.get('cursorOut') == 1 and labels.get('cursorOver') == 3
                and labels.get('cursorDown') == 94 and labels.get('cursorUp') == 96,
                'Unexpected c_button state labels')
        item = [t for t in sub['tags'] if t['kind'] == 0x7f
                and struct.unpack_from('<I', data, t['payload'])[0] == 0x526]
        require(len(item) == 1, 'Expected one localized itemName component')
        values = struct.unpack_from('<I4H', data, item[0]['payload'])
        require(values == (0x526, 3, 98, 8, 1388) and names[1388] == 'itemName',
                'Unexpected itemName object, depth or name')
        found.append((tag, sub, labels))
    require(len(found) == 1, 'Expected one c_button sprite')
    return found[0]


def patch_selected_label(blob, *, wrapped=None):
    """Return (native bytes, audit), changing eight existing AFP scalar bytes.

    Safe before or after texture replacement; rejects an already patched or
    unreviewed AFP. Original BSI bytes are used directly, never regenerated.
    """
    menu = load_menu(blob)
    parts = afp_parts(menu)
    data, ranges = parts['data'], parts['ranges']
    sprite, sub, labels = button_timeline(data)
    require(len(sub['tags']) == 48, 'Selection patch already applied or unknown source')
    require(sub['tags'][-1]['end'] == sprite['end'], 'Unexpected trailing sprite data')
    changed = bytearray(data)
    edits = []
    for label, count, expected, replacement in [
        ('cursorOut', 1, (0x2009, 2, 98, 0xffffff05), (0x4009, 3, 98, 0x00000000)),
        ('cursorOver', 2, (0x2009, 1, 98, 0xffffff00), (0x4009, 3, 98, 0xffffff00)),
    ]:
        frame = labels[label]
        frame_info = sub['frames'][frame]
        require(frame_info >> 20 == count, 'Unexpected selected-state frame tag count')
        tag = sub['tags'][frame_info & 0xfffff]
        require(tag['kind'] == 0x7f and tag['size'] == 12, 'Unexpected native color record')
        values = struct.unpack_from('<IHHI', data, tag['payload'])
        require(values == expected, 'Selection patch already applied or native color record changed')
        struct.pack_into('<IHHI', changed, tag['payload'], *replacement)
        edits.append(dict(state=label, frame=frame, payloadOffset=tag['payload'],
                          before=list(expected), after=list(replacement)))
    original_hash = hashlib.sha256(data).hexdigest()
    require(original_hash == 'a4e4585608118bcb3a3bd85e6ac00e98fc494ef6eab9ee45f4fdd19328331acf',
            'Unreviewed matchMenu AFP; only the native-tested FL27 source is supported')
    modified = bytes(changed)
    changed_offsets = [i for i, (before, after) in enumerate(zip(data, modified)) if before != after]
    require(len(modified) == len(data)
            and changed_offsets == [17981, 17984, 17988, 17989, 17990, 17991, 18013, 18016],
            'Unexpected changes outside the eight validated AFP scalar bytes')
    encoded = byte_swap(modified, ranges)
    new_sprite, new_sub, new_labels = button_timeline(modified)
    require((new_sprite, new_sub, new_labels) == (sprite, sub, labels),
            'Native tag/frame sizes, offsets or labels changed')
    raw = bytearray(menu.raw)
    offset = menu.txp_offset + parts['offset']
    raw[offset:offset + len(encoded)] = encoded
    native_offsets = [i for i, (before, after) in enumerate(zip(menu.raw, raw)) if before != after]
    require(len(raw) == len(menu.raw) and len(native_offsets) == 8
            and all(offset <= i < offset + len(encoded) for i in native_offsets),
            'Native container changed beyond the eight AFP scalar bytes')
    use_wrapper = menu.wrapped if wrapped is None else wrapped
    result = wrap_wesys(bytes(raw), blob[:8] if menu.wrapped else b'\0\1\1WESYS') if use_wrapper else bytes(raw)
    reparsed = load_menu(result)
    require(afp_parts(reparsed)['data'] == modified and reparsed.regions == menu.regions, 'Native AFP roundtrip failed')
    report = dict(member='common/menu/general/matchMenu.bin', sprite=22, object=98, depth=3,
                  method='reuse-two-native-color-records-without-insertion',
                  nativeText='itemName / uirText', states={'cursorOver': 'add RGB white', 'cursorOut': 'reset add RGB zero'},
                  addedTags=0, addedAfpBytes=0, repurposedBackgroundColorRecords=2,
                  backgroundTransitionChanged=True, remainingBackgroundVisibilityRecordsPreserved=True,
                  changedNativeBytes=8, changedNativeOffsets=native_offsets, edits=edits,
                  originalBsiBytesPreserved=True, allFrameTagCountsSizesAndOffsetsPreserved=True,
                  existingAfpBytecodePreserved=True, existingObjectPlacementsPreserved=True,
                  playerModelSpritesPreserved=True,
                  localizedTextPreserved=True, regionsPreserved=True, cameraUnchanged=True,
                  nativeRoundtripExact=True, originalAfpSha256=original_hash,
                  patchedAfpSha256=hashlib.sha256(modified).hexdigest())
    return result, report


if __name__ == '__main__':
    from wonderkid_ui_common import original_assets
    root = Path(__file__).resolve().parents[1]
    source = original_assets(['common/menu/general/matchMenu.bin'])['common/menu/general/matchMenu.bin']
    output, audit = patch_selected_label(source, wrapped=False)
    directory = root / '.local/wonderkid-ui/selection/common/menu/general'
    directory.mkdir(parents=True, exist_ok=True)
    (directory / 'matchMenu.bin').write_bytes(output)
    (root / '.local/wonderkid-ui/selection-audit.json').write_text(json.dumps(audit, indent=2), encoding='utf-8')
    print(json.dumps(audit, indent=2))
