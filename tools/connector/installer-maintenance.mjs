import fs from 'node:fs/promises';
import path from 'node:path';
import os from 'node:os';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
const root=path.join(process.env.LOCALAPPDATA??os.homedir(),'Wonderkid','Connector');
async function readLock() {
  const filename = path.join(root, 'connector.lock');
  const stat = await fs.lstat(filename).catch(error => { if (error.code === 'ENOENT') return null; throw error; });
  if (!stat) return null;
  if (!stat.isFile() || stat.isSymbolicLink() || stat.size > 4096) throw Error('Connector lock could not be verified.');
  const lock = JSON.parse(await fs.readFile(filename, 'utf8'));
  if (!Number.isSafeInteger(lock?.pid) || lock.pid <= 0) throw Error('Connector lock could not be verified.');
  return lock;
}
try {
  const lock=await readLock();
  if(lock?.pid){let live=true;try{process.kill(lock.pid,0)}catch(e){if(e.code==='ESRCH')live=false}if(live)throw Error('Close Wonderkid Connector safely from its window first.');}
  if(process.platform==='win32'){
    const {stdout}=await promisify(execFile)('tasklist.exe',['/FO','CSV','/NH'],{windowsHide:true});
    if(stdout.split(/\r?\n/).some(line=>/^"(?:FL[_ ]?202[67][^"\\/]*|PES2021)\.exe",/i.test(line)))throw Error('Close Football Life before changing the installation.');
  }
  if(process.argv.includes('--uninstall')) {
    const { readJson } = await import('../../src/connector/storage.mjs');
    const { restoreTrackedMods } = await import('../../src/connector/install-tracker.mjs');
    const snapshot = await readJson(path.join(root, 'match-snapshot.json'));
    if (snapshot && !snapshot.completed) throw Error('A match is pending. Sync or cancel it through Connector before uninstalling.');
    const restored=await restoreTrackedMods(root);
    if(restored.some(row=>row.status!=='restored'))throw Error('Game files have changed since installation. Your changes are preserved; review your mod settings before uninstalling Connector.');
  }
  console.log('safe');
} catch(error){console.error(error.message);process.exitCode=1;}
