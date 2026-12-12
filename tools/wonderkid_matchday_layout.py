"""Local FL27 layout edits, scoped to the named authored timelines."""
import hashlib
import struct

from wonderkid_ui_codec import load_menu, require, wrap_wesys
from wonderkid_ui_selection import SIZES, byte_swap, strings, swap_ranges, timeline


def write_literals(raw, packed_start, start, data):
    # This atlas already uses the converter's literal-only LZSS encoding.
    # Updating its payload in place retains descriptor offsets and file size.
    index = 0
    while index < len(data):
        group, within = divmod(start + index, 8)
        output = packed_start + group * 9
        require(raw[output] == 255, 'Unexpected compressed scoreboard texels')
        size = min(8 - within, len(data) - index)
        first = output + 1 + within
        raw[first:first + size] = data[index:index + size]
        index += size


def patch_scoreboard_clock(source):
    """Keep both clock plates in an unused strip of the original atlas.

    The same time bitmap is drawn for the clock and its added-time animation.
    Their native horizontal separation exposes a second copy on ultrawide
    displays. Keep the original graphic registration, space the plates 4800
    authored pixels apart, and compensate only the added-time animation.
    None of the HUD texture descriptors, tables or resource lengths change.
    """
    menu = load_menu(source)
    require(len(menu.textures) == 2 and len(menu.regions) == 28,
            'Unexpected or already corrected scoreboard texture structure')
    require([(t.name, t.size) for t in menu.textures] ==
            [('tex000', (300, 84)), ('tex001', (5000, 3000))],
            'Unexpected scoreboard texture names or dimensions')
    region_count, region_table = struct.unpack_from('>II', menu.txp, 36)
    require(region_count == 28 and hashlib.sha256(
            menu.txp[region_table:region_table + region_count * 10]).hexdigest() ==
            '1b8946a1969fea638aef99c84c0c42f0698dd4378ff4d8ab817538d111f57c56',
            'Unreviewed scoreboard region map')
    region = menu.regions[21]
    require(region.name == 'game2dPes-socre-plateTime' and region.texture_index == 1
            and region.raw_bounds == (1429, 958, 6396, 1061),
            'Unexpected native time plate')

    cursor, headers = 24, {}
    for bit, length in SIZES.items():
        if menu.features & bit:
            headers[bit] = cursor
            cursor += length
    count, table = struct.unpack_from('>II', menu.txp, headers[2048])
    bsi_table, = struct.unpack_from('>I', menu.txp, headers[131072])
    found = []
    for index in range(count):
        name, length, offset = struct.unpack_from('>III', menu.txp, table + index * 12)
        if menu.read_string(name) == 'game2d_score':
            zero, info_length, info_offset = struct.unpack_from('>III', menu.txp, bsi_table + index * 12)
            require(zero == 0, 'Unexpected scoreboard BSI descriptor')
            ranges = swap_ranges(menu.txp[info_offset:info_offset + info_length], length)
            found.append((offset, length, ranges))
    require(len(found) == 1, 'Expected one scoreboard timeline')
    offset, length, ranges = found[0]
    original = byte_swap(menu.txp[offset:offset + length], ranges)
    require(hashlib.sha256(original).hexdigest() ==
            'f34746d603ff43cdf114c054e84151963dffb9c4bac9834058a21e5a902a5322',
            'Unreviewed or already corrected scoreboard timeline')
    data = bytearray(original)
    names = strings(data)
    root = timeline(data, struct.unpack_from('<I', data, 36)[0])
    references, frames, image_definitions = [], [], []
    for tag in root['tags']:
        at = tag['payload']
        if tag['kind'] == 0x83:
            flags, identity, name = struct.unpack_from('<IHH', data, at)
            if identity == 16:
                image_definitions.append((flags, names[name]))
        if tag['kind'] != 0x79:
            continue
        flags, sprite = struct.unpack_from('<HH', data, at)
        base = at + (struct.unpack_from('<I', data, at + 4)[0] if flags & 1 else 4)
        sub = timeline(data, base)
        frame_for = {}
        for frame, entry in enumerate(sub['frames']):
            for item in range(entry & 0xfffff, (entry & 0xfffff) + (entry >> 20)):
                frame_for[item] = frame
        for index, child in enumerate(sub['tags']):
            if child['kind'] != 0x7f:
                continue
            start = child['payload']
            flags, depth, _ = struct.unpack_from('<IHH', data, start)
            require(not flags & 0x80000000, 'Unexpected extended scoreboard placement')
            cursor, source_id = start + 8, None
            if flags & 2:
                source_id, = struct.unpack_from('<H', data, cursor)
                cursor += 2
            if source_id == 16:
                references.append((sprite, depth))
            if sprite != 24 or depth != 5 or not flags & 1024:
                continue
            require(source_id in (None, 16) and not flags & (256 | 512),
                    'Unexpected stoppage-plate source or transform')
            for bit, size in [(16, 2), (32, 2), (64, 2), (0x20000, 1)]:
                if flags & bit:
                    cursor += size
            cursor = start + ((cursor - start + 3) & ~3)
            x, = struct.unpack_from('<i', data, cursor)
            require(x == -42978, 'Unexpected stoppage-plate registration')
            struct.pack_into('<i', data, cursor, x - (4800 - 2090) * 20)
            frames.append(frame_for[index])
    require(image_definitions == [(0, 'game2dPes_socre_plateTime')]
            and references == [(19, 1), (24, 5), (24, 6)]
            and frames == [0, 1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14],
            'Unexpected time-plate references or animation keys')
    require(hashlib.sha256(data).hexdigest() ==
            '347b0b6c970e1a1f283947953ac3efc27acebb242531289051b1ef02dff365d3',
            'Corrected scoreboard timeline differs')

    texture = menu.textures[1]
    atlas = texture.image
    reserved = (1, 532, 4863, 586)
    require(not atlas.crop(reserved).getchannel('A').getbbox()
            and all(r.texture_index != 1 or r.box[0] >= reserved[2] or r.box[2] <= reserved[0]
                    or r.box[1] >= reserved[3] or r.box[3] <= reserved[1] for r in menu.regions),
            'Clock strip is no longer free')
    width, height = atlas.size
    expected, packed = struct.unpack_from('>II', menu.txp, texture.offset)
    require(menu.wrapped and menu.features & 4 and texture.tdxt[:4] == b'TXDT'
            and (struct.unpack_from('>I', texture.tdxt, 20)[0] & 255) == 0x15
            and expected == 64 + width * height * 4 and packed == texture.length - 8
            and packed == expected + (expected + 7) // 8,
            'Unexpected themed clock atlas encoding')

    raw = bytearray(menu.raw)
    pixel_start = menu.txp_offset + texture.offset + 8
    for source_box, (x, y) in [((723, 480, 833, 528), (11, 534)),
                               ((2813, 483, 2863, 531), (4811, 537))]:
        plate = atlas.crop(source_box)
        require(plate.getextrema() == ((21, 21), (24, 24), (27, 27), (255, 255)),
                'Unexpected themed clock plate pixels')
        red, green, blue, alpha = plate.getpixel((0, 0))
        row = bytes((alpha, red, green, blue)) * plate.width
        for dy in range(plate.height):
            write_literals(raw, pixel_start, 64 + ((y + dy) * width + x) * 4, row)

    # Half-texel UVs preserve the subpixel registration of both originals.
    region_offset = menu.txp_offset + region_table + 21 * 10
    struct.pack_into('>4H', raw, region_offset + 2, 5, 1066, 9724, 1169)
    afp_offset = menu.txp_offset + offset
    raw[afp_offset:afp_offset + length] = byte_swap(data, ranges)
    require(len(raw) == len(menu.raw), 'Clock correction changed the native container length')
    result = wrap_wesys(raw, source[:8])
    return result


def move(data, field, before, after):
    old = tuple(round(v * 20) for v in before)
    require(struct.unpack_from('<ii', data, field) == old, 'Unexpected placement coordinates')
    struct.pack_into('<ii', data, field, *(round(v * 20) for v in after))


def patch_choice_focus(data, names):
    """Hold the native light-list cursor on solid gold over the opaque row."""
    root = timeline(data, struct.unpack_from('<I', data, 36)[0])
    labels = {names[label]: frame for frame, label in root['labels']}
    require(labels == {'cursorOut': 1, 'cursorOver': 3, 'cursorDown': 94, 'cursorUp': 96}
            and len(root['frames']) == 98, 'Unreviewed choice cursor states')
    tags = root['tags']
    def frame_tags(frame):
        info = root['frames'][frame]
        start = info & 0xfffff
        return tags[start:start + (info >> 20)]

    # These depths belong only to cmnPlateChoiceArea. The dark statistics
    # panels and the normal alternating paper tiles have separate artwork.
    idle = {names.get(struct.unpack_from('<H', data, t['payload'] + 10)[0]): t['payload']
            for t in frame_tags(0) if t['kind'] == 0x7f and t['size'] >= 12}
    plate, cursor = idle.get('plate_slice_'), idle.get('cursor')
    require(plate and cursor and struct.unpack_from('<IHHH', data, plate) == (0x26, 1, 98, 16)
            and struct.unpack_from('<IHHH', data, cursor) == (0x202e, 19, 98, 29)
            and struct.unpack_from('<I', data, cursor + 12)[0] == 0xffffff00,
            'Unexpected choice plate or hidden cursor')
    first, last = labels['cursorOver'], labels['cursorDown'] - 1
    require(len(frame_tags(first)) == 2 and len(frame_tags(last)) == 1,
            'Missing choice cursor endpoints')
    start, reset = frame_tags(first)
    end = frame_tags(last)[0]
    require(start['kind'] == 0x7f and start['size'] == 12
            and struct.unpack_from('<IHHI', data, start['payload']) == (0x2009, 1, 98, 0xffffff00),
            'Unexpected choice plate animation')
    # The original first frame hides the background and restores the white
    # cursor. Swap the two targets so that colour is present from frame one.
    # Both colourless resets now leave the underlying opaque plate visible.
    gold = 0xffd15cff
    struct.pack_into('<H', data, start['payload'] + 4, 19)
    struct.pack_into('<I', data, start['payload'] + 8, gold)
    for t in (reset, end):
        require(t['kind'] == 0x7f and t['size'] == 8
                and struct.unpack_from('<IHH', data, t['payload']) == (9, 19, 98),
                'Unexpected choice cursor reset')
        struct.pack_into('<H', data, t['payload'] + 4, 1)
    fades = [t for frame in range(first + 1, last) for t in frame_tags(frame)]
    require(len(fades) == 39, 'Unexpected choice transition length')
    for t in fades:
        at = t['payload']
        require(t['kind'] == 0x7f and t['size'] == 12
                and struct.unpack_from('<IHH', data, at) == (0x2009, 19, 98)
                and 0xffffffcc <= struct.unpack_from('<I', data, at + 8)[0] < 0xffffffff,
                'Unexpected choice cursor colour key')
        struct.pack_into('<I', data, at + 8, gold)


def patch_timeline(source, name):
    menu = load_menu(source)
    raw = bytearray(menu.raw)
    cursor = 24
    for bit, length in SIZES.items():
        if menu.features & bit:
            if bit == 2048:
                count, table = struct.unpack_from('>II', menu.txp, cursor)
            if bit == 131072:
                bsi = struct.unpack_from('>I', menu.txp, cursor)[0]
            cursor += length
    for i in range(count):
        entry = menu.txp_offset + table + i * 12
        label, size, offset = struct.unpack_from('>III', raw, entry)
        if menu.read_string(label) == name:
            break
    else:
        raise ValueError('Missing timeline ' + name)
    info = menu.txp_offset + bsi + i * 12
    _, info_size, info_offset = struct.unpack_from('>III', raw, info)
    ranges = swap_ranges(menu.txp[info_offset:info_offset+info_size], size)
    data = bytearray(byte_swap(menu.txp[offset:offset+size], ranges))
    names = strings(data)
    if name == 'game2d_memberFormation':
        # The game populates these three objects at run time. Their local anchors
        # include the broadcast animation's offset from the artwork origin.
        for at, label, old, new in [
            (46704,'groupTeamEmblem',(-853.65,13.85),(-653.65,-349.15)),
            (46732,'groupTeamName',(-638.25,-97.8),(-796.25,-190.8)),
            (46780,'pGroup_member_sub',(-636.25,0),(-794.25,-30)),
        ]:
            require(names[struct.unpack_from('<H',data,at-2)[0]] == label, 'Unexpected lineup anchor')
            move(data,at,old,new)
        # FL27's fade-in tween writes the original list X on each animation
        # frame. Offset every position key by the same amount, retaining motion.
        root=timeline(data,struct.unpack_from('<I',data,36)[0])
        scene=next(t['payload'] for t in root['tags'] if t['kind']==0x79
                   and struct.unpack_from('<H',data,t['payload']+2)[0]==48)
        edits=0
        for tag in timeline(data,scene+8)['tags']:
            at=tag['payload']
            if tag['kind']!=0x7f:
                continue
            flags,depth=struct.unpack_from('<IH',data,at)
            if depth!=18 or flags not in (0x405,0x240d):
                continue
            x,y=struct.unpack_from('<ii',data,at+8)
            require(x==-12725, 'Unexpected bench animation')
            struct.pack_into('<ii',data,at+8,x-158*20,y-30*20)
            edits+=1
        require(edits==12, 'Missing bench animation key')
    elif name == 'cmnPlateChoiceArea':
        patch_choice_focus(data, names)
    elif name == 'resultPlayerStats':
        # Align roster rows with the small left inset of their header and award column.
        for at,old,new in [(15928,(36,7),(24,7)),(15960,(114,0),(99,0)),(15992,(462,0),(450,0))]:
            move(data,at,old,new)
    elif name == 'pauseMenu_playerStats':
        # The inner two-column list is centered about its parent. Only this
        # tab places the parent at x=599.85 on the 1920-wide authored canvas.
        at = 9324
        require(names[struct.unpack_from('<H',data,at-2)[0]] == 'main', 'Unexpected ratings tab root')
        move(data,at,(599.85,540),(960,540))
    elif name == 'pauseMenuInfo':
        # Club names are dynamic uirText components. FontScale controls the
        # actual type size; the placement scale sets the available text box.
        def property_name(index):
            string_id = struct.unpack_from('<I',data,1644+4*index)[0] & 0x3fff
            return names[struct.unpack_from('<H',data,208+2*string_id)[0]]
        require(property_name(0x5a)=='FontScale' and
                struct.unpack_from('<2d',data,888)==(0.5625,0.875), 'Unexpected score header scale constants')
        for component, instruction, placement, origin in [
                (0x23,8559,13080,-614), (0x22,8759,13112,16935)]:
            label = property_name(component)
            require(label==('teamName_home' if component==0x23 else 'teamName_away') and
                    data[instruction:instruction+7]==bytes((0x73,0x45,component,0x27,6,0x40,0x5a)),
                    'Unexpected club FontScale binding')
            data[instruction+4] = 7
            require(names[struct.unpack_from('<H',data,placement+10)[0]] == label and
                    struct.unpack_from('<4i',data,placement+12)==(3338,658,origin,2260),
                    'Unexpected club name field')
            # The component's source rectangle is 100 px. Widen the centered
            # field from 326 to 452 px, about its original horizontal centre.
            new_scale = 4628
            new_origin = origin - round((new_scale-3338)*100/1024*10)
            struct.pack_into('<i',data,placement+12,new_scale)
            struct.pack_into('<i',data,placement+20,new_origin)
    else:
        raise ValueError('Unsupported matchday timeline')
    if name == 'resultPlayerStats':
        from wonderkid_ui_common import shape_records
        cell = next(r for r in shape_records(menu.raw) if r['name']=='resultPlayerStats_shape25')
        require(cell['color']==0xffff00bf, 'Unexpected native density cell color')
        struct.pack_into('>I',raw,cell['color_offset'],0xe07d3abf)
    coded = byte_swap(data,ranges)
    require(len(coded)==size, 'Native layout size changed')
    start=menu.txp_offset+offset
    raw[start:start+size]=coded
    return wrap_wesys(bytes(raw))
