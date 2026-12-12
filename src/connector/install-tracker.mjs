import fs from 'node:fs/promises';
import path from 'node:path';
import { atomicJson, atomicBytes, readJson, digest, directDirectory, requireConnector as check } from './storage.mjs';
const members = ['SiderAddons/sider.ini','SiderAddons/modules/wonderkid-career.lua','SiderAddons/content/wonderkid-career/request.ini'];
const previousMembers = ['SiderAddons/sider.ini','SiderAddons/modules/nss-career.lua','SiderAddons/content/nss-career/request.ini'];
function validateRecord(record, gameDir) {
  check(record.schemaVersion === 1 && path.isAbsolute(record.gameDir) && record.gameDir === gameDir && Array.isArray(record.files), 'INSTALL_RECORD_INVALID');
  const paths = new Set(record.files.map(row => row.member));
  const layouts = [members, previousMembers, [...new Set([...members, ...previousMembers])]];
  check(paths.size === record.files.length && layouts.some(layout => layout.length === paths.size && layout.every(member => paths.has(member))), 'INSTALL_RECORD_INVALID');
}
async function bytes(filename) { const st=await fs.lstat(filename).catch(e=>{if(e.code==='ENOENT')return null;throw e}); if(!st)return null; check(st.isFile()&&!st.isSymbolicLink()&&st.size<4*1024*1024,'INSTALL_FILE_UNSAFE'); return fs.readFile(filename); }
export async function beginInstallTracking(root, gameDir) {
  gameDir=await fs.realpath(gameDir); await directDirectory(gameDir);
  const filename=path.join(root,'installed-mods',digest(gameDir.toLowerCase())+'.json');
  let record=await readJson(filename);
  if(!record||record.restored) record={schemaVersion:1,gameDir,files:[]};
  else validateRecord(record, gameDir);
  const missing = members.filter(member => !record.files.some(row => row.member === member));
  for (const member of missing) {
    const before = await bytes(path.join(gameDir, member));
    record.files.push({member, before:before?.toString('base64') ?? null, installedHash:before ? digest(before) : null});
  }
  if (missing.length) await atomicJson(filename, record);
  return async()=>{for(const row of record.files){const current=await bytes(path.join(gameDir,row.member));row.installedHash=current?digest(current):null}await atomicJson(filename,record)};
}
export async function restoreTrackedMods(root) {
  const dir=path.join(root,'installed-mods');const names=await fs.readdir(dir).catch(e=>{if(e.code==='ENOENT')return[];throw e});const results=[];
  for(const name of names){check(/^[a-f0-9]{64}\.json$/.test(name),'INSTALL_RECORD_INVALID');const record=await readJson(path.join(dir,name));if(record.restored)continue;
    validateRecord(record, record.gameDir);
    check(name === digest(record.gameDir.toLowerCase()) + '.json', 'INSTALL_RECORD_INVALID');
    const current=[];let changed=false;
    for(const row of record.files){const data=await bytes(path.join(record.gameDir,row.member));current.push(data);if((data?digest(data):null)!==row.installedHash)changed=true;}
    if(changed){results.push({gameDir:record.gameDir,status:'preserved-user-changes'});continue;}
    const written=[];
    try{for(let i=0;i<record.files.length;i++){const row=record.files[i],filename=path.join(record.gameDir,row.member);await directDirectory(path.dirname(filename));if(row.before===null){if(current[i])await fs.unlink(filename)}else await atomicBytes(filename,Buffer.from(row.before,'base64'));written.push(i)}record.restored=true;await atomicJson(path.join(dir,name),record);results.push({gameDir:record.gameDir,status:'restored'});}
    catch(error){for(const i of written.reverse()){const row=record.files[i],filename=path.join(record.gameDir,row.member);const expected=row.before===null?null:digest(Buffer.from(row.before,'base64')),actual=await bytes(filename);if((actual?digest(actual):null)!==expected)continue;if(current[i])await atomicBytes(filename,current[i]);else if(actual)await fs.unlink(filename)}throw error;}
  }
  return results;
}
