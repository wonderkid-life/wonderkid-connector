"""Put the request's two crests into the FL27 PES scoreboard's existing slots."""

import argparse
import hashlib
from pathlib import Path
import struct
import sys

from PIL import Image
from wonderkid_ui_codec import load_menu, require, wrap_wesys
from wonderkid_ui_selection import SIZES, byte_swap, swap_ranges
from wonderkid_matchday_layout import write_literals

SCORE_AFP = 'f34746d603ff43cdf114c054e84151963dffb9c4bac9834058a21e5a902a5322'
# Same scoreboard with the reviewed local clock-atlas placement correction.
# All crest objects, offsets and strings remain byte-identical.
CLOCK_SCORE_AFP = '347b0b6c970e1a1f283947953ac3efc27acebb242531289051b1ef02dff365d3'
HOME = (1055, 277)
# The away placement mirrors the stock square in the AFP timeline.
AWAY = (4724, 2403)
SIDE = 48


def scoreboard_timeline(menu):
    cursor, tables = 24, {}
    for bit, length in SIZES.items():
        if menu.features & bit:
            tables[bit] = cursor
            cursor += length
    if 2048 not in tables or 131072 not in tables:
        return None
    count, table = struct.unpack_from('>II', menu.txp, tables[2048])
    bsi_table, = struct.unpack_from('>I', menu.txp, tables[131072])
    for index in range(count):
        name, length, offset = struct.unpack_from('>III', menu.txp, table + index * 12)
        if menu.read_string(name) != 'game2d_score':
            continue
        _, size, info = struct.unpack_from('>III', menu.txp, bsi_table + index * 12)
        ranges = swap_ranges(menu.txp[info:info + size], length)
        data = byte_swap(menu.txp[offset:offset + length], ranges)
        if hashlib.sha256(data).hexdigest() in (SCORE_AFP, CLOCK_SCORE_AFP):
            return menu.txp_offset + offset, ranges, bytearray(data)
    return None


def crest_tile(filename, mirrored):
    with Image.open(filename) as image:
        require(image.size == (128, 128), 'Unexpected prepared team crest size')
        crest = image.convert('RGBA')
    weights = crest.getbbox()
    require(weights is not None, 'Empty prepared team crest')
    crest = crest.crop(weights)
    crest.thumbnail((42, 42), Image.Resampling.LANCZOS)
    tile = Image.new('RGBA', (SIDE, SIDE), (244, 245, 243, 255))
    tile.alpha_composite(crest, ((SIDE - crest.width) // 2, (SIDE - crest.height) // 2))
    if mirrored:
        tile = tile.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
    rgba = tile.tobytes()
    argb = bytearray(len(rgba))
    argb[0::4], argb[1::4], argb[2::4], argb[3::4] = rgba[3::4], rgba[0::4], rgba[1::4], rgba[2::4]
    return argb


def patch_scoreboard(blob, home, away):
    menu = load_menu(blob)
    afp = scoreboard_timeline(menu)
    if afp is None:
        return None
    primary, secondary = menu.regions[25], menu.regions[27]
    require(primary.raw_bounds == (2063, 549, 2274, 654) and primary.texture_index == 1
            and secondary.raw_bounds == (2063, 619, 2095, 668) and secondary.texture_index == 1,
            'Scoreboard texture regions differ')
    empty = (4700, 2400, 4806, 2453)
    require(all(r.texture_index != 1 or r.box[0] >= empty[2] or r.box[2] <= empty[0]
                or r.box[1] >= empty[3] or r.box[3] <= empty[1] for r in menu.regions),
            'Reserved away crest area overlaps the atlas')
    texture = menu.textures[1]
    width, height = 5000, 3000
    expected, packed = struct.unpack_from('>II', menu.txp, texture.offset)
    # The start of every TDXT header is encoded as eight literal groups.
    start = menu.txp_offset + texture.offset + 8
    header = b''.join(menu.raw[start + n * 9 + 1:start + n * 9 + 9] for n in range(8))
    require(menu.wrapped and menu.features & 4 and header[:4] == b'TXDT'
            and struct.unpack_from('>HH', header, 16) == (width, height)
            and struct.unpack_from('>I', header, 20)[0] & 255 == 0x15
            and expected == 64 + width * height * 4 and packed == texture.length - 8
            and packed == expected + (expected + 7) // 8, 'Unsupported scoreboard atlas encoding')
    raw = bytearray(menu.raw)
    for (x, y), tile in [(HOME, crest_tile(home, False)), (AWAY, crest_tile(away, True))]:
        for row in range(SIDE):
            write_literals(raw, start, 64 + ((y + row) * width + x) * 4,
                           tile[row * SIDE * 4:(row + 1) * SIDE * 4])
    _, region_table = struct.unpack_from('>II', menu.txp, 36)
    offset = menu.txp_offset + region_table + 27 * 10
    # Match the original square's registration and subpixel alignment.
    struct.pack_into('>4H', raw, offset + 2, 9401, 4801, 9612, 4906)
    offset, ranges, timeline = afp
    # First home keeps its bitmap, first away uses the relocated one. The two
    # secondary clips retain their names and transparent shapes. Rename the
    # visible clips so the native RGB transform leaves the crests full color.
    for at, value in [(0x5224, 7), (0x525c, 1), (0x52cc, 1), (0x5306, 764), (0x5346, 728)]:
        struct.pack_into('<H', timeline, at, value)
    raw[offset:offset + len(timeline)] = byte_swap(timeline, ranges)
    return wrap_wesys(raw, blob[:8])


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('source', 'home', 'away'):
        parser.add_argument(name, type=Path)
    parser.add_argument('sha256')
    args = parser.parse_args()
    source = args.source.read_bytes()
    require(hashlib.sha256(source).hexdigest() == args.sha256, 'Scoreboard source changed during preparation')
    result = patch_scoreboard(source, args.home, args.away)
    if result is not None:
        sys.stdout.buffer.write(result)
