"""Author the FL27 match-opening surfaces as local CPK recipe operations."""
import hashlib
import math
import re
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont
from wonderkid_local_recipe import region_box, transform_member
from wonderkid_local_source import read_members
from wonderkid_ui_codec import load_menu
import wonderkid_matchday_type as typography

THEME = 'wonderkid-matchday-v16'
RECORDS = 'common/menu/general/resultPlayerStats.bin'
ICON_FONT = 'common/menu/font/ext_fnt.bin'
ROOT = Path(__file__).resolve().parents[1]
WORDMARK = 'branding/wonderkid-v1/logos/on-dark/wonderkid-512.png'
DISPLAY_FACE = 'installer/brand/BarlowCondensed-ExtraBoldItalic.ttf'
LABEL_FACE = 'installer/brand/BarlowSemiCondensed-SemiBoldItalic.ttf'
HUD = 'common/menu/general/game2d.bin'
ENTER = 'common/menu/licence/game2dPesEnter.bin'
SCORE = 'common/menu/licence/licenceTexturePes.bin'
GRID = 'common/menu/system/systemBgAnime_0_tex.bin'
HEADER = 'common/menu/system/cmnTexturePes.bin'
PAPER = (244, 245, 243, 255)
INK = (21, 24, 27, 248)
RED = (190, 24, 33, 255)
LINE = (139, 161, 157, 220)
LEVEL_COLORS = [(81, 168, 255), (98, 218, 207), (244, 245, 243), (255, 189, 84), (255, 93, 99)]
MENU_ICONS = {f'common/menu/general/matchMenuIcon_tex/matchMenuIcon_{n}.bin':n for n in
              ('gamePlan','generalSetting','highlight','matchCancel','playerRecord','proceed','replay','toTopmenu')}
REPLAY = 'common/menu/general/game2dReplay.bin'
PLAN = 'common/menu/general/gamePlan.bin'
FORM_MEMBERS = (PLAN,'eng/menu/system/cmnIcon.bin','tur/menu/system/cmnIcon.bin')
FORM_DIRECTIONS = ('up','up-right','right','down-right','down')
SUMMARY_PAPER = 'branding/wonderkid-game-ui-v1/match-summary-dots.png'


def form_tile(size,direction,selected=False,box=None):
    path=f'branding/wonderkid-discord/form-{direction}{"-selected" if selected else ""}.png'
    with Image.open(ROOT/path) as icon:
        icon=icon.convert('RGBA')
        icon=icon.crop(icon.getchannel('A').getbbox())
    left,top,right,bottom=box or (0,0,*size)
    side=min(right-left,bottom-top)
    icon=icon.resize((side,side),Image.Resampling.LANCZOS)
    tile=Image.new('RGBA',size)
    tile.paste(icon,(left+(right-left-side)//2,top+(bottom-top-side)//2))
    return tile,path


def statistics_panel():
    width,height=1208,519
    # A side light across the ink surface gives the numbers a quiet centre.
    # Draw at low resolution and filter once to preserve a continuous falloff.
    light=Image.new('RGB',(151,65))
    values=[]
    for y in range(light.height):
        for x in range(light.width):
            u,v=x/(light.width-1),y/(light.height-1)
            glow=max(0,1-((u+0.06)/0.92)**2-((v+0.16)/1.35)**2)
            values.append((round(22+13*glow),round(26+17*glow),round(30+18*glow)))
    light.putdata(values)
    panel=light.resize((width,height),Image.Resampling.BICUBIC)
    pen=ImageDraw.Draw(panel)
    pen.line((0,0,width-1,0),fill=(63,73,77),width=2)
    pen.line((0,height-1,width-1,height-1),fill=(40,46,49))
    return panel


def studio_panel():
    with Image.open(ROOT/SUMMARY_PAPER) as paper:
        assert paper.size == (1920,1080)
        im=paper.convert('RGBA')
    p=ImageDraw.Draw(im)
    p.rectangle((64,30,1855,263),fill=(21,24,27))
    im.paste(statistics_panel(),(356,282))
    # Match the native 50px action rail. Its glyphs are centred at y=1005.
    p.rectangle((64,980,1855,1029),fill=(21,24,27))
    return im


def menu_icon(name):
    # Dark silhouette and transparent cuts stay legible on both native tile states.
    s=4
    im=Image.new('RGBA',(150*s,96*s))
    p=ImageDraw.Draw(im)
    ink=(25,30,33,255); cut=(0,0,0,0)
    def polygon(points,color=ink): p.polygon([(x*s,y*s) for x,y in points],fill=color)
    def line(points,w=5,color=ink): p.line([(x*s,y*s) for x,y in points],fill=color,width=w*s)
    def oval(box,color=ink): p.ellipse(tuple(v*s for v in box),fill=color)
    if name in ('highlight','replay'):
        polygon([(39,19),(119,19),(110,76),(30,76)])
        polygon([(66,31),(92,47),(60,65)],cut)
        if name=='replay':
            for x in (43,101):
                for y in (26,43,60): polygon([(x,y),(x+7,y),(x+6,y+8),(x-1,y+8)],cut)
    elif name=='playerRecord':
        polygon([(42,12),(113,12),(101,83),(30,83)])
        oval((57,23,75,41),cut)
        polygon([(48,55),(52,47),(72,47),(77,55)],cut)
        for y,w in [(30,14),(41,11),(64,38)]: line([(47 if y==64 else 84,y),(47+w if y==64 else 84+w,y)],4,cut)
    elif name=='toTopmenu':
        line([(77,19),(48,19),(39,77),(66,77)],6)
        polygon([(60,44),(87,44),(89,30),(110,49),(81,68),(84,54),(58,54)])
    elif name=='matchCancel':
        polygon([(49,26),(60,21),(101,69),(89,75)])
        polygon([(97,20),(106,29),(51,76),(43,67)])
    else:
        raise ValueError('Unsupported authored menu symbol: '+name)
    return im.resize((150,96),Image.Resampling.LANCZOS)


def match_symbol(size,symbol):
    # Shared geometry is drawn large, then downsampled once for the packed slot.
    im=Image.new('RGBA',(240,240));p=ImageDraw.Draw(im)
    ink=(26,32,35,255);paper=(248,247,242,255)
    p.polygon([(59,25),(215,25),(182,214),(25,214)],fill=ink)
    triangle=lambda x,flip: [(x+32*flip,120),(x-18*flip,84),(x-18*flip,156)]
    if symbol.startswith('star'):
        pts=[(121+math.sin(i*math.pi/5)*(71 if i%2==0 else 31),
              122-math.cos(i*math.pi/5)*(71 if i%2==0 else 31)) for i in range(10)]
        p.polygon(pts,fill=(255,196,80) if symbol=='star-1' else (191,199,200))
    elif symbol=='camera':
        p.rectangle((66,90,140,152),fill=paper);p.polygon([(140,112),(170,91),(170,149),(140,132)],fill=paper)
        for x in (85,122):p.ellipse((x-16,57,x+16,89),fill=paper)
    elif symbol=='pause':
        for x in (89,131):p.rectangle((x,78,x+19,161),fill=paper)
    else:
        flip=-1 if symbol in ('back','previous') else 1
        for x in ([101,143] if symbol in ('fast','back') else [118]):p.polygon(triangle(x,flip),fill=paper)
        if symbol in ('next','previous'):
            x=120+42*flip;p.rectangle((x-5,82,x+5,158),fill=paper)
    return im.resize(size,Image.Resampling.LANCZOS)


def matchup():
    # FL27 mirrors the entire plate at draw time. All positions below are in display space.
    im = Image.new('RGBA', (1925,1080))
    p = ImageDraw.Draw(im)
    ink = (21,24,27,255)
    p.polygon([(64,338),(666,338),(616,402),(64,402)], fill=ink)
    mark = Image.open(ROOT/WORDMARK).convert('RGBA')
    mark = mark.crop(mark.getchannel('A').getbbox())
    mark.thumbnail((235,52),Image.Resampling.LANCZOS)
    im.alpha_composite(mark,(100,369-mark.height//2))
    p.polygon([(64,400),(1859,400),(1859,685),(1804,742),(64,742)],fill=ink)
    p.polygon([(1072,400),(1859,400),(1859,685),(1804,742),(907,742)],fill=(90,19,31,255))
    p.polygon([(601,400),(1351,400),(1211,742),(461,742)],fill=(41,47,52,255))
    p.polygon([(729,400),(1298,400),(1158,742),(589,742)],fill=(31,36,40,255))
    p.polygon([(979,400),(997,400),(852,742),(834,742)],fill=(185,32,48,255))
    p.polygon([(64,400),(498,400),(490,409),(64,409)],fill=(244,245,243,255))
    p.polygon([(1434,400),(1859,400),(1859,409),(1426,409)],fill=(236,54,71,255))
    face = ImageFont.truetype(str(ROOT/DISPLAY_FACE),57)
    for x,label in ((391,'HOME'),(1534,'AWAY')):
        p.text((x,483),label,font=face,fill=PAPER,anchor='ms')
    p.polygon([(562,742),(1374,742),(1290,850),(635,850)],fill=ink)
    p.line((652,849,1272,849),fill=(213,43,57,255),width=4)
    return im.transpose(Image.Transpose.FLIP_LEFT_RIGHT)


def lineup():
    im = Image.new('RGBA',(1922,1080))
    p = ImageDraw.Draw(im)
    p.rectangle((12,62,576,1023), fill=(21,24,27,255))
    p.rectangle((12,62,576,73),fill=RED)
    p.polygon([(12,74),(576,74),(576,192),(392,315),(12,315)],fill=(32,38,42,255))
    p.line((71,325,521,325),fill=LINE,width=2)
    p.rectangle((599,62,1853,1023), fill=(28,48,46,255))
    p.rectangle((599,62,1853,120), fill=(21,24,27,255))
    p.rectangle((599,62,608,120), fill=RED)
    p.text((634,61), 'XI', fill=PAPER, font=ImageFont.truetype(str(ROOT/DISPLAY_FACE),52))
    p.rectangle((635,143,1817,983),outline=LINE,width=3)
    p.arc((1043,-16,1409,307),0,180,fill=LINE,width=3)
    p.line((821,982,821,641,1629,641,1629,982),fill=LINE,width=3)
    p.line((1043,982,1043,859,1407,859,1407,982),fill=LINE,width=3)
    p.arc((1126,566,1324,710),205,335,fill=LINE,width=3)
    p.text((72,378),'SUBS',fill=PAPER,font=ImageFont.truetype(str(ROOT/DISPLAY_FACE),32))
    p.line((155,402,521,402),fill=(97,109,109,255),width=2)
    return im


def player_plate():
    im = Image.new('RGBA',(311,174))
    p = ImageDraw.Draw(im)
    p.rectangle((24,107,301,155),fill=(21,24,27,253))
    p.rectangle((24,107,76,155),fill=RED)
    return im


def extend_matchday(game, output, verification, records, files, art):
    sources = [{'member':name, 'archive':f'Data/dt20_{name[:3]}_x64.cpk' if name.startswith(('eng/','tur/'))
                else 'Data/dt11_x64.cpk'} for name in
               (HUD,ENTER,SCORE,GRID,HEADER,RECORDS,REPLAY,ICON_FONT,*FORM_MEMBERS,*MENU_ICONS,'common/menu/general/pauseMenu.bin',
                'eng/string/all.str','tur/string/all.str',*sorted(typography.MEMBERS))]
    contents = read_members(game, sources)
    digest = lambda value: hashlib.sha256(value).hexdigest()
    def descriptor(data):
        return {'bytes':len(data),'sha256':digest(data)}
    glyph_sheet, advances = typography.draw_sheet(ROOT/DISPLAY_FACE)
    glyph_sheet.save(output/typography.SHEET,optimize=True)
    art.append({'path':typography.SHEET, **descriptor((output/typography.SHEET).read_bytes()),
                'provenance':{'kind':'original-art','operation':'Rasterize the Wonderkid display face for native match typography',
                'inputs':[{'path':p,**descriptor((ROOT/p).read_bytes())} for p in (DISPLAY_FACE,'tools/wonderkid_matchday_type.py')]}})
    label_metrics = {}
    for cap in sorted(set(typography.LABEL_CAPS.values())):
        sheet, steps, space = typography.draw_labels(ROOT/LABEL_FACE, cap)
        relative = typography.label_sheet(cap)
        sheet.save(output/relative,optimize=True)
        label_metrics[cap] = steps, space
        art.append({'path':relative, **descriptor((output/relative).read_bytes()),
                    'provenance':{'kind':'original-art','operation':f'Rasterize match labels at {cap}px cap height',
                                  'inputs':[{'path':p,**descriptor((ROOT/p).read_bytes())}
                                            for p in (LABEL_FACE,'tools/wonderkid_matchday_type.py')]}})
    for source in sources:
        name = source['member']
        data = contents[source['archive'],name]
        record = next((r for r in records if r['member']==name),None)
        if record is None:
            record = {**source,'source':descriptor(data),'textures':[],'nativeTransforms':[]}
            records.append(record)
        menu = None if name.endswith('.str') or '/font/' in name else load_menu(data)
        def add(index,op):
            entry = next((t for t in record['textures'] if t['index']==index),None)
            if entry is None:
                entry = {'index':index,'sourceSha256':digest(menu.textures[index].tdxt),'operations':[]}
                record['textures'].append(entry)
            entry['operations'].append(op)
        def artwork(index,xy,image,label,inputs=()):
            relative = f'artwork/matchday-{label}.png'
            image.save(output/relative,optimize=True)
            script = Path(__file__)
            art.append({'path':relative, **descriptor((output/relative).read_bytes()),
                        'provenance':{'kind':'original-art','operation':'Draw the matchday '+label+' surface',
                                      'inputs':[{'path':p, **descriptor((ROOT/p).read_bytes())} for p in
                                                ['tools/'+script.name,*inputs]]}})
            x,y = xy
            add(index,{'type':'paste','box':[x,y,x+image.width,y+image.height],'art':relative})
        def region_art(r,im,label,inputs=()):
            box=region_box(r)
            assert im.size==(box[2]-box[0],box[3]-box[1])
            artwork(r.texture_index,box[:2],im,label,inputs)
        symbols={'game2d-quickMemberChange-icon-in':'in','game2d-quickMemberChange-icon-out':'out',
                 'pauseMenu-iconChange-0':'in','pauseMenu-iconChange-1':'out',
                 **{f'game2d-kickerSelect-star-{i}':f'star-{i}' for i in (0,1)},
                 **{f'game2dReplay-icon-{i}':s for i,s in enumerate(('play','pause','back','fast','previous','next','camera'))}}
        if name in (HUD,REPLAY,'common/menu/general/pauseMenu.bin'):
            for r in menu.regions:
                if r.name in symbols:
                    l,t,rr,b=region_box(r)
                    symbol=symbols[r.name]
                    if symbol in ('in','out'):
                        image,path=form_tile((rr-l,b-t),'up' if symbol=='in' else 'down',box=(2,2,rr-l-2,b-t-2))
                        region_art(r,image,r.name.lower(),[path])
                    else:
                        region_art(r,match_symbol((rr-l,b-t),symbol),r.name.lower())
        if name in MENU_ICONS:
            r=menu.regions[0]
            if MENU_ICONS[name] in ('gamePlan','generalSetting','proceed'):
                add(r.texture_index,{'type':'match-menu-pictogram','region':r.name,'box':list(region_box(r))})
            else:
                region_art(r,menu_icon(MENU_ICONS[name]),'menu-'+MENU_ICONS[name].lower())
        elif name in FORM_MEMBERS:
            # Replace the already-bound art in place. Slot 5 denotes unknown.
            for tex in record['textures']:
                for op in tex['operations']:
                    match=re.fullmatch(r'(?:gmPlan|cmn)IconCondition(Large)?-(\d+)',op.get('region',''))
                    if not match or op['type']!='paste': continue
                    large=bool(match[1]); slot=int(match[2]); selected=not large and slot>=6
                    state=(0,2,4)[slot] if large else slot-6 if selected else slot
                    if not large and slot==5:continue
                    index=tex['index']; region=menu.textures[index].image.crop(op['box'])
                    tile,path=form_tile(region.size,FORM_DIRECTIONS[state],selected,region.getchannel('A').getbbox())
                    target=output/op['art'];tile.save(target,optimize=True)
                    asset=next(a for a in art if a['path']==op['art'])
                    asset.update(**descriptor(target.read_bytes()),provenance={'kind':'original-art',
                        'operation':'Fit the Discord performance arrow to its native form slot',
                        'inputs':[{'path':p,**descriptor((ROOT/p).read_bytes())} for p in
                                  ('tools/wonderkid_matchday_art.py',path)]})
        elif name == REPLAY:
            pass
        elif name == ENTER:
            record['nativeTransforms']=['matchday-lineup-layout']
            artwork(0,(0,0),lineup(),'lineup',[DISPLAY_FACE])
            artwork(0,(1988,6),player_plate(),'player')
            artwork(1,(0,0),matchup(),'clubs',[DISPLAY_FACE,WORDMARK])
            add(1,{'type':'alpha','box':[2246,0,4208,1080],'value':0})
        elif name == 'common/menu/general/pauseMenu.bin':
            record['nativeTransforms']=['pause-selected-and-centered-v1','matchday-ratings-layout','matchday-club-names']
            region_art(next(r for r in menu.regions if r.name=='pauseMenu-plate-info'),studio_panel(),'studio-panel',[SUMMARY_PAPER])
        elif name == RECORDS:
            record['nativeTransforms']=['matchday-records-layout']
            # Recolor the existing pitch artwork without regenerating the frozen v6 base.
            r = next(r for r in menu.regions if r.name == 'resultPlayerStats-pitch')
            index = r.texture_index
            for old,new in [([237,243,224],[244,245,243]),([82,100,77],[92,105,104])]:
                add(index,{'type':'recolor','regions':[r.index],'base':'current','from':old,'to':new})
        elif name in typography.MEMBERS:
            face = name.rsplit('/',1)[-1].removesuffix('_fnt.bin')
            if face in typography.LABEL_CAPS:
                record['nativeTransforms']=['matchday-labels-v2']
                record['glyphAdvances'],record['spaceAdvance']=label_metrics[typography.LABEL_CAPS[face]]
            else:
                record['nativeTransforms']=['matchday-type-v1']
                record['glyphAdvances']=advances
        elif name == ICON_FONT:
            record['nativeTransforms']=['matchday-resource-glyphs']
        elif name == SCORE:
            # Both plates occupy one exported region. The left one appears beyond
            # the 16:9 edge while the right one sits under the native score text.
            add(0,{'type':'alpha','box':[0,0,1510,195],'value':0})
        elif name == GRID:
            for index in (2,6):
                add(index,{'type':'alpha','box':[0,0,*menu.textures[index].size],'value':0})
        elif name == HEADER:
            for r in menu.regions:
                if r.name=='cmnHeadline-0' or r.name.startswith('cmnPlateListHeader-'):
                    add(0,{'type':'fill','box':list(region_box(r)),
                           'color':list((153,23,36,255) if r.name=='cmnHeadline-0' else (65,39,46,255))})
        elif name == HUD:
            for level,color in enumerate(LEVEL_COLORS):
                r = next(r for r in menu.regions if r.name==f'game2d-attackDefenceLevel-{level}')
                old = [(255,44,80),(255,44,80),(204,204,204),(44,208,255),(255,68,68)][level]
                add(0,{'type':'recolor','regions':[r.index],'from':list(old),'to':list(color)})
        else:
            record['nativeTransforms'] = ['matchday-tips-v1']
        generated = transform_member(data,record,output,{a['path']:a for a in art})
        dest = verification/'livecpk'/name
        dest.parent.mkdir(parents=True,exist_ok=True)
        dest.write_bytes(generated)
        files[:] = [f for f in files if f['member']!=name]
        files.append({'member':name,**descriptor(generated)})
    records.sort(key=lambda r:r['member'])
    files.sort(key=lambda r:r['member'])
