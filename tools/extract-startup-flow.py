"""Read one bounded startup-flow member without changing the game."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import runpy
import struct
import sys

MEMBER = 'common/script/flow/Intro/MenuPreTitle.json'
MAX_BYTES = 2048
RESULT_MEMBER = 'common/script/flow/Match/MatchResult.json'
HALFTIME_MEMBER = 'common/script/flow/Match/MatchHalfTime.json'
OPENING_WALLPAPER = 'common/menu/system/systemBg_tex/systemBgMlFavoritePlayers.bin'
OPENING_SOURCE_SHA = 'dc7da0a128ef5e59a37c2d48b1ff76311f5504347f3cec7e238c2dd610dda9a9'
MAX_LABEL_TABLE = 8 * 1024 * 1024
RESULT_LABEL_ID = 652
RESULT_LABEL = 'Return to Career'
RESULT_LANGUAGES = ('eng', 'tur')


def result_menu_label(source, language):
    """Add a dedicated post-match label; preserve every existing localized entry."""
    from wonderkid_ui_codec import require, unwrap_wesys, wrap_wesys

    require(language in RESULT_LANGUAGES and 8 <= len(source) <= MAX_LABEL_TABLE,
            'Invalid result label source')
    wrapped = source[3:8] == b'WESYS'
    if wrapped:
        require(len(source) > 16 and 0 < struct.unpack_from('<I', source, 12)[0] <= MAX_LABEL_TABLE,
                'Invalid localized table envelope')
    raw = bytearray(unwrap_wesys(source))
    require(8 <= len(raw) <= MAX_LABEL_TABLE, 'Invalid localized table size')
    count, directory = struct.unpack_from('<II', raw)
    end_directory = directory + 12 * count
    require(directory == 8 and 0 < count <= 4096 and end_directory <= len(raw),
            'Invalid localized group directory')
    groups = []
    for i in range(count):
        descriptor = directory + 12 * i
        start, size, key = struct.unpack_from('<III', raw, descriptor)
        require(end_directory <= start <= len(raw) - size and size >= 8
                and end_directory <= key < start, 'Invalid localized group')
        key_end = raw.find(0, key, min(key + 64, start))
        require(key_end >= key, 'Invalid localized group name')
        groups.append((descriptor, start, size, key, raw[key:key_end]))
    targets = [entry for entry in groups if entry[4] == b'Mdsl1W']
    require(len(targets) == 1, 'Missing or duplicated result label group')
    descriptor, start, size, _, _ = targets[0]
    end = start + size
    require(all(d == descriptor or (o + s <= start or o >= end) and not start <= k < end
                for d, o, s, k, _ in groups), 'Overlapping localized groups')
    rows, namespace = struct.unpack_from('<II', raw, start)
    pool = 8 + rows * 12
    require(0 < rows < 4096 and pool <= size and namespace == 300,
            'Invalid result label group index')
    entries = [struct.unpack_from('<IHHI', raw, start + 8 + 12*i) for i in range(rows)]
    require(all(a[0] < b[0] for a, b in zip(entries, entries[1:]))
            and entries[-1][0] < RESULT_LABEL_ID, 'Result label ID is already in use or unsupported')
    exit_text = None
    for ident, length, characters, pointer in entries:
        require(length > 0 and pool <= pointer <= size - length
                and raw[start + pointer + length - 1] == 0, 'Invalid localized entry bounds')
        text = raw[start + pointer:start + pointer + length - 1].decode('utf-8')
        if ident == 590:
            exit_text = text
    require(exit_text == {'eng': 'Exit Game', 'tur': 'Oyundan Çık'}[language],
            'Unrecognized stock Exit Game label')
    value = RESULT_LABEL.encode('utf-8') + b'\0'
    group = bytearray(struct.pack('<II', rows + 1, namespace))
    for ident, length, characters, pointer in entries:
        group.extend(struct.pack('<IHHI', ident, length, characters, pointer + 12))
    group.extend(struct.pack('<IHHI', RESULT_LABEL_ID, len(value), len(RESULT_LABEL), size + 12))
    group.extend(raw[start + pool:end])
    group.extend(value)
    # Preserve following groups' alignment and all existing string bytes,
    # including strings shared by multiple entries.
    shift = (len(group) - size + 15) // 16 * 16
    raw[start:end] = group + bytes(size + shift - len(group))
    for d, offset, _, key, _ in groups:
        if offset >= end:
            struct.pack_into('<I', raw, d, offset + shift)
        if key >= end:
            struct.pack_into('<I', raw, d + 8, key + shift)
    struct.pack_into('<I', raw, descriptor + 4, len(group))
    return wrap_wesys(bytes(raw), source[:8]) if wrapped else bytes(raw)


def read_result_label(game, roots, language):
    helper = runpy.run_path(str(Path(__file__).with_name('extract-football-life-appearance.py')))
    game, reader, archives = helper['open_game'](game)
    member = f'{language}/string/all.str'
    for entry in roots:
        root = Path(entry).resolve(strict=True)
        filename = (root / member).resolve()
        if not filename.is_relative_to(root):
            raise ValueError('Result label escapes the LiveCPK root')
        if filename.is_file():
            with filename.open('rb') as stream:
                return result_menu_label(stream.read(MAX_LABEL_TABLE + 1), language)
    helper['read_row'].__globals__['MAX_ASSET'] = MAX_LABEL_TABLE
    source = helper['read_member'](game, reader,
        [*archives, game / 'Data' / f'dt20_{language}_x64.cpk'], member)
    return result_menu_label(source, language)


def read_startup(game, roots=()):
    helper = runpy.run_path(str(Path(__file__).with_name('extract-football-life-appearance.py')))
    game, reader, archives = helper['open_game'](game)
    helper['read_row'].__globals__['MAX_ASSET'] = MAX_BYTES
    data = None
    for root in roots:
        root = Path(root).resolve(strict=True)
        filename = (root / MEMBER).resolve()
        if not filename.is_relative_to(root):
            raise ValueError('Startup flow escapes the LiveCPK root')
        if filename.is_file():
            if not 0 < filename.stat().st_size <= MAX_BYTES:
                raise ValueError('Startup flow size is invalid')
            data = filename.read_bytes()
            break
    if data is None:
        archives.append(game / 'Data' / 'dt00_x64.cpk')
        data = helper['read_member'](game, reader, archives, MEMBER)
    if not 0 < len(data) <= MAX_BYTES:
        raise ValueError('Startup flow size is invalid')
    return {'schemaVersion': 1, 'member': MEMBER, 'data': base64.b64encode(data).decode('ascii')}


def read_match_menu(game, roots, member):
    helper = runpy.run_path(str(Path(__file__).with_name('extract-football-life-appearance.py')))
    game, reader, _ = helper['open_game'](game)
    for entry in roots:
        root = Path(entry).resolve(strict=True)
        filename = (root / member).resolve()
        if not filename.is_relative_to(root):
            raise ValueError('Result menu escapes the LiveCPK root')
        if filename.is_file():
            if not 0 < filename.stat().st_size <= 8192:
                raise ValueError('Result menu size is invalid')
            data = filename.read_bytes()
            break
    else:
        helper['read_row'].__globals__['MAX_ASSET'] = 8192
        data = helper['read_member'](game, reader, [game / 'Data' / 'dt16_all.cpk'], member)
    return {'schemaVersion': 1, 'member': member, 'data': base64.b64encode(data).decode('ascii')}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--game', required=True)
    parser.add_argument('--roots', default='[]')
    menus = parser.add_mutually_exclusive_group()
    menus.add_argument('--result-menu', action='store_true')
    menus.add_argument('--halftime-menu', action='store_true')
    menus.add_argument('--prematch-background', action='store_true')
    menus.add_argument('--result-label', choices=RESULT_LANGUAGES)
    args = parser.parse_args()
    if args.prematch_background:
        # The game fades to black immediately before and after displaying this
        # texture. Keep its own bindings, dimensions and animation timing.
        sys.path.insert(0, str(Path(__file__).resolve().parent))
        from PIL import Image
        from wonderkid_local_source import read_members
        from wonderkid_ui_codec import load_menu, replace_textures
        archive = 'Data/dt11_x64.cpk'
        sources = read_members(Path(args.game), [{'archive': archive, 'member': OPENING_WALLPAPER}])
        original = sources[archive, OPENING_WALLPAPER]
        if hashlib.sha256(original).hexdigest() != OPENING_SOURCE_SHA:
            # An unrecognized local customization can retain its own appearance.
            return
        menu = load_menu(original)
        if len(menu.textures) != 1 or menu.textures[0].size != (1920, 1080):
            raise ValueError('Unexpected pre-match background layout')
        with Image.new('RGBA', (1920, 1080), (0, 0, 0, 255)) as black:
            data = replace_textures(original, {0: black}, wrapped=True)
        sys.stdout.buffer.write(data)
        return
    roots = json.loads(args.roots)
    if not isinstance(roots, list) or any(not isinstance(root, str) for root in roots):
        raise ValueError('Invalid LiveCPK roots')
    if args.result_label:
        sys.path.insert(0, str(Path(__file__).resolve().parent))
        sys.stdout.buffer.write(read_result_label(args.game, roots, args.result_label))
        return
    member = RESULT_MEMBER if args.result_menu else HALFTIME_MEMBER if args.halftime_menu else None
    extracted = read_match_menu(args.game, roots, member) if member else read_startup(args.game, roots)
    print(json.dumps(extracted))


if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        print('Startup flow extraction failed: ' + str(error), file=sys.stderr)
        sys.exit(1)
