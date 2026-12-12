"""Build native angular shared plates and narrowly scoped dialog fill changes.

This edits native assets, not screenshots or replacement HTML. The 123x87 shared
atlas contains scalable nine-slice surfaces, so their UV rectangles and all AFP
layout/control behavior remain unchanged. The only GE2D changes are two named,
visible dialog/list fills; transparent layout markers and player/status shapes
are deliberately preserved.
"""
from __future__ import annotations

import hashlib
import json
import math
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
import struct

from PIL import Image, ImageDraw, ImageFont

from wonderkid_ui_codec import load_menu, replace_textures, require

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / '.local/wonderkid-ui/vector'
COLORS = {
    'paper': (244, 245, 243), 'ink': (21, 24, 27),
    'concrete': (223, 227, 228), 'cobalt': (22, 79, 209),
    'teal': (0, 124, 106),
}


def rgba(color, alpha):
    return COLORS[color] + (alpha,)


def original_assets(members):
    """Read owned original CPK entries directly; no audit/extraction prerequisite."""
    spec = spec_from_file_location('wonderkid_cpk', ROOT / 'tools/vendor/cpk/cpkread.py')
    cpk = module_from_spec(spec)
    spec.loader.exec_module(cpk)
    wanted = {str(member).replace('\\', '/') for member in members}
    found = {}
    with Path(r'E:\SP Football Life 2027\Data\dt11_x64.cpk').open('rb') as stream:
        base, rows = cpk.toc(stream)
        for row in rows:
            member = cpk.path_of(row).replace('\\', '/')
            if member not in wanted:
                continue
            require(member not in found, 'Duplicate original menu member')
            stream.seek(base + row['FileOffset'])
            blob = stream.read(row['FileSize'])
            if blob.startswith(b'CRILAYLA'):
                blob = cpk.crilayla(blob)
            found[member] = load_menu(blob).raw
    require(set(found) == wanted, 'Original menu member missing from CPK')
    return found


def shape_records(raw):
    """Locate GE2D render records through the validated TXP2 shape table."""
    menu = load_menu(raw)
    data = menu.txp
    # This feature layout has its shape array descriptor at header byte 76.
    sizes = {1: 8, 2: 4, 4: 0, 8: 8, 16: 4, 32: 0, 64: 8, 128: 4,
             256: 8, 512: 4, 1024: 4, 2048: 8, 4096: 4, 8192: 8,
             16384: 4, 32768: 4, 65536: 4, 131072: 4, 262144: 0}
    cursor, count, table = 24, 0, 0
    for bit, size in sizes.items():
        if menu.features & bit:
            if bit == 8192:
                count, table = struct.unpack_from('>II', data, cursor)
            cursor += size
    menu.check_span(table, count * 12)
    records = []
    for index in range(count):
        name, length, offset = struct.unpack_from('>III', data, table + index * 12)
        menu.check_span(offset, length)
        shape = data[offset:offset + length]
        require(shape[:4] == b'GE2D' and struct.unpack_from('>I', shape, 12)[0] == length,
                'Invalid GE2D shape')
        vertices, _, _, _, renders, _ = struct.unpack_from('>6H', shape, 20)
        vertex_offset, _, _, _, render_offset = struct.unpack_from('>5I', shape, 32)
        require(vertex_offset + vertices * 8 <= length and render_offset + renders * 16 <= length,
                'Invalid GE2D arrays')
        for number in range(renders):
            pos = render_offset + number * 16
            mode, flags, t1, t2, triangles, unused, color, indices = struct.unpack_from('>4B2H2I', shape, pos)
            records.append(dict(name=menu.read_string(name), render=number, mode=mode,
                                flags=flags, color=color,
                                color_offset=menu.txp_offset + offset + pos + 8))
    return records


def patch_vector_fill(raw, name):
    matches = [r for r in shape_records(raw) if r['name'] == name]
    require(len(matches) == 1, 'Expected one named dialog fill')
    record = matches[0]
    require(record['mode'] == 4 and record['flags'] == 9 and record['color'] == 0x233c507f,
            'Unexpected dialog fill: refuse speculative vector changes')
    result = bytearray(raw)
    offset = record['color_offset']
    struct.pack_into('>I', result, offset, 0x15181b7f)
    require(all(a == b or offset <= i < offset + 4 for i, (a, b) in enumerate(zip(raw, result))),
            'A vector edit changed bytes outside its color field')
    require(len(result) == len(raw), 'Vector patch changed file length')
    after = shape_records(bytes(result))
    require(len(after) == len(shape_records(raw)), 'Vector structure changed')
    return bytes(result), dict(shape=name, offset=offset, before='233c507f', after='15181b7f',
                               alphaPreserved=True, verticesPreserved=True)


def region_box(region):
    l, t, r, b = region.box
    # Half-texel UVs address the centers of inclusive boundary pixels.
    return math.floor(l), math.floor(t), math.ceil(r), math.ceil(b)


def flat_piece(size, color, alpha, *, old=None, corner=False):
    """Preserve the 3-pixel native inset and use strict right-angle corners."""
    if corner:
        result = Image.new('RGBA', size)
        ImageDraw.Draw(result).rectangle((3, 3, size[0] - 1, size[1] - 1), fill=rgba(color, alpha))
        require(result.getchannel('A').getbbox() == (3, 3, size[0], size[1]),
                'Common window corner lost its native inset')
        return result
    result = Image.new('RGBA', size, rgba(color, alpha))
    if old is not None:
        # Insets and one-pixel underlines remain exactly pixel-aligned. These
        # images stretch independently; adding decorative borders would distort.
        old_alpha = old.getchannel('A')
        mask = old_alpha.point(lambda a: alpha if a else 0)
        result.putalpha(mask)
    return result


def patch_plate(raw):
    menu = load_menu(raw)
    require(len(menu.textures) == 1 and menu.textures[0].size == (123, 87),
            'Expected the validated shared plate atlas')
    original = menu.textures[0].image.convert('RGBA')
    result = original.copy()
    # Maintain each native surface's light/dark class for unchanged native text.
    palette = {
        'cmnHeadlineB-0': ('ink', 240),
        'cmnPlateBasePopupW-0': ('paper', 250),
        'cmnPlateBasePopupW-1': ('paper', 250),
        'cmnPlateBasePopupW-2': ('paper', 250),
        'cmnPlateBasePopupW-3': ('paper', 250),
        'cmnPlateChoiceAreaP-0': ('ink', 26),
        'cmnPlateChoiceAreaP-1': ('ink', 26),
        'cmnPlateChoiceAreaP-2': ('ink', 26),
        'cmnPlateChoiceAreaP-3': ('ink', 26),
        'cmnPlateUnderLineB': ('concrete', 75),
        'cmnPlateUnderLine': ('ink', 70),
        'cmnPlateHeaderListB': ('paper', 255),
        'cmnPlateHeaderList': ('ink', 255),
        'cmnPlateTextInput-0': ('ink', 240),
        'cmnPlateTextInput-1': ('ink', 240),
        'cmnPlateTextInput-2': ('ink', 240),
        'cmnPlateTextInput-3': ('ink', 240),
        'cmnPlateChoiceAreaB-0': ('cobalt', 220),
        'cmnPlateChoiceAreaB-3': ('cobalt', 220),
        'cmnPlateBasePopup-headLineBase': ('cobalt', 255),
        'cmnPlateBasePopupB': ('ink', 240),
        'cmnPlateBasePopupW': ('paper', 255),
        'cmnPlateHelpBoxB-3': ('ink', 232),
        'cmnPlateHelpBox-3': ('ink', 242),
        'cmnPlateListHeaderB-3': ('teal', 240),
        'cmnPlateChoiceOk-3': ('paper', 255),
        'cmnPlateChoiceArea-secondColor-3': ('concrete', 255),
        'cmnPlateChoiceArea-3': ('paper', 245),
        'cmnTextureFill-shortHeader': ('teal', 235),
        'cmnPlateInfoFrame-0': ('ink', 255),
        'cmnPlateInfoFrame-1': ('ink', 255),
        'cmnPlateInfoFrame-2': ('ink', 255),
        'cmnPlateInfoFrame-3': ('ink', 255),
        'cmnPlateUserPlate': ('concrete', 96),
    }
    require({r.name for r in menu.regions} == set(palette), 'Shared plate regions have changed')
    touched = Image.new('1', original.size)
    touched_draw = ImageDraw.Draw(touched)
    changes = []
    for region in menu.regions:
        box = region_box(region)
        old = original.crop(box)
        color, alpha = palette[region.name]
        corner = region.name in ('cmnPlateBasePopupW-0', 'cmnPlateChoiceAreaP-0')
        piece = flat_piece(old.size, color, alpha, old=old, corner=corner)
        result.paste(piece, box)
        touched_draw.rectangle((box[0], box[1], box[2] - 1, box[3] - 1), fill=1)
        changes.append(dict(name=region.name, box=region.box, color=color, alpha=alpha,
                            corner='Square 90-degree corner; 3px native inset' if corner else None))
        if not corner:
            require(all(old_a != 0 or new_a == 0 for old_a, new_a in
                        zip(old.getchannel('A').get_flattened_data(), piece.getchannel('A').get_flattened_data())),
                    'Transparent pixels may become visible only in the two corner pieces')
    # Everything outside named UI surface UVs remains byte-for-byte pixel equal.
    require(all(a == b or allowed for a, b, allowed in zip(original.get_flattened_data(),
                result.get_flattened_data(), touched.get_flattened_data())),
            'Pixels outside named common plates changed')
    patched = replace_textures(raw, {0: result}, wrapped=False)
    decoded = load_menu(patched)
    require(decoded.textures[0].image.tobytes() == result.tobytes(), 'Plate roundtrip pixel mismatch')
    require(decoded.regions == tuple(type(r)(r.index, r.name, r.texture_index, r.texture_name, r.raw_bounds)
                                    for r in menu.regions), 'UV coordinates changed')
    return patched, original, result, changes


def write_preview(original, result, regions):
    """Native atlas excerpts only; explicitly not a claimed in-game screenshot."""
    selected = [r for r in regions if r.name in ('cmnPlateBasePopupW-0', 'cmnPlateChoiceAreaP-0',
                'cmnPlateBasePopup-headLineBase', 'cmnPlateChoiceAreaB-3', 'cmnPlateListHeaderB-3',
                'cmnPlateHelpBox-3')]
    out = Image.new('RGB', (930, 145 * len(selected) + 45), '#333b43')
    draw = ImageDraw.Draw(out)
    draw.text((16, 12), 'Native shared surface atlas excerpts | BEFORE / WONDERKID | not a game screenshot', fill='white')
    for i, region in enumerate(selected):
        y = 45 + 145 * i
        draw.text((16, y + 52), region.name, fill='white')
        for x, atlas in ((470, original), (690, result)):
            checker = Image.new('RGBA', (120, 120), '#828b91')
            cd = ImageDraw.Draw(checker)
            for xx in range(0, 120, 15):
                for yy in range(0, 120, 15):
                    if (xx // 15 + yy // 15) % 2 == 0:
                        cd.rectangle((xx, yy, xx + 14, yy + 14), fill='#a3abb0')
            piece = atlas.crop(region_box(region)).resize((120, 120), Image.Resampling.NEAREST)
            checker.alpha_composite(piece)
            out.paste(checker.convert('RGB'), (x, y))
    out.save(OUT / 'common-surface-preview.png')


def build():
    OUT.mkdir(parents=True, exist_ok=True)
    source = original_assets(['common/menu/system/cmnPlate.bin',
                              'common/menu/system/cmnPartsComposite.bin',
                              'common/menu/system/settingList.bin'])
    audit = dict(purpose='Native shared plate atlas and two validated visible dialog fills', files=[],
                 protected=['AFP scripts', 'GE2D vertices', 'UV regions', 'strings/native fonts',
                            'camera', 'PES player-status/radar/controller icons',
                            'semantic rating and heatmap vector highlights'],
                 limitations=['Runtime text colors and geometry remain native.',
                              'Common components are inherited only by screens that import these symbols.',
                              'Game render inspection is still required; atlas preview is not a game screenshot.'])
    name = Path('common/menu/system/cmnPlate.bin')
    raw = source[name.as_posix()]
    patched, original, result, changes = patch_plate(raw)
    target = OUT / name
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(patched)
    result.save(OUT / 'cmnPlate__tex000.png')
    write_preview(original, result, load_menu(raw).regions)
    audit['files'].append(dict(path=name.as_posix(), sourceSha256=hashlib.sha256(raw).hexdigest(),
                               outputSha256=hashlib.sha256(patched).hexdigest(), texture=0, regions=changes,
                               decodedPixelsExact=True, layoutAndScriptBytesPreserved=True,
                               cornerStyle='Strict square 90-degree corners',
                               zeroAlphaExpansionAllowedOnly=['cmnPlateBasePopupW-0', 'cmnPlateChoiceAreaP-0']))
    for filename, shape in [('cmnPartsComposite', 'cmnDialog_shape25'), ('settingList', 'settingList_shape29')]:
        name = Path('common/menu/system') / (filename + '.bin')
        raw = source[name.as_posix()]
        patched, change = patch_vector_fill(raw, shape)
        target = OUT / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(patched)
        audit['files'].append(dict(path=name.as_posix(), sourceSha256=hashlib.sha256(raw).hexdigest(),
                                   outputSha256=hashlib.sha256(patched).hexdigest(), vectorFill=change,
                                   changedBytes=sum(a != b for a, b in zip(raw, patched))))
    (OUT / 'audit.json').write_text(json.dumps(audit, indent=2), encoding='utf-8')
    print(json.dumps(dict(files=len(audit['files']), plateRegions=len(changes), output=str(OUT)), indent=2))
    return audit


if __name__ == '__main__':
    build()
