"""Apply W 2027 identity and Discord-derived condition icons to a verified theme.

Reads the installed CPKs and a complete base candidate; writes a new candidate
only. Native regions, AFP animation/state selection and unrelated pixels stay
unchanged. This script never writes the game directory or the active package.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
from pathlib import Path
import re
import runpy
import shutil

import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageOps

from wonderkid_ui_codec import load_menu, replace_textures, require

ROOT = Path(__file__).resolve().parents[1]
THEMES = ROOT / '.local/wonderkid-ui'
ART = ROOT / 'branding/wonderkid-game-ui-v1'
GAME = Path(r'E:\SP Football Life 2027')
FINAL_THEME = 'wonderkid-v4-inplace-label'
STATES = ['excellent', 'good', 'normal', 'poor', 'bad']
COMMON = 'common/menu/system/cmnTexture.bin'
HUD = 'common/menu/licence/game2dPes.bin'
PLAN = 'common/menu/general/gamePlan.bin'
MATCH = 'common/menu/general/matchMenu.bin'
TITLE = 'common/menu/general/titlePressStart_tex/titlePressStart_pes.bin'
LANGUAGES = ['eng/menu/system/cmnIcon.bin', 'tur/menu/system/cmnIcon.bin']
HUD_BOXES = [(200,787,350,808), (2122,787,2272,808)]
# Inside the original flat logo panel; no surrounding artwork is touched.
TITLE_BOX = (864,85,1054,143)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def write_json(path, data):
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2)+'\n', encoding='utf-8', newline='\n')


def bounds(region):
    l,t,r,b = region.box
    return math.floor(l),math.floor(t),math.ceil(r),math.ceil(b)


def originals(members):
    cpk = runpy.run_path(str(ROOT/'tools/vendor/cpk/cpkread.py'))
    by_archive = {}
    for member in members:
        archive = 'dt11_x64.cpk' if member.startswith('common/') else f'dt20_{member[:3]}_x64.cpk'
        by_archive.setdefault(archive,set()).add(member)
    found = {}
    for archive, wanted in by_archive.items():
        with (GAME/'Data'/archive).open('rb') as stream:
            base,rows = cpk['toc'](stream)
            for row in rows:
                member = cpk['path_of'](row).replace('\\','/')
                if member not in wanted:
                    continue
                require(member not in found,'Duplicate original member')
                stream.seek(base+row['FileOffset'])
                blob = stream.read(row['FileSize'])
                if blob.startswith(b'CRILAYLA'):
                    blob = cpk['crilayla'](blob)
                found[member] = blob
    require(set(found)==set(members),'Original native member missing')
    return found


def art_image(relative):
    with Image.open(ART/relative) as source:
        result = source.convert('RGBA')
    box = result.getchannel('A').getbbox()
    require(box is not None,'Empty source artwork')
    return result.crop(box)


def place_logo(size, outlined=False, background=None, padding=1, center=False):
    canvas = Image.new('RGBA',size,background or (0,0,0,0))
    source = art_image(f'w2027/w2027-{"broadcast" if outlined else "plain"}-1024.png')
    fitted = ImageOps.contain(source,(size[0]-padding*2,size[1]-padding*2),Image.Resampling.LANCZOS)
    x = (size[0]-fitted.width)//2 if center else padding
    canvas.alpha_composite(fitted,(x,(size[1]-fitted.height)//2))
    return canvas


def condition_icon(original, state, selected, *, compact=False, large=False):
    expected = (0,0,21,21) if compact else (3,3,45,45) if large else (7,7,35,35)
    require(original.getchannel('A').getbbox()==expected,'Original icon optical bounds changed')
    source = art_image(f'forms/{"selected" if selected else "square"}/{state}-512.png')
    l,t,r,b = expected
    fitted = ImageOps.contain(source,(r-l,b-t),Image.Resampling.LANCZOS)
    result = Image.new('RGBA',original.size)
    result.alpha_composite(fitted,(l+(r-l-fitted.width)//2,t+(b-t-fitted.height)//2))
    return result


def patch_member(member, blob):
    menu = load_menu(blob)
    images, edits, previews = {}, [], []

    def patch(texture, box, label, draw, **metadata):
        if texture not in images:
            images[texture] = menu.textures[texture].image.copy()
        before = menu.textures[texture].image.crop(box)
        after = draw(before)
        require(after.size==before.size,'Patch changed native dimensions')
        images[texture].paste(after,box[:2])
        edits.append(dict(texture=texture,box=list(box),label=label,**metadata))
        previews.append((label,before,after))

    if member==COMMON:
        for name in ['cmnHeader-logo-0','cmnHeader-logo-2']:
            region = next(r for r in menu.regions if r.name==name)
            require(region.texture_index==0 and bounds(region) in [(0,84,270,126),(0,42,270,84)],'Header slot changed')
            patch(0,bounds(region),name,lambda old:place_logo(old.size,padding=2))
    elif member==HUD:
        require(menu.textures[1].size==(5000,3000),'HUD atlas size changed')
        for i,box in enumerate(HUD_BOXES):
            patch(1,box,f'broadcast-wordmark-{i}',lambda old:place_logo(old.size,outlined=True,padding=0))
    elif member==TITLE:
        require(menu.textures[0].size==(1920,1080),'Title atlas size changed')
        require(menu.regions[0].name=='titlePressStart-pes','Title region changed')
        # The logo's interior is flat #151515; retain the existing badge and art.
        patch(0,TITLE_BOX,'title-fl27-logo',lambda old:place_logo(old.size,background=(21,21,21,255),padding=4,center=True))
    elif member==PLAN or member in LANGUAGES:
        compact = member==PLAN
        prefix = 'gmPlanIconCondition' if compact else 'cmnIconCondition'
        matched = 0
        for region in menu.regions:
            if not region.name.startswith(prefix):
                continue
            large = 'Large-' in region.name
            index = int(region.name.rsplit('-',1)[1])
            if not large and index==5:
                continue  # Native unknown marker has different semantics.
            if large:
                require(index in (0,1,2),'Unexpected large condition index')
                state = STATES[[0,2,4][index]]
                selected = False
            else:
                require(index in (0,1,2,3,4,6,7,8,9),'Unexpected condition index')
                selected = index>=6
                state = STATES[index-6 if selected else index]
            box = bounds(region)
            expected_size = 21 if compact else 48 if large else 42
            require((box[2]-box[0],box[3]-box[1])==(expected_size,expected_size),'Condition slot size changed')
            require(region.texture_index==(1 if compact else 0),'Condition atlas index changed')
            patch(region.texture_index,box,region.name,
                  lambda old,s=state,a=selected,l=large:condition_icon(old,s,a,compact=compact,large=l),
                  state=state,selectedOverlay=selected,nativeIndex=index)
            matched += 1
        require(matched==(9 if compact else 12),'Incomplete native condition family')
    else:
        raise ValueError(member)

    changed_pixels = 0
    for index,image in images.items():
        allowed = np.zeros((image.height,image.width),dtype=bool)
        for edit in edits:
            if edit['texture']==index:
                l,t,r,b = edit['box']; allowed[t:b,l:r] = True
        before,after = np.asarray(menu.textures[index].image),np.asarray(image)
        difference = np.any(before!=after,axis=2)
        require(not np.any(difference & ~allowed),'Pixels outside reviewed rectangles changed')
        require(difference.any(),'No pixels changed')
        changed_pixels += int(difference.sum())

    packed = replace_textures(blob,images,wrapped=True)
    check = load_menu(packed)
    require(check.regions==menu.regions,'Native UV/region map changed')
    for texture in menu.textures:
        updated = check.textures[texture.index]
        if texture.index in images:
            require(updated.image.tobytes()==images[texture.index].tobytes(),'Native pixel roundtrip failed')
        else:
            require(updated.offset==texture.offset and updated.length==texture.length,'Unrelated descriptor changed')
            require(updated.tdxt==texture.tdxt,'Unrelated texture bytes changed')
    return packed,dict(member=member,beforeSha256=digest(blob),afterSha256=digest(packed),
                       edits=edits,changedPixels=changed_pixels,unchangedOutsideReviewedRectangles=True,
                       nativeRegionsAndAnimationPreserved=True,nativePixelRoundtripExact=True),previews


def preview(rows, destination):
    # Asset proof only, explicitly not an in-game screenshot.
    selected = [r for r in rows if r[0] in ['cmnHeader-logo-0','broadcast-wordmark-0','title-fl27-logo']]
    selected += [r for r in rows if r[0].startswith('gmPlanIconCondition-') and int(r[0].rsplit('-',1)[1])<5]
    sheet = Image.new('RGB',(1200,100+len(selected)*112),(244,245,243))
    draw = ImageDraw.Draw(sheet)
    font = ImageFont.truetype('C:/Windows/Fonts/bahnschrift.ttf',22)
    small = ImageFont.truetype('C:/Windows/Fonts/bahnschrift.ttf',17)
    draw.text((24,16),'W 2027 / Native doku değişiklikleri',fill=(21,24,27),font=font)
    draw.text((24,48),'Dosyadan çözümlenen önce / sonra; oyun içi ekran görüntüsü değildir.',fill=(82,96,102),font=small)
    draw.text((452,76),'Önce',fill=(82,96,102),font=small)
    draw.text((852,76),'Sonra',fill=(82,96,102),font=small)
    for index,(name,before,after) in enumerate(selected):
        y=100+index*112
        draw.text((24,y+36),name,fill=(21,24,27),font=small)
        for x,im in [(420,before),(820,after)]:
            back = Image.new('RGBA',(350,92),(34,40,43,255))
            if im.height<=21:
                factor=3
                im=im.resize((im.width*factor,im.height*factor),Image.Resampling.NEAREST)
            im=ImageOps.contain(im,(330,80),Image.Resampling.LANCZOS)
            back.alpha_composite(im,((350-im.width)//2,(92-im.height)//2))
            sheet.paste(back.convert('RGB'),(x,y))
    sheet.save(destination)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--base-candidate',default='wonderkid-v3',choices=['wonderkid-v3'])
    parser.add_argument('--candidate',default=FINAL_THEME,choices=[FINAL_THEME])
    parser.add_argument('--check',action='store_true',help='Build separately and compare with the final candidate without overwriting it')
    args=parser.parse_args()
    base=THEMES/'candidates'/args.base_candidate
    candidate=THEMES/'candidates'/args.candidate
    output=THEMES/'rebuild-check' if args.check else candidate
    raw_manifest=(base/'manifest.json').read_bytes()
    base_digest=digest(raw_manifest)
    manifest=json.loads(raw_manifest)
    require(manifest['sourceGameDir']==str(GAME) and manifest['nativeBuild']=='fl27-27.0.0.0'
            and manifest['themeId']=='wonderkid-v3','Unexpected base package identity')
    files={record['member']:record for record in manifest['files']}
    require(len(files)==17,'Base file set changed')
    data={}
    for member,record in files.items():
        require(re.fullmatch(r'common/menu/(?:system|general|licence)/[A-Za-z0-9_/]+\.bin',member)
                and 'camera' not in member.lower() and '..' not in member,'Unexpected base member path')
        blob=(base/'livecpk'/member).read_bytes()
        require(len(blob)==record['bytes'] and digest(blob)==record['sha256'],'Base asset integrity mismatch')
        data[member]=blob
    original_files=originals([TITLE,*LANGUAGES,MATCH])
    extra={member:blob for member,blob in original_files.items() if member!=MATCH}
    data.update(extra)
    output.mkdir(parents=True,exist_ok=True)
    proof,rows=[],[]
    for member in [COMMON,HUD,PLAN,TITLE,*LANGUAGES]:
        data[member],record,images=patch_member(member,data[member])
        proof.append(record); rows.extend(images)
    # V3's historical insertion-based text-color attempt blocks native loading.
    # Reconstruct this member on the original AFP, retaining all selected-button
    # pixels, then use the runtime-tested eight-byte in-place color correction.
    from wonderkid_ui_selection import patch_selected_label
    selected_textures={texture.index:texture.image for texture in load_menu(data[MATCH]).textures}
    original_match=load_menu(original_files[MATCH]).raw
    unselected=replace_textures(original_match,selected_textures,wrapped=True)
    data[MATCH],selection_audit=patch_selected_label(unselected,wrapped=True)
    require(selection_audit['addedAfpBytes']==0,'Selection helper must preserve AFP layout')
    manifest['themeId']=args.candidate
    manifest['files']=[]
    for member,blob in sorted(data.items()):
        filename=output/'livecpk'/member
        filename.parent.mkdir(parents=True,exist_ok=True)
        filename.write_bytes(blob)
        manifest['files'].append(dict(member=member,bytes=len(blob),sha256=digest(blob)))
    require(len(manifest['files'])==20,'Unexpected final file count')
    write_json(output/'manifest.json',manifest)
    write_json(output/'identity-edits.json',dict(schemaVersion=1,baseCandidate=args.base_candidate,
        baseManifestSha256=base_digest,manifestSha256=digest((output/'manifest.json').read_bytes()),
        assetRoot=str(ART.relative_to(ROOT)),files=proof,
        states=dict(enumerate(STATES)),unknownStatePreserved=True,
        nativeStateSelectionAndPulseAnimationsPreserved=True,cameraChanged=False,
        selectedLabelCorrection=selection_audit))
    write_json(output/'base-provenance.json',dict(baseCandidate=args.base_candidate,
        baseManifestSha256=base_digest,baseFiles=files,
        originalAdditions={member:digest(blob) for member,blob in extra.items()}))
    write_json(output/'selection-audit.json',selection_audit)
    write_json(output/'status.json',dict(status='awaiting-native-review',installed=False,
        scope='W 2027 branding and five form states; inherited v3 surfaces',
        runtimeVerified=False))
    preview(rows,output/'identity-before-after.png')
    if args.check:
        require((output/'manifest.json').read_bytes()==(candidate/'manifest.json').read_bytes(),
                'Rebuilt manifest differs from the tested candidate')
        for member,blob in data.items():
            require(blob==(candidate/'livecpk'/member).read_bytes(),'Rebuilt asset differs from tested candidate')
    else:
        shutil.copyfile(output/'identity-before-after.png',ART/'native-before-after.png')
    print(json.dumps(dict(candidate=str(output),files=len(data),
                         changedMembers=len(proof),editedRegions=sum(len(row['edits']) for row in proof),
                         selectedLabelChanged=True,rebuildMatchesTestedCandidate=bool(args.check),
                         manifestSha256=digest((output/'manifest.json').read_bytes())),indent=2))


if __name__=='__main__':
    main()
