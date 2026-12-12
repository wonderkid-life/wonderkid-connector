"""Restyle the native now-playing toast without changing its text or behavior.

cmnPartsHud imports three cmnBgmBar sprites from cmnTexture. The 30x51 cap
and 6x51 stretch strip carry the panel; the 42x42 sprite is its speaker icon.
Only those source UVs change. The helper composites onto the generated atlas so
the separate Wonderkid wordmark changes are retained.
"""
from __future__ import annotations

import hashlib
import json
import math
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw

from wonderkid_ui_codec import load_menu, replace_textures, require
from wonderkid_ui_common import original_assets

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / '.local/wonderkid-ui'
MEMBER = 'common/menu/system/cmnTexture.bin'
TEXTURE_NAME = 'cmnTexture__tex000.png'
INK = (21, 24, 27, 255)
FRAME = (112, 121, 126, 255)
PAPER = (244, 245, 243, 255)
BOXES = {
    'cmnBgmBar-0': (378, 219, 408, 270),
    'cmnBgmBar-1': (471, 96, 477, 147),
    'cmnBgmBar-2': (309, 273, 351, 315),
}


def bounds(region):
    return tuple(math.floor(value) if i < 2 else math.ceil(value)
                 for i, value in enumerate(region.box))


def music_strip():
    image = Image.new('RGBA', (6, 51))
    draw = ImageDraw.Draw(image)
    draw.rectangle((0, 3, 5, 47), fill=INK)
    # The native game stretches this six-pixel strip horizontally. All design
    # information therefore varies along Y only; nothing will widen unevenly.
    for y in (3, 47):
        draw.line((0, y, 5, y), fill=FRAME)
    return image


def music_cap():
    image = Image.new('RGBA', (30, 51))
    draw = ImageDraw.Draw(image)
    # Strict right-angle corners and a one-pixel neutral frame. No diagonal cut,
    # bevel, rounding, or colored accent. The original transparent padding stays.
    draw.rectangle((6, 3, 29, 47), fill=FRAME)
    draw.rectangle((7, 4, 29, 46), fill=INK)
    require(image.crop((29, 0, 30, 51)).tobytes() == music_strip().crop((0, 0, 1, 51)).tobytes(),
            'Music cap/stretch seam differs')
    require(image.getchannel('A').getbbox() == (6, 3, 30, 48)
            and all(a in (0, 255) for a in image.getchannel('A').get_flattened_data()),
            'Music cap must be a pixel-aligned rectangle')
    return image


def music_speaker(source):
    result = source.copy()
    require(source.size == (42, 42), 'Unexpected native music icon dimensions')
    pixels = list(source.get_flattened_data())
    require(all((r == 153 and g == 0 and b == 0) or a == 0 for r, g, b, a in pixels),
            'Unexpected music icon colors: refuse to recolor unrelated artwork')
    result.putdata([PAPER[:3] + (a,) if a else (r, g, b, a) for r, g, b, a in pixels])
    require(result.getchannel('A').tobytes() == source.getchannel('A').tobytes(),
            'Native speaker silhouette changed')
    return result


def apply_music(image, source_menu):
    """Return (atlas, audit), preserving all caller pixels outside music UVs."""
    require(image.mode == 'RGBA' and image.size == (510, 342), 'Expected native cmnTexture atlas')
    require(len(source_menu.textures) == 1 and source_menu.textures[0].size == image.size,
            'Unexpected native common texture source')
    regions = {r.name: r for r in source_menu.regions if r.name in BOXES}
    require(set(regions) == set(BOXES) and all(r.texture_index == 0 and bounds(r) == BOXES[n]
            for n, r in regions.items()), 'Native music UVs changed')
    original = source_menu.textures[0].image.convert('RGBA')
    patches = {
        'cmnBgmBar-0': music_cap(),
        'cmnBgmBar-1': music_strip(),
        'cmnBgmBar-2': music_speaker(original.crop(BOXES['cmnBgmBar-2'])),
    }
    result = image.copy()
    allowed = Image.new('L', image.size)
    mask = ImageDraw.Draw(allowed)
    changes = []
    for name, patch in patches.items():
        box = BOXES[name]
        result.paste(patch, box)
        mask.rectangle((box[0], box[1], box[2] - 1, box[3] - 1), fill=255)
        before = original.crop(box)
        changes.append(dict(region=name, uv=regions[name].box, box=box,
                            changedPixels=sum(a != b for a, b in zip(before.get_flattened_data(),
                                                                    patch.get_flattened_data())),
                            speakerAlphaExact=name == 'cmnBgmBar-2'))
    for channel in ImageChops.difference(image, result).split():
        require(ImageChops.subtract(channel, allowed).getbbox() is None,
                'Pixels outside native music sprites changed')
    # Re-encoding all caller pixels also checks that an earlier wordmark patch
    # survives composition exactly. AFP, shapes, text and UVs remain unchanged.
    native = load_menu(replace_textures(source_menu.raw, {0: result}, wrapped=True))
    require(native.regions == source_menu.regions, 'Music region coordinates changed')
    require(native.textures[0].image.tobytes() == result.tobytes(), 'Music native roundtrip mismatch')
    audit = dict(member=MEMBER, texture=0, sourceSha256=hashlib.sha256(source_menu.raw).hexdigest(),
                 changes=changes, outsideMusicPixelsUnchanged=True, regionCoordinatesPreserved=True,
                 nativePixelRoundtripExact=True, speakerSilhouettePreserved=True,
                 textAndBehaviorPreserved=True, cameraUntouched=True,
                 alphaChangesAllowedOnly=['cmnBgmBar-0', 'cmnBgmBar-1'],
                 geometry='Native cap/stretch dimensions; strict pixel-aligned right-angle rectangle',
                 capCenterSeamExact=True, borderWidth=1, borderColor='#70797e',
                 cornerStyle='square', decorativeAccentStripes=False,
                 note='Asset preview is not an in-game screenshot; no track metadata is baked in.')
    return result, audit


def save_preview(original, result):
    image = Image.new('RGB', (960, 470), '#58646c')
    draw = ImageDraw.Draw(image)
    draw.text((12, 12), 'Native now-playing sprites | SOURCE / WONDERKID | not a game screenshot', fill='white')
    for i, name in enumerate(BOXES):
        x = 12 + i * 316
        draw.text((x, 45), name, fill='white')
        for y, atlas in [(75, original), (275, result)]:
            crop = atlas.crop(BOXES[name])
            crop = crop.resize((crop.width * 3, crop.height * 3), Image.Resampling.NEAREST)
            image.paste(crop, (x, y), crop)
    image.save(OUT / 'music-before-after.png')


def build():
    source = load_menu(original_assets([MEMBER])[MEMBER])
    filename = OUT / 'textures' / TEXTURE_NAME
    filename.parent.mkdir(parents=True, exist_ok=True)
    # Standalone use retains an earlier generated wordmark; called by main after
    # build_named_graphics, it always starts with the current design iteration.
    before = Image.open(filename).convert('RGBA') if filename.exists() else source.textures[0].image.copy()
    after, audit = apply_music(before, source)
    after.save(filename)
    (OUT / 'music-audit.json').write_text(json.dumps(audit, indent=2), encoding='utf-8')
    save_preview(source.textures[0].image, after)
    print('Music toast: 3 native sprites restyled, speaker alpha/other atlas pixels exact.')
    return audit


if __name__ == '__main__':
    build()
