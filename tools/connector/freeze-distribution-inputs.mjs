// This is an explicit review operation, never invoked by the package builder.
// The path list and origin categories must be reviewed before freezing. New
// files are NOT discovered or assigned a default license by this program.
import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { canonical, assertNoForbiddenPayload, loadPolicy, readJson, safeMember, sha256 } from './distribution-guard.mjs';
const ROOT=fileURLToPath(new URL('../../',import.meta.url));

// Freeze the same verified NuGet packages the standalone builder extracts.
// Its temporary compiler is never taken from the Windows installation.
export async function verifyCompilerArchives(sourceRoot,review,metadata){
 const compiler=metadata.buildTools?.find(tool=>tool.id==='windows-csharp-compiler');
 const tool=review.buildTools?.find(item=>item.producers?.includes('csc-launcher'));
 if(!tool?.producers.includes('csc-credential') || tool.sha256!==compiler?.sha256 ||
    tool.path!=='.local/connector-exe-toolchain/compiler/tasks/net472/csc.exe' ||
    compiler.distribution!=='build-tool-only' || compiler.archives?.length!==2)
  throw Error('Reviewed Roslyn compiler and dependency metadata must agree.');
 for(const id of ['microsoft.net.compilers.toolset','microsoft.netframework.referenceassemblies.net48']){
  const pin=compiler.archives.find(entry=>entry.id===id);
  if(!pin || !/^\d+\.\d+\.\d+$/.test(pin.version) ||
     (id==='microsoft.net.compilers.toolset' && pin.version!==tool.version))
   throw Error('Missing or invalid compiler dependency pin: '+id);
  const archive=path.join(sourceRoot,'.local','connector-exe-toolchain',id+'.'+pin.version+'.zip');
  if(sha256(await fs.readFile(archive))!==pin.sha256)throw Error('Compiler archive changed: '+id);
 }
}

export function dependencyDeclaration(component,distribution){
 const blockers=[component.distributionPolicy?.commercialReleaseGate,...(component.sourceChain?.status?.includes('unresolved')?['Unresolved dependency source chain: '+component.id]:[])].filter(Boolean);
 return {source:{kind:'upstream-component',componentId:component.id,url:component.sourceUrl,commit:component.sourceCommit??null,sourceChain:component.sourceChain,noticePaths:component.noticePaths},license:component.license,versionOrCommit:component.sourceCommit??component.version,modifications:component.modifications,distributionRightsBasis:component.distributionRightsBasis,derivedFromUserInstallation:component.derivedFromUserInstallation,reviewStatus:blockers.length?'unresolved':'reviewed',releaseBlockers:blockers,distribution};
}
export async function freezeDistributionInputs({sourceRoot=ROOT,reviewFile='installer/distribution-source-review.json',output='installer/distribution-inputs.lock.json'}={}){
 const review=await readJson(path.join(sourceRoot,reviewFile)),metadata=await readJson(path.join(sourceRoot,'installer/dependency-provenance.json')),policy=await loadPolicy();
 if(review.schemaVersion!==1||!['reviewed-for-local-technical-preview','reviewed-for-public-release'].includes(review.status)||!Array.isArray(review.files)||!Array.isArray(review.buildInputs))throw new Error('Explicit reviewed source declarations required.');
 const files=new Map(),buildInputs=new Map();
 async function own(row,isBuild=false){
  if(!safeMember(row.sourcePath)||!safeMember(row.path))throw new Error('Unsafe reviewed source path.');
  const category=review.categories[row.category];if(!category||!category.allowedExtensions?.includes(path.posix.extname(row.sourcePath))||!category.evidence?.length)throw new Error('Unknown source category or extension: '+row.sourcePath);
  const bytes=await fs.readFile(path.join(sourceRoot,...row.sourcePath.split('/')));assertNoForbiddenPayload(row.path,bytes,policy);
  for(const input of row.inputs??[]){if(!safeMember(input.path)||sha256(await fs.readFile(path.join(sourceRoot,...input.path.split('/'))))!==input.sha256)throw new Error('Original artwork input changed: '+input.path);}
  const hash=sha256(bytes);return {...category,path:row.path,sourcePath:row.sourcePath,bytes:bytes.length,sha256:hash,kind:'source-copy',source:{kind:row.category,path:row.sourcePath,evidence:row.evidence??category.evidence,...(row.inputs?{inputs:row.inputs}:{})},modifications:row.modifications??category.modifications,versionOrCommit:'content-sha256:'+hash,distribution:isBuild?'build-input':(row.distribution??'embedded'),component:row.component??'core'};
 }
 for(const component of metadata.components){
  for(const row of component.sourceArchiveMembers??[]){
   const artifact=component.artifacts.find(a=>a.archive)??component.artifacts[0];
   if(!artifact||artifact.distribution==='build-tool-only')continue;
   if(artifact.distribution==='embedded'&&component.distributionPolicy?.embeddedAllowed!==true)throw new Error('Dependency embedding not approved: '+component.id);
   if(artifact.distribution==='optional-upstream-download'&&component.distributionPolicy?.optionalUpstreamDownloadAllowed!==true)throw new Error('Optional upstream distribution not approved: '+component.id);
   const containing=artifact.containedIn?metadata.components.flatMap(item=>item.artifacts??[]).find(item=>item.filename===artifact.containedIn):artifact;
   if(!containing?.url||!containing?.sha256)throw new Error('Exact upstream archive provenance missing: '+row.path);
   files.set(row.path,{...dependencyDeclaration(component,artifact.distribution),...row,kind:'upstream-file',component:artifact.distribution==='optional-upstream-download'?'highlights':'core',source:{...dependencyDeclaration(component,artifact.distribution).source,archive:containing.url,archiveSha256:containing.sha256,member:row.member}});
  }
  for(const row of component.artifacts??[])if(row.sourcePath&&row.path&&row.distribution!=='build-tool-only'){
   if(row.distribution!=='embedded-notice-only'&&component.distributionPolicy?.embeddedAllowed!==true)throw new Error('Dependency source embedding not approved: '+component.id);
   const declaration=dependencyDeclaration(component,row.distribution);
   files.set(row.path,{...declaration,...row,source:{...declaration.source,url:row.sourceUrl??component.sourceUrl},kind:'source-copy',component:'core'});
  }
  for(const row of component.buildInputs??[])buildInputs.set(row.path,{...dependencyDeclaration(component,'build-input'),...row,kind:'source-copy'});
 }
 for(const row of review.files){if(files.has(row.path))throw new Error('Project declaration would override dependency provenance: '+row.path);files.set(row.path,await own(row));}
 for(const row of review.buildInputs){if(buildInputs.has(row.path))continue;buildInputs.set(row.path,await own(row,true));}
 for(const row of review.generatedFiles??[]){
  const category=review.categories[row.category];if(!category||!row.inputPaths?.length)throw new Error('Unreviewed generated output declaration.');
  files.set(row.path,{...category,path:row.path,kind:'generated',inputPaths:row.inputPaths,component:row.component??'core',distribution:'embedded',source:{kind:row.category,evidence:category.evidence},versionOrCommit:'pending-content-snapshot',bytes:0,sha256:'0'.repeat(64)});
 }
 const archiveMap=new Map();
 for(const component of metadata.components)for(const artifact of component.artifacts??[])if(artifact.archive&&artifact.distribution==='optional-upstream-download')archiveMap.set(artifact.filename,{filename:artifact.filename,url:artifact.url,sha256:artifact.sha256,bytes:artifact.bytes,...(artifact.targetRoot?{targetRoot:artifact.targetRoot}:{}),extractedBytes:0,members:0});
 for(const component of metadata.components){
  const artifact=component.artifacts?.find(a=>a.archive&&a.distribution==='optional-upstream-download')??component.artifacts?.find(a=>a.containedIn);
  const archive=archiveMap.get(artifact?.filename??artifact?.containedIn);if(archive)for(const row of component.sourceArchiveMembers??[]){archive.extractedBytes+=row.bytes;archive.members++;}
 }
 const buildTools=[];
 await verifyCompilerArchives(sourceRoot,review,metadata);
 for(const item of review.buildTools??[]){
  if(!safeMember(item.path))throw Error('Unsafe reviewed build tool path: '+item.name);
  const filename=path.join(sourceRoot,...item.path.split('/')),bytes=await fs.readFile(filename);
  if(sha256(bytes)!==item.sha256)throw new Error('Reviewed build tool changed: '+item.name);
  buildTools.push(item);
 }
 const lock={schemaVersion:1,reviewedAt:review.reviewedAt,mode:review.status==='reviewed-for-public-release'?'public-release':'local-review',reviewSha256:sha256(canonical(review)),dependencyMetadataSha256:sha256(canonical(metadata)),buildTools,externalArchives:[...archiveMap.values()],files:[...files.values()].sort((a,b)=>a.path.localeCompare(b.path)),buildInputs:[...buildInputs.values()].sort((a,b)=>a.path.localeCompare(b.path)),scope:'Exact reviewed path/content allowlist. Generated outputs require named producers and separately pinned build invocation evidence. No legal clearance claim.'};
 const target=path.resolve(sourceRoot,output);await fs.mkdir(path.dirname(target),{recursive:true});await fs.writeFile(target,JSON.stringify(lock,null,2)+'\n',{flag:'wx'});return {output:target,files:lock.files.length,buildInputs:lock.buildInputs.length,sha256:sha256(await fs.readFile(target))};
}
if(process.argv[1]&&import.meta.url===pathToFileURL(path.resolve(process.argv[1])).href){if(!process.argv.includes('--freeze-reviewed-sources'))throw new Error('Explicit --freeze-reviewed-sources required; the normal build never updates its allowlist.');const i=process.argv.indexOf('--output');console.log(JSON.stringify(await freezeDistributionInputs({output:i<0?undefined:process.argv[i+1]})));}
