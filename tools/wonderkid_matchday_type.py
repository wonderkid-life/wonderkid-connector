"""Apply authored Latin glyph masks to FL27's indexed, 4-bit menu fonts."""
import hashlib
import struct
import unicodedata

from PIL import Image, ImageDraw, ImageFilter, ImageFont

from wonderkid_local_source import direct_file
from wonderkid_ui_codec import require, unwrap_wesys, wrap_wesys

FACES = ('pes', 'match', 'matchBold', 'plname', 'LPsm', 'XLPsm',
         'numCard', 'numExt', 'numMatch', 'numMid', 'numSml', 'numXl')
MEMBERS = {f'common/menu/font/{face}_fnt.bin' for face in FACES}
SHEET = 'artwork/matchday-type.png'
LETTERS = ''.join(chr(n) for n in range(33, 127)) + ''.join(
    chr(n) for n in range(0xc0, 0x180) if chr(n).isalpha()) + '–—‘’“”…'
CELL, COLUMNS = 144, 16
ORIGIN, BASELINE = 20, 109
LABEL_CAPS = {'pes': 19, 'match': 19, 'matchBold': 34, 'LPsm': 34, 'XLPsm': 65, 'plname': 65}


def label_sheet(cap):
    return f'artwork/matchday-labels-{cap}.png'


def draw_labels(face, cap):
    """Rasterize at the exact WFNT pixel grid, with one shared pen and baseline."""
    for size in range(cap, 2*cap+1):
        font = ImageFont.truetype(str(face), size)
        if font.getmask('H').getbbox()[3] == cap:
            break
    else:
        raise ValueError(f'No font size with a {cap}px capital height')
    sheet = Image.new('L', (CELL*COLUMNS, CELL*((len(LETTERS)+COLUMNS-1)//COLUMNS)))
    draw = ImageDraw.Draw(sheet)
    for i, char in enumerate(LETTERS):
        left, top, right, bottom = font.getbbox(char, anchor='ls')
        require(0 <= ORIGIN+left < ORIGIN+right <= CELL and 0 <= BASELINE+top < BASELINE+bottom <= CELL,
                'Label glyph exceeds atlas cell')
        draw.text((i%COLUMNS*CELL+ORIGIN, i//COLUMNS*CELL+BASELINE), char,
                  font=font, fill=255, anchor='ls')
    advances = [round(font.getlength(char)) for char in LETTERS]
    return sheet, advances, round(font.getlength(' '))


def draw_sheet(face):
    font = ImageFont.truetype(str(face), 108)
    sheet = Image.new('L', (CELL*COLUMNS, CELL*((len(LETTERS)+COLUMNS-1)//COLUMNS)))
    draw = ImageDraw.Draw(sheet)
    advances = []
    for i, char in enumerate(LETTERS):
        l,t,r,b = font.getbbox(char,anchor='ls')
        require(0 <= ORIGIN+l < ORIGIN+r <= CELL and 0 <= BASELINE+t < BASELINE+b <= CELL,
                'Display glyph exceeds atlas cell')
        x,y=i%COLUMNS*CELL+ORIGIN,i//COLUMNS*CELL+BASELINE
        draw.text((x,y), char, font=font, fill=255,anchor='ls')
        advance=round(font.getlength(char))
        if char=='ı':
            # Keep the x-height and italic stem. A short exit stroke and air
            # on both sides separate the undotted stem in words such as Işık.
            ink = sheet.crop((x+l,y+t,x+r,y+b))
            foot=ink.crop((0,ink.height-5,ink.width,ink.height)).getbbox()
            if foot:
                start=x+l+foot[2]-4
                draw.polygon([(start,y+b-7),(start+11,y+b-7),
                              (start+9,y+b-1),(start-1,y+b-1)],fill=255)
            # Leave the neighbouring ş descender and k ascender independent.
            pad=1
            tile=sheet.crop((x+l,y+t,x+r+12,y+b))
            draw.rectangle((x+l,y+t,x+r+12,y+b-1),fill=0)
            sheet.paste(tile,(x+l+pad,y+t))
            advance=max(advance+5,l+pad+tile.getbbox()[2]+3)
        advances.append(advance)
    return sheet, advances


def encode_mask(image):
    """WFNT rows are byte-aligned; the left pixel is the high nibble."""
    padded = Image.new('L', ((image.width+1)//2*2, image.height))
    padded.paste(image)
    alpha = padded.point([(n+8)//17 for n in range(256)]).tobytes()
    return bytes((high << 4) | low for high, low in zip(alpha[::2], alpha[1::2]))


def apply_type(source, record, root, artwork):
    operation = record.get('nativeTransforms')
    face = record['member'].rsplit('/', 1)[-1].removesuffix('_fnt.bin')
    labels = operation == ['matchday-labels-v2']
    require(record['member'] in MEMBERS and (operation == ['matchday-type-v1'] or labels and face in LABEL_CAPS)
            and record.get('textures') == [], 'Unexpected font source or operation')
    asset = label_sheet(LABEL_CAPS[face]) if labels else SHEET
    require(asset in artwork, 'Missing font atlas')
    path = direct_file(root, asset)
    row = artwork[asset]
    require(path.stat().st_size == row['bytes'] and hashlib.sha256(path.read_bytes()).hexdigest() == row['sha256'],
            'Display glyph sheet changed')
    raw = bytearray(unwrap_wesys(source))
    offset, size = struct.unpack_from('<II', raw, 8)
    require(offset+size == len(raw) and raw[offset:offset+4] == b'WFNT' and raw[offset+8] == 4,
            'Unsupported indexed menu font')
    count, palette, table = struct.unpack_from('<III', raw, offset+12)
    require(0 < count <= 20000 and palette == 32 and table == 96 and table+16*count <= size,
            'Unexpected glyph table')
    advances=record.get('glyphAdvances')
    require(isinstance(advances,list) and len(advances)==len(LETTERS)
            and all(type(a) is int and 0<a<=CELL for a in advances),'Invalid display advances')
    keys = {int.from_bytes(c.encode('utf-8'), 'big'): i for i,c in enumerate(LETTERS)}
    header = bytearray(raw[:offset+table+16*count])
    payload = bytearray()
    descriptors = list(struct.iter_unpack('<I8BI',raw[offset+table:len(header)]))
    cap = next((g[4] for g in descriptors if g[0]==ord('H')),None)
    if cap is None:
        cap = next(g[4] for g in descriptors if g[0]==ord('0'))
    with Image.open(path) as image:
        require(image.mode == 'L' and image.size == (CELL*COLUMNS, CELL*((len(LETTERS)+COLUMNS-1)//COLUMNS)),
                'Unexpected font atlas dimensions')
        # Thin the body a little before downsampling; stems stay distinct in small rows.
        sheet = image.filter(ImageFilter.MinFilter(3)) if not labels and face in ('pes','match') else image
        cap_cell=LETTERS.index('H')
        x,y=cap_cell%COLUMNS*CELL, cap_cell//COLUMNS*CELL
        _,top,_,bottom=image.crop((x,y,x+CELL,y+CELL)).getbbox()
        scale=cap/(bottom-top)
        if labels:
            require(cap == LABEL_CAPS[face] and scale == 1, 'Label atlas and native face sizes differ')
            space = record.get('spaceAdvance')
            require(type(space) is int and 0 < space < cap, 'Invalid word space')
        replaced = 0
        for index, descriptor in enumerate(descriptors):
            at = offset+table+16*index
            key, _, _, width, height, _, _, advance, flags, pointer = descriptor
            next_pointer = descriptors[index+1][-1] if index+1<count else size
            old_size = ((width+1)//2*height+15)//16*16
            require(pointer>=table+16*count and pointer+old_size==next_pointer<=size,'Unexpected glyph stride')
            pos=len(header)-offset+len(payload)
            struct.pack_into('<I',header,at+12,pos)
            if labels and key in (0x20, 0xc2a0):
                header[at+10] = space
            cell = keys.get(key)
            if cell is None or not width or not height:
                payload.extend(raw[offset+pointer:offset+next_pointer])
                continue
            x,y = cell%COLUMNS*CELL, cell//COLUMNS*CELL
            glyph = sheet.crop((x,y,x+CELL,y+CELL))
            bounds = glyph.getbbox()
            if not bounds:
                payload.extend(raw[offset+pointer:offset+next_pointer])
                continue
            # One scale per font preserves the italic overhang and dot of i/İ.
            # A narrow upright source cell is not a suitable box for italic ink.
            left,top,right,bottom=bounds
            mask = glyph.crop(bounds)
            if labels:
                # These masks already include the font's hinting, overshoot,
                # accent positions and side bearings at this exact pixel size.
                new_width,new_height=mask.size
                bearing,ascent,step=left-ORIGIN,BASELINE-top,advances[cell]
                if ord('0')<=key<=ord('9'):
                    bearing+=(advance-step)//2
                    step=advance
            else:
                new_width=max(1,round((right-left)*scale))
                # WFNT lays out these labels with one bearing and one advance
                # per character. Shift the round e left, keeping its advance:
                # this closes the wedge after k and opens the tight e-r join.
                base_letter=unicodedata.normalize('NFD',LETTERS[cell])[0]
                optical_left=-2 if base_letter=='e' else 0
                bearing=round((left-ORIGIN+optical_left)*scale)
                ascent=round((BASELINE-top)*scale)
                # Quantize the top and bottom against the same baseline. Rounding
                # height independently used to put İ/l/k one row above e/r.
                # A one-unit optical overshoot or erosion is subpixel on these
                # native faces. Real descenders, accents and punctuation keep depth.
                depth=bottom-BASELINE
                if LETTERS[cell].isalpha() and abs(depth)<=2:
                    depth=0
                new_height=max(1,ascent+round(depth*scale))
                # The outgoing diagonals of the italic k leave extra white at
                # x-height. Keep their overhang while bringing the next glyph in.
                optical_advance=-4 if base_letter in ('k','ı') else 0
                step=max(1,round((advances[cell]+optical_advance)*scale))
                if base_letter=='ı':
                    # Protect the small exit stroke even on the 19px native face.
                    step=max(step,bearing+new_width+1)
                if ord('0')<=key<=ord('9'):
                    bearing+=(advance-step)//2
                    step=advance
                mask = mask.resize((new_width,new_height),Image.Resampling.LANCZOS)
            require(-128<=bearing<128 and -128<=ascent<128 and 0<step<256
                    and max(new_width,new_height)<128,'Font metrics exceed native limits')
            packed = encode_mask(mask)
            struct.pack_into('<4Bbb2B',header,at+4,
                1<<(new_width+1).bit_length(),1<<(new_height+1).bit_length(),
                new_width,new_height,bearing,ascent,step,flags)
            payload.extend(packed)
            payload.extend(bytes(-len(packed)%16))
            replaced += 1
        require(replaced >= 10,'Expected Latin letters or score digits')
    header.extend(payload)
    struct.pack_into('<I',header,12,len(header)-offset)
    return wrap_wesys(bytes(header), source[:8]) if source[3:8] == b'WESYS' else bytes(header)
