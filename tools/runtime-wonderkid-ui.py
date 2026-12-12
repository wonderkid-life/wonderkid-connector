"""Materialize one verified menu recipe in a fresh caller-owned local directory."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
from wonderkid_local_source import direct_file,read_members,require
from wonderkid_local_recipe import transform_member
from wonderkid_matchday_type import MEMBERS as FONT_MEMBERS

def digest(data):return hashlib.sha256(data).hexdigest()

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--game',required=True);parser.add_argument('--theme',required=True);parser.add_argument('--output');parser.add_argument('--verify-source-only',action='store_true')
    args=parser.parse_args();theme=Path(args.theme).resolve(strict=True);game=Path(args.game).resolve(strict=True)
    require(bool(args.output)!=args.verify_source_only,'Choose generation or source verification')
    output=Path(args.output).resolve(strict=True) if args.output else None
    if output:require(not output.is_relative_to(game) and not output.is_relative_to(theme) and not any(output.iterdir()),'Output must be a fresh local cache outside game/theme')
    raw=direct_file(theme,'manifest.json').read_bytes();require(len(raw)<=256*1024,'Manifest exceeds limit');manifest=json.loads(raw)
    require(manifest['schemaVersion']==3 and manifest['mode']=='local-cpk-recipe' and manifest['nativeBuild']=='fl27-27.0.0.0','Unsupported local recipe')
    legacy_hash = 'gameExecutableSha256' in manifest
    require(legacy_hash != ('gameExecutableHashes' in manifest), 'Invalid recipe executable list')
    hashes = [manifest['gameExecutableSha256']] if legacy_hash else manifest['gameExecutableHashes']
    require(isinstance(hashes, list) and hashes
            and all(isinstance(value, str) and re.fullmatch(r'[a-f0-9]{64}', value) for value in hashes)
            and len(set(hashes)) == len(hashes), 'Invalid recipe executable list')
    executable = direct_file(game, 'FL_2027.exe')
    require(executable.stat().st_size <= 512*1024*1024, 'Executable exceeds supported size')
    require(digest(executable.read_bytes()) in hashes, 'Unsupported Football Life executable')
    recipe_data=direct_file(theme,manifest['recipe']['path']).read_bytes()
    require(len(recipe_data)==manifest['recipe']['bytes'] and digest(recipe_data)==manifest['recipe']['sha256'],'Recipe integrity differs')
    recipe=json.loads(recipe_data);require(recipe['schemaVersion']==1 and recipe['themeId']==manifest['themeId'],'Recipe identity differs')
    artwork={row['path']:row for row in manifest['artwork']};require(len(artwork)==len(manifest['artwork']),'Duplicate original artwork')
    records=recipe['files'];require(0<len(records)<=256 and len({r['member'].lower() for r in records})==len(records),'Invalid recipe member inventory')
    expected={row['member']:row for row in manifest['files']};require(set(expected)=={row['member'] for row in records},'Recipe output inventory differs')
    sources=read_members(game,records);results=[]
    for row in records:
        source=sources[(row['archive'],row['member'])]
        require(len(source)==row['source']['bytes'] and digest(source)==row['source']['sha256'],'Installed CPK member differs from reviewed source')
    if args.verify_source_only:
        print(json.dumps({'schemaVersion':1,'sourceVerified':True,'recipeSha256':digest(recipe_data)}));return
    for row in records:
        member=row['member'];require((member in FONT_MEMBERS or member in ('eng/string/all.str','tur/string/all.str','common/menu/font/ext_fnt.bin') or re.fullmatch(r'(?:common/menu/(?:system|general|licence|mode)/[A-Za-z0-9_/-]+|(?:eng|tur)/menu/system/cmnIcon)\.bin',member))
            and '..' not in member and 'camera' not in member.lower(),'Unapproved output member')
        data=transform_member(sources[(row['archive'],member)],row,theme,artwork)
        want=expected[member];require(len(data)==want['bytes'] and digest(data)==want['sha256'],'Generated local menu differs from reviewed output')
        filename=output/'livecpk'/member;filename.parent.mkdir(parents=True,exist_ok=True)
        with filename.open('xb') as stream:stream.write(data)
        results.append({'member':member,'bytes':len(data),'sha256':digest(data)})
    print(json.dumps({'schemaVersion':1,'recipeSha256':digest(recipe_data),'files':results}))

if __name__=='__main__':
    try:main()
    except Exception as error:
        print('Local menu generation failed: '+str(error),file=sys.stderr);sys.exit(1)
