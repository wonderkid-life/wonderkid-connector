"""Compile original-art operations; native candidate bytes are verification only.

The distribution output contains JSON recipes and own generated PNG patches.
Installed CPK data and candidate native bodies are never copied to that output.
"""
import argparse, ast, hashlib, importlib.util, json, sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'.local/local-ui-build-pillow'))
sys.path.insert(0,str(ROOT/'tools'))
from PIL import Image,ImageDraw,ImageOps
from wonderkid_ui_codec import load_menu,require
from wonderkid_local_source import read_members
from wonderkid_local_recipe import transform_member,region_box
from wonderkid_matchday_art import THEME, extend_matchday
import wonderkid_ui_common as common
import wonderkid_ui_music as music
import wonderkid_ui_web_surfaces as web
from wonderkid_ui_pause import BOXES as PAUSE_BOXES

def imported(name,filename):
    spec=importlib.util.spec_from_file_location(name,ROOT/'tools'/filename);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);return m
ui=imported('original_ui_art','build-wonderkid-ui.py')
identity=imported('original_identity_art','build-wonderkid-identity.py')
CONVERTERS=['runtime-wonderkid-ui.py','wonderkid_local_recipe.py','wonderkid_local_source.py','wonderkid_ui_codec.py','wonderkid_ui_common.py','wonderkid_ui_selection.py','wonderkid_ui_pause_selection.py','wonderkid_ui_footer.py','wonderkid_matchday_tips.py','wonderkid_matchday_layout.py','wonderkid_matchday_type.py','vendor/cpk/cpkread.py']
TARGET_SHA='3e26658f1a81323225cde56c26663e43cba8c76c86ef4559371a7ac6afadc1b0'
# The 47 menu source records are byte-identical across these reviewed FL27 releases.
MENU_SOURCE_BUILDS = {
    '27.1.0': '327c6df6c485f4993111f3dbb84315b49447aba5b120caf4267d7a0324983454',
    '27.1.1': '64382330cc98f0231dac69d4e977b1113a3b0aa244614a65b99415a36542a2c0',
    '27.1.2': 'ef263e8533d7bf1470c7e67b33a3ccdb5b31114bdf57ea47c3cb75b6a09642d1',
}
COLORS={'ink':[21,24,27],'paper':[244,245,243],'panel':[34,40,43],'blue':[22,79,209],'teal':[0,124,106],'orange':[183,72,0],'violet':[105,48,195]}
def sha(data):return hashlib.sha256(data).hexdigest()
def encoded(value):return (json.dumps(value,indent=2,ensure_ascii=False)+'\n').encode()
def file_record(filename,path=None):
    data=filename.read_bytes();return {'path':path or filename.relative_to(ROOT).as_posix(),'bytes':len(data),'sha256':sha(data)}

def compare_native(source,actual,reference,member):
    original,got,want=map(load_menu,(source,actual,reference))
    require(got.regions==want.regions==original.regions,'UV/bindings differ: '+member)
    require(got.features==want.features==original.features and len(got.textures)==len(want.textures),'Native structure differs')
    for a,b in zip(got.textures,want.textures):
        require(a.name==b.name and a.size==b.size and a.image.tobytes()==b.image.tobytes(),'Decoded texture differs: '+member+' texture '+str(a.index))
    # Every source byte of AFP/GE2D, strings, tables, original encoded payloads
    # and their positions matches the accepted v6 after length/offset masking.
    # The appended history is deliberately flattened to one final texture.
    a,b=bytearray(got.raw[:len(original.raw)]),bytearray(want.raw[:len(original.raw)])
    require(len(a)==len(b)==len(original.raw),'Original native prefix truncated')
    spans=[(12,16),(original.txp_offset+12,original.txp_offset+16)]
    spans.extend((original.txp_offset+t.descriptor_offset+4,original.txp_offset+t.descriptor_offset+12) for t in original.textures)
    for l,r in spans:a[l:r]=b'\0'*(r-l);b[l:r]=b'\0'*(r-l)
    require(a==b,'AFP/GE2D/native prefix differs: '+member)
    return {'member':member,'textures':len(got.textures),'allDecodedPixelsExact':True,'originalNativePrefixExactExceptTextureDescriptorsAndLengths':True,'uvAndBindingsExact':True,'referenceSha256':sha(reference),'generatedSha256':sha(actual),'generatedBytes':len(actual)}

def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--game',required=True);parser.add_argument('--output',required=True);parser.add_argument('--verification',required=True);args=parser.parse_args()
    output=Path(args.output).resolve();verification=Path(args.verification).resolve();game=Path(args.game).resolve(strict=True)
    require(sha((game/'FL_2027.exe').read_bytes()) in MENU_SOURCE_BUILDS.values(), 'Unreviewed menu source build')
    require(not output.exists() and not verification.exists(),'Use fresh recipe and verification directories')
    require(output.is_relative_to(ROOT) and verification.is_relative_to(ROOT) and not output.is_relative_to(game),'Outputs must be separate workspace paths')
    reference_root=ROOT/'.local/wonderkid-ui/candidates/wonderkid-v6-opaque-roster'
    raw=(reference_root/'manifest.json').read_bytes();require(sha(raw)==TARGET_SHA,'Frozen accepted candidate changed');target=json.loads(raw)
    records=[{'member':r['member'],'archive':'Data/dt20_'+r['member'][:3]+'_x64.cpk' if r['member'].startswith(('eng/','tur/')) else 'Data/dt11_x64.cpk'} for r in target['files']]
    sources=read_members(game,records);output.mkdir(parents=True);(output/'artwork').mkdir();verification.mkdir(parents=True)
    art=[];art_inputs=set();files=[];equivalence=[]
    def original_art(name,image,inputs,operation):
        require(image.mode=='RGBA','Original art must be RGBA');relative='artwork/'+name+'.png';filename=output/relative
        require(not filename.exists(),'Duplicate original art');image.save(filename,optimize=True)
        paths=[file_record(ROOT/p) for p in inputs];art_inputs.update(inputs)
        art.append({**file_record(filename,relative),'provenance':{'kind':'original-art','inputs':paths,'operation':operation}});return relative
    for record in records:
        member=record['member'];stem=Path(member).stem;source=sources[(record['archive'],member)];menu=load_menu(source);ops={};native=[]
        record['source']={'bytes':len(source),'sha256':sha(source)}
        def add(index,operation):ops.setdefault(index,[]).append(operation)
        def paste(index,box,image,label,inputs,operation,region=None):
            name=(member.replace('/','-').replace('_','-').replace('.bin','')+'-'+label).lower()
            add(index,{'type':'paste','box':list(box),'art':original_art(name,image,inputs,operation),**({'region':region} if region else {})})
        def named(name,draw,inputs,operation):
            r=next(r for r in menu.regions if r.name==name);box=region_box(r)
            paste(r.texture_index,box,draw((box[2]-box[0],box[3]-box[1])),name.lower(),inputs,operation,name)
        if stem.startswith('systemBg'):
            paste(0,(0,0,*menu.textures[0].size),ui.background(menu.textures[0].size),'pavilion',['tools/build-wonderkid-ui.py','integrations/wonderkid-ui/artwork/pavilion-v3-header-safe.png'],'Aspect-preserving Lanczos fit of original generated architectural art')
        elif stem=='cmnTexture':
            for n in ['cmnHeader-logo-0','cmnHeader-logo-2']:named(n,lambda s:identity.place_logo(s,padding=2),['tools/build-wonderkid-identity.py','branding/wonderkid-game-ui-v1/w2027/w2027-plain-1024.png'],'Fit original W2027 logo into transparent canvas')
            for n,draw in [('cmnBgmBar-0',music.music_cap),('cmnBgmBar-1',music.music_strip)]:named(n,lambda s,f=draw:f(),['tools/wonderkid_ui_music.py'],'Draw original neutral square music surface')
            add(0,{'type':'recolor','boxes':[list(music.BOXES['cmnBgmBar-2'])],'from':[153,0,0],'to':COLORS['paper']})
        elif stem in ('game2d','game2dReplay','game2dPes','resultTeamRecordPes'):
            index=1 if stem=='game2dPes' else 0
            regions={'game2dPes':list(range(14,22)),'resultTeamRecordPes':[0,1],'game2d':[0,1,2,3,6,7,8,9,12,13,23,24,34,35,36,42],'game2dReplay':[7,8,9,10]}[stem]
            excluded=list(range(22,28)) if stem=='game2dPes' else list(range(7)) if stem=='game2dReplay' else [r.index for r in menu.regions if r.texture_index==index and r.index not in regions] if stem=='game2d' else []
            scope={'regions':regions,'excludeRegions':excluded,**({'excludeBlackBoxes':[[900,220,945,245]]} if stem=='resultTeamRecordPes' else {})}
            pairs={'game2dPes':[((0,0,0),'ink'),((219,221,220),'paper'),((219,221,221),'paper'),((153,0,0),'blue')],'resultTeamRecordPes':[((219,221,220),'paper'),((0,0,0),'ink'),((11,12,18),'ink'),((11,11,18),'ink'),((26,32,35),'panel'),((153,0,0),'blue')],'game2d':[((0,0,0),'ink'),((32,32,32),'panel'),((26,26,26),'ink'),((25,25,25),'ink'),((21,21,21),'ink'),((153,0,0),'blue')],'game2dReplay':[((30,36,54),'ink')]}[stem]
            for old,color in pairs:add(index,{'type':'recolor',**scope,'from':list(old),'to':COLORS[color]})
            if stem=='game2dPes':
                for box,color in [((0,280,1018,437),'teal'),((2290,40,3122,275),'teal'),((4475,1780,4910,1935),'orange'),((0,2600,710,2830),'violet')]:add(index,{'type':'recolor',**scope,'clip':list(box),'from':[153,0,0],'to':COLORS[color]})
                for j,((left,top,right,bottom),color) in enumerate([((3,281,1010,430),'teal'),((3,2613,704,2824),'violet'),((2543,1804,2928,1901),'blue'),((4502,1801,4887,1898),'orange')]):
                    for k,(start,end) in enumerate([(left,left+12),(right-11,right+1)]):
                        patch=Image.new('RGBA',(12,12));patch.putdata([tuple(COLORS[color]+[255] if x<left+4 or x>right-4 or y>bottom-4 else COLORS['paper']+[204]) for y in range(bottom-11,bottom+1) for x in range(start,end)])
                        paste(index,(start,bottom-11,end,bottom+1),patch,f'corner-{j}-{k}',['tools/wonderkid_ui_hud.py'],'Original square panel corner drawing')
                for j,box in enumerate(identity.HUD_BOXES):paste(index,box,identity.place_logo((box[2]-box[0],box[3]-box[1]),outlined=True,padding=0),f'wordmark-{j}',['tools/build-wonderkid-identity.py','branding/wonderkid-game-ui-v1/w2027/w2027-broadcast-1024.png'],'Fit original outlined W2027 logo')
            if stem=='resultTeamRecordPes':
                add(index,{'type':'recolor','regions':[0,1],'base':'current','from':COLORS['blue'],'to':[214,219,220]});add(index,{'type':'alpha','box':[212,289,1635,842],'value':255})
        elif stem=='cmnPlate':
            tree=ast.parse((ROOT/'tools/wonderkid_ui_common.py').read_text());function=next(x for x in tree.body if isinstance(x,ast.FunctionDef) and x.name=='patch_plate')
            palette=ast.literal_eval(next(x.value for x in function.body if isinstance(x,ast.Assign) and any(isinstance(n,ast.Name) and n.id=='palette' for n in x.targets)))
            for r in menu.regions:
                color,alpha=palette[r.name];box=region_box(r);rgba=list(common.COLORS[color])+[alpha]
                if r.name in ('cmnPlateBasePopupW-0','cmnPlateChoiceAreaP-0'):
                    image=common.flat_piece((box[2]-box[0],box[3]-box[1]),color,alpha,corner=True)
                    paste(0,box,image,r.name.lower(),['tools/wonderkid_ui_common.py'],'Original flat square corner with transparent 3px inset',r.name)
                else:add(0,{'type':'fill','region':r.name,'box':list(box),'color':rgba,'alpha':'source-nonzero'})
            for r in menu.regions:
                if r.name in ['cmnHeadlineB-0','cmnPlateChoiceAreaB-0','cmnPlateChoiceAreaB-3','cmnPlateBasePopup-headLineBase','cmnPlateListHeaderB-3','cmnTextureFill-shortHeader','cmnPlateBasePopupB'] or r.name in ['cmnPlateBasePopupW-'+str(i) for i in range(4)]:
                    color,_=palette[r.name];add(0,{'type':'recolor','boxes':[list(region_box(r))],'base':'current','from':list(common.COLORS[color]),'to':COLORS['paper' if r.name.startswith('cmnPlateBasePopupW-') else 'ink'],'alpha':255})
            add(0,{'type':'alpha','box':[63,24,69,30],'value':255})
        elif stem=='cmnPartsComposite':native=['dialog-ink-v1','native-footer-v1']
        elif stem=='settingList':native=['list-ink-v1']
        elif stem=='matchMenu':
            for suffix in ['0','1']:named('matchMenu-plate-plate-4-'+suffix,lambda s,v=suffix:ui.draw_button(s,'red',v=='1'),['tools/build-wonderkid-ui.py'],'Original idle/selected menu surface')
            native=['match-selected-label-v1']
        elif stem=='pauseMenu':
            for name,box in PAUSE_BOXES.items():
                if name=='pauseMenu-plate-info':
                    image=web.draw_pause_web_panel();ImageDraw.Draw(image).rectangle((64,980,1855,985),fill=web.INK)
                else:
                    selected=name.endswith('-1');image=Image.new('RGBA',(box[2]-box[0],box[3]-box[1]),web.RED if selected else web.WHITE);ImageDraw.Draw(image).rectangle((0,0,image.width-1,image.height-1),outline=web.RED if selected else web.LINE,width=1)
                paste(1,box,image,name.lower(),['tools/wonderkid_ui_web_surfaces.py','tools/build-wonderkid-final-ui.py'],'Original paper/ink pause panel or selected tile; final footer seam',name)
            native=['pause-selected-and-centered-v1']
        elif stem=='resultPlayerStats':
            named('resultPlayerStats-pitch',web.draw_web_pitch,['tools/wonderkid_ui_web_surfaces.py'],'Original field geometry, supersampled and resized')
        elif stem=='titlePressStart_pes':
            box=identity.TITLE_BOX;paste(0,box,identity.place_logo((box[2]-box[0],box[3]-box[1]),background=(21,21,21,255),padding=4,center=True),'logo',['tools/build-wonderkid-identity.py','branding/wonderkid-game-ui-v1/w2027/w2027-plain-1024.png'],'Original W2027 logo on a solid color canvas')
        elif stem not in ('gamePlan','cmnIcon'):raise ValueError('Unmapped member: '+member)
        if stem=='gamePlan':
            for name in ['gmPlanGameField','gmPlanGameField-ts']:named(name,lambda s:ui.draw_pitch(s,dark=True),['tools/build-wonderkid-ui.py'],'Original field drawing')
            for suffix in ['0','1']:named('gmPlan-mainChoicePlate-'+suffix,lambda s,v=suffix:ui.draw_button(s,'teal',v=='1',solid=v!='1'),['tools/build-wonderkid-ui.py'],'Original tactic choice surface')
        if stem in ('gamePlan','cmnIcon'):
            compact=stem=='gamePlan';prefix='gmPlanIconCondition' if compact else 'cmnIconCondition'
            for r in menu.regions:
                if not r.name.startswith(prefix):continue
                large='Large-' in r.name;index=int(r.name.rsplit('-',1)[1])
                if not large and index==5:continue
                selected=not large and index>=6;state=identity.STATES[[0,2,4][index] if large else index-6 if selected else index];box=region_box(r)
                image=identity.condition_icon(menu.textures[r.texture_index].image.crop(box),state,selected,compact=compact,large=large)
                paste(r.texture_index,box,image,r.name.lower(),['tools/build-wonderkid-identity.py',f'branding/wonderkid-game-ui-v1/forms/{"selected" if selected else "square"}/{state}-512.png'],'Fit original form-state artwork; source alpha bounds are validation only',r.name)
        record['textures']=[{'index':i,'sourceSha256':sha(menu.textures[i].tdxt),'operations':v} for i,v in sorted(ops.items())]
        record['nativeTransforms']=native
        generated=transform_member(source,record,output,{r['path']:r for r in art})
        frozen=(reference_root/'livecpk'/member).read_bytes();want=next(r for r in target['files'] if r['member']==member);require(sha(frozen)==want['sha256'],'Frozen member changed')
        proof=compare_native(source,generated,frozen,member)
        if stem=='cmnPlate':
            # The reference covers the opaque idle tiles. Apply the focus
            # treatment only after verifying that historical base.
            record['nativeTransforms']=['opaque-choice-focus-v1']
            generated=transform_member(source,record,output,{r['path']:r for r in art})
            proof.update(postBaseTransform='opaque-choice-focus-v1',finalGeneratedSha256=sha(generated),
                         finalGeneratedBytes=len(generated),originalTexturePayloadsPreserved=True)
        if stem=='game2dPes':
            # Validate the accepted base first, then isolate the clock's shared
            # background. The extra atlas is built only from local source pixels;
            # its normal and stoppage-time placements retain their visible bounds.
            record['nativeTransforms']=['scoreboard-clock-v1']
            generated=transform_member(source,record,output,{r['path']:r for r in art})
            proof.update(postBaseTransform='scoreboard-clock-v1',finalGeneratedSha256=sha(generated),
                         finalGeneratedBytes=len(generated),originalTexturePayloadsPreserved=True)
        equivalence.append(proof);files.append({'member':member,'bytes':len(generated),'sha256':sha(generated)})
        destination=verification/'livecpk'/member;destination.parent.mkdir(parents=True,exist_ok=True);destination.write_bytes(generated)
        print(json.dumps({'verified':member,'bytes':len(generated)}),flush=True)
    extend_matchday(game,output,verification,records,files,art)
    recipe={'schemaVersion':1,'themeId':THEME,'files':records};(output/'recipe.json').write_bytes(encoded(recipe))
    manifest={'schemaVersion':3,'enabled':True,'mode':'local-cpk-recipe','themeId':THEME,'nativeBuild':target['nativeBuild'],'gameExecutableHashes':list(MENU_SOURCE_BUILDS.values()),'webHeatmap':'web-density-v1','recordsBackdrop':'matchday-print-v5','recipe':file_record(output/'recipe.json','recipe.json'),'converterFiles':[file_record(ROOT/'tools'/name) for name in CONVERTERS],'artwork':art,'files':files}
    (output/'manifest.json').write_bytes(encoded(manifest))
    report={'schemaVersion':1,'sourceManifestSha256':TARGET_SHA,'recipeManifestSha256':sha(encoded(manifest)),'files':equivalence,'distributionContainsGameBodies':False,'stockReadsOnly':True,'flattenedAppendHistory':True,'artInputs':[file_record(ROOT/p) for p in sorted(art_inputs)]}
    (verification/'equivalence.json').write_bytes(encoded(report));print(json.dumps({'complete':True,'files':len(files),'artwork':len(art),'manifestSha256':sha(encoded(manifest))}))

if __name__=='__main__':main()
