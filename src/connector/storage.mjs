import fs from 'node:fs/promises';
import path from 'node:path';
import { createHash, randomBytes } from 'node:crypto';

export function requireConnector(ok, code, message = code) {
  if (!ok) throw Object.assign(new Error(message), { code });
}
export const digest = value => createHash('sha256').update(value).digest('hex');
export function canonical(value) {
  if (Array.isArray(value)) return '[' + value.map(canonical).join(',') + ']';
  if (value && typeof value === 'object') return '{' + Object.keys(value).sort().filter(k => value[k] !== undefined).map(k => JSON.stringify(k) + ':' + canonical(value[k])).join(',') + '}';
  return JSON.stringify(value);
}
export const objectHash = value => digest(canonical(value));

export async function directDirectory(directory) {
  directory = path.resolve(directory);
  let cursor = directory;
  for (;;) {
    const st = await fs.lstat(cursor).catch(e => { if (e.code === 'ENOENT') return null; throw e; });
    requireConnector(!st?.isSymbolicLink(), 'CONNECTOR_UNSAFE_PATH');
    const parent = path.dirname(cursor); if (parent === cursor) break; cursor = parent;
  }
  await fs.mkdir(directory, { recursive: true, mode: 0o700 });
  return directory;
}

export async function atomicBytes(filename, value) {
  await directDirectory(path.dirname(filename));
  const st = await fs.lstat(filename).catch(e => { if (e.code === 'ENOENT') return null; throw e; });
  requireConnector(!st || st.isFile() && !st.isSymbolicLink(), 'CONNECTOR_UNSAFE_PATH');
  const temp = filename + '.tmp-' + randomBytes(8).toString('hex');
  let handle;
  try {
    handle = await fs.open(temp, 'wx', 0o600);
    await handle.writeFile(value); await handle.sync();
    await handle.close(); handle = null; await fs.rename(temp, filename);
  } finally { await handle?.close(); await fs.unlink(temp).catch(e => { if (e.code !== 'ENOENT') throw e; }); }
}
export const atomicJson = (filename, value) => atomicBytes(filename, JSON.stringify(value, null, 2) + '\n');

export async function readJson(filename, fallback = null, maximum = 64 * 1024 * 1024) {
  const st = await fs.lstat(filename).catch(e => { if (e.code === 'ENOENT') return null; throw e; });
  if (!st) return fallback;
  requireConnector(st.isFile() && !st.isSymbolicLink() && st.size <= maximum, 'CONNECTOR_INVALID_STATE');
  const bytes = await fs.readFile(filename);
  requireConnector(bytes.length <= maximum, 'CONNECTOR_INVALID_STATE');
  return JSON.parse(bytes.toString('utf8'));
}

// A single Connector owns a data directory. Launcher mutex and this OS lock are independent.
export async function acquireLock(root) {
  await directDirectory(root);
  const filename = path.join(root, 'connector.lock');
  let handle;
  try { handle = await fs.open(filename, 'wx', 0o600); }
  catch (error) {
    if (error.code !== 'EEXIST') throw error;
    const existing = await readJson(filename);
    requireConnector(Number.isSafeInteger(existing?.pid) && existing.pid > 0, 'CONNECTOR_LOCK_INVALID');
    let alive = true;
    try { process.kill(existing.pid, 0); } catch (e) { if (e.code === 'ESRCH') alive = false; }
    requireConnector(!alive, 'CONNECTOR_ALREADY_RUNNING', "Wonderkid Connector is already open.");
    // Never reclaim by pathname here: two stale-lock readers could steal a new
    // owner's lock. The Windows launcher reconciles stale files under its OS mutex.
    throw Object.assign(new Error("The previous session has ended. Open it again with Wonderkid Connector.exe."), { code: 'CONNECTOR_STALE_LOCK' });
  }
  const token = randomBytes(16).toString('hex');
  await handle.writeFile(JSON.stringify({ pid: process.pid, token, startedAt: new Date().toISOString() })); await handle.sync();
  return async () => {
    await handle.close();
    const value = await readJson(filename);
    if (value?.token === token) await fs.unlink(filename);
  };
}

export class ConnectorJournal {
  constructor(root) { this.root = path.resolve(root); this.filename = path.join(this.root, 'connector-state.json'); this.queue = Promise.resolve(); }
  async load() { return readJson(this.filename, { schemaVersion: 1, commands: {}, results: {}, active: null }); }
  change(fn) {
    const run = this.queue.then(async () => {
      const state = await this.load(); const result = await fn(state);
      // Retain identity and terminal ACKs, never repeated full career snapshots.
      // Pending or uncertain work is not pruned.
      for (const row of Object.values(state.commands)) if (row.ack) delete row.command;
      for (const row of Object.values(state.results)) if (row.status === 'delivered') { delete row.result; delete row.response; }
      await atomicJson(this.filename, state); return result;
    });
    this.queue = run.catch(() => {}); return run;
  }
}
