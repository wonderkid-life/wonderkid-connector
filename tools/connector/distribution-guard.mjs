import fs from 'node:fs/promises';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';

export const sha256 = data => createHash('sha256').update(data).digest('hex');
export const canonical = value => JSON.stringify(value, (_, item) => item && typeof item === 'object' && !Array.isArray(item) ? Object.fromEntries(Object.entries(item).sort(([a],[b])=>a.localeCompare(b))) : item);
export const safeMember = value => typeof value === 'string' && value.length > 0 && !value.includes('\\') && !value.includes(':') && !value.startsWith('/') && value.split('/').every(part=>part && part!=='.' && part!=='..');
export async function readJson(filename) { return JSON.parse(await fs.readFile(filename,'utf8')); }
export async function tree(root, prefix='') {
  const rows=[];
  const rootStat=await fs.lstat(root); if(rootStat.isSymbolicLink() || !rootStat.isDirectory()) throw new Error('Distribution root must be a real directory.');
  for(const entry of (await fs.readdir(root,{withFileTypes:true})).sort((a,b)=>a.name.localeCompare(b.name))) {
    const member=prefix+entry.name, filename=path.join(root,entry.name), stat=await fs.lstat(filename);
    if(!safeMember(member) || stat.isSymbolicLink()) throw new Error('Unsafe distribution member: '+member);
    if(stat.isDirectory()) rows.push(...await tree(filename,member+'/'));
    else if(stat.isFile()) { const bytes=await fs.readFile(filename); rows.push({path:member,bytes:bytes.length,sha256:sha256(bytes)}); }
    else throw new Error('Non-regular distribution member: '+member);
  }
  const names=rows.map(row=>row.path.toLowerCase()); if(new Set(names).size!==names.length) throw new Error('Case-colliding distribution members.');
  return rows;
}
const policyPath=fileURLToPath(new URL('../../installer/distribution-policy.json',import.meta.url));
export async function loadPolicy(filename=policyPath){ const policy=await readJson(filename); if(policy.schemaVersion!==1 || !Array.isArray(policy.deniedSha256))throw new Error('Invalid distribution policy.'); return policy; }
export function assertNoForbiddenPayload(member, bytes, policy) {
  if(!safeMember(member))throw new Error('Unsafe member: '+member);
  if(policy.deniedSha256.includes(sha256(bytes)))throw new Error('Known game payload is forbidden: '+member);
  if(/(^|\/)(?:livecpk|reload-flow-assets)(?:\/|$)/i.test(member) || /\.(?:cpk|dpk|bsdiff|vcdiff|xdelta)$/i.test(member) || /(?:^|\/)FL_202[67]\.exe$/i.test(member))throw new Error('Ready game payload or opaque delta path is forbidden: '+member);
  if(bytes.subarray(0,8).toString('ascii')==='BSDIFF40' || bytes.subarray(0,3).equals(Buffer.from([0xd6,0xc3,0xc4])))throw new Error('Opaque binary delta is forbidden: '+member);
  // Structural detection also rejects whitespace/key-order variants of the old
  // game flow. A recipe contains operations and source hashes, not a full flow.
  if(bytes.length<8*1024*1024 && /^\s*[{[]/.test(bytes.subarray(0,100).toString('utf8'))) {
    let json; try{json=JSON.parse(bytes.toString('utf8'));}catch{}
    if(json?.events?.proceed && json?.events?.['0_goToTopMenu'] && json?.data?.type==='process' && json?.binFile)throw new Error('Ready game flow JSON is forbidden: '+member);
    if(json?.mode && /(?:binary-delta|bsdiff|vcdiff|xdelta)/i.test(json.mode))throw new Error('Opaque delta recipe is forbidden: '+member);
  }
}
export async function scanDistributionTree(root,{policy,policyFile}={}){
  policy??=await loadPolicy(policyFile); const rows=await tree(root);
  for(const row of rows)assertNoForbiddenPayload(row.path,await fs.readFile(path.join(root,...row.path.split('/'))),policy);
  return rows;
}
export function compareTrees(actual,expected,label='distribution'){
  const expectedMap=new Map();
  for(const row of expected){if(!safeMember(row.path)||expectedMap.has(row.path.toLowerCase()))throw new Error('Invalid expected tree.');expectedMap.set(row.path.toLowerCase(),row);}
  for(const row of actual){const match=expectedMap.get(row.path.toLowerCase());if(!match || match.path!==row.path)throw new Error('Unexpected '+label+' file: '+row.path);if(match.sha256!==row.sha256 || match.bytes!==row.bytes)throw new Error('Changed '+label+' file: '+row.path);expectedMap.delete(row.path.toLowerCase());}
  if(expectedMap.size)throw new Error('Missing '+label+' file: '+expectedMap.values().next().value.path);
}
