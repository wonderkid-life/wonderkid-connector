import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createHash } from 'node:crypto';
import { validateNativeHighlightRuntime } from '../lib/native-highlight-runtime.mjs';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import retiredModules from './retired-web-modules.json' with { type: 'json' };

// Only remove distribution-owned legacy files. Unrecognized edits, links and
// the separate Connector data/game directories are left to their owners.
export async function removeRetiredModules(root, currentFiles, retired = retiredModules) {
  root = await fs.realpath(root);
  const installed = new Set(currentFiles.map(row => row.path));
  for (const [member, hashes] of Object.entries(retired)) {
    if (installed.has(member)) continue;
    const filename = path.resolve(root, member);
    if (!filename.startsWith(root + path.sep)) throw new Error('Invalid retired module path');
    const stat = await fs.lstat(filename).catch(error => { if (error.code !== 'ENOENT') throw error; });
    if (!stat?.isFile() || stat.isSymbolicLink() || path.relative(filename, await fs.realpath(filename))) continue;
    if (hashes.includes(createHash('sha256').update(await fs.readFile(filename)).digest('hex'))) await fs.unlink(filename);
  }
}

// Some older installations included a recorder. Retire only the exact shipped
// binary in the old installation directory before validating the core runtime.
async function retireRecorder(root, files) {
  const folder = 'runtime/python/video';
  const dir = path.join(root,folder);
  const resolved = await fs.realpath(dir).catch(error => { if (error.code !== 'ENOENT') throw error; });
  if (!resolved || path.relative(dir, resolved)) return;
  const digest = '605adcd7cb67a039c907039c80c7e9da2ed0d9118f9affa4c426e97285bf3161';
  for (const entry of await fs.readdir(dir, {withFileTypes:true})) {
    if (!entry.isFile() || !/\.exe$/i.test(entry.name)) continue;
    if ((await fs.lstat(path.join(dir,entry.name))).size !== 27648) continue;
    await removeRetiredModules(root,files,{[folder+'/'+entry.name]:[digest]});
  }
}

export async function verifyInstalledPackage(root = fileURLToPath(new URL('../../', import.meta.url)), { completeUpgrade = false } = {}) {
  root = path.resolve(root);
  const manifest = JSON.parse(await fs.readFile(path.join(root, 'package-manifest.json'), 'utf8'));
  if (manifest.schemaVersion !== 1 || !Array.isArray(manifest.files)) throw new Error('Invalid package manifest');
  const features = JSON.parse(await fs.readFile(path.join(root,'installed-features.json'),'utf8'));
  if (features.schemaVersion !== 1 || features.highlights !== false) throw new Error('Invalid installed feature selection');
  let checked = 0;
  for (const row of manifest.files) {
    if (row.component !== 'core') throw new Error('Unexpected package component');
    const file = path.resolve(root, row.path);
    if (!file.startsWith(root + path.sep) || path.isAbsolute(row.path) || !/^[a-f0-9]{64}$/.test(row.sha256)) throw new Error('Invalid package member');
    if ((await fs.realpath(file)).toLowerCase() !== file.toLowerCase()) throw new Error('Package links are not allowed');
    const bytes = await fs.readFile(file);
    if (bytes.length !== row.bytes || createHash('sha256').update(bytes).digest('hex') !== row.sha256) throw new Error('Package file differs: ' + row.path);
    checked++;
  }
  if (manifest.runtimeDelivery === 'embedded-core') {
    if (completeUpgrade) await retireRecorder(root,manifest.files);
    await validateNativeHighlightRuntime(root);
  }
  if(['0.1.1-localdata-preview','0.1.1','0.1.7','0.1.8'].includes(manifest.version)) {
    const imports = ['PIL', 'wonderkid_local_recipe'];
    if (manifest.files.some(row => row.path === 'tools/wonderkid_motion.py')) imports.push('wonderkid_motion');
    await promisify(execFile)(path.join(root,'runtime/python/python.exe'),['-I','-B','-c',`import ${imports.join(',')}; assert PIL.__version__=="13.0.0"`],{windowsHide:true,timeout:30000,maxBuffer:16384});
  }
  return {files: checked, highlights:false, externalArchives: manifest.externalArchives?.length ?? 0};
}
if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  const root = fileURLToPath(new URL('../../', import.meta.url));
  const completeUpgrade = process.argv.includes('--complete-upgrade');
  verifyInstalledPackage(root,{completeUpgrade}).then(async result => {
    if (completeUpgrade) {
      const manifest = JSON.parse(await fs.readFile(path.join(root, 'package-manifest.json'), 'utf8'));
      await removeRetiredModules(root, manifest.files);
    }
    console.log(JSON.stringify(result));
  }).catch(error => { console.error(error.message); process.exitCode = 1; });
}
