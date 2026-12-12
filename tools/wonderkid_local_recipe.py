"""Bounded, explicit image operations on locally supplied menu textures.

Recipes contain geometry/color parameters and original-art references, never
stock atlas pixels, encoded native bodies or opaque binary deltas.
"""
import hashlib
import math
from pathlib import Path
from PIL import Image, ImageChops, ImageDraw
from wonderkid_ui_codec import load_menu, replace_textures, require, wrap_wesys
from wonderkid_local_source import direct_file

def digest(data):
    return hashlib.sha256(data).hexdigest()

def box_tuple(value, size):
    require(isinstance(value,(tuple,list)) and len(value)==4 and all(isinstance(v,int) for v in value), 'Invalid recipe rectangle')
    l,t,r,b=value
    require(0 <= l < r <= size[0] and 0 <= t < b <= size[1], 'Recipe rectangle exceeds texture')
    return l,t,r,b

def region_box(region):
    l,t,r,b=region.box
    return math.floor(l),math.floor(t),math.ceil(r),math.ceil(b)

def color(value, channels):
    require(isinstance(value,list) and len(value)==channels and all(isinstance(v,int) and 0<=v<=255 for v in value), 'Invalid recipe color')
    return tuple(value)

def rectangle_mask(size, boxes):
    result=Image.new('L',size)
    draw=ImageDraw.Draw(result)
    for value in boxes:
        l,t,r,b=box_tuple(value,size);draw.rectangle((l,t,r-1,b-1),fill=255)
    return result

def rgb_mask(image, rgb):
    result=Image.new('L',image.size,255)
    for channel,value in zip(image.split()[:3],rgb):
        result=ImageChops.multiply(result,channel.point(lambda x,expected=value:255 if x==expected else 0))
    return result

def selected_mask(original, menu, index, operation):
    if 'regions' in operation:
        wanted=operation['regions'];require(isinstance(wanted,list) and len(wanted)<=4096,'Invalid recipe region mask')
        regions=[r for r in menu.regions if r.texture_index==index and r.index in wanted]
        require({r.index for r in regions}==set(wanted),'Recipe source regions changed')
        boxes=[region_box(r) for r in regions]
    else:
        boxes=operation.get('boxes',[[0,0,*original.size]])
    mask=rectangle_mask(original.size,boxes)
    excluded=operation.get('excludeRegions',[])
    if excluded:
        regions=[r for r in menu.regions if r.texture_index==index and r.index in excluded]
        require({r.index for r in regions}==set(excluded),'Recipe excluded regions changed')
        mask=ImageChops.subtract(mask,rectangle_mask(original.size,[region_box(r) for r in regions]))
    if operation.get('excludeBlackBoxes'):
        black=ImageChops.multiply(rectangle_mask(original.size,operation['excludeBlackBoxes']),rgb_mask(original,(0,0,0)))
        mask=ImageChops.subtract(mask,black)
    if 'clip' in operation:mask=ImageChops.multiply(mask,rectangle_mask(original.size,[operation['clip']]))
    return mask

def apply_texture(menu,index,operations,artwork_root,artwork):
    require(isinstance(operations,list) and 0<len(operations)<=512,'Invalid texture operations')
    original=menu.textures[index].image.convert('RGBA');result=original.copy()
    require(original.width*original.height<=32*1024*1024,'Texture pixel bound exceeded')
    for op in operations:
        kind=op.get('type')
        if 'region' in op:
            found=[r for r in menu.regions if r.name==op['region'] and r.texture_index==index]
            require(len(found)==1 and list(region_box(found[0]))==op['box'],'Named recipe region changed')
        if kind=='match-menu-pictogram':
            require(index==0 and original.size==(150,96) and op.get('region') in
                    ('matchMenuIcon-gamePlan','matchMenuIcon-generalSetting','matchMenuIcon-proceed'),
                    'Unexpected menu pictogram')
            # The original field, cog and ball are transparent cut-outs in an
            # opaque plate. Recover the symbol without its rounded container.
            mask=ImageChops.invert(original.getchannel('A').crop((21,5,129,91)))
            bounds=mask.getbbox()
            require(bounds is not None and bounds[0]>0 and bounds[1]>0 and
                    bounds[2]<mask.width and bounds[3]<mask.height,'Menu symbol exceeds interior')
            mask=mask.crop(bounds)
            mask.thumbnail((94,68),Image.Resampling.LANCZOS)
            piece=Image.new('RGBA',mask.size,(25,30,33,255))
            piece.putalpha(mask)
            result=Image.new('RGBA',original.size)
            result.paste(piece,((result.width-piece.width)//2,(result.height-piece.height)//2))
        elif kind=='paste':
            name=op['art'];require(name in artwork,'Unlisted original artwork')
            row=artwork[name];filename=direct_file(artwork_root,name);data=filename.read_bytes()
            require(len(data)==row['bytes'] and digest(data)==row['sha256'],'Original artwork changed')
            box=box_tuple(op['box'],original.size)
            with Image.open(filename) as image:
                require(image.format=='PNG' and image.size==(box[2]-box[0],box[3]-box[1]),'Original patch dimensions changed')
                result.paste(image.convert('RGBA'),box[:2])
        elif kind=='fill':
            box=box_tuple(op['box'],original.size);rgba=color(op['color'],4)
            patch=Image.new('RGBA',(box[2]-box[0],box[3]-box[1]),rgba)
            policy=op.get('alpha','fixed')
            if policy=='source-nonzero':patch.putalpha(original.crop(box).getchannel('A').point(lambda a:rgba[3] if a else 0))
            elif policy=='source':patch.putalpha(original.crop(box).getchannel('A'))
            else:require(policy=='fixed','Unknown fill alpha policy')
            result.paste(patch,box[:2])
        elif kind=='recolor':
            base=original if op.get('base','source')=='source' else result
            require(op.get('base','source') in ('source','current'),'Unknown recolor base')
            mask=ImageChops.multiply(selected_mask(original,menu,index,op),rgb_mask(base,color(op['from'],3)))
            mask=ImageChops.multiply(mask,base.getchannel('A').point(lambda a:255 if a>0 else 0))
            if 'matchAlpha' in op:mask=ImageChops.multiply(mask,base.getchannel('A').point(lambda a:255 if a==op['matchAlpha'] else 0))
            channels=list(result.split())
            for channel,value in zip(channels[:3],color(op['to'],3)):channel.paste(value,mask=mask)
            if 'alpha' in op:
                require(isinstance(op['alpha'],int) and 0<=op['alpha']<=255,'Invalid recolor alpha');channels[3].paste(op['alpha'],mask=mask)
            result=Image.merge('RGBA',channels)
        elif kind=='alpha':
            box=box_tuple(op['box'],original.size)
            require(isinstance(op['value'],int) and 0<=op['value']<=255,'Invalid alpha value')
            alpha=result.getchannel('A');alpha.paste(op['value'],box);result.putalpha(alpha)
        elif kind=='restore-source':
            box=box_tuple(op['box'],original.size);result.paste(original.crop(box),box[:2])
        else:raise ValueError('Unsupported image recipe operation')
    return result

def transform_member(source,record,artwork_root,artwork):
    require(len(source)==record['source']['bytes'] and digest(source)==record['source']['sha256'],'Installed CPK member differs from reviewed source')
    if record.get('nativeTransforms') in (['matchday-type-v1'], ['matchday-labels-v2']):
        from wonderkid_matchday_type import apply_type
        return apply_type(source,record,artwork_root,artwork)
    if record['member'] in ('eng/string/all.str', 'tur/string/all.str'):
        require(record.get('nativeTransforms') == ['matchday-tips-v1'] and not record.get('textures'), 'Unexpected string recipe')
        from wonderkid_matchday_tips import matchday_tips
        return matchday_tips(source, record['member'][:3])
    if record['member']=='common/menu/font/ext_fnt.bin':
        require(record.get('nativeTransforms')==['matchday-resource-glyphs'] and not record.get('textures'), 'Unexpected icon font recipe')
        from wonderkid_matchday_tips import resource_glyphs
        return resource_glyphs(source)
    menu=load_menu(source);images={}
    for texture in record.get('textures',[]):
        index=texture['index'];require(isinstance(index,int) and 0<=index<len(menu.textures) and index not in images,'Invalid recipe texture index')
        require(digest(menu.textures[index].tdxt)==texture['sourceSha256'],'Local native texture differs')
        images[index]=apply_texture(menu,index,texture['operations'],artwork_root,artwork)
    result=replace_textures(source,images,wrapped=True)
    # Small named transformations inspect the existing scalar structures. They
    # never insert/reorder native records or carry replacement stock bodies.
    for transform in record.get('nativeTransforms',[]):
        if transform=='match-selected-label-v1' and record['member']=='common/menu/general/matchMenu.bin':
            from wonderkid_ui_selection import patch_selected_label
            result,_=patch_selected_label(result,wrapped=True)
        elif transform=='pause-selected-and-centered-v1' and record['member']=='common/menu/general/pauseMenu.bin':
            from wonderkid_ui_pause_selection import patch_pause_ui
            result,_=patch_pause_ui(result,wrapped=True)
        elif transform=='matchday-ratings-layout' and record['member']=='common/menu/general/pauseMenu.bin':
            from wonderkid_matchday_layout import patch_timeline
            result=patch_timeline(result,'pauseMenu_playerStats')
        elif transform=='matchday-club-names' and record['member']=='common/menu/general/pauseMenu.bin':
            from wonderkid_matchday_layout import patch_timeline
            result=patch_timeline(result,'pauseMenuInfo')
        elif transform in ('dialog-ink-v1','list-ink-v1'):
            from wonderkid_ui_common import patch_vector_fill
            expected='common/menu/system/'+('cmnPartsComposite.bin' if transform=='dialog-ink-v1' else 'settingList.bin')
            require(record['member']==expected,'Unexpected native vector target')
            raw,_=patch_vector_fill(load_menu(result).raw,'cmnDialog_shape25' if transform=='dialog-ink-v1' else 'settingList_shape29')
            result=wrap_wesys(raw)
        elif transform=='native-footer-v1' and record['member']=='common/menu/system/cmnPartsComposite.bin':
            from wonderkid_ui_footer import patch_footer_background
            result,_=patch_footer_background(result,wrapped=True)
        elif (transform,record['member']) in (('matchday-lineup-layout','common/menu/licence/game2dPesEnter.bin'),('matchday-records-layout','common/menu/general/resultPlayerStats.bin')):
            from wonderkid_matchday_layout import patch_timeline
            result=patch_timeline(result,'game2d_memberFormation' if transform=='matchday-lineup-layout' else 'resultPlayerStats')
        elif transform=='opaque-choice-focus-v1' and record['member']=='common/menu/system/cmnPlate.bin':
            from wonderkid_matchday_layout import patch_timeline
            result=patch_timeline(result,'cmnPlateChoiceArea')
        elif transform=='scoreboard-clock-v1' and record['member']=='common/menu/licence/game2dPes.bin':
            from wonderkid_matchday_layout import patch_scoreboard_clock
            result=patch_scoreboard_clock(result)
        else:raise ValueError('Unsupported native recipe transform')
    check=load_menu(result)
    if record['member']=='common/menu/licence/game2dPes.bin' and record.get('nativeTransforms')==['scoreboard-clock-v1']:
        require(len(menu.regions)==len(check.regions)==28,'Clock region inventory changed')
        require([r for r in check.regions if r.index!=21]==[r for r in menu.regions if r.index!=21],
                'Clock transform changed another sampling region')
        clock=check.regions[21]
        require(clock.name==menu.regions[21].name=='game2dPes-socre-plateTime' and
                [(t.name,t.size) for t in check.textures]==[('tex000',(300,84)),('tex001',(5000,3000))] and
                clock.texture_index==1 and clock.texture_name=='tex001' and clock.raw_bounds==(5,1066,9724,1169),
                'Clock sampling region differs')
        # The native transform copies just these two plaques into a free atlas strip.
        atlas=images[1]
        atlas.paste(atlas.crop((723,480,833,528)),(11,534))
        atlas.paste(atlas.crop((2813,483,2863,531)),(4811,537))
    else:require(check.regions==menu.regions,'Recipe changed native sampling regions')
    for index,image in images.items():require(check.textures[index].image.tobytes()==image.tobytes(),'Local image round-trip differs')
    return result
