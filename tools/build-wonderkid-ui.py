"""Build native Wonderkid UI surfaces from the user's FL27 files.

Interface surfaces are code-native drawings; the architectural background is
original Imagegen artwork. Neither bakes a screenshot or dynamic UI content.
Native atlas dimensions and sampling regions are retained by the codec.
"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageChops, ImageOps
import json, hashlib, sys
import math
from functools import lru_cache

ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'.local/wonderkid-ui'
TEXTURES=OUT/'textures'
THEME_ID='wonderkid-v3'
BACKGROUND_ARTWORK=ROOT/'integrations/wonderkid-ui/artwork/pavilion-v3-header-safe.png'
PALETTE=dict(paper='#f4f5f3', ink='#15181b', concrete='#dfe3e4', muted='#526066',
             red='#be1821', blue='#164fd1', teal='#007c6a', violet='#6930c3', orange='#b74800')

def rgb(value,alpha=255):
    v=PALETTE.get(value,value).lstrip('#')
    return tuple(int(v[i:i+2],16) for i in (0,2,4))+(alpha,)

def background(size=(1920,1080)):
    # Original Imagegen architectural artwork. Only native-size packaging is
    # performed here; fit preserves its aspect ratio rather than stretching it.
    with Image.open(BACKGROUND_ARTWORK) as source:
        return ImageOps.fit(source.convert('RGBA'),size,method=Image.Resampling.LANCZOS,
                            centering=(.5,.5))

def save_texture(name,image):
    TEXTURES.mkdir(parents=True,exist_ok=True)
    image.save(TEXTURES/name)

def build_backgrounds():
    bg=background()
    for stem in ['systemBgDefaultMenu']+[f'systemBgCrossfade_{i}' for i in range(4)]:
        save_texture(stem+'__tex000.png',bg)
    bg.convert('RGB').save(OUT/'background-preview.png')
    (OUT/'design.json').write_text(json.dumps(dict(name='Wonderkid',palette=PALETTE,
        body='PES native font retained for Unicode/controller labels',wordmark='Bahnschrift',
        textureDimensions='Original dimensions, original UV regions; no camera/layout/aspect patches',
        contentSafeArea=[.25,.06,.84,.85],
        direction='White concrete pavilion, shaded charcoal wall, single physical red recess; square native panels',
        backgroundArtwork=BACKGROUND_ARTWORK.relative_to(ROOT).as_posix(),
        backgroundSourceSha256=hashlib.sha256(BACKGROUND_ARTWORK.read_bytes()).hexdigest(),
        backgroundGeneration='Built-in Imagegen; original prompt stored beside source PNG',
        backgroundFit='Aspect-preserving Lanczos fit to native 1920x1080; no decorative color overlays',
        invariants=['status icons','radar icons','replay controls','camera','native match data']),indent=2),encoding='utf8')

@lru_cache(maxsize=40)
def original_menu(stem):
    import runpy
    from wonderkid_ui_codec import load_menu
    cpk=runpy.run_path(str(ROOT/'tools/vendor/cpk/cpkread.py'))
    with Path(r'E:\SP Football Life 2027\Data\dt11_x64.cpk').open('rb') as f:
        base,rows=cpk['toc'](f)
        matches=[r for r in rows if Path(cpk['path_of'](r)).stem==stem]
        assert len(matches)==1,stem
        row=matches[0];f.seek(base+row['FileOffset']);blob=f.read(row['FileSize'])
        if blob.startswith(b'CRILAYLA'):blob=cpk['crilayla'](blob)
    return load_menu(blob)

def source_texture(stem,index):
    return original_menu(stem).textures[index].image.copy()

def source_regions(stem):
    return [dict(name=r.name,texture=r.texture_index,box=r.box) for r in original_menu(stem).regions]

def box_bounds(region,size):
    a,b,c,d=region['box']
    return (max(0,math.floor(a)),max(0,math.floor(b)),min(size[0],math.ceil(c)),min(size[1],math.ceil(d)))

def draw_button(size,accent='red',selected=False,solid=True):
    w,h=size
    fill=rgb(accent if selected else 'paper')
    if selected and not solid:
        fill=tuple(round(a*.13+b*.87) for a,b in zip(rgb(accent)[:3],rgb('paper')[:3]))+(255,)
    im=Image.new('RGBA',size,fill);d=ImageDraw.Draw(im)
    # Full-height web-style selection. The corresponding native AFP text state
    # is patched to white by the label helper; idle text remains native black.
    if selected and solid:
        darker=tuple(round(v*.82+21*.18) for v in rgb(accent)[:3])+(255,)
        d.polygon([(w*.91,0),(w,0),(w,h),(w*.84,h)],fill=darker)
    else:
        d.rectangle((0,0,w-1,h-1),outline=rgb('concrete'),width=max(1,round(h/60)))
        d.polygon([(w*.94,0),(w,0),(w,h),(w*.86,h)],fill=rgb('#e9edec'))
        if selected:d.rectangle((0,0,max(2,round(h*.035)),h),fill=rgb(accent))
    return im

def draw_pitch(size,*,dark=False):
    # Same pitch palette as the web heatmap. Native overlay coordinates remain.
    w,h=size
    im=Image.new('RGBA',size,rgb('ink') if dark else (237,243,224,255));d=ImageDraw.Draw(im)
    color=rgb('muted') if dark else (82,100,77,255)
    line=max(1,round(w/330))
    def rect(coords):d.rectangle(tuple(round(v) for v in coords),outline=color,width=line)
    def path(coords):d.line([(round(x),round(y)) for x,y in coords],fill=color,width=line)
    rect((1,1,w-2,h-2));path(((0,h/2),(w,h/2)))
    cx,cy=w/2,h/2;rr=w*(9.15/68)
    d.ellipse((cx-rr,cy-rr,cx+rr,cy+rr),outline=color,width=line)
    for flip in [False,True]:
        yy=lambda y:h-y if flip else y
        rect((w*(13.84/68),min(yy(0),yy(h*16.5/105)),w*(54.16/68),max(yy(0),yy(h*16.5/105))))
        rect((w*(24.84/68),min(yy(0),yy(h*5.5/105)),w*(43.16/68),max(yy(0),yy(h*5.5/105))))
        y=yy(h*11/105);d.ellipse((cx-line,y-line,cx+line,y+line),fill=color)
    return im

def paint_named(stem,regions,recipe):
    changed={};audit=[]
    for region in regions:
        if region['name'] not in recipe:continue
        idx=region['texture']
        if idx not in changed:changed[idx]=source_texture(stem,idx)
        im=changed[idx];bounds=box_bounds(region,im.size)
        x,y,r,b=bounds;patch=recipe[region['name']]((r-x,b-y))
        im.paste(patch,(x,y))
        audit.append(dict(stem=stem,texture=idx,region=region['name'],bounds=bounds))
    for idx,im in changed.items():save_texture(f'{stem}__tex{idx:03}.png',im)
    return audit

def wordmark(size):
    w,h=size;im=Image.new('RGBA',size,(0,0,0,0));d=ImageDraw.Draw(im)
    font=ImageFont.truetype(r'C:\Windows\Fonts\bahnschrift.ttf',max(12,round(h*.92)))
    label='Wonderkid';bbox=d.textbbox((0,0),label,font=font)
    while bbox[2]-bbox[0]>w-h*.35:
        font=ImageFont.truetype(r'C:\Windows\Fonts\bahnschrift.ttf',font.size-1);bbox=d.textbbox((0,0),label,font=font)
    d.polygon([(0,h*.15),(h*.16,h*.15),(h*.07,h*.9),(0,h*.9)],fill=rgb('red'))
    d.text((h*.25,(h-(bbox[3]-bbox[1]))/2-bbox[1]),label,font=font,fill=rgb('paper'))
    return im

def draw_pause_panel(size):
    w,h=size;im=Image.new('RGBA',size,rgb('ink',245));d=ImageDraw.Draw(im)
    # Fixed outer frame only; no fake statistics, lines or titles baked in.
    d.rectangle((0,0,w-1,h-1),outline=rgb('muted'),width=max(1,round(w/960)))
    d.rectangle((0,0,w-1,max(2,round(h*.004))),fill=rgb('blue'))
    d.polygon([(w*.95,0),(w,0),(w,h*.07)],fill=rgb('teal'))
    return im

def draw_pause_button(size,selected=False):
    # Keep the proven light selected state until a per-component native text
    # color patch is validated; the active Kick Off state is separately themed.
    return draw_button(size,'blue',selected,solid=False)

def build_named_graphics():
    regions={key:source_regions(key.split('/')[-1]) for key in ['system/cmnTexture','general/matchMenu','general/pauseMenu','general/resultPlayerStats']}
    audit=[]
    audit+=paint_named('cmnTexture',regions['system/cmnTexture'],{
        'cmnHeader-logo-2':wordmark,'cmnHeader-logo-0':wordmark})
    audit+=paint_named('matchMenu',regions['general/matchMenu'],{
        'matchMenu-plate-plate-4-0':lambda s:draw_button(s,'red'),
        'matchMenu-plate-plate-4-1':lambda s:draw_button(s,'red',True)})
    recipe={'pauseMenu-plate-info':draw_pause_panel}
    for name in ['pauseMenu-plate-plate-3-0','pauseMenu-plate-plate-3-1','pauseMenu-plate-plate-4-0','pauseMenu-plate-plate-4-1']:
        recipe[name]=lambda s,n=name:draw_pause_button(s,n.endswith('-1'))
    audit+=paint_named('pauseMenu',regions['general/pauseMenu'],recipe)
    audit+=paint_named('resultPlayerStats',regions['general/resultPlayerStats'],{
        'resultPlayerStats-pitch':draw_pitch})
    gp=source_regions('gamePlan')
    audit+=paint_named('gamePlan',gp,{
        'gmPlanGameField':lambda s:draw_pitch(s,dark=True),
        'gmPlanGameField-ts':lambda s:draw_pitch(s,dark=True),
        'gmPlan-mainChoicePlate-0':lambda s:draw_button(s,'teal'),
        'gmPlan-mainChoicePlate-1':lambda s:draw_button(s,'teal',True,solid=False)})
    # Guard native controller/status glyphs and other neighboring UV regions.
    for stem,index in sorted({(r['stem'],r['texture']) for r in audit}):
        before=source_texture(stem,index)
        after=Image.open(TEXTURES/f'{stem}__tex{index:03}.png').convert('RGBA')
        allowed=Image.new('L',before.size,0);mask=ImageDraw.Draw(allowed)
        for edit in audit:
            if (edit['stem'],edit['texture'])==(stem,index):
                l,t,r,b=edit['bounds'];mask.rectangle((l,t,r-1,b-1),fill=255)
        for channel in ImageChops.difference(before,after).split():
            assert ImageChops.subtract(channel,allowed).getbbox() is None,(stem,index)
    (OUT/'native-icon-preservation.json').write_text(json.dumps(dict(
        unchangedOutsideNamedRegions=True,atlases=len({(r['stem'],r['texture']) for r in audit}),
        edits=audit),indent=2),encoding='utf8')
    (OUT/'texture-edits.json').write_text(json.dumps(audit,indent=2),encoding='utf8')

def build_controls_preview():
    # Separate labelled component study. No screenshot is edited and none of
    # these example labels is baked into the native game textures.
    from wonderkid_ui_music import music_cap,music_strip,music_speaker,BOXES
    scale=3
    preview=Image.new('RGBA',(1080*scale,300*scale),rgb('ink'))
    d=ImageDraw.Draw(preview)
    font=lambda n:ImageFont.truetype(r'C:\Windows\Fonts\bahnschrift.ttf',n*scale)
    d.text((30*scale,20*scale),'Wonderkid / Bileşen önizlemesi',font=font(20),fill=rgb('paper'))
    for x,selected in [(30,False),(550,True)]:
        button=draw_button((500*scale,78*scale),'red',selected)
        preview.alpha_composite(button,(x*scale,65*scale))
        label='Kick Off';box=d.textbbox((0,0),label,font=font(25))
        d.text(((x+250)*scale-(box[2]-box[0])/2,88*scale),label,font=font(25),fill=rgb('paper' if selected else 'ink'))
    bar=Image.new('RGBA',(1020,51))
    cap=music_cap();strip=music_strip().resize((960,51),Image.Resampling.NEAREST)
    bar.alpha_composite(cap,(0,0));bar.alpha_composite(strip,(30,0))
    bar.alpha_composite(cap.transpose(Image.Transpose.FLIP_LEFT_RIGHT),(990,0))
    speaker=music_speaker(source_texture('cmnTexture',0).crop(BOXES['cmnBgmBar-2']))
    bar.alpha_composite(speaker,(25,5))
    preview.alpha_composite(bar.resize((1020*scale,51*scale),Image.Resampling.LANCZOS),(30*scale,180*scale))
    d.text((110*scale,194*scale),'Çalan şarkı',font=font(18),fill=rgb('paper'))
    artist='Sanatçı';box=d.textbbox((0,0),artist,font=font(18))
    d.text((1015*scale-(box[2]-box[0]),194*scale),artist,font=font(18),fill=rgb('paper'))
    d.text((30*scale,257*scale),'Tasarım örneği; oyun içi ekran görüntüsü değildir.',font=font(14),fill=rgb('concrete'))
    preview.resize((1080,300),Image.Resampling.LANCZOS).convert('RGB').save(OUT/'controls-preview.png')

def antialias(draw):
    def render(size=(1920,1080),*args,**kwargs):
        large=draw((size[0]*4,size[1]*4),*args,**kwargs)
        return large.resize(size,Image.Resampling.LANCZOS)
    return render

# Preserve original atlas pixels elsewhere; supersample only new vector graphics.
wordmark=antialias(wordmark)
draw_pitch=antialias(draw_pitch)
draw_pause_panel=antialias(draw_pause_panel)
draw_button=antialias(draw_button)

def assemble(candidate=False):
    from wonderkid_ui_codec import load_menu,replace_textures,wrap_wesys
    from wonderkid_ui_selection import patch_selected_label
    from importlib.util import spec_from_file_location,module_from_spec
    spec=spec_from_file_location('cpk',ROOT/'tools/vendor/cpk/cpkread.py');cpk=module_from_spec(spec);spec.loader.exec_module(cpk)
    game=Path(r'E:\SP Football Life 2027')
    package=OUT/'candidates'/THEME_ID if candidate else OUT
    package.mkdir(parents=True,exist_ok=True)
    images={}
    for file in sorted(TEXTURES.glob('*.png')):
        stem,tex=file.stem.rsplit('__tex',1);images.setdefault(stem,{})[int(tex)]=file
    files=[];roundtrips=[]
    with (game/'Data/dt11_x64.cpk').open('rb') as f:
        base,rows=cpk.toc(f)
        for row in rows:
            member=cpk.path_of(row);stem=Path(member).stem
            if stem not in images:continue
            f.seek(base+row['FileOffset']);blob=f.read(row['FileSize'])
            if blob.startswith(b'CRILAYLA'):blob=cpk.crilayla(blob)
            source=load_menu(blob)
            replacements={idx:Image.open(file).convert('RGBA') for idx,file in images[stem].items()}
            # Ignore byte-identical atlases rather than producing redundant overrides.
            replacements={idx:im for idx,im in replacements.items() if im.tobytes()!=source.textures[idx].image.tobytes()}
            if not replacements:continue
            result=replace_textures(blob,replacements,wrapped=True)
            if stem=='matchMenu':
                result,selection=patch_selected_label(result,wrapped=True)
                (package/'selection-audit.json').write_text(json.dumps(selection,indent=2),encoding='utf8')
            check=load_menu(result)
            assert source.regions==check.regions,member
            for idx,im in replacements.items():
                assert check.textures[idx].image.tobytes()==im.tobytes(),member
            dest=package/'livecpk'/member;dest.parent.mkdir(parents=True,exist_ok=True);dest.write_bytes(result)
            files.append(dict(member=member,bytes=len(result),sha256=hashlib.sha256(result).hexdigest()))
            roundtrips.append(dict(member=member,textures=sorted(replacements),regionsPreserved=True,pixelsVerified=True))
    # Common vector/sliced-window package is produced independently and audited.
    for file in sorted((OUT/'vector').rglob('*.bin')):
        member=file.relative_to(OUT/'vector').as_posix()
        if not member.startswith('common/menu/'):continue
        assert 'camera' not in member.lower()
        blob=file.read_bytes();menu=load_menu(blob)
        if not menu.wrapped:blob=wrap_wesys(blob)
        dest=package/'livecpk'/member;dest.parent.mkdir(parents=True,exist_ok=True);dest.write_bytes(blob)
        assert member not in [r['member'] for r in files]
        files.append(dict(member=member,bytes=len(blob),sha256=hashlib.sha256(blob).hexdigest()))
    assert files and all('camera' not in r['member'].lower() for r in files)
    manifest=dict(schemaVersion=1,enabled=True,themeId=THEME_ID,nativeBuild='fl27-27.0.0.0',sourceGameDir=str(game),files=files)
    (package/'manifest.json').write_text(json.dumps(manifest,indent=2),encoding='utf8')
    (package/'build-verification.json').write_text(json.dumps(roundtrips,indent=2),encoding='utf8')
    if candidate:
        import shutil
        for filename in ['background-preview.png','controls-preview.png','design.json','texture-edits.json','native-icon-preservation.json','music-audit.json','music-before-after.png']:
            shutil.copyfile(OUT/filename,package/filename)
        shutil.copyfile(OUT/'vector/audit.json',package/'shared-corners-audit.json')
        (package/'status.json').write_text(json.dumps(dict(status='awaiting-native-preview',installed=False,
            required=['Native selected-label white and cursor reset','Now-playing text readability','Kick Off player models at 2, 8 and 18 seconds']),indent=2),encoding='utf8')
    print('Built',len(files),'native menu overrides. Pixel roundtrips and UV bounds verified.')

if __name__=='__main__':
    OUT.mkdir(parents=True,exist_ok=True)
    build_backgrounds()
    build_named_graphics()
    from wonderkid_ui_music import build as build_music
    build_music()
    build_controls_preview()
    if '--assemble' in sys.argv or '--candidate' in sys.argv:assemble(candidate='--candidate' in sys.argv)
    print('Wonderkid background fitted to native 1920x1080; original aspect ratio preserved.')
