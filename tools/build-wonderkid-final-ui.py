"""Freeze v6 final art with the existing common footer behind native glyphs.

Starts with the two-player preview-verified rendering control. Only the shared
footer's five native scalar bytes and six pause backdrop rows change. Player
Records AFP remains original; no hierarchy, camera, language or icon changes.
"""
from __future__ import annotations
import argparse
import hashlib
import json
from pathlib import Path
import numpy as np
from PIL import Image
from wonderkid_ui_codec import load_menu, replace_textures, require
from wonderkid_ui_footer import patch_footer_background

ROOT=Path(__file__).resolve().parents[1]
THEMES=ROOT/'.local/wonderkid-ui/candidates'
BASE=THEMES/'wonderkid-v6-render-control'
BASE_DIGEST='9443d39243e9d02272f1ba13b07a0789dcd1745ec355dcf39a8e9c90aa83526c'
THEME_ID='wonderkid-v6-final'
COMMON='common/menu/system/cmnPartsComposite.bin'
PAUSE='common/menu/general/pauseMenu.bin'
RECORDS='common/menu/general/resultPlayerStats.bin'
SEAM=(72,1010,1864,1016)
def sha(data):return hashlib.sha256(data).hexdigest()
def json_bytes(value):return (json.dumps(value,indent=2,ensure_ascii=False)+'\n').encode('utf8')

def align_pause_footer(blob):
    before=load_menu(blob)
    require(len(before.textures)==2 and before.textures[1].size==(2307,1140),'Unknown pause atlas')
    region=next(r for r in before.regions if r.name=='pauseMenu-plate-info')
    require(region.texture_index==1 and region.box==(8,30,1928,1110),'Pause panel UV changed')
    old=np.array(before.textures[1].image.convert('RGBA'));new=old.copy()
    l,t,r,b=SEAM
    require(np.all(old[t:b,l:r]==(244,245,243,255)),'Unreviewed six-row pause seam')
    new[t:b,l:r]=(21,24,27,255)
    changed=np.any(old!=new,axis=2);allowed=np.zeros(changed.shape,dtype=bool);allowed[t:b,l:r]=True
    require(np.array_equal(changed,allowed) and int(changed.sum())==10752,'Unexpected pause pixels changed')
    image=Image.fromarray(new);patched=replace_textures(blob,{1:image},wrapped=True);after=load_menu(patched)
    require(after.regions==before.regions and after.textures[0].tdxt==before.textures[0].tdxt,'Pause icons/UV changed')
    a,b=before.textures[0],after.textures[0]
    require(before.txp[a.offset:a.offset+a.length]==after.txp[b.offset:b.offset+b.length],'Encoded pause icon data changed')
    require(after.textures[1].image.tobytes()==image.tobytes(),'Pause pixels did not roundtrip')
    audit={'atlasRectExclusive':SEAM,'nativeCanvasRectExclusive':[64,980,1856,986],
        'changedPixels':int(changed.sum()),'colorBefore':'#f4f5f3ff','colorAfter':'#15181bff',
        'allOtherAtlasPixelsExact':True,'nativeUVsExact':True,'texture0EncodedIconsExact':True,
        'allAFPAndBSIBytesExact':True,'nativePixelRoundtripExact':True}
    return patched,image,audit

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check',action='store_true',help='Rebuild in memory and compare immutable candidate')
    args=parser.parse_args();destination=THEMES/THEME_ID
    require(args.check or not destination.exists(),'Refuse to overwrite immutable final candidate')
    base_bytes=(BASE/'manifest.json').read_bytes()
    require(sha(base_bytes)==BASE_DIGEST,'Verified rendering control manifest changed')
    manifest=json.loads(base_bytes)
    require(manifest['themeId']==BASE.name and manifest['webHeatmap']=='web-density-v1'
            and len(manifest['files'])==20,'Unexpected final base')
    assets={}
    for row in manifest['files']:
        member=row['member']
        require('..' not in member and ':' not in member and not member.startswith('/'),'Unsafe member path')
        data=(BASE/'livecpk'/member).read_bytes()
        require(len(data)==row['bytes'] and sha(data)==row['sha256'],'Frozen base member changed: '+member)
        assets[member]=data
    original=assets.copy()
    assets[COMMON],footer=patch_footer_background(original[COMMON],wrapped=True)
    require(footer['nativeBytesChanged']==5,'Unexpected shared footer native patch size')
    require(patch_footer_background(assets[COMMON],wrapped=True)[0]==assets[COMMON],'Footer repeat failed')
    require(patch_footer_background(assets[COMMON],restore=True,wrapped=True)[0]==original[COMMON],
            'Footer reverse does not reproduce frozen base')
    a,b=load_menu(original[COMMON]),load_menu(assets[COMMON])
    require(a.regions==b.regions and len(a.textures)==len(b.textures),'Common regions/texture count changed')
    for x,y in zip(a.textures,b.textures):
        require(x.tdxt==y.tdxt and a.txp[x.offset:x.offset+x.length]==b.txp[y.offset:y.offset+y.length],
                'Shared footer changed native encoded texture')
    assets[PAUSE],atlas,pause=align_pause_footer(original[PAUSE])
    unchanged=[m for m in assets if assets[m]==original[m]]
    require(len(unchanged)==18 and RECORDS in unchanged,'Unexpected modified member')
    manifest['themeId']=THEME_ID
    manifest['files']=[{'member':m,'bytes':len(data),'sha256':sha(data)} for m,data in sorted(assets.items())]
    output=json_bytes(manifest);digest=sha(output)
    audit={'schemaVersion':1,'baseCandidate':BASE.name,'baseManifestSha256':BASE_DIGEST,
        'manifestSha256':digest,'changedMembers':[COMMON,PAUSE],'unchangedMembers':unchanged,
        'footer':footer,'pauseFooterAlignment':pause,'commonTextureEncodedBytesExact':True,
        'footerReverseAndRepeatByteExact':True,'recordsOriginalAFPAndV6PitchRetainedByteExact':True,
        'webHeatmap':'web-density-v1','runtimeVerified':False,'cameraChanged':False,'languageChanged':False,
        'scope':'Existing native shared footer visibility/fill only; extend matching pause footer six rows.',
        'runtimeDependency':'Root runtime paper complement must protect the actual x105..1814.9609375,y980..1030 footer band.'}
    if args.check:
        require((destination/'manifest.json').read_bytes()==output,'Rebuilt manifest differs')
        for member,data in assets.items():
            require((destination/'livecpk'/member).read_bytes()==data,'Rebuilt member differs: '+member)
    else:
        destination.mkdir(parents=True)
        for member,data in assets.items():
            path=destination/'livecpk'/member;path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(data)
        (destination/'manifest.json').write_bytes(output)
        (destination/'final-footer-audit.json').write_bytes(json_bytes(audit))
        (destination/'status.json').write_bytes(json_bytes({'status':'awaiting-native-review',
            'manifestSha256':digest,'installed':False,'runtimeVerified':False}))
        atlas.crop((8,30,1928,1110)).save(destination/'pause-panel-1920.png')
    require((BASE/'manifest.json').read_bytes()==base_bytes,'Frozen base manifest changed during build')
    print(json.dumps({'candidate':str(destination),'manifestSha256':digest,'files':len(assets),
        'bytes':sum(map(len,assets.values())),'changedMembers':[COMMON,PAUSE],
        'changedFooterNativeBytes':footer['nativeBytesChanged'],'changedPausePixels':pause['changedPixels'],
        'rebuildMatchesCandidate':args.check},indent=2))

if __name__=='__main__':main()
