import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { canonical, compareTrees, loadPolicy, readJson, safeMember, scanDistributionTree, sha256 } from './distribution-guard.mjs';

const ROOT=fileURLToPath(new URL('../../',import.meta.url));
const required=['source','license','versionOrCommit','modifications','distributionRightsBasis','derivedFromUserInstallation'];
const generatedProducers=new Map([
 ['Wonderkid Connector.exe','csc-launcher'],['runtime/WonderkidSessionHelper.exe','csc-credential'],
 ['connector-config.json','connector-config'],['runtime/python/python312._pth','python-search-path'],
 ['runtime/python/runtime.json','python-runtime-manifest']
]);
const modes=new Set(['local-review','public-release']);
const embeddedExecutables = new Set([
  'Wonderkid Connector.exe', 'runtime/WonderkidSessionHelper.exe',
  'runtime/node/node.exe', 'runtime/python/python.exe', 'runtime/python/pythonw.exe'
]);

export function assertEmbeddedCore(manifest) {
  if (manifest.runtimeDelivery !== 'embedded-core' || !Array.isArray(manifest.externalArchives)
      || manifest.externalArchives.length) throw new Error('Only the embedded core installer is supported.');
  for (const row of manifest.files) {
    if (row.component !== 'core') throw new Error('Component differs from reviewed core allocation: ' + row.path);
    if (!safeMember(row.path) || /^runtime\/python\/(?:video|site-packages)\//i.test(row.path)
        || (/\.exe$/i.test(row.path) && !embeddedExecutables.has(row.path))
        || (row.distribution !== undefined && !['embedded', 'embedded-notice-only'].includes(row.distribution))) {
      throw new Error('Unexpected core package member: ' + row.path);
    }
  }
}

export async function verifyGeneratedConfiguration(file,bytes,manifest,sourceRoot){
  if(file==='runtime/python/python312._pth'){
    const expected='python312.zip\n.\nui-packages\n../../tools\n';
    if(bytes.toString('utf8')!==expected)throw new Error('Generated Python search path differs from the reviewed recipe.');
  }else if(file==='connector-config.json'){
    const expected={schemaVersion:1,serverOrigin:manifest.serverOrigin??null,releaseChannel:manifest.serverOrigin?'configured-preview':'development',protocolVersion:1,rulesVersion:'wonderkid-0.4.0',featureSelectionRequired:true};
    if(canonical(JSON.parse(bytes))!==canonical(expected))throw new Error('Generated Connector configuration differs from declared package identity.');
  }else if(file==='runtime/python/runtime.json'){
    const lockBytes=await fs.readFile(path.join(sourceRoot,'tools/native-highlight-runtime.lock.json')),lock=JSON.parse(lockBytes);
    if(lock.schemaVersion!==4)throw new Error('Unsupported Python runtime lock.');
    const expected={schemaVersion:4,platform:lock.platform,pythonVersion:lock.pythonVersion,lockSha256:sha256(lockBytes),python:'python.exe',files:Object.fromEntries(manifest.files.filter(row=>row.path.startsWith('runtime/python/')&&row.path!=='runtime/python/runtime.json').map(row=>[row.path.slice('runtime/python/'.length),row.sha256]))};
    if(canonical(JSON.parse(bytes))!==canonical(expected))throw new Error('Generated Python runtime manifest differs from exact package rows.');
  }else if(!generatedProducers.has(file)){
    throw new Error('Unknown generated configuration: '+file);
  }
}
export function assertProvenanceRow(row,mode='local-review'){
  if(!modes.has(mode))throw new Error('Unknown distribution review mode.');
  if(!safeMember(row.path)||!Number.isSafeInteger(row.bytes)||row.bytes<0||!/^[a-f0-9]{64}$/.test(row.sha256))throw new Error('Invalid provenance file: '+row.path);
  for(const field of required)if(row[field]===undefined||row[field]===null||row[field]==='')throw new Error('Missing provenance '+field+': '+row.path);
  if(typeof row.derivedFromUserInstallation!=='boolean'||!Array.isArray(row.releaseBlockers))throw new Error('Invalid rights declaration: '+row.path);
  if(row.derivedFromUserInstallation)throw new Error('User-installation-derived payload cannot be distributed: '+row.path);
  if(!['reviewed','unresolved'].includes(row.reviewStatus))throw new Error('Unreviewed distribution input: '+row.path);
  if(row.reviewStatus==='unresolved'&&!row.releaseBlockers.length)throw new Error('Unresolved rights require an explicit blocker: '+row.path);
  if(mode==='public-release'&&(row.releaseBlockers.length||row.reviewStatus!=='reviewed'))throw new Error('Public release blocked: '+row.path);
}

export function verifyExecutableTools(record,metadata) {
  const pin = metadata.buildTools.find(tool=>tool.id==='windows-csharp-compiler');
  const script = 'tools/connector/Build-ConnectorExecutables.ps1';
  if (!pin || pin.archives?.length!==2 || pin.referenceInputs?.length!==6 ||
      !record.inputs.some(input=>input.path===script) ||
      canonical(record.arguments)!==canonical({script,deterministic:true,framework:'net48'}) ||
      canonical(record.tool)!==canonical({path:'tasks/net472/csc.exe',sha256:pin.sha256}))
    throw Error('Unexpected Windows compiler or build invocation');
  const expected = {schemaVersion:1,compilerSha256:pin.sha256,
    archives:pin.archives.map(({id,version,sha256})=>({id,version,sha256})),
    references:pin.referenceInputs.map(({name,sha256})=>({name,sha256}))};
  if(canonical(record.parameters)!==canonical(expected))
    throw Error('Windows compiler archives or reference assemblies differ from the approved toolchain');
}

export async function validateDistributionPackage({root,manifest,sourceRoot=ROOT,buildId,mode='local-review',inputLock,policyFile,derivations,write=true}={}){
  if(!modes.has(mode))throw new Error('Unknown distribution review mode.');
  if(!buildId||typeof buildId!=='string')buildId=path.basename(path.dirname(path.resolve(root)));
  const lockPath=path.join(sourceRoot,'installer/distribution-inputs.lock.json');
  inputLock??=await readJson(lockPath);
  if(inputLock.schemaVersion!==1||!Array.isArray(inputLock.files)||!Array.isArray(inputLock.buildInputs))throw new Error('Reviewed distribution input lock required.');
  const policy=await loadPolicy(policyFile);
  const physical=await scanDistributionTree(root,{policy});
  const manifestBytes=await fs.readFile(path.join(root,'package-manifest.json'));
  if(canonical(JSON.parse(manifestBytes))!==canonical(manifest))throw new Error('Package manifest differs from supplied manifest.');
  const filesByPath=new Map(inputLock.files.map(row=>[row.path,row]));
  if(filesByPath.size!==inputLock.files.length)throw new Error('Duplicate reviewed input path.');
  const inputs=[];
  for(const row of inputLock.buildInputs){
    assertProvenanceRow(row,mode);
    const bytes=await fs.readFile(path.join(sourceRoot,...row.path.split('/')));
    if(sha256(bytes)!==row.sha256||bytes.length!==row.bytes)throw new Error('Frozen build input changed: '+row.path);
    inputs.push(row);
  }
  const sourceSnapshotSha256=sha256(canonical({inputs:inputs.map(({path,sha256,bytes})=>({path,sha256,bytes})),files:inputLock.files.filter(row=>row.kind!=='generated').map(({path,sourcePath,sha256,bytes})=>({path,sourcePath,sha256,bytes}))}));
  derivations??=await readJson(path.join(path.dirname(root),'build-derivations.json'));
  if(derivations.schemaVersion!==1||!Array.isArray(derivations.records))throw new Error('Build invocation attestation required.');
  if(canonical(manifest.externalArchives??[])!==canonical(inputLock.externalArchives??[]))throw new Error('External download metadata differs from reviewed archive allowlist.');
  assertEmbeddedCore(manifest);
  const result=[];
  for(const file of manifest.files){
    const reviewed=filesByPath.get(file.path);if(!reviewed)throw new Error('File absent from reviewed allowlist: '+file.path);
    if(reviewed.component!=='core'||file.component!==reviewed.component)throw new Error('Component differs from reviewed allocation: '+file.path);
    const row={...reviewed,path:file.path,bytes:file.bytes,sha256:file.sha256};
    if(reviewed.kind==='source-copy'){
      if(!safeMember(reviewed.sourcePath))throw new Error('Invalid original input path.');
      const bytes=await fs.readFile(path.join(sourceRoot,...reviewed.sourcePath.split('/')));
      if(sha256(bytes)!==reviewed.sha256||bytes.length!==reviewed.bytes)throw new Error('Reviewed source changed: '+reviewed.sourcePath);
      if(file.sha256!==reviewed.sha256||file.bytes!==reviewed.bytes)throw new Error('Copied source changed: '+file.path);
    }else if(reviewed.kind==='upstream-file'){
      if(file.sha256!==reviewed.sha256||file.bytes!==reviewed.bytes)throw new Error('Pinned upstream file changed: '+file.path);
    }else if(reviewed.kind==='generated'){
      if(!Array.isArray(reviewed.inputPaths)||!reviewed.inputPaths.length||reviewed.inputPaths.some(member=>!inputs.some(input=>input.path===member)))throw new Error('Generated file lacks frozen build inputs: '+file.path);
      const evidence=derivations.records.filter(record=>record.outputPath===file.path);
      if(evidence.length!==1||evidence[0].producer!==generatedProducers.get(file.path)||!generatedProducers.has(file.path))throw new Error('Unknown or unattested generated producer: '+file.path);
      const record=evidence[0];
      if(record.sha256!==file.sha256||record.bytes!==file.bytes||!Array.isArray(record.inputs)||!record.inputs.length||!record.arguments||!record.tool||!/^[a-f0-9]{64}$/.test(record.tool.sha256))throw new Error('Generated output differs from build invocation: '+file.path);
      if(!inputLock.buildTools?.some(tool=>tool.sha256===record.tool.sha256&&tool.producers?.includes(record.producer)))throw new Error('Unreviewed producer executable: '+file.path);
      if(record.producer==='csc-launcher' || record.producer==='csc-credential'){
        const tools = await readJson(path.join(sourceRoot,'installer/dependency-provenance.json'));
        if(sha256(canonical(tools))!==inputLock.dependencyMetadataSha256)throw Error('Compiler dependency metadata changed');
        verifyExecutableTools(record,tools);
      }
      if(new Set(record.inputs.map(input=>input.path)).size!==record.inputs.length||record.inputs.length!==reviewed.inputPaths.length)throw new Error('Generated producer input set differs: '+file.path);
      if(!Array.isArray(record.arguments)&&(!record.arguments||typeof record.arguments!=='object'))throw new Error('Invalid producer invocation arguments.');
      for(const member of reviewed.inputPaths){const frozen=inputs.find(input=>input.path===member),observed=record.inputs.find(input=>input.path===member);if(!observed||observed.sha256!==frozen.sha256)throw new Error('Generated producer input differs: '+member);}
      await verifyGeneratedConfiguration(file.path,await fs.readFile(path.join(root,...file.path.split('/'))),manifest,sourceRoot);
      row.buildInvocation=record;
      row.versionOrCommit='content-snapshot:'+sourceSnapshotSha256;
      row.source={...row.source,buildId,sourceSnapshotSha256,inputPaths:reviewed.inputPaths};
    }else throw new Error('Unknown input kind: '+file.path);
    assertProvenanceRow(row,mode);result.push(row);
  }
  const declaredPaths=new Set(result.map(row=>row.path));
  if(declaredPaths.size!==result.length)throw new Error('Duplicate declared distribution file.');
  for(const reviewed of inputLock.files)if(!declaredPaths.has(reviewed.path))throw new Error('Missing reviewed distribution file: '+reviewed.path);
  assertEmbeddedCore({...manifest,files:result});
  compareTrees(physical.filter(row=>!['package-manifest.json','distribution-provenance.json'].includes(row.path)),result,'staged package');
  const blockers=[...new Set([...result,...inputs].flatMap(row=>row.releaseBlockers))];
  const provenance={schemaVersion:1,buildId,mode,createdAt:new Date().toISOString(),sourceSnapshotSha256,inputLockSha256:sha256(canonical(inputLock)),policySha256:sha256(canonical(policy)),buildDerivationsSha256:sha256(canonical(derivations)),legalClearanceClaim:false,releaseBlockers:blockers,sourceControl:{commit:null,basis:'Reviewed content hashes; no unverified Git commit is asserted.'},controlManifestHashes:{'package-manifest.json':sha256(manifestBytes)},buildInputs:inputs,files:result,externalArchives:manifest.externalArchives??[],selfHash:'Recorded by an external installer attestation, never recursively inside this file.'};
  if(write)await fs.writeFile(path.join(root,'distribution-provenance.json'),JSON.stringify(provenance,null,2)+'\n');
  return {provenance,summary:{files:result.length,embeddedFiles:result.length,releaseBlockers:blockers,mode,sourceSnapshotSha256}};
}

export async function verifyProvenancePayload(root,provenance,{mode=provenance.mode,policyFile}={}){
  if(!modes.has(mode))throw new Error('Unknown distribution review mode.');
  if(provenance.schemaVersion!==1||!Array.isArray(provenance.files)||provenance.legalClearanceClaim!==false)throw new Error('Invalid provenance manifest.');
  for(const row of provenance.files)assertProvenanceRow(row,mode);
  const actual=await scanDistributionTree(root,{policyFile});
  const manifest=await readJson(path.join(root,'package-manifest.json'));
  if(sha256(await fs.readFile(path.join(root,'package-manifest.json')))!==provenance.controlManifestHashes['package-manifest.json'])throw new Error('Package manifest control hash mismatch.');
  assertEmbeddedCore(manifest);
  assertEmbeddedCore({...provenance,runtimeDelivery:manifest.runtimeDelivery});
  compareTrees(actual.filter(row=>!['package-manifest.json','distribution-provenance.json'].includes(row.path)),provenance.files,'provenance payload');
  return {files:actual.length,releaseBlockers:provenance.releaseBlockers};
}
