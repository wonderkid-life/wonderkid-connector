// Prepares and verifies isolated installer tests. Only compile-smoke invokes a
// pinned compiler/extractor. This module never executes either installer.
import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { canonical, compareTrees, sha256, tree } from './distribution-guard.mjs';
import { extractInstaller } from './verify-distribution-installer.mjs';
import { verifyInstallerIncludes } from './installer-inputs.mjs';
import { verifyInstalledPackage } from './verify-installed-package.mjs';
const ROOT=fileURLToPath(new URL('../../',import.meta.url)),exec=promisify(execFile);
const hashPattern=/^[a-f0-9]{64}$/;
const oldInstallerSha='06f9e440f0d0101f6599ca796c456a718b814209f1a16fe0f35bcf120427885c';
const includes=['embedded-files.iss','features-basic.json'];
const legacyMembers=['connector-config.json','package-manifest.json','tools/native-highlight-runtime.lock.json','runtime/python/runtime.json','runtime/python/python312._pth'];
export const SMOKE_SCENARIOS=[
  {name:'fresh-core',selected:false,highlights:false,exitCode:0},
  {name:'legacy-upgrade',selected:false,highlights:false,exitCode:0},
  {name:'core-reinstall',selected:false,highlights:false,exitCode:0}
];
function safeRelative(value){return typeof value==='string'&&!value.includes('\\')&&!value.includes(':')&&!value.startsWith('/')&&value.split('/').every(part=>part&&part!=='.'&&part!=='..');}
async function contained(root,relative,{missing=false}={}){
  if(!safeRelative(relative))throw Error('Unsafe smoke path');
  const base=await fs.realpath(root);let current=base;
  for(const part of relative.split('/')){current=path.join(current,part);try{if((await fs.lstat(current)).isSymbolicLink())throw Error('Linked smoke input is forbidden');}catch(error){if(!missing||error.code!=='ENOENT')throw error;}}
  return current;
}
async function pinned(root,row){if(!hashPattern.test(row?.sha256??''))throw Error('Pinned smoke input required');const file=await contained(root,row.path),bytes=await fs.readFile(file);if(sha256(bytes)!==row.sha256||(row.bytes!==undefined&&row.bytes!==bytes.length))throw Error('Smoke input hash changed: '+row.path);return bytes;}
async function row(root,filename){const bytes=await fs.readFile(filename);return{path:path.relative(root,filename).replaceAll('\\','/'),sha256:sha256(bytes),bytes:bytes.length};}
async function json(file,value){await fs.writeFile(file,JSON.stringify(value,null,2)+'\n');}
function appRows(rows){return rows.filter(row=>row.path.startsWith('{app}/'));}
export function assertSmokeCompileProof(proof,plan){
  if(proof?.schemaVersion!==1||proof.result!=='pass'||proof.smokeDefine!==true||proof.installerExecuted!==false||proof.sourceAndStageStable!==true||proof.embeddedPayloadIdentical!==true||proof.productionInstaller?.sha256!==plan.productionInstaller.sha256||proof.smokeInstaller?.sha256!==plan.smokeInstaller.sha256||proof.sourceSnapshotSha256!==plan.sourceSnapshotSha256)throw Error('Exact SmokeTest compilation proof required');
  for(const key of ['registryExcluded','iconsExcluded','runExcluded','uninstallRegistrationExcluded'])if(proof.isolation?.[key]!==true)throw Error('Smoke isolation declaration differs');
}
export function assertSmokeIsolation(source,reconstructed){
  // Innounp 2.71.3 omits CreateUninstallRegKey from reconstructed text. Its
  // absence cannot prove that setting: bind it to the frozen /DSmokeTest source.
  if(!/#ifdef SmokeTest\s+AppId=\{\{3E2D25C1-5D16-4CEE-9271-F4604FB264E5\}\s+CreateUninstallRegKey=no\s+#else/.test(source)||!/#ifndef SmokeTest\s+\[Tasks\]/.test(source)||!/\[Run\][\s\S]*?#endif/.test(source))throw Error('Frozen source lacks explicit SmokeTest isolation guards');
  if(/^\[(Registry|Icons|Run)\]/mi.test(reconstructed)||!/^AppId=\{\{3E2D25C1-5D16-4CEE-9271-F4604FB264E5\}\s*$/mi.test(reconstructed)||!/^OutputBaseFilename=WonderkidSetupSmoke\s*$/mi.test(reconstructed))throw Error('Extracted SmokeTest metadata does not prove its variant or excluded side effects');
}
export function validateSmokePlan(plan){
  if(plan?.schemaVersion!==1||!['0.1.1','0.1.2','0.1.3','0.1.4','0.1.5','0.1.6','0.1.7','0.1.8','0.1.9','0.1.10','0.1.11'].includes(plan.version)||!hashPattern.test(plan.sourceSnapshotSha256??'')||!safeRelative(plan.workspace)||!/^artifacts\/connector\/[^/]+\/isolated-inno-smoke$/.test(plan.workspace))throw Error('Exact isolated smoke plan required');
  for(const key of ['productionInstaller','smokeInstaller','compileProof','attestation','legacyInstaller'])if(!safeRelative(plan[key]?.path)||!hashPattern.test(plan[key]?.sha256??''))throw Error('Pinned smoke plan input missing: '+key);
  for(const key of ['packageRoot','normalExtractedRoot','smokeExtractedRoot','legacyExtractedRoot'])if(!safeRelative(plan[key]))throw Error('Invalid smoke source root');
  if(!plan.productionInstaller.path.endsWith('/WonderkidSetup.exe')||!plan.smokeInstaller.path.endsWith('/WonderkidSetupSmoke.exe')||plan.productionInstaller.sha256===plan.smokeInstaller.sha256||plan.legacyInstaller.sha256!==oldInstallerSha)throw Error('Production, smoke and historical identities must remain distinct');
  if(canonical(plan.scenarios)!==canonical(SMOKE_SCENARIOS))throw Error('Exact migration scenarios required');
  return plan;
}
export function assertScanApproval(plan,planSha,approval){
  if(approval?.schemaVersion!==1||approval.kind!=='wonderkid-inno-isolated-smoke'||approval.approved!==true||approval.planSha256!==planSha||approval.protectionEnabled!==true||approval.exclusionsAdded!==false||!approval.completedAt||!Array.isArray(approval.scannedPayloads))throw Error('Root approval and exact pre-execution Defender scan required');
  for(const file of [plan.productionInstaller,plan.smokeInstaller])if(!approval.scannedPayloads.some(scan=>scan.sha256===file.sha256&&scan.threatsDetected===0))throw Error('Both installer hashes require clean scan evidence');
}
async function loadPlan(filename,expectedSha,root=ROOT){
  const bytes=await pinned(root,{path:path.relative(root,path.resolve(filename)).replaceAll('\\','/'),sha256:expectedSha}),plan=validateSmokePlan(JSON.parse(bytes));
  for(const key of ['productionInstaller','smokeInstaller','legacyInstaller'])await pinned(root,plan[key]);
  const proof=JSON.parse(await pinned(root,plan.compileProof));assertSmokeCompileProof(proof,plan);
  if(!Array.isArray(proof.harnessInputs)||canonical(proof.harnessInputs.map(input=>input.path).sort())!==canonical(['tools/connector/inno-smoke.mjs','tools/connector/run-inno-smoke.ps1']))throw Error('Reviewed smoke harness input set differs');
  for(const input of proof.harnessInputs)await pinned(root,input);
  const attestation=JSON.parse(await pinned(root,plan.attestation));
  if(attestation.result!=='pass'||attestation.mode!=='public-release'||attestation.installer.sha256!==plan.productionInstaller.sha256||attestation.sourceSnapshotSha256!==plan.sourceSnapshotSha256||attestation.sourceAndStageStable!==true)throw Error('Normal installer independent acceptance differs');
  const normal=await contained(root,plan.normalExtractedRoot),smoke=await contained(root,plan.smokeExtractedRoot);
  compareTrees(await tree(normal),attestation.fullExtractedTree,'normal extracted smoke input');
  compareTrees(appRows(await tree(smoke)),appRows(attestation.fullExtractedTree),'SmokeTest application payload');
  const stage=await contained(root,plan.packageRoot),manifest=JSON.parse(await fs.readFile(path.join(stage,'package-manifest.json')));
  for(const member of ['package-manifest.json','distribution-provenance.json'])if(sha256(await fs.readFile(path.join(stage,member)))!==attestation.controlManifestHashes?.[member])throw Error('Smoke package control changed: '+member);
  const provenance=JSON.parse(await fs.readFile(path.join(stage,'distribution-provenance.json')));
  for(const input of [...provenance.buildInputs,...provenance.files.filter(file=>file.kind==='source-copy')])await pinned(root,{...input,path:input.sourcePath??input.path});
  compareTrees(manifest.files.map(file=>({...file,path:'{app}/'+file.path})),appRows(attestation.fullExtractedTree).filter(file=>!['{app}/package-manifest.json','{app}/distribution-provenance.json'].includes(file.path)&&!file.path.endsWith('/installed-features.json')),'frozen smoke payload');
  return{plan,manifest,attestation,normal};
}
export async function compileSmokeVariant({buildRoot,attestationFile,outputRoot,legacyInstaller,legacyExtractedRoot,sourceRoot=ROOT}){
  const relative=value=>path.relative(sourceRoot,path.resolve(value)).replaceAll('\\','/');
  const build=await contained(sourceRoot,relative(buildRoot)),output=await contained(sourceRoot,relative(outputRoot),{missing:true});
  if(!relative(output).startsWith('artifacts/connector/'))throw Error('Smoke output must be a new artifact directory');
  const stage=path.join(build,'package'),provenance=JSON.parse(await fs.readFile(path.join(stage,'distribution-provenance.json'))),manifest=JSON.parse(await fs.readFile(path.join(stage,'package-manifest.json')));
  const attestation=JSON.parse(await fs.readFile(attestationFile)),production=await row(sourceRoot,path.join(build,'WonderkidSetup.exe'));
  if(attestation.result!=='pass'||attestation.mode!=='public-release'||attestation.installer.sha256!==production.sha256||attestation.sourceSnapshotSha256!==provenance.sourceSnapshotSha256||attestation.releaseBlockers.length)throw Error('Final public-mode independent acceptance required before SmokeTest compilation');
  const checkInputs=async()=>{for(const input of [...provenance.buildInputs,...provenance.files.filter(file=>file.kind==='source-copy')])await pinned(sourceRoot,{...input,path:input.sourcePath??input.path});return sha256(canonical(await tree(stage)));};
  const before=await checkInputs();await verifyInstallerIncludes(build,{...manifest,files:provenance.files});
  await fs.mkdir(output);for(const member of includes)await fs.copyFile(path.join(build,member),path.join(output,member));
  const compilerLock=JSON.parse(await fs.readFile(path.join(sourceRoot,'tools/connector/runtime.lock.json'))),compiler=path.join(sourceRoot,'.local/connector-build-tools/inno-'+compilerLock.inno.version+'/ISCC.exe'),compilerRow=await row(sourceRoot,compiler);
  const frozen=JSON.parse(await fs.readFile(path.join(sourceRoot,'installer/distribution-inputs.lock.json')));
  if(!frozen.buildTools.some(tool=>tool.sha256===compilerRow.sha256&&tool.producers.includes('inno-installer')))throw Error('Unreviewed smoke compiler');
  const result=await exec(compiler,['/Qp','/DSmokeTest','/DStageRoot='+stage,'/DOutputRoot='+output,path.join(sourceRoot,'installer/Wonderkid.iss')],{windowsHide:true,timeout:180000,maxBuffer:4*1024*1024});
  await fs.writeFile(path.join(output,'compile.log'),result.stdout+result.stderr);
  if(before!==await checkInputs())throw Error('Sources or stage changed during SmokeTest compilation');
  for(const member of includes)if(sha256(await fs.readFile(path.join(build,member)))!==sha256(await fs.readFile(path.join(output,member))))throw Error('Smoke include changed');
  const extracted=await extractInstaller({installer:path.join(output,'WonderkidSetupSmoke.exe'),destination:path.join(output,'extracted')});
  compareTrees(appRows(extracted.files),appRows(attestation.fullExtractedTree),'normal versus smoke embedded payload');
  const script=await fs.readFile(path.join(output,'extracted/install_script.iss'),'utf8');
  const sourceScript=await fs.readFile(path.join(sourceRoot,'installer/Wonderkid.iss'),'utf8');
  assertSmokeIsolation(sourceScript,script);
  const smoke=await row(sourceRoot,path.join(output,'WonderkidSetupSmoke.exe'));
  const proof={schemaVersion:1,result:'pass',smokeDefine:true,installerExecuted:false,sourceAndStageStable:true,embeddedPayloadIdentical:true,productionInstaller:production,smokeInstaller:smoke,sourceSnapshotSha256:provenance.sourceSnapshotSha256,compiler:compilerRow,sourceScript:await row(sourceRoot,path.join(sourceRoot,'installer/Wonderkid.iss')),isolation:{registryExcluded:true,iconsExcluded:true,runExcluded:true,uninstallRegistrationExcluded:true},limitations:['SmokeTest changes only the explicit isolation guards in the same frozen setup script; the normal installer is not executed.','Full embedded application payload matches the independently extracted normal installer.']};
  proof.harnessInputs=await Promise.all(['tools/connector/inno-smoke.mjs','tools/connector/run-inno-smoke.ps1'].map(member=>row(sourceRoot,path.join(sourceRoot,member))));
  proof.isolationEvidence={sections:'Absence of Registry/Icons/Run confirmed in extracted installer metadata; SmokeTest AppId and output name match.',uninstallRegistration:'CreateUninstallRegKey=no is bound to frozen /DSmokeTest source; the pinned extractor omits this field. Runtime named-key snapshots additionally check non-mutation.'};
  const proofFile=path.join(output,'compile-proof.json');await json(proofFile,proof);
  const legacyRow=await row(sourceRoot,path.resolve(legacyInstaller));if(legacyRow.sha256!==oldInstallerSha)throw Error('Historical installer differs');
  const version = /^AppVersion=([\d.]+)\s*$/m.exec(script)?.[1];
  const plan={schemaVersion:1,version,sourceSnapshotSha256:provenance.sourceSnapshotSha256,productionInstaller:production,smokeInstaller:smoke,compileProof:await row(sourceRoot,proofFile),attestation:await row(sourceRoot,path.resolve(attestationFile)),legacyInstaller:legacyRow,packageRoot:relative(stage),normalExtractedRoot:relative(path.join(path.dirname(attestationFile),'final-extracted')),smokeExtractedRoot:relative(path.join(output,'extracted')),legacyExtractedRoot:relative(path.resolve(legacyExtractedRoot)),workspace:relative(path.join(build,'isolated-inno-smoke')),scenarios:SMOKE_SCENARIOS};
  validateSmokePlan(plan);await json(path.join(output,'smoke-plan.json'),plan);return{plan:await row(sourceRoot,path.join(output,'smoke-plan.json')),executed:false};
}
export async function prepareSmokeFixtures({planFile,planSha256,sourceRoot=ROOT}){
  const {plan,manifest,normal}=await loadPlan(planFile,planSha256,sourceRoot),work=await contained(sourceRoot,plan.workspace,{missing:true});await fs.mkdir(work);
  const legacy=await contained(sourceRoot,plan.legacyExtractedRoot),oldManifest=JSON.parse(await fs.readFile(path.join(legacy,'{app}/package-manifest.json')));
  // Re-extract the immutable old EXE and compare this small seed, so a modified
  // historical staging directory cannot invent old metadata. No old PE is run.
  const actualOld=await extractInstaller({installer:await contained(sourceRoot,plan.legacyInstaller.path),destination:path.join(work,'old-extracted')});
  const oldActualMap=new Map(actualOld.files.map(file=>[file.path,file]));
  const legacyRows=[];for(const member of legacyMembers){const bytes=await fs.readFile(path.join(legacy,'{app}',member)),expected=oldActualMap.get('{app}/'+member);if(!expected||sha256(bytes)!==expected.sha256)throw Error('Historical metadata changed: '+member);if(member!=='package-manifest.json'&&!oldManifest.files.some(file=>file.path===member&&file.sha256===expected.sha256))throw Error('Historical seed not declared');legacyRows.push({path:member,sha256:sha256(bytes),bytes:bytes.length});}
  for(const scenario of plan.scenarios){const target=path.join(work,scenario.name);await fs.mkdir(target);
    if(scenario.name==='legacy-upgrade'){for(const member of legacyMembers){const destination=path.join(target,member);await fs.mkdir(path.dirname(destination),{recursive:true});await fs.copyFile(path.join(legacy,'{app}',member),destination);}await json(path.join(target,'installed-features.json'),{schemaVersion:1,highlights:true});}
    if(scenario.name==='core-reinstall'){for(const file of [...manifest.files,{path:'package-manifest.json'},{path:'distribution-provenance.json'}]){const destination=path.join(target,file.path);await fs.mkdir(path.dirname(destination),{recursive:true});await fs.copyFile(path.join(normal,'{app}',file.path),destination);}await json(path.join(target,'installed-features.json'),{schemaVersion:1,highlights:false});}
  }
  await fs.mkdir(path.join(work,'user-data'));await fs.writeFile(path.join(work,'user-data/career.json'),'{"fixture":"preserve-career"}\n');
  const seed={schemaVersion:1,planSha256,legacySeed:{kind:'representative-actual-v0.1.0-metadata',files:legacyRows,oldExecutableCopiedOrExecuted:false,fullLegacyInstallClaim:false},userDataBefore:await tree(path.join(work,'user-data'))};await json(path.join(work,'seed.json'),seed);return{workspace:plan.workspace,prepared:true,installerExecuted:false};
}
export async function smokePreflight({planFile,planSha256,approvalFile,approvalSha256,sourceRoot=ROOT}){
  const {plan}=await loadPlan(planFile,planSha256,sourceRoot),approval=JSON.parse(await pinned(sourceRoot,{path:path.relative(sourceRoot,path.resolve(approvalFile)).replaceAll('\\','/'),sha256:approvalSha256}));assertScanApproval(plan,planSha256,approval);
  const work=await contained(sourceRoot,plan.workspace),seed=JSON.parse(await fs.readFile(path.join(work,'seed.json')));if(seed.planSha256!==planSha256)throw Error('Fixture plan changed');
  return{plan,workspace:work,smokeInstaller:await contained(sourceRoot,plan.smokeInstaller.path),approvalSha256};
}
export async function verifySmokeRun({planFile,planSha256,approvalFile,approvalSha256,sourceRoot=ROOT}){
  const {plan,workspace}=await smokePreflight({planFile,planSha256,approvalFile,approvalSha256,sourceRoot});
  const execution=JSON.parse((await fs.readFile(path.join(workspace,'execution.json'),'utf8')).replace(/^\ufeff/,'')),seed=JSON.parse(await fs.readFile(path.join(workspace,'seed.json')));
  if(execution.planSha256!==planSha256||execution.approvalSha256!==approvalSha256||execution.registryUnchanged!==true||execution.shortcutsUnchanged!==true||execution.productionInstallerExecuted!==false||execution.smokeInstallerExecuted!==true||execution.smokeInstallerSha256!==plan.smokeInstaller.sha256||execution.cases.length!==plan.scenarios.length)throw Error('Exact isolated execution record required');
  const scenarios=[];
  for(const scenario of plan.scenarios){const run=execution.cases.find(value=>value.name===scenario.name),target=path.join(workspace,scenario.name);if(run?.exitCode!==scenario.exitCode)throw Error('Unexpected installer exit: '+scenario.name);
    const verified=await verifyInstalledPackage(target);if(verified.highlights!==scenario.highlights||verified.externalArchives!==0)throw Error('Installed feature state differs');
    const manifest=JSON.parse(await fs.readFile(path.join(target,'package-manifest.json')));
    if(manifest.files.some(file=>file.component!=='core'))throw Error('Installed package contains unexpected optional files');
    scenarios.push({...scenario,result:'pass',verified});
  }
  compareTrees(await tree(path.join(workspace,'user-data')),seed.userDataBefore,'fixture careers and clips');
  const report={schemaVersion:1,result:'pass',installerSha256:plan.productionInstaller.sha256,smokeInstallerSha256:plan.smokeInstaller.sha256,sourceSnapshotSha256:plan.sourceSnapshotSha256,compileProof:plan.compileProof,planSha256,approvalSha256,productionInstallerExecuted:false,smokeInstallerExecuted:true,embeddedPayloadIdentical:true,registryUnchanged:true,shortcutsUnchanged:true,scenarios,legacySeed:seed.legacySeed,fixtureCareerPreserved:true,externalDownloads:0,limitations:['The isolated SmokeTest variant executed the same setup migration code with protocol registration, shortcuts, postinstall launch and uninstall registration compiled out.','Normal installer behavior is supported by identical frozen source and extracted payload, not normal-installer execution.','Legacy tests use verified old metadata only.']};await json(path.join(workspace,'acceptance.json'),report);return report;
}
if(process.argv[1]&&import.meta.url===pathToFileURL(path.resolve(process.argv[1])).href){const args=process.argv.slice(2),get=key=>args.includes(key)?args[args.indexOf(key)+1]:undefined;try{let result;const common={planFile:get('--plan'),planSha256:get('--plan-sha256'),approvalFile:get('--approval'),approvalSha256:get('--approval-sha256')};if(args[0]==='compile-smoke')result=await compileSmokeVariant({buildRoot:get('--build'),attestationFile:get('--attestation'),outputRoot:get('--output'),legacyInstaller:get('--legacy-installer'),legacyExtractedRoot:get('--legacy-extracted')});else if(args[0]==='prepare')result=await prepareSmokeFixtures(common);else if(args[0]==='preflight')result=await smokePreflight(common);else if(args[0]==='verify')result=await verifySmokeRun(common);else throw Error('Use compile-smoke, prepare, preflight or verify');console.log(JSON.stringify(result,null,2));}catch(error){console.error(error.message);process.exitCode=1;}}
