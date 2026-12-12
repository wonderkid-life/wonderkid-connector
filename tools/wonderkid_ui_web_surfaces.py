"""Native web-inspired surfaces, preserving existing dynamic white/black type.

The production composition is paper outside bounded ink content plates. The
all-light analytics proposal is deliberately not used until every native tab's
text color is verified. No glyph, AFP, layout or heat-density value is painted.
"""
from __future__ import annotations
import math
import numpy as np
from PIL import Image, ImageChops, ImageDraw
from wonderkid_ui_codec import require
from wonderkid_ui_pause import BOXES

PAPER = (244, 245, 243, 255)
WHITE = (255, 255, 255, 255)
INK = (21, 24, 27, 255)
LINE = (214, 219, 220, 255)
RED = (190, 24, 33, 255)


def bounds(region):
    l, t, r, b = region.box
    return math.floor(l), math.floor(t), math.ceil(r), math.ceil(b)


def outside_exact(before, after, boxes):
    mask = Image.new('L', before.size)
    d = ImageDraw.Draw(mask)
    for l, t, r, b in boxes:
        d.rectangle((l, t, r - 1, b - 1), fill=255)
    for channel in ImageChops.difference(before, after).split():
        require(ImageChops.subtract(channel, mask).getbbox() is None,
                'Pixels outside the surface allowlist changed')


def draw_pause_web_panel():
    image = Image.new('RGBA', (1920, 1080), PAPER)
    d = ImageDraw.Draw(image)
    # All six original pages share the same 1134x465 content bounds. Keep
    # their white native type on ink; paper supplies the surrounding space.
    d.rectangle((64, 30, 1855, 263), fill=INK)
    d.rectangle((356, 282, 1563, 800), fill=INK)
    d.rectangle((64, 986, 1855, 1049), fill=INK)
    return image


def apply_pause_web(image, menu):
    before = image.convert('RGBA')
    require(before.size == (2307, 1140), 'Unknown pause atlas')
    regions = {r.name: r for r in menu.regions}
    result = before.copy()
    edits = []
    for name, box in BOXES.items():
        require(name in regions and regions[name].texture_index == 1
                and bounds(regions[name]) == box, 'Pause region changed')
        l, t, r, b = box
        if name == 'pauseMenu-plate-info':
            patch = draw_pause_web_panel()
        else:
            selected = name.endswith('-1')
            patch = Image.new('RGBA', (r-l, b-t), RED if selected else WHITE)
            ImageDraw.Draw(patch).rectangle((0, 0, r-l-1, b-t-1),
                outline=RED if selected else LINE, width=1)
        result.paste(patch, (l, t))
        edits.append({'name': name, 'box': box, 'opaque': True})
    outside_exact(before, result, BOXES.values())
    return result, {'composition': 'paper outside bounded ink header, all-tab data card and footer',
        'variant': 'protected-native-white-type', 'edits': edits,
        'allNativeTextColorsUnchanged': True, 'outsideNamedRegionsExact': True,
        'sixNativePageBoundsCovered': [393, 329, 1526.984375, 794.0390625],
        'noTextOrIconsBaked': True, 'teamStatsInkPatchApplied': False}


def apply_common_web(image, menu):
    before = image.convert('RGBA')
    require(before.size == (123, 87), 'Unknown common plate atlas')
    # B is the dark-background class, not "selected". The observed records page uses
    # ChoiceAreaB for its whole data panes; red would be a misleading fill.
    targets = {
        'cmnHeadlineB-0': ((21, 24, 27), INK),
        'cmnPlateChoiceAreaB-0': ((22, 79, 209), INK),
        'cmnPlateChoiceAreaB-3': ((22, 79, 209), INK),
        'cmnPlateBasePopup-headLineBase': ((22, 79, 209), INK),
        'cmnPlateListHeaderB-3': ((0, 124, 106), INK),
        'cmnTextureFill-shortHeader': ((0, 124, 106), INK),
        'cmnPlateBasePopupB': ((21, 24, 27), INK),
        'cmnPlateBasePopupW-0': ((244, 245, 243), PAPER),
        'cmnPlateBasePopupW-1': ((244, 245, 243), PAPER),
        'cmnPlateBasePopupW-2': ((244, 245, 243), PAPER),
        'cmnPlateBasePopupW-3': ((244, 245, 243), PAPER),
    }
    result = before.copy()
    edits = []
    for region in menu.regions:
        if region.name not in targets:
            continue
        require(region.texture_index == 0, 'Common plate texture changed')
        box = bounds(region)
        old = np.array(before.crop(box))
        visible = old[:, :, 3] > 0
        expected, color = targets[region.name]
        require(np.all(old[:, :, :3][visible] == expected), 'Unreviewed common plate source')
        new = old.copy()
        new[visible] = color
        # Keep every transparent gutter/inset; only existing surface alpha is
        # made opaque to stop stadium detail leaking through native data panes.
        require(np.array_equal(new[~visible], old[~visible]), 'Transparent gutter changed')
        result.paste(Image.fromarray(new), box[:2])
        edits.append({'name': region.name, 'box': box, 'rgb': color[:3],
                      'existingVisiblePixelsOpaque': True, 'zeroAlphaPixelsExact': True})
    require(len(edits) == len(targets), 'Missing common surface')
    outside_exact(before, result, [e['box'] for e in edits])
    return result, {'edits': edits, 'outsideNamedRegionsExact': True,
        'darkAndLightNativeTextClassesPreserved': True, 'controllerAndStatusIconsNotInAtlas': True,
        'choiceAreaBIsObservedRecordsBodyNotRedSelection': True}


def draw_web_pitch(size=(330, 504)):
    require(tuple(size) == (330, 504), 'Native heatmap pitch dimensions changed')
    scale = 4
    w, h = size
    image = Image.new('RGBA', (w*scale, h*scale), (237, 243, 224, 255))
    d = ImageDraw.Draw(image)
    line = (82, 100, 77, 255)
    # Native grid is fixed to this UV. Field markings use the web's 68x105
    # geometry mapped to the same existing pixel rectangle, with no rotation
    # or movement of the native density overlay.
    xy = lambda x,y: (round((1+x*(w-2)/68)*scale), round((1+y*(h-2)/105)*scale))
    def rect(x1,y1,x2,y2): d.rectangle((*xy(x1,y1),*xy(x2,y2)), outline=line, width=scale)
    def circle(cx,cy,r,arc=None):
        box=(*xy(cx-r,cy-r),*xy(cx+r,cy+r))
        if arc is None: d.ellipse(box,outline=line,width=scale)
        else: d.arc(box,*arc,fill=line,width=scale)
    rect(0,0,68,105)
    d.line((xy(0,52.5),xy(68,52.5)),fill=line,width=scale)
    circle(34,52.5,9.15)
    rect(13.84,0,54.16,16.5); rect(24.84,0,43.16,5.5)
    rect(13.84,88.5,54.16,105); rect(24.84,99.5,43.16,105)
    angle=math.degrees(math.asin(5.5/9.15))
    circle(34,11,9.15,(angle,180-angle))
    circle(34,94,9.15,(180+angle,360-angle))
    for y in (11,52.5,94):
        x,yy=xy(34,y);d.ellipse((x-scale,yy-scale,x+scale,yy+scale),fill=line)
    return image.resize(size,Image.Resampling.LANCZOS)


def apply_team_result_web(image, menu):
    before=image.convert('RGBA'); old=np.array(before); new=old.copy()
    require(before.size==(1920,1080),'Team result atlas changed')
    mask=np.zeros(old.shape[:2],dtype=bool);boxes=[]
    for r in menu.regions:
        require(r.texture_index==0,'Team result texture changed')
        l,t,rr,b=bounds(r);mask[t:b,l:rr]=True;boxes.append((l,t,rr,b))
    selected=mask & np.all(old[:,:,:3]==(22,79,209),axis=2) & (old[:,:,3]>0)
    require(selected.any(),'Expected reviewed blue result frame')
    new[selected,:3]=LINE[:3]
    result=Image.fromarray(new)
    outside_exact(before,result,boxes)
    require(np.array_equal(new[:,:,3],old[:,:,3]),'Team result alpha changed')
    return result,{'blueDecorativeFramePixelsToNeutral':int(selected.sum()),
        'alphaExact':True,'allNonBluePixelsExact':True,'scoreSeparatorAndNativeTextPreserved':True}
