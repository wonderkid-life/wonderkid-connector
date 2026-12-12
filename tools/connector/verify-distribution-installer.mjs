import fs from 'node:fs/promises';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { canonical, compareTrees, readJson, scanDistributionTree, sha256, tree } from './distribution-guard.mjs';
import { validateDistributionPackage, verifyProvenancePayload } from './distribution-provenance.mjs';
import { verifyInstallerIncludes } from './installer-inputs.mjs';
import { verifyConnectorPackageImports } from './package-imports.mjs';
import { buildWindowsExecutables, executablePaths } from './build-package.mjs';
const exec=promisify(execFile),ROOT=fileURLToPath(new URL('../../',import.meta.url));
const upgradeProbe = 'tools/connector/installer-maintenance.mjs';
const upgradeResources = ['{tmp}/connector-upgrade-check.mjs', 'embedded/connector-upgrade-check.mjs'];

async function fileRow(filename,member){const bytes=await fs.readFile(filename);return {path:member,bytes:bytes.length,sha256:sha256(bytes)};}
async function freshDirectory(folder){await fs.mkdir(path.dirname(folder),{recursive:true});await fs.mkdir(folder);}
export async function extractInstaller({installer,destination,extractor,extractorLock}={}){
  extractorLock??=await readJson(path.join(ROOT,'tools/connector/extractor.lock.json'));
  extractor??=path.join(ROOT,'.local/connector-build-tools/innounp-'+extractorLock.version+'/extracted/innounp.exe');
  if(sha256(await fs.readFile(extractor))!==extractorLock.executableSha256)throw new Error('Unpinned installer extractor.');
  await freshDirectory(destination);
  const before=await fileRow(installer,'WonderkidSetup.exe');
  const result=await exec(extractor,[...extractorLock.arguments,'-d'+path.resolve(destination),path.resolve(installer)],{windowsHide:true,timeout:120000,maxBuffer:8*1024*1024});
  if(!result.stdout.includes('Inno Setup version detected:  '+extractorLock.supportedInnoVersion))throw new Error('Unexpected Inno archive version.');
  const after=await fileRow(installer,'WonderkidSetup.exe');if(canonical(before)!==canonical(after))throw new Error('Installer changed during extraction.');
  return {installer:before,files:await tree(destination),tool:extractorLock,log:result.stdout};
}

export function assertExtractedFileClasses(files){
  const internal=new Set(['embedded/InfoBefore.txt','embedded/CompiledCode.bin','embedded/WizardImage0.png','embedded/WizardSmallImage0.png','embedded/WizardImage0.bmp','embedded/WizardSmallImage0.bmp','embedded/english.isl','install_script.iss']);
  for(const row of files)if(!row.path.startsWith('{app}/')&&!internal.has(row.path)&&row.path!=='{tmp}/BarlowCondensed-ExtraBoldItalic.ttf'&&row.path!=='embedded/BarlowCondensed-ExtraBoldItalic.ttf'&&!upgradeResources.includes(row.path))throw new Error('Unknown installer-only member: '+row.path);
}
export function attributeExtractedTree(files,provenance,compiler){
  const payload=new Map(provenance.files.map(row=>['{app}/'+row.path,row]));
  const sourceMap=new Map(provenance.buildInputs.map(row=>[row.path,row]));
  const ownMetadata={license:'LicenseRef-Wonderkid-Project-Proprietary',versionOrCommit:'content-snapshot:'+provenance.sourceSnapshotSha256,modifications:'Generated package controls and hash inventories; no game data.',distributionRightsBasis:'Project-authored build metadata under the operator-authorized distribution scope; no legal clearance claim.',derivedFromUserInstallation:false,reviewStatus:'reviewed',releaseBlockers:[]};
  return files.map(file=>{
    if(payload.has(file.path))return {...payload.get(file.path),...file,distributionRole:'application-payload'};
    if(upgradeResources.includes(file.path)) {
      const original = payload.get('{app}/' + upgradeProbe);
      if (!original || original.sha256 !== file.sha256 || original.bytes !== file.bytes) throw new Error('Setup upgrade check differs from the reviewed application copy.');
      return { ...original, ...file, distributionRole: 'setup-only-resource' };
    }
    if(file.path.startsWith('{app}/')&&/\/(?:package-manifest\.json|distribution-provenance\.json|installed-features\.json)$/.test(file.path))return {...ownMetadata,...file,source:{kind:'generated-control-metadata',producer:'tools/connector/build-package.mjs',sourceSnapshotSha256:provenance.sourceSnapshotSha256},distributionRole:'embedded-control-file'};
    const input={
      '{tmp}/BarlowCondensed-ExtraBoldItalic.ttf':'installer/brand/BarlowCondensed-ExtraBoldItalic.ttf',
      'embedded/BarlowCondensed-ExtraBoldItalic.ttf':'installer/brand/BarlowCondensed-ExtraBoldItalic.ttf',
      'embedded/InfoBefore.txt':'installer/online-runtime-info.txt',
      'embedded/WizardImage0.bmp':'installer/brand/wizard-life.bmp',
      'embedded/WizardImage0.png':'installer/brand/wizard-life.bmp',
      'embedded/WizardSmallImage0.bmp':'installer/brand/wizard-wordmark.bmp',
      'embedded/WizardSmallImage0.png':'installer/brand/wizard-wordmark.bmp',
      'embedded/CompiledCode.bin':'installer/Wonderkid.iss'
    }[file.path];
    if(input){const original=sourceMap.get(input);if(!original)throw new Error('Setup resource lacks reviewed source provenance: '+file.path);return {...original,...file,source:{kind:'inno-emitted-resource',input:original.source,inputPath:input,inputSha256:original.sha256,compilerSha256:compiler.sha256},modifications:'Compiler-emitted setup resource; compared with separate control compilation. '+original.modifications,distributionRole:'setup-only-resource'};}
    if(file.path==='embedded/english.isl'||file.path==='install_script.iss')return {...ownMetadata,...file,license:'Inno Setup License (metadata) and GPL-2.0 extractor-generated representation; original project script rights retained',source:{kind:'extractor-reconstructed-view',originalCompiler:compiler,sourceInput:'installer/Wonderkid.iss'},modifications:'Innounp reconstructs a script or language stub from installer metadata; this is not a claim the reconstructed source file is shipped verbatim.',distributionRightsBasis:'Local audit representation of pinned Inno/project setup metadata; this representation is not an application payload.',distributionRole:'reconstructed-setup-metadata'};
    throw new Error('Extracted file lacks full provenance: '+file.path);
  });
}

async function verifyApp(extracted,stage,provenance,sourceRoot){
  const app=path.join(extracted,'{app}');
  const actual=await scanDistributionTree(app);
  const staged=await tree(stage);
  const extras=[];
  extras.push(await fileRow(path.join(path.dirname(stage),'features-basic.json'),'installed-features.json'));
  compareTrees(actual,[...staged,...extras],'extracted application');
  // The generated feature policy is checked separately from the application inventory.

  const payload=actual.filter(row=>!['installed-features.json','package-manifest.json','distribution-provenance.json'].includes(row.path));
  const packageManifest=await readJson(path.join(stage,'package-manifest.json'));
  compareTrees(payload,provenance.files.filter(row=>!(packageManifest.runtimeDelivery==='pinned-upstream-download'&&row.distribution==='optional-upstream-download')),'reviewed extracted application');
  if(sha256(await fs.readFile(path.join(app,'package-manifest.json')))!==provenance.controlManifestHashes['package-manifest.json'])throw new Error('Extracted package manifest hash differs.');
  const files=await tree(extracted),font=files.filter(row=>row.path.endsWith('/BarlowCondensed-ExtraBoldItalic.ttf'));
  if(font.length!==1)throw new Error('Expected exactly one dontcopy setup font.');
  const expected=await fileRow(path.join(sourceRoot,'installer/brand/BarlowCondensed-ExtraBoldItalic.ttf'),font[0].path);compareTrees(font,[expected],'setup font');
  const upgrade = files.filter(row => upgradeResources.includes(row.path));
  if (upgrade.length !== 1) throw new Error('Expected exactly one setup upgrade check.');
  compareTrees(upgrade, [await fileRow(path.join(stage, upgradeProbe), upgrade[0].path)], 'setup upgrade check');
  return {applicationFiles:actual.length,dontcopyFont:font[0],upgradeCheck:upgrade[0]};
}

export async function verifyDistributionInstaller({installer,packageRoot,reportRoot,sourceRoot=ROOT,extractor,compiler,mode='local-review',expectedBuildDerivationsSha256}={}){
  if(!installer||!packageRoot||!reportRoot)throw new Error('Installer, package root, and fresh report root required.');
  await freshDirectory(reportRoot);
  const provenance=await readJson(path.join(packageRoot,'distribution-provenance.json'));
  if(!/^[a-f0-9]{64}$/.test(expectedBuildDerivationsSha256??''))throw new Error('Trusted external build-derivations SHA256 required.');
  const derivationBytes=await fs.readFile(path.join(path.dirname(packageRoot),'build-derivations.json'));
  if(sha256(derivationBytes)!==expectedBuildDerivationsSha256)throw new Error('External build invocation receipt hash mismatch.');
  const checked=await validateDistributionPackage({root:packageRoot,manifest:await readJson(path.join(packageRoot,'package-manifest.json')),sourceRoot,buildId:provenance.buildId,mode,write:false});
  for(const key of ['files','buildInputs','inputLockSha256','policySha256','sourceSnapshotSha256','buildDerivationsSha256','controlManifestHashes','releaseBlockers'])if(canonical(checked.provenance[key])!==canonical(provenance[key]))throw new Error('Staged provenance differs from independently checked inputs: '+key);
  await verifyProvenancePayload(packageRoot,provenance,{mode});
  const checkSources=async()=>{for(const row of [...provenance.buildInputs,...provenance.files.filter(file=>file.kind==='source-copy')]){const member=row.sourcePath??row.path,actual=await fileRow(path.join(sourceRoot,...member.split('/')),row.path);compareTrees([actual],[row],'frozen compiler input');}return sha256(canonical(await tree(packageRoot)));};
  const before=await checkSources();
  const buildDir=path.dirname(packageRoot),control=path.join(reportRoot,'control-build');await fs.mkdir(control);
  await verifyInstallerIncludes(buildDir,{...await readJson(path.join(packageRoot,'package-manifest.json')),files:provenance.files});
  const includeRows=[];
  for(const member of ['embedded-files.iss','features-basic.json']){
    const bytes=await fs.readFile(path.join(buildDir,member));includeRows.push({path:member,bytes:bytes.length,sha256:sha256(bytes)});await fs.writeFile(path.join(control,member),bytes);
  }
  const runtimeLock=await readJson(path.join(sourceRoot,'tools/connector/runtime.lock.json'));
  compiler??=path.join(sourceRoot,'.local/connector-build-tools/inno-'+runtimeLock.inno.version+'/ISCC.exe');
  const compilerRow=await fileRow(compiler,'ISCC.exe');
  const inputLock=await readJson(path.join(sourceRoot,'installer/distribution-inputs.lock.json'));
  if(!inputLock.buildTools?.some(tool=>tool.sha256===compilerRow.sha256&&tool.producers?.includes('inno-installer')))throw new Error('Unreviewed installer compiler executable.');
  const compile=await exec(compiler,['/Qp','/DStageRoot='+path.resolve(packageRoot),'/DOutputRoot='+path.resolve(control),path.join(sourceRoot,'installer/Wonderkid.iss')],{windowsHide:true,timeout:180000,maxBuffer:4*1024*1024});
  await fs.writeFile(path.join(reportRoot,'control-compile.log'),compile.stdout+compile.stderr);
  if(before!==await checkSources())throw new Error('Package/source inputs changed across control compilation.');
  for(const row of includeRows)compareTrees([await fileRow(path.join(buildDir,row.path),row.path)],[row],'compiler include');
  const reference=await extractInstaller({installer:path.join(control,'WonderkidSetup.exe'),destination:path.join(reportRoot,'control-extracted'),extractor});
  const final=await extractInstaller({installer,destination:path.join(reportRoot,'final-extracted'),extractor});
  assertExtractedFileClasses(reference.files);assertExtractedFileClasses(final.files);
  const app=await verifyApp(path.join(reportRoot,'final-extracted'),packageRoot,provenance,sourceRoot);
  app.importInventory = await verifyConnectorPackageImports(path.join(reportRoot, 'final-extracted', '{app}'));
  await verifyApp(path.join(reportRoot,'control-extracted'),packageRoot,provenance,sourceRoot);
  compareTrees(final.files,reference.files,'complete independently extracted installer');
  const external=await readJson(path.join(packageRoot,'package-manifest.json'));
  const secondBuild = path.join(reportRoot,'recompiled-executables');
  const toolchain = await buildWindowsExecutables(sourceRoot,secondBuild);
  const executables = [];
  for (const member of executablePaths) {
    const payload = await fileRow(path.join(reportRoot,'final-extracted','{app}',member),member);
    const rebuilt = await fileRow(path.join(secondBuild,member),member);
    compareTrees([rebuilt],[payload],'independent Windows executable build');
    const receipt = provenance.files.find(file=>file.path===member)?.buildInvocation;
    if (!receipt || canonical(receipt.parameters)!==canonical(toolchain)) throw Error('Independent compiler receipt differs');
    executables.push(payload);
  }
  if(before!==await checkSources()) throw Error('Source or package changed during Windows executable verification');
  const report={schemaVersion:1,verifiedAt:new Date().toISOString(),result:'pass',mode,legalClearanceClaim:false,installer:final.installer,controlInstaller:reference.installer,extractor:final.tool,compiler:{...compilerRow,upstream:runtimeLock.inno},sourceSnapshotSha256:provenance.sourceSnapshotSha256,externalBuildReceiptSha256:expectedBuildDerivationsSha256,controlManifestHashes:{...provenance.controlManifestHashes,'distribution-provenance.json':sha256(await fs.readFile(path.join(packageRoot,'distribution-provenance.json')))},sourceAndStageStable:true,installerExecuted:false,gameInstallationTouched:false,registryTouched:false,application:app,reproducibleExecutables:executables,externalOptionalDownloads:external.externalArchives,compilerIncludes:includeRows,fullExtractedTree:final.files,setupMetadata:final.files.filter(row=>!row.path.startsWith('{app}/')),releaseBlockers:provenance.releaseBlockers,limitations:['Static unpacking verifies payload bytes and a second pinned-source compiler invocation verifies emitted setup resources. It does not prove runtime behavior or legal clearance.','Exact byte reproduction covers only the two unsigned C# programs. Setup itself has a separate download hash.','All application files are embedded and checked against the independently extracted installer.']};
  report.extractedFileProvenance=attributeExtractedTree(final.files,provenance,report.compiler);
  await fs.writeFile(path.join(reportRoot,'installer-attestation.json'),JSON.stringify(report,null,2)+'\n');
  await fs.writeFile(path.join(reportRoot,'extraction.log'),final.log);
  return report;
}
if(process.argv[1]&&import.meta.url===pathToFileURL(path.resolve(process.argv[1])).href){const args=process.argv.slice(2),get=key=>args.includes(key)?args[args.indexOf(key)+1]:undefined;try{const r=await verifyDistributionInstaller({installer:get('--installer'),packageRoot:get('--package'),reportRoot:get('--report'),expectedBuildDerivationsSha256:get('--build-receipt-sha256'),mode:args.includes('--public-release')?'public-release':'local-review'});console.log(JSON.stringify({result:r.result,installer:r.installer,files:r.fullExtractedTree.length,releaseBlockers:r.releaseBlockers}));}catch(error){console.error(error.message);process.exitCode=1;}}
