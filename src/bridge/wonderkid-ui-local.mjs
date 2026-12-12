import fs from 'node:fs/promises';
import path from 'node:path';
import {createHash,randomBytes} from 'node:crypto';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
const run=promisify(execFile),pending=new Map();
const hash=bytes=>createHash('sha256').update(bytes).digest('hex');
const owner='wonderkid-local-ui-cache-v1',sha=/^[a-f0-9]{64}$/;
export const UI_CONVERTER_FILES=Object.freeze([
  'tools/runtime-wonderkid-ui.py','tools/wonderkid_local_recipe.py','tools/wonderkid_local_source.py',
  'tools/wonderkid_ui_codec.py','tools/wonderkid_ui_common.py','tools/wonderkid_ui_selection.py',
  'tools/wonderkid_ui_pause_selection.py','tools/wonderkid_ui_footer.py','tools/wonderkid_matchday_tips.py','tools/wonderkid_matchday_layout.py','tools/wonderkid_matchday_type.py','tools/vendor/cpk/cpkread.py'
]);
const invalid=message=>Object.assign(Error('Wonderkid local UI: '+message),{code:'INVALID_WONDERKID_UI'});
const require=(condition,message)=>{if(!condition)throw invalid(message);};
const fontNames=new Set('ext pes match matchBold plname LPsm XLPsm numCard numExt numMatch numMid numSml numXl'.split(' ').map(face=>'common/menu/font/'+face+'_fnt.bin'));
export const validMatchFont=name=>fontNames.has(name);
const member=name=>typeof name==='string'&&(/^(?:common\/menu\/(?:system|general|licence|mode)\/[A-Za-z0-9_/-]+|(?:eng|tur)\/menu\/system\/cmnIcon)\.bin$/.test(name)||validMatchFont(name)||/^(?:eng|tur)\/string\/all\.str$/.test(name))&&!name.includes('..')&&!/camera/i.test(name);
const within=(root,value)=>value.toLowerCase()===root.toLowerCase()||value.toLowerCase().startsWith(root.toLowerCase()+path.sep);
async function safeCacheRoot(root,game,source){
  // Resolve the nearest existing ancestor before mkdir. Junctions must not
  // cause even an empty cache folder to be created inside another location.
  let ancestor=root;
  while(true){try{const real=await fs.realpath(ancestor);require(real.toLowerCase()===ancestor.toLowerCase(),'cache ancestor links are forbidden');break;}catch(error){if(error.code!=='ENOENT')throw error;const parent=path.dirname(ancestor);require(parent!==ancestor,'cache ancestor is unavailable');ancestor=parent;}}
  require(!within(game,root)&&!within(source,root),'cache must be outside game and recipe sources');
}
async function direct(root,relative){
  require(typeof relative==='string'&&/^[A-Za-z0-9_.-]+(?:\/[A-Za-z0-9_.-]+)*$/.test(relative)&&!relative.split('/').includes('..'),'unsafe input path');
  root=path.resolve(root);const filename=path.join(root,...relative.split('/'));
  const real=await fs.realpath(filename),realRoot=await fs.realpath(root);
  require(path.resolve(filename).toLowerCase()===real.toLowerCase()&&real.toLowerCase().startsWith(realRoot.toLowerCase()+path.sep),'input links are forbidden');
  require((await fs.lstat(filename)).isFile(),'input is not a file');return filename;
}
async function checked(root,row){
  require(row&&Number.isSafeInteger(row.bytes)&&row.bytes>0&&row.bytes<=32*1024*1024&&sha.test(row.sha256),'invalid bounded input');
  const filename=await direct(root,row.path),stat=await fs.stat(filename);require(stat.size===row.bytes,'input size differs');
  const bytes=await fs.readFile(filename);require(hash(bytes)===row.sha256,'input hash differs');return bytes;
}
function executableHashes(manifest) {
  const legacy = Object.hasOwn(manifest, 'gameExecutableSha256');
  require(legacy !== Object.hasOwn(manifest, 'gameExecutableHashes'), 'recipe executable list differs');
  const hashes = legacy ? [manifest.gameExecutableSha256] : manifest.gameExecutableHashes;
  require(Array.isArray(hashes) && hashes.length > 0
    && hashes.every(value => typeof value === 'string' && sha.test(value))
    && new Set(hashes).size === hashes.length, 'recipe executable list differs');
  return hashes;
}
export async function validateLocalUiRecipe({projectRoot,source,manifest,contents}){
  require(manifest.schemaVersion===3&&manifest.enabled===true&&manifest.mode==='local-cpk-recipe'&&manifest.nativeBuild==='fl27-27.0.0.0','recipe identity differs');
  executableHashes(manifest);
  require(/^[a-z0-9-]{1,40}$/.test(manifest.themeId)&&(!('recordsBackdrop'in manifest)||['records-paper-v2','records-studio-v3', 'matchday-print-v4', 'matchday-print-v5'].includes(manifest.recordsBackdrop))&&(!('webHeatmap'in manifest)||manifest.webHeatmap==='web-density-v1'),'recipe theme metadata differs');
  require(contents.length<=256*1024,'recipe manifest exceeds limit');
  const converters=manifest.converterFiles;
  require(Array.isArray(converters)&&converters.length===UI_CONVERTER_FILES.length&&new Set(converters.map(row=>row.path)).size===converters.length&&converters.every(row=>UI_CONVERTER_FILES.includes(row.path)),'converter allowlist differs');
  for(const row of converters)await checked(projectRoot,row);
  const recipeBytes=await checked(source,manifest.recipe);require(recipeBytes.length<=1024*1024,'recipe exceeds limit');
  let recipe;try{recipe=JSON.parse(recipeBytes);}catch{throw invalid('recipe JSON is invalid');}
  require(recipe.schemaVersion===1&&recipe.themeId===manifest.themeId&&Array.isArray(recipe.files),'recipe metadata differs');
  require(Array.isArray(manifest.artwork)&&manifest.artwork.length<=512&&new Set(manifest.artwork.map(row=>row.path.toLowerCase())).size===manifest.artwork.length,'artwork inventory differs');
  let total=0;
  for(const row of manifest.artwork){require(/^artwork\/[a-z0-9-]+\.png$/.test(row.path),'artwork path is not allowed');total+=row.bytes;require(total<=64*1024*1024,'artwork size exceeds limit');await checked(source,row);}
  require(Array.isArray(manifest.files)&&manifest.files.length>0&&manifest.files.length<=256&&recipe.files.length===manifest.files.length,'output inventory differs');
  const names=new Set();total=0;
  for(const row of manifest.files){require(member(row.member)&&!names.has(row.member.toLowerCase())&&Number.isSafeInteger(row.bytes)&&row.bytes>0&&row.bytes<=32*1024*1024&&sha.test(row.sha256),'output member differs');names.add(row.member.toLowerCase());total+=row.bytes;require(total<=256*1024*1024,'output total exceeds limit');}
  require(recipe.files.every(row=>names.has(row.member?.toLowerCase()))&&new Set(recipe.files.map(row=>row.member?.toLowerCase())).size===names.size,'recipe/output members differ');
  return recipe;
}
async function installedExecutableHash(gameDir,manifest){
  const executable=await direct(gameDir,'FL_2027.exe');
  require((await fs.stat(executable)).size<=512*1024*1024,'game executable exceeds supported size');
  const digest = hash(await fs.readFile(executable));
  require(executableHashes(manifest).includes(digest),'this Football Life executable is unsupported');
  return digest;
}
async function validateGenerated(directory,manifest,gameExecutableSha256){
  for(const row of manifest.files)await checked(directory,{...row,path:'livecpk/'+row.member});
  const generated={schemaVersion:2,enabled:true,themeId:manifest.themeId,nativeBuild:manifest.nativeBuild,gameExecutableSha256,files:manifest.files,...(manifest.recordsBackdrop?{recordsBackdrop:manifest.recordsBackdrop}:{}),...(manifest.webHeatmap?{webHeatmap:manifest.webHeatmap}:{})};
  return Buffer.from(JSON.stringify(generated,null,2)+'\n');
}
async function defaultRunner({pythonPath,projectRoot,gameDir,source,output}){
  const result=await run(pythonPath,['-B',path.join(projectRoot,'tools/runtime-wonderkid-ui.py'),'--game',gameDir,'--theme',source,'--output',output],{windowsHide:true,timeout:180000,maxBuffer:512*1024});
  const parsed=JSON.parse(result.stdout);require(parsed?.schemaVersion===1&&Array.isArray(parsed.files),'generator response differs');
}
async function defaultSourceVerifier({pythonPath,projectRoot,gameDir,source,manifest}){
  const result=await run(pythonPath,['-B',path.join(projectRoot,'tools/runtime-wonderkid-ui.py'),'--game',gameDir,'--theme',source,'--verify-source-only'],{windowsHide:true,timeout:60000,maxBuffer:16384});
  const parsed=JSON.parse(result.stdout);require(parsed?.schemaVersion===1&&parsed.sourceVerified===true&&parsed.recipeSha256===manifest.recipe.sha256,'installed source verification differs');
}
export async function prepareLocalUiRecipe({projectRoot,source,manifest,contents,gameDir,pythonPath,cacheRoot,runner=defaultRunner,sourceVerifier=defaultSourceVerifier}){
  require(typeof projectRoot==='string'&&typeof pythonPath==='string'&&typeof cacheRoot==='string','the local generator is not configured');
  projectRoot=path.resolve(projectRoot);source=path.resolve(source);gameDir=path.resolve(gameDir);cacheRoot=path.resolve(cacheRoot);
  await safeCacheRoot(cacheRoot,gameDir,source);
  await validateLocalUiRecipe({projectRoot,source,manifest,contents});
  const gameExecutableSha256 = await installedExecutableHash(gameDir,manifest);
  const key=hash(Buffer.concat([contents,Buffer.from('\0'+(await fs.realpath(gameDir)).toLowerCase()+'\0'+gameExecutableSha256)]));
  const target=path.join(cacheRoot,key);
  if(pending.has(target))return pending.get(target);
  const operation=(async()=>{
    // Read and hash the installed CPK members even on a cache hit. A game
    // update may retain the EXE while changing its data archives.
    try{await sourceVerifier({pythonPath,projectRoot,gameDir,source,manifest});}catch{throw invalid('installed source verification failed; the current game/request was not changed');}
    await fs.mkdir(target,{recursive:true});
    require((await fs.realpath(target)).toLowerCase()===target.toLowerCase(),'cache links are forbidden');
    let index;
    try{const filename=await direct(target,'index.json');require((await fs.stat(filename)).size<=16384,'cache index exceeds bound');index=JSON.parse(await fs.readFile(filename,'utf8'));}catch(error){if(error.code!=='ENOENT'&&!(error instanceof SyntaxError))throw error;}
    if(index){
      require(index.owner===owner&&index.inputSha256===hash(contents)&&/^[a-f0-9]{32}$/.test(index.generation),'cache ownership differs');
      const directory=path.join(target,index.generation);
      try{
        const generated=await validateGenerated(directory,manifest,gameExecutableSha256);
        const filename=await direct(directory,'manifest.json');require((await fs.stat(filename)).size===generated.length,'cache manifest size differs');
        require((await fs.readFile(filename)).equals(generated),'cache manifest differs');
        return{source:directory,contents:generated,recipeSha256:manifest.recipe.sha256,cacheReused:true};
      }catch(error){if(error.code!=='ENOENT'&&error.code!=='INVALID_WONDERKID_UI')throw error;}
      // Corrupt/partial owned generations remain intact for diagnosis; a new
      // generation replaces only the pointer after full validation succeeds.
    }
    const generation=randomBytes(16).toString('hex'),directory=path.join(target,generation);
    await fs.mkdir(directory);
    try{
      await runner({pythonPath,projectRoot,gameDir,source,output:directory});
      const generated=await validateGenerated(directory,manifest,gameExecutableSha256);
      await fs.writeFile(path.join(directory,'manifest.json'),generated,{flag:'wx'});
      const next={schemaVersion:1,owner,inputSha256:hash(contents),generation,...(index?.generation?{previousGeneration:index.generation}:{})};
      const temporary=path.join(target,'index-'+generation+'.tmp');
      await fs.writeFile(temporary,JSON.stringify(next)+'\n',{flag:'wx'});await fs.rename(temporary,path.join(target,'index.json'));
      return{source:directory,contents:generated,recipeSha256:manifest.recipe.sha256,cacheReused:false};
    }catch(error){
      require(path.dirname(directory)===target&&/^[a-f0-9]{32}$/.test(path.basename(directory)),'partial cache cleanup scope differs');
      require((await fs.realpath(directory)).toLowerCase()===directory.toLowerCase()&&!(await fs.lstat(directory)).isSymbolicLink(),'partial cache cleanup path changed');
      await fs.rm(directory,{recursive:true,force:true});throw invalid(error.code==='INVALID_WONDERKID_UI'?error.message:'local conversion failed; the current game/request was not changed');
    }
  })();
  pending.set(target,operation);try{return await operation;}finally{pending.delete(target);}
}
