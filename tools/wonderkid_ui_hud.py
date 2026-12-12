"""Restyle native HUD plates without changing icons, text or layout.

Changes are restricted to named panel regions AND exact original surface colors.
This matters particularly for game2dPes: its very large region rectangles overlap
other sprites and empty areas. They must never be repainted as rectangles.
Only four explicitly measured panel bottom corners and two isolated broadcast
wordmarks may change alpha. Every other alpha value remains exact.
"""
from __future__ import annotations

import hashlib
import json
import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from wonderkid_ui_codec import load_menu, replace_textures, require
from wonderkid_ui_common import original_assets

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / '.local/wonderkid-ui'
COLORS = dict(ink=(21, 24, 27), panel=(34, 40, 43), paper=(244, 245, 243),
              blue=(22, 79, 209), teal=(0, 124, 106), violet=(105, 48, 195),
              orange=(183, 72, 0))
BRANDING_BOXES = [(200, 787, 350, 808), (2122, 787, 2272, 808)]


def wordmark():
    """Native-size 150x21 Wonderkid wordmark, rasterized at 4x for clean edges."""
    scale = 4
    image = Image.new('RGBA', (150 * scale, 21 * scale))
    draw = ImageDraw.Draw(image)
    font = ImageFont.truetype('C:/Windows/Fonts/bahnschrift.ttf', 96)
    text = 'Wonderkid'
    bounds = draw.textbbox((0, 0), text, font=font)
    width, height = bounds[2] - bounds[0], bounds[3] - bounds[1]
    # Tiny ink outline gives white lettering contrast over bright stadiums.
    x, y = 5 * scale, (21 * scale - height) // 2 - bounds[1]
    draw.text((x, y), text, font=font, fill=COLORS['paper'] + (255,),
              stroke_width=2, stroke_fill=COLORS['ink'] + (235,))
    slash_x = x + width + 8 * scale
    draw.polygon([(slash_x + 5 * scale, 4 * scale),
                  (slash_x + 8 * scale, 4 * scale),
                  (slash_x + 3 * scale, 17 * scale),
                  (slash_x, 17 * scale)], fill=COLORS['blue'] + (255,))
    require(slash_x + 8 * scale < image.width - 2 * scale, 'Wordmark exceeds its native slot')
    return image.resize((150, 21), Image.Resampling.LANCZOS)


def rectangle(mask, box, value=True):
    left, top, right, bottom = box
    mask[max(0, math.floor(top)):min(mask.shape[0], math.ceil(bottom)),
         max(0, math.floor(left)):min(mask.shape[1], math.ceil(right))] = value


def region_mask(menu, texture_index, indices):
    width, height = menu.textures[texture_index].size
    result = np.zeros((height, width), dtype=bool)
    for region in menu.regions:
        if region.texture_index == texture_index and region.index in indices:
            rectangle(result, region.box)
    return result


def recolor(original, result, allowed, old_rgb, new_rgb, alpha=None, clip=None):
    """Change visible pixels of one known surface color, retaining exact alpha."""
    selected = allowed & np.all(original[:, :, :3] == old_rgb, axis=2)
    selected &= original[:, :, 3] > 0
    if alpha is not None:
        selected &= original[:, :, 3] == alpha
    if clip is not None:
        limit = np.zeros(allowed.shape, dtype=bool)
        rectangle(limit, clip)
        selected &= limit
    result[selected, :3] = new_rgb
    return int(selected.sum())


def build_pixels(menu, name, texture_index):
    old = np.array(menu.textures[texture_index].image.convert('RGBA'))
    result = old.copy()
    protected_indices = []
    extra_protected = []
    if name == 'game2dPes':
        allowed_indices = list(range(14, 22))
        # Aggregate punctuation, substitution arrows, team colors and card marks.
        protected_indices = list(range(22, 28))
    elif name == 'resultTeamRecordPes':
        allowed_indices = [0, 1]
        # Baked score separator is black text, not a panel fill.
        extra_protected = [(900, 220, 945, 245)]
    elif name == 'game2d':
        allowed_indices = [0, 1, 2, 3, 6, 7, 8, 9, 12, 13, 23, 24, 34, 35, 36, 42]
        protected_indices = [r.index for r in menu.regions
                             if r.texture_index == texture_index and r.index not in allowed_indices]
    elif name == 'game2dReplay':
        allowed_indices = [7, 8, 9, 10]
        protected_indices = list(range(7))
    else:
        raise ValueError(name)
    allowed = region_mask(menu, texture_index, allowed_indices)
    protected = region_mask(menu, texture_index, protected_indices)
    for box in extra_protected:
        extra = np.zeros(protected.shape, dtype=bool)
        rectangle(extra, box)
        if name == 'resultTeamRecordPes':
            # Preserve glyphs themselves; the light area between them is panel.
            extra &= np.all(old[:, :, :3] == (0, 0, 0), axis=2)
        protected |= extra
    allowed &= ~protected
    edits = {}

    def swap(label, color, target, **kwargs):
        edits[label] = recolor(old, result, allowed, color, COLORS[target], **kwargs)

    if name == 'game2dPes':
        swap('dark_surfaces', (0, 0, 0), 'ink')
        swap('light_surfaces', (219, 221, 220), 'paper')
        swap('light_edge', (219, 221, 221), 'paper')
        swap('score_accent', (153, 0, 0), 'blue')
        swap('substitution_accent', (153, 0, 0), 'teal', clip=(0, 280, 1018, 437))
        swap('substitution_small_accent', (153, 0, 0), 'teal', clip=(2290, 40, 3122, 275))
        swap('card_accent', (153, 0, 0), 'orange', clip=(4475, 1780, 4910, 1935))
        swap('highlight_accent', (153, 0, 0), 'violet', clip=(0, 2600, 710, 2830))
    elif name == 'resultTeamRecordPes':
        swap('light_header_and_labels', (219, 221, 220), 'paper')
        swap('outer_panel', (0, 0, 0), 'ink')
        swap('row_ink', (11, 12, 18), 'ink')
        swap('row_ink_edge', (11, 11, 18), 'ink')
        swap('row_panel', (26, 32, 35), 'panel')
        swap('accent', (153, 0, 0), 'blue')
    elif name == 'game2d':
        swap('black_panels', (0, 0, 0), 'ink')
        swap('row_panel', (32, 32, 32), 'panel')
        swap('row_ink', (26, 26, 26), 'ink')
        swap('row_ink_edge', (25, 25, 25), 'ink')
        swap('name_panel', (21, 21, 21), 'ink')
        swap('choice_accent', (153, 0, 0), 'blue')
    elif name == 'game2dReplay':
        swap('replay_panel', (30, 36, 54), 'ink')

    corner_mask = np.zeros(allowed.shape, dtype=bool)
    branding_mask = np.zeros(allowed.shape, dtype=bool)
    if name == 'game2dPes':
        # Native event frames have 4px borders with ~10px rounded bottom corners.
        # These measured 12x12 patches contain only surface pixels, no labels.
        corners = [((3, 281, 1010, 430), 'teal'),
                   ((3, 2613, 704, 2824), 'violet'),
                   ((2543, 1804, 2928, 1901), 'blue'),
                   ((4502, 1801, 4887, 1898), 'orange')]
        for (left, top, right, bottom), accent in corners:
            for start, end in [(left, left + 12), (right - 11, right + 1)]:
                for y in range(bottom - 11, bottom + 1):
                    for x in range(start, end):
                        require(allowed[y, x] and not protected[y, x], 'Unsafe panel corner')
                        is_border = x < left + 4 or x > right - 4 or y > bottom - 4
                        result[y, x] = COLORS[accent] + (255,) if is_border else COLORS['paper'] + (204,)
                        corner_mask[y, x] = True
        brand = np.array(wordmark())
        for left, top, right, bottom in BRANDING_BOXES:
            require(bool(np.all(allowed[top:bottom, left:right])), 'Unsafe wordmark slot')
            require(not np.any(protected[top:bottom, left:right]), 'Wordmark intersects native icon')
            result[top:bottom, left:right] = brand
            rectangle(branding_mask, (left, top, right, bottom))

    changed = np.any(old != result, axis=2)
    alpha_changed = old[:, :, 3] != result[:, :, 3]
    permitted_alpha = corner_mask | branding_mask
    require(not np.any(alpha_changed & ~permitted_alpha), 'HUD alpha changed outside corners/wordmarks')
    require(not np.any(changed & ~allowed), 'Pixels outside panel allowlist changed')
    require(not np.any(changed & protected), 'Native icons changed')
    transparent_changed = changed & (old[:, :, 3] == 0)
    require(not np.any(transparent_changed & ~permitted_alpha), 'Transparent texels changed outside corners/wordmarks')
    require(bool(changed.any()), 'No surface pixels matched')
    region_audit = []
    for region in menu.regions:
        if region.texture_index != texture_index:
            continue
        region_pixels = region_mask(menu, texture_index, [region.index])
        count = int((changed & region_pixels).sum())
        region_audit.append(dict(index=region.index, name=region.name,
                                 changedPixels=count, protected=region.index in protected_indices))
    report = dict(textureIndex=texture_index, size=list(menu.textures[texture_index].size),
                  changedPixels=int(changed.sum()), alphaChangedPixels=int(alpha_changed.sum()),
                  intentionalPanelCornerAlphaChanges=int((alpha_changed & corner_mask).sum()),
                  brandingChangedPixels=int((changed & branding_mask).sum()),
                  brandingAlphaChanges=int((alpha_changed & branding_mask).sum()),
                  brandingBoxes=BRANDING_BOXES if name == 'game2dPes' else [],
                  alphaOutsideCornersAndBrandingChangedPixels=0,
                  transparentPixelsChanged=int(transparent_changed.sum()), outsideAllowlistPixelsChanged=0,
                  protectedIconPixelsChanged=0, allowedRegions=allowed_indices,
                  protectedRegions=protected_indices, extraProtectedBoxes=extra_protected,
                  surfaceMatches=edits, regions=region_audit)
    return Image.fromarray(result), report


def main():
    (OUT / 'textures').mkdir(parents=True, exist_ok=True)
    packages = [('licence/game2dPes.bin', 1), ('licence/resultTeamRecordPes.bin', 0),
                ('general/game2d.bin', 0), ('general/game2dReplay.bin', 0)]
    sources = original_assets('common/menu/' + relative for relative, _ in packages)
    audit = []
    previews = []
    for relative, texture_index in packages:
        source = sources['common/menu/' + relative]
        menu = load_menu(source)
        name = Path(relative).stem
        image, record = build_pixels(menu, name, texture_index)
        destination = OUT / 'textures' / f'{name}__tex{texture_index:03d}.png'
        image.save(destination)
        record.update(source=relative, image=str(destination.relative_to(ROOT)),
                      originalSha256=hashlib.sha256(source).hexdigest())
        # Exercise the real native payload path, not just a PNG-to-PNG comparison.
        repacked = load_menu(replace_textures(source, {texture_index: image}, wrapped=True))
        require(repacked.regions == menu.regions, 'Region coordinates changed')
        require(repacked.textures[texture_index].image.tobytes() == image.tobytes(),
                'Encoded texture did not roundtrip exactly')
        preserved = []
        for texture in menu.textures:
            if texture.index != texture_index:
                after = repacked.textures[texture.index]
                require(after.offset == texture.offset and after.length == texture.length,
                        'Untouched texture descriptor changed')
                require(repacked.txp[after.offset:after.offset + after.length] ==
                        menu.txp[texture.offset:texture.offset + texture.length],
                        'Untouched texture payload changed')
                preserved.append(texture.index)
        old_flags = int.from_bytes(menu.textures[texture_index].tdxt[20:24], 'big')
        new_flags = int.from_bytes(repacked.textures[texture_index].tdxt[20:24], 'big')
        require(old_flags >> 8 == new_flags >> 8, 'TDXT upper flags changed')
        record.update(nativeRoundtripExact=True, regionCoordinatesPreserved=True,
                      unchangedTexturePayloads=preserved, tdxtUpperFlagsPreserved=True)
        audit.append(record)
        if name == 'game2dPes':
            crops = [(0, 280, 1018, 437), (0, 2600, 710, 2830),
                     (2535, 1780, 2940, 1930), (4475, 1780, 4910, 1935)]
            for label, crop in zip(['Substitution', 'Highlights', 'Goal', 'Card'], crops):
                previews.append((label, menu.textures[texture_index].image.crop(crop), image.crop(crop)))
        elif name == 'resultTeamRecordPes':
            crop = (200, 160, 1645, 850)
            previews.append(('Team statistics', menu.textures[texture_index].image.crop(crop), image.crop(crop)))
        else:
            previews.append((name, menu.textures[texture_index].image, image))
        print(f'{relative}: {record["changedPixels"]} surface pixels; native icons exact; '
              f'{record["intentionalPanelCornerAlphaChanges"]} intentional corner alpha changes', flush=True)
    (OUT / 'hud-audit.json').write_text(json.dumps(dict(packages=audit), indent=2), encoding='utf-8')
    sheet = Image.new('RGB', (1400, len(previews) * 280 + 55), (230, 232, 233))
    draw = ImageDraw.Draw(sheet)
    font = ImageFont.truetype('C:/Windows/Fonts/arial.ttf', 20)
    draw.text((15, 14), 'SOURCE', fill=(21, 24, 27), font=font)
    draw.text((715, 14), 'WONDERKID - native surface assets', fill=(21, 24, 27), font=font)
    for number, (label, before, after) in enumerate(previews):
        y = number * 280 + 55
        draw.text((15, y), label, fill=(21, 24, 27), font=font)
        for x, asset in [(15, before), (715, after)]:
            asset = asset.copy()
            asset.thumbnail((670, 230))
            background = Image.new('RGBA', asset.size, (174, 183, 190, 255))
            background.alpha_composite(asset)
            sheet.paste(background.convert('RGB'), (x, y + 32))
    sheet.save(OUT / 'hud-before-after.jpg', quality=93)


if __name__ == '__main__':
    main()
