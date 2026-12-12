import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { createHash } from 'node:crypto';
import { validateNativeHighlightRuntime } from '../lib/native-highlight-runtime.mjs';
import { validateLocalUiRecipe, UI_CONVERTER_FILES } from '../../src/bridge/wonderkid-ui-local.mjs';
import { platformOrigin } from '../../src/connector/transport.mjs';
import { connectorModuleFiles, verifyConnectorPackageImports } from './package-imports.mjs';
import { validateDistributionPackage } from './distribution-provenance.mjs';
const exec = promisify(execFile), hash = bytes => createHash('sha256').update(bytes).digest('hex');
const ROOT = fileURLToPath(new URL('../../', import.meta.url));
const toolFiles = ['extract-football-life.py', 'extract-football-life-appearance.py', 'extract-football-life-commentary.py', 'extract-football-life-kits.py', 'extract-startup-flow.py', 'native-highlight-runtime.lock.json'];
async function copyTree(source, dest, filter = () => true) {
  const st = await fs.lstat(source); if (st.isSymbolicLink()) throw new Error('Package source must not contain links: ' + source);
  if (!filter(source, st)) return;
  if (st.isDirectory()) { await fs.mkdir(dest, { recursive: true }); for (const name of await fs.readdir(source)) await copyTree(path.join(source,name),path.join(dest,name),filter); }
  else if (st.isFile()) { await fs.mkdir(path.dirname(dest), { recursive: true }); await fs.copyFile(source,dest); }
}
async function inventory(root, relative = '') {
  const result = [];
  for (const name of (await fs.readdir(path.join(root,relative))).sort()) {
    const member = relative ? relative + '/' + name : name, filename = path.join(root,...member.split('/')), st = await fs.lstat(filename);
    if (st.isSymbolicLink()) throw new Error('Package link');
    if (st.isDirectory()) result.push(...await inventory(root, member));
    else result.push({ path: member, bytes: st.size, sha256: hash(await fs.readFile(filename)) });
  }
  return result;
}
const exeBuilder = 'tools/connector/Build-ConnectorExecutables.ps1';
export const executablePaths = ['Wonderkid Connector.exe', 'runtime/WonderkidSessionHelper.exe'];

export async function buildWindowsExecutables(sourceRoot, outputRoot) {
  const receiptPath = outputRoot + '.json';
  // Prefer a PowerShell 7 installation when available. Respect the host's
  // script execution policy and never look for a shell in the checkout.
  let shell = path.join(process.env.SystemRoot ?? 'C:/Windows','System32/WindowsPowerShell/v1.0/powershell.exe');
  for (const dir of (process.env.PATH ?? '').split(path.delimiter)) {
    if (!path.isAbsolute(dir) || !path.relative(sourceRoot,dir).startsWith('..') &&
        !path.isAbsolute(path.relative(sourceRoot,dir))) continue;
    const candidate = path.join(dir,'pwsh.exe');
    if (await fs.stat(candidate).then(s=>s.isFile(),()=>false)) { shell=candidate; break; }
  }
  await exec(shell, ['-NoProfile','-NonInteractive','-File',path.resolve(sourceRoot,exeBuilder),
    '-SourceRoot',path.resolve(sourceRoot),'-OutputRoot',path.resolve(outputRoot),'-ReceiptPath',path.resolve(receiptPath)],
    {windowsHide:true,timeout:300000,maxBuffer:1024*1024});
  return JSON.parse((await fs.readFile(receiptPath,'utf8')).replace(/^\uFEFF/, ''));
}

export async function buildConnectorPackage({ output, serverOrigin, releaseId, themeSource = path.join(ROOT,'integrations/wonderkid-ui/local-recipe'), sourceRoot = ROOT, nodeBinary, buildId, mode = 'local-review' } = {}) {
  if (!output) throw new Error('Unique output directory required.');
  if (releaseId !== undefined && (typeof releaseId !== 'string' || !/^[a-f0-9]{32}$/.test(releaseId))) {
    throw new Error('The publisher release ID must be a 32-character lowercase hex value.');
  }
  if(!['local-review','public-release'].includes(mode))throw Error('Unknown package review mode');
  output = path.resolve(output);
  if (await fs.stat(output).then(()=>true,()=>false)) throw new Error('Refusing to replace an existing package directory.');
  if (serverOrigin) serverOrigin = platformOrigin(serverOrigin);
  await fs.mkdir(output, { recursive: true });
  const exclude = (p, st) => !['__pycache__', '.git', '.local', 'node_modules'].includes(path.basename(p)) && (!st.isFile() || !/\.(pyc|log)$/i.test(p));
  const modules = new Set(await connectorModuleFiles(sourceRoot));
  const review = JSON.parse(await fs.readFile(path.join(sourceRoot, 'installer/distribution-source-review.json'), 'utf8'));
  for (const row of review.files) {
    if (row.path.startsWith('src/bridge/') && !/\.(?:mjs|js|cjs)$/.test(row.path)) modules.add(row.path);
  }
  for (const member of modules) await copyTree(path.join(sourceRoot, member), path.join(output, member));
  // The local UI loads its one display face from this fixed same-origin asset.
  for (const name of ['barlow-condensed-extrabold-italic-latin.woff2','OFL.txt']) await copyTree(path.join(sourceRoot,'public/assets/fonts',name),path.join(output,'public/assets/fonts',name));
  await copyTree(path.join(sourceRoot,'integrations/sider'),path.join(output,'integrations/sider'),(p,st) => exclude(p,st) && !path.basename(p).startsWith('wonderkid-highlight-'));
  await copyTree(path.join(sourceRoot,'tools/vendor/cpk'),path.join(output,'tools/vendor/cpk'),exclude);
  for (const name of toolFiles) await copyTree(path.join(sourceRoot,'tools',name),path.join(output,'tools',name));
  for (const name of [...UI_CONVERTER_FILES,'tools/wonderkid_scoreboard_crests.py']) await copyTree(path.join(sourceRoot,name),path.join(output,name));
  await copyTree(path.join(sourceRoot,'tools/connector/ui-runtime.lock.json'),path.join(output,'tools/connector/ui-runtime.lock.json'));
  await copyTree(path.join(sourceRoot,'installer/THIRD-PARTY-NOTICES.txt'),path.join(output,'THIRD-PARTY-NOTICES.txt'));
  for (const name of ['bemaniutils-Unlicense.txt', 'dependency-source-notes.txt']) {
    await copyTree(path.join(sourceRoot,'installer/licenses',name),path.join(output,'licenses',name));
  }
  await copyTree(path.join(sourceRoot,'installer/dependency-provenance.json'),path.join(output,'dependency-provenance.json'));
  await copyTree(path.join(sourceRoot,'installer/brand/OFL.txt'),path.join(output,'licenses/Barlow-OFL.txt'));
  const nativeRuntime = await validateNativeHighlightRuntime(sourceRoot);
  await copyTree(path.dirname(nativeRuntime.python),path.join(output,'runtime/python'),exclude);
  const runtimeRoot = path.join(output,'runtime/python');
  const uiLock=JSON.parse(await fs.readFile(path.join(sourceRoot,'tools/connector/ui-runtime.lock.json'),'utf8')),pillow=uiLock.pillow;
  const pillowArchive=path.join(sourceRoot,...pillow.sourcePath.split('/')),pillowBytes=await fs.readFile(pillowArchive);
  if(uiLock.schemaVersion!==1||pillow.pythonAbi!=='cp312'||pillow.platform!=='win_amd64'||pillowBytes.length!==pillow.bytes||hash(pillowBytes)!==pillow.sha256)throw Error('Pinned core Pillow wheel differs.');
  const extractPillow="import pathlib,zipfile,sys; z=zipfile.ZipFile(sys.argv[1]); rows=z.infolist(); assert len(rows)<=512 and sum(i.file_size for i in rows)<=64*1024*1024; assert all(not i.filename.startswith('/') and '\\\\' not in i.filename and all(p not in ('..','.','') for p in pathlib.PurePosixPath(i.filename).parts) and (i.external_attr>>16)&0o170000!=0o120000 for i in rows); z.extractall(sys.argv[2])";
  await exec(nativeRuntime.python,['-I','-B','-c',extractPillow,pillowArchive,path.join(runtimeRoot,'ui-packages')],{windowsHide:true,timeout:30000});
  const records=[],builder='tools/connector/build-package.mjs',nodeTool={path:'official-node',version:process.version,sha256:hash(await fs.readFile(process.execPath))};
  const attest=async(outputPath,producer,inputPaths,tool,args,parameters)=>{const data=await fs.readFile(path.join(output,outputPath));records.push({outputPath,producer,sha256:hash(data),bytes:data.length,inputs:await Promise.all(inputPaths.map(async p=>({path:p,sha256:hash(await fs.readFile(path.join(sourceRoot,p)))}))),tool,arguments:args,...(parameters?{parameters}:{})});await fs.writeFile(path.join(path.dirname(output),'build-derivations.json'),JSON.stringify({schemaVersion:1,records},null,2)+'\n');};
  const pth='python312.zip\n.\nui-packages\n../../tools\n';
  await fs.writeFile(path.join(runtimeRoot,'python312._pth'),pth);
  await attest('runtime/python/python312._pth','python-search-path',[builder,'tools/connector/ui-runtime.lock.json'],nodeTool,{operation:'writeFile',text:pth});
  const runtimeManifest = JSON.parse(await fs.readFile(path.join(runtimeRoot,'runtime.json'),'utf8'));
  if(runtimeManifest.schemaVersion!==4 || Object.keys(runtimeManifest.files).some(name=>/^(?:video|site-packages)\//i.test(name)))throw Error('Unexpected embedded Python runtime');
  runtimeManifest.files = Object.fromEntries((await inventory(runtimeRoot)).filter(x=>x.path!=='runtime.json').map(x=>[x.path,x.sha256]));
  await fs.writeFile(path.join(runtimeRoot,'runtime.json'),JSON.stringify(runtimeManifest,null,2)+'\n');
  await attest('runtime/python/runtime.json','python-runtime-manifest',[builder,'tools/native-highlight-runtime.lock.json','tools/connector/ui-runtime.lock.json','runtime/python/runtime.json'],nodeTool,{operation:'inventory-runtime-and-refresh-hashes'},{baseRuntimeManifestSha256:hash(await fs.readFile(nativeRuntime.manifest))});
  const runtimeLock = JSON.parse(await fs.readFile(path.join(sourceRoot,'tools/connector/runtime.lock.json'),'utf8'));
  nodeBinary ??= path.join(sourceRoot,'.local/connector-build-tools/official-node-'+runtimeLock.node.version,'node-'+runtimeLock.node.version+'-win-x64/node.exe');
  if (hash(await fs.readFile(nodeBinary)) !== runtimeLock.node.executableSha256) throw new Error('Pinned official Node executable hash mismatch.');
  const nodeVersion = (await exec(nodeBinary,['--version'],{windowsHide:true})).stdout.trim();
  if(nodeVersion !== runtimeLock.node.version) throw new Error('Node runtime version mismatch.');
  await copyTree(nodeBinary,path.join(output,'runtime/node/node.exe'));
  const nodeLicense = path.join(path.dirname(nodeBinary),'LICENSE');
  if (!(await fs.readFile(nodeLicense,'utf8')).includes('Node.js')) throw new Error('Matching official Node runtime LICENSE required.');
  await copyTree(nodeLicense,path.join(output,'runtime/node/LICENSE'));
  // The recipe and original PNGs are copied; no prebuilt native menu is read
  // from a local candidate or included in the distribution.
  const themeBytes=await fs.readFile(path.join(themeSource,'manifest.json')),theme=JSON.parse(themeBytes);
  await validateLocalUiRecipe({projectRoot:sourceRoot,source:themeSource,manifest:theme,contents:themeBytes});
  for(const relative of ['manifest.json',theme.recipe.path,...theme.artwork.map(row=>row.path)])await copyTree(path.join(themeSource,relative),path.join(output,'assets/wonderkid-ui',relative));
  await fs.writeFile(path.join(output,'connector-config.json'),JSON.stringify({ schemaVersion:1,serverOrigin:serverOrigin??null,releaseChannel:serverOrigin?'configured-preview':'development',protocolVersion:1,rulesVersion:'wonderkid-0.4.0',featureSelectionRequired:true },null,2)+'\n');
  await attest('connector-config.json','connector-config',[builder],nodeTool,{serverOrigin:serverOrigin??null,featureSelectionRequired:true},{serverOrigin:serverOrigin??null,featureSelectionRequired:true});
  const exeStage = path.join(path.dirname(output),'windows-executables');
  const tools = await buildWindowsExecutables(sourceRoot,exeStage);
  const cscTool = {path:'tasks/net472/csc.exe',sha256:tools.compilerSha256};
  const invocation = {script:exeBuilder,deterministic:true,framework:'net48'};
  for (const member of executablePaths) await copyTree(path.join(exeStage,member),path.join(output,member));
  await attest(executablePaths[0],'csc-launcher',[builder,exeBuilder,'installer/WonderkidConnector.cs',
    'branding/wonderkid-v1/windows/wonderkid.ico','installer/brand/BarlowCondensed-ExtraBoldItalic.ttf',
    'installer/brand/wordmark-on-dark.png'],cscTool,invocation,tools);
  await attest(executablePaths[1],'csc-credential',[builder,exeBuilder,'installer/WonderkidCredential.cs'],cscTool,invocation,tools);
  const importInventory = await verifyConnectorPackageImports(output);
  const imports = await exec(path.join(output,'runtime/node/node.exe'),['--input-type=module','-e',"await import('./src/connector/host.mjs'); const {localPage}=await import('./src/connector/local-ui.mjs'); const {Script}=await import('node:vm'); new Script(localPage('test').match(/<script[^>]*>([\\s\\S]*?)<\\/script>/)[1]); console.log('connector-and-ui-imports-ok')"],{cwd:output,windowsHide:true,timeout:30000});
  const pycheck = await exec(path.join(runtimeRoot,'python.exe'),['-I','-B','-c','import PIL,vendor.cpk.cpkread,wonderkid_local_recipe; assert PIL.__version__=="13.0.0"; print("connector-python-ok")'],{cwd:output,windowsHide:true,timeout:30000});
  const files = (await inventory(output)).map(row => ({...row,component:'core'}));
  if(files.some(row=>/^(?:runtime\/python\/(?:video|site-packages)\/|tools\/(?:native[-_]video|native[-_]highlight[-_](?!runtime\.lock)|record-native-|clip-native-|verify-native-)|integrations\/sider\/wonderkid-highlight-)/i.test(row.path)))throw Error('Obsolete recording component in package');
  if (files.some(x=>/(^|\/)(\.local|\.env|test|discord)(\/|$)/i.test(x.path) || /FL_202[67]\.exe$|\.cpk$/i.test(x.path))) throw new Error('Forbidden distribution content.');
  const externalArchives = [];

  const embedded = files;
  const installRows = embedded.map(row => {
    const member = row.path.replaceAll('/','\\'), directory = path.posix.dirname(row.path).replaceAll('/','\\');
    return `Source: "{#StageRoot}\\${member}"; DestDir: "{app}${directory==='.'?'':'\\'+directory}"; Hash: "${row.sha256}"; Components: core; Flags: ignoreversion`;
  });
  await fs.writeFile(path.join(path.dirname(output),'embedded-files.iss'),installRows.join('\n')+'\nSource: "{#StageRoot}\\distribution-provenance.json"; DestDir: "{app}"; Flags: ignoreversion\n');
  await fs.writeFile(path.join(path.dirname(output),'features-basic.json'),JSON.stringify({schemaVersion:1,highlights:false})+'\n');
  const manifest = { schemaVersion:1,product:'Wonderkid Connector',version:'0.1.11',...(releaseId ? {releaseId} : {}),platform:'win32-x64',nodeVersion,nodeSource:runtimeLock.node,createdAt:new Date().toISOString(),signed:false,serverOrigin:serverOrigin??null,runtimeDelivery:'embedded-core',importInventory,externalArchives,files };
  await fs.writeFile(path.join(output,'package-manifest.json'),JSON.stringify(manifest,null,2)+'\n');
  const provenance=await validateDistributionPackage({root:output,manifest,sourceRoot,buildId:buildId??path.basename(path.dirname(output)),mode});
  const buildDerivationsSha256=hash(await fs.readFile(path.join(path.dirname(output),'build-derivations.json')));
  const basicCheck=await exec(path.join(runtimeRoot,'python.exe'),['-I','-B','-c','import PIL,wonderkid_local_recipe,importlib.util; assert PIL.__version__=="13.0.0"; assert all(importlib.util.find_spec(x) is None for x in ["numpy","cv2","imageio_ffmpeg"]); print("core-Pillow-present-no-legacy-video-libraries")'],{cwd:output,windowsHide:true,timeout:30000});
  return { output, files:files.length,bytes:files.reduce((n,f)=>n+f.bytes,0), externalArchives,checks:[imports.stdout.trim(),pycheck.stdout.trim(),basicCheck?.stdout.trim()].filter(Boolean),provenance:provenance.summary,buildDerivationsSha256,signed:false,serverOrigin:serverOrigin??null };
}
if(process.argv[1]&&import.meta.url===pathToFileURL(path.resolve(process.argv[1])).href){
  const args=process.argv.slice(2), get=key=>{const i=args.indexOf(key);return i<0?undefined:args[i+1]};
  if (args.includes('--csc')) throw Error('Compiler overrides are not allowed.');
  buildConnectorPackage({output:get('--output'),serverOrigin:get('--server-origin'),releaseId:args.includes('--release-id') ? get('--release-id') ?? '' : undefined,themeSource:get('--theme-source'),nodeBinary:get('--node-runtime'),mode:args.includes('--public-release')?'public-release':'local-review'}).then(x=>console.log(JSON.stringify(x,null,2))).catch(e=>{console.error(e.message);process.exitCode=1});
}
