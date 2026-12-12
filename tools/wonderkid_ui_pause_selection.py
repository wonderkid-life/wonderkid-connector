"""Bounded FL27 pause/half-time label and content-position experiments.

Reuse existing scalar fields only. AFP/BSI records, lengths, frame tables, icon
color records, score header, footer placement and camera remain unchanged.
The selected-label patch leaves the idle plate beneath the opaque selected
plate. Native selected-to-idle navigation must verify the original rewind reset.
"""
from __future__ import annotations

import hashlib
import struct

from wonderkid_ui_codec import load_menu, require, wrap_wesys
from wonderkid_ui_selection import SIZES, byte_swap, swap_ranges, strings, timeline

NATIVE = {
    'pauseMenu_attackingArea': '1ad39878996663a59402cd2bcdaaf09ef5cd8ab76fcba091a6c8aa69af9d4910',
    'pauseMenu_ballWinning': '295d64642a3a8a2ab944201c8af3ab3bb2f018938f31216a18289fe1b1af85f6',
    'pauseMenu_playerStats': '5871ed89e6e3a571087d9b3700d934c29961b7f758930e92ce7dfccc32f54df4',
    'pauseMenu_rollControll': '4d01cc9f6b6f914d05eecb2667847a85c3ddc5dc6078aade9cb8cab93a350b1c',
    'pauseMenu_teamRecord': '69930a6dba3d3e59e7cfdfb9fe7db080036a51ae4c55c8d3374d60c7cc1fcb91',
    'pauseMenu_timeline': 'e002cce345ae86c77380ef0f1a2653b98957bbf2f28aef78f086c331da8a3476',
    'pauseMenuInfo': 'd5fc564a47b6146054251ab7fffc278a7ef5787755f73f84e9d40b91a32d79f4',
    'pauseMenuSelect3': 'd0f46cfd0c7e6f96d13df5638415ae5bb96cd4bfe2bc14a0392bc501e94d1854',
    'pauseMenuSelect4': 'a92b9d51138ea1eab43b1ea4425d83a4bdcb5e0da150161d775d6e3d39e541cf',
}


def afp_members(menu):
    position = 24
    for bit, size in SIZES.items():
        if menu.features & bit:
            if bit == 2048:
                count, table = struct.unpack_from('>II', menu.txp, position)
            if bit == 131072:
                bsi_table = struct.unpack_from('>I', menu.txp, position)[0]
            position += size
    require(count == 9, 'Expected nine native pauseMenu AFP members')
    result = {}
    for index in range(count):
        name_offset, length, offset = struct.unpack_from('>III', menu.txp, table + 12 * index)
        zero, info_length, info_offset = struct.unpack_from('>III', menu.txp, bsi_table + 12 * index)
        require(zero == 0, 'Unexpected BSI descriptor')
        menu.check_span(offset, length)
        menu.check_span(info_offset, info_length)
        name = menu.read_string(name_offset)
        require(name not in result, 'Duplicate AFP member')
        info = menu.txp[info_offset:info_offset + info_length]
        ranges = swap_ranges(info, length)
        data = byte_swap(menu.txp[offset:offset + length], ranges)
        require(data[:4] == bytes.fromhex('0bb2d0c1')
                and struct.unpack_from('<I', data, 4)[0] == length, 'Unexpected AP2 data')
        result[name] = dict(data=data, offset=menu.txp_offset + offset,
                            ranges=ranges, bsi=info)
    require(set(result) == set(NATIVE), 'Unexpected pauseMenu AFP family')
    return result


def _reviewed(parts, name):
    data = parts[name]['data']
    require(hashlib.sha256(data).hexdigest() == NATIVE[name],
            f'Unreviewed or already patched native AFP: {name}')
    return data


def _apply(blob, parts, replacements, expected_changed_bytes, *, wrapped):
    menu = load_menu(blob)
    raw = bytearray(menu.raw)
    allowed = set()
    for name, data in replacements.items():
        source = parts[name]
        require(len(data) == len(source['data']), 'AFP insertion is prohibited')
        encoded = byte_swap(data, source['ranges'])
        start = source['offset']
        raw[start:start + len(encoded)] = encoded
        allowed.update(range(start, start + len(encoded)))
    deltas = [i for i, (a, b) in enumerate(zip(menu.raw, raw)) if a != b]
    require(len(raw) == len(menu.raw) and len(deltas) == expected_changed_bytes
            and set(deltas) <= allowed, 'Unexpected native byte changes')
    use_wrapper = menu.wrapped if wrapped is None else wrapped
    result = wrap_wesys(bytes(raw), blob[:8] if menu.wrapped else b'\0\1\1WESYS') if use_wrapper else bytes(raw)
    check = load_menu(result)
    checked = afp_members(check)
    require(check.regions == menu.regions, 'Native region layout changed')
    for name, source in parts.items():
        require(checked[name]['data'] == replacements.get(name, source['data']), 'AFP roundtrip changed data')
        require(checked[name]['bsi'] == source['bsi'] and checked[name]['ranges'] == source['ranges'],
                'Original BSI bytes or fields changed')
    for old, new in zip(menu.textures, check.textures):
        require(old.offset == new.offset and old.length == new.length and old.tdxt == new.tdxt,
                'Native texture changed')
    return result, dict(addedAfpBytes=0, addedTags=0, nativeBytesChanged=len(deltas),
                       nativeChangedOffsets=deltas, originalBsiBytesExact=True,
                       allAfpLengthsAndDescriptorOffsetsExact=True,
                       texturePayloadsExact=True, regionsExact=True, cameraUnchanged=True)


def patch_selected_label(blob, *, wrapped=True):
    """Return (blob, audit); two existing fields per button family, four bytes."""
    menu = load_menu(blob)
    parts = afp_members(menu)
    replacements = {}
    for name in ('pauseMenuSelect3', 'pauseMenuSelect4'):
        data = _reviewed(parts, name)
        names = strings(data)
        main = timeline(data, struct.unpack_from('<I', data, 36)[0])
        buttons = []
        for tag in main['tags']:
            if tag['kind'] == 0x79 and struct.unpack_from('<HH', data, tag['payload']) == (1, 12):
                require(struct.unpack_from('<I', data, tag['payload'] + 4)[0] == 8, 'Unexpected button timeline offset')
                buttons.append(timeline(data, tag['payload'] + 8))
        require(len(buttons) == 1, 'Expected one native c_button sprite12')
        button = buttons[0]
        labels = {names[string]: frame for frame, string in button['labels']}
        require(labels == {'cursorOut': 1, 'cursorOver': 3, 'cursorDown': 94, 'cursorUp': 96},
                'Native button state labels changed')
        require(button['frames'][1] == 5 and button['frames'][2] == 5
                and button['frames'][3] == 0x300005, 'Unexpected native state frame counts')
        tag = button['tags'][5]
        require(tag['payload'] == 11068 and tag['kind'] == 0x7f and tag['size'] == 12,
                'Unexpected selected color record')
        require(struct.unpack_from('<IHHI', data, 11068) == (0x2009, 1, 98, 0xffffff00),
                'Unexpected native selected background transform')
        changed = bytearray(data)
        struct.pack_into('<IHHI', changed, 11068, 0x4009, 3, 98, 0xffffff00)
        require([i for i, (a, b) in enumerate(zip(data, changed)) if a != b] == [11069, 11072],
                'Unexpected change outside selected flags/depth')
        require(timeline(changed, button['base']) == button, 'Native timeline structure changed')
        replacements[name] = bytes(changed)
    result, audit = _apply(blob, parts, replacements, 4, wrapped=wrapped)
    audit.update(method='reuse-native-selected-background-record', afpMembers=list(replacements),
                 selectedLabel='add RGB white on object98 depth3',
                 nativeIconColorRecordsPreserved=True, repurposedBackgroundColorRecords=2,
                 idlePlateRetainedBeneathOpaqueSelectedPlate=True,
                 idleResetUsesNativeBackwardSeek=True, selectedToIdleRuntimeVerificationRequired=True)
    return result, audit


def patch_centered_content(blob, *, wrapped=True):
    """Center all six information tabs and their shared heading, using five X scalars.

    Four tabs move to the existing centered position already used by the player
    and role-control tabs. The score/team header and footer retain their positions.
    """
    menu = load_menu(blob)
    parts = afp_members(menu)
    replacements, edits = {}, []
    # Offsets identify existing signed int32 translation-X fields (20 units/px).
    targets = [
        ('pauseMenu_attackingArea', 7972, -18526, -11340, 7764),
        ('pauseMenu_ballWinning', 6736, -18526, -11340, 6528),
        ('pauseMenu_teamRecord', 7736, -18581, -11340, 7528),
        ('pauseMenu_timeline', 14248, -18526, -11340, 14040),
        ('pauseMenuInfo', 13460, -11340, -4050, None),
    ]
    for name, offset, before, after, scale_offset in targets:
        data = _reviewed(parts, name)
        require(struct.unpack_from('<ii', data, offset) == (before, -5120 if name == 'pauseMenuInfo' else -4220),
                f'Unexpected native translation: {name}')
        require(struct.unpack_from('<I', data, offset - 12)[0] == 0x426,
                'Expected named translated object without scale')
        movie_name_offset = struct.unpack_from('<H', data, offset - 2)[0]
        require(strings(data)[movie_name_offset] == ('listHeader' if name == 'pauseMenuInfo' else 'pageGroup'),
                'Unexpected layout target object')
        if scale_offset is not None:
            require(struct.unpack_from('<ii', data, scale_offset) == (11612, 4762),
                    'Native information area bounds changed')
        changed = bytearray(data)
        struct.pack_into('<i', changed, offset, after)
        require(all(a == b or offset <= i < offset + 4 for i, (a, b) in enumerate(zip(data, changed))),
                'Unexpected change outside translation X')
        replacements[name] = bytes(changed)
        edits.append(dict(afp=name,translationXOffset=offset,before=before/20,after=after/20,delta=(after-before)/20))
    for name, offset, scale_offset in [('pauseMenu_playerStats',9040,8832),('pauseMenu_rollControll',11332,11124)]:
        data = _reviewed(parts, name)
        require(struct.unpack_from('<ii',data,offset) == (-11340,-4220)
                and struct.unpack_from('<ii',data,scale_offset) == (11612,4762),
                'Already-centered native tab geometry changed')
    result, audit = _apply(blob, parts, replacements, 10, wrapped=wrapped)
    audit.update(method='existing-translation-x-scalars-only', edits=edits,
                 alreadyCenteredTabsPreserved=['pauseMenu_playerStats','pauseMenu_rollControll'],
                 contentBounds=[393,329,1526.984375,794.0390625],contentCenterX=959.9921875,
                 headingCenterX=959.9953125,scoreHeaderAndFooterPositionsPreserved=True,
                 nativeNavigationVerificationRequired=True)
    return result, audit


def patch_pause_ui(blob, *, wrapped=True):
    """Return the combined centered-content/selected-white pause candidate."""
    selected, selection = patch_selected_label(blob, wrapped=wrapped)
    result, layout = patch_centered_content(selected, wrapped=wrapped)
    before, after = load_menu(blob), load_menu(result)
    offsets = [i for i, (a, b) in enumerate(zip(before.raw, after.raw)) if a != b]
    require(len(before.raw) == len(after.raw) and len(offsets) == 14,
            'Combined pause patch changed unexpected bytes')
    return result, dict(member='common/menu/general/pauseMenu.bin', method='existing-scalars-only',
                        addedAfpBytes=0, addedTags=0, nativeBytesChanged=14,
                        nativeChangedOffsets=offsets, selection=selection, layout=layout,
                        originalBsiBytesExact=True, nativeStringsAndIconsPreserved=True,
                        cameraUnchanged=True, nativeNavigationVerificationRequired=True)
