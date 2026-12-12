"""Replace FL27 loading tips in the two match-owned localization overlays."""
import struct

from PIL import Image, ImageDraw

from wonderkid_ui_codec import require, unwrap_wesys, wrap_wesys


# FL27 indexes the title and body independently. Use a common section label
# and rotate complete standalone notes through all native body IDs.
TITLE_RANGES = {
    'Tip1C': ((107,221),(337,349),(366,386),(396,397),(410,426),(434,435),
              (438,447),(449,485),(518,540),(548,548),(550,550),(552,552),
              (554,554),(556,556),(558,558),(560,560)),
    'Tip2C': ((54,92),(133,154),(185,254),(325,326),(340,353),(382,392)),
}
NOTES = {
    'eng': ('Career notebook', (
        'Check your \ue0f7 energy before training and your \ue0f8 prep actions before planning the week.',
        'Open Game Plan before kick-off to check where your player lines up.',
        'Starting on the bench? Watch for your number. Control passes to you when you come on.',
        'After the final whistle, return to your career to see your match rating and statistics.',
        'Your heatmap shows where you spent time on the pitch. Compare it with your starting position.',
        'Check the league table before your next fixture to see where both clubs stand.',
    )),
    'tur': ('Kariyer defteri', (
        'Antrenmandan önce \ue0f7 enerjini, haftayı planlamadan önce kalan \ue0f8 hazırlık hakkını kontrol et.',
        'Başlama vuruşundan önce Oyun Planı ekranını açarak sahadaki yerini görebilirsin.',
        'Yedek kulübesinde misin? Numaranı takip et. Oyuna girdiğinde kontrol sana geçer.',
        'Son düdükten sonra maç puanını ve istatistiklerini görmek için kariyerine dön.',
        'Isı haritan sahada en çok nerede zaman geçirdiğini gösterir. Başlangıç pozisyonunla karşılaştır.',
        'Bir sonraki maçtan önce iki kulübün de sıralamasını lig tablosunda görebilirsin.',
    )),
}


def matchday_tips(source, language):
    raw = bytearray(unwrap_wesys(source))
    title, notes = NOTES[language]
    found = set()
    for i in range(struct.unpack_from('<I', raw)[0]):
        offset, size, key = struct.unpack_from('<III', raw, 8 + 12*i)
        group = raw[key:raw.index(0,key)].decode('ascii')
        if group not in (*TITLE_RANGES, 'All1C'):
            continue
        found.add(group)
        count, = struct.unpack_from('<I', raw, offset)
        pool = offset + 8 + 12*count
        shared = {}
        for j in range(count):
            row = offset + 8 + 12*j
            ident, length, _, ptr = struct.unpack_from('<IHHI', raw, row)
            if group == 'All1C':
                if ident != 315:
                    continue
                text = 'Wonderkid'
                start = offset + ptr
                previous = bytes(raw[start:start+length-1]).decode('utf-8')
                require(previous in ('Game Tips', 'Oyun İpuçları'), 'Unexpected loading heading')
            else:
                is_title = any(low <= ident <= high for low,high in TITLE_RANGES[group])
                text = title if is_title else notes[ident % len(notes)]
                start = shared.get(text, pool)
            value = text.encode('utf-8') + b'\0'
            require(start >= offset + 8 + count*12 and start + len(value) <= offset + size,
                    'Loading tip outside its string group')
            if group != 'All1C' and text not in shared:
                shared[text] = start
                pool += len(value)
            raw[start:start+len(value)] = value
            struct.pack_into('<HHI', raw, row+4, len(value), len(text), start-offset)
    require(found == {'All1C', *TITLE_RANGES}, 'Missing FL27 tip group')
    return wrap_wesys(raw, source[:8]) if source[3:8] == b'WESYS' else bytes(raw)


def resource_glyphs(source):
    """Add two private-use glyphs without replacing any native controller icon."""
    raw = unwrap_wesys(source)
    offset, size = struct.unpack_from('<II', raw, 8)
    font = bytearray(raw[offset:])
    count, table = struct.unpack_from('<II', font, 12)
    require(offset + size == len(raw) and font[:4] == b'WFNT' and count == 139 and table == 32,
            'Unexpected FL27 extended font')
    first = table + 16*count
    require(struct.unpack_from('<I',font,table+12)[0] == first, 'Unexpected extended glyph table')
    header, body = font[:first], font[first:]
    for i in range(count):
        pos = table + 16*i
        key, = struct.unpack_from('<I',header,pos)
        require(key < 0xee83b7, 'Resource character conflicts with an existing glyph')
        pointer, = struct.unpack_from('<I',header,pos+12)
        struct.pack_into('<I',header,pos+12,pointer+32)
    struct.pack_into('<I',header,12,count+2)
    # From the career HUD resourceIcon('energy') and preparationIcon() symbol
    # state. No balance is implied by a cost-free, three-slot pictogram.
    for char, width, color in [('\ue0f7',36,(255,206,114,255)),('\ue0f8',54,(216,230,238,255))]:
        supersample=4
        glyph=Image.new('RGBA',(width*supersample,36*supersample))
        pen=ImageDraw.Draw(glyph)
        if width==36:
            coords=[(13,2),(4,14),(11,14),(10,22),(20,9),(13,9),(13,2)]
            pts=[(round(x*6),round(y*6)) for x,y in coords]
            pen.line(pts,fill=color,width=11,joint='curve')
        else:
            for i in range(3):
                x=4.27534+11*i
                pts=[(x,4),(x+8,4),(x+8-0.21256*12,16),(x-0.21256*12,16)]
                pen.polygon([(round(a*6),round(b*6+12)) for a,b in pts],fill=color)
        # WFNT stores channels in RGBA order. The warm energy accent is
        # visibly blue in-game if encoded like the native video backbuffer.
        pixels=glyph.resize((width,36),Image.Resampling.LANCZOS).tobytes('raw','RGBA')
        pointer=first+32+len(body)
        header.extend(struct.pack('<I8BI',int.from_bytes(char.encode(),'big'),64,64,width,36,2,28,width+4,0,pointer))
        body.extend(pixels)
    file=bytearray(raw[:offset])+header+body
    struct.pack_into('<I',file,12,len(file)-offset)
    return wrap_wesys(bytes(file),source[:8]) if source[3:8]==b'WESYS' else bytes(file)
