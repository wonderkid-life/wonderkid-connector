import { createHash } from 'node:crypto';
import { execFile as execFileCallback } from 'node:child_process';
import { promises as fs } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';

const execFile = promisify(execFileCallback);
const ROOT = fileURLToPath(new URL('../../', import.meta.url));
const preparing = new Map();
const hash = bytes => createHash('sha256').update(bytes).digest('hex');
function require(value, message) { if (!value) throw new Error(message); }
function fields(value, names) {
  return value && Object.keys(value).length === names.length && names.every(name => Object.hasOwn(value, name));
}
function inside(root, relative) {
  require(typeof relative === 'string', 'Runtime path escapes application');
  const resolved = path.resolve(root, relative);
  require(!path.isAbsolute(relative) && !relative.includes('\\') && !relative.split('/').some(x=>!x||x==='.'||x==='..') && resolved.startsWith(root + path.sep), 'Runtime path escapes application');
  return resolved;
}

export async function validateNativeHighlightRuntime(root = ROOT) {
  root = path.resolve(root);
  const packaged = path.join(root, 'runtime', 'python');
  const directory = await fs.stat(path.join(packaged, 'runtime.json')).then(() => packaged, error => {
    if (error.code === 'ENOENT') return path.join(root, '.local', 'native-highlight-runtime');
    throw error;
  });
  const manifest = JSON.parse(await fs.readFile(path.join(directory, 'runtime.json'), 'utf8'));
  const lock = await fs.readFile(path.join(root, 'tools', 'native-highlight-runtime.lock.json'));
  const pinned = JSON.parse(lock);
  const common = ['schemaVersion', 'platform', 'pythonVersion', 'python'];
  require(fields(pinned, common) && pinned.schemaVersion === 4 && pinned.platform === 'win32-x64' &&
    /^3\.12\.\d+$/.test(pinned.pythonVersion) && /^[a-f0-9]{64}$/.test(pinned.python?.sha256) &&
    manifest.lockSha256 === hash(lock), 'Private runtime lock differs');
  require(fields(manifest, [...common, 'lockSha256', 'files']) && manifest.schemaVersion === pinned.schemaVersion &&
    manifest.platform === pinned.platform && manifest.pythonVersion === pinned.pythonVersion &&
    manifest.python === 'python.exe', 'Legacy or unsupported Python runtime');
  const required = ['python.exe', 'python312._pth', 'python312.dll', 'python312.zip', 'ui-packages/PIL/__init__.py',
    'ui-packages/PIL/_imaging.cp312-win_amd64.pyd'];
  require(manifest.files && required.every(name => Object.hasOwn(manifest.files, name)), 'Incomplete Python or Pillow runtime');
  for (const [relative, expected] of Object.entries(manifest.files)) {
    const filename = inside(directory, relative);
    require((!relative.includes('/') || relative.startsWith('ui-packages/')) &&
      (!/\.exe$/i.test(relative) || ['python.exe', 'pythonw.exe'].includes(relative)), 'Unexpected Python runtime member');
    require((await fs.realpath(filename)).toLowerCase() === filename.toLowerCase(), 'Runtime links are not allowed');
    require(/^[a-f0-9]{64}$/.test(expected) && hash(await fs.readFile(filename)) === expected, `Runtime file differs: ${relative}`);
  }
  // The builder copies this tree. Reject extra files left by an earlier installation.
  for (const member of await fs.readdir(directory, { recursive: true, withFileTypes: true })) {
    const relative = path.relative(directory, path.join(member.parentPath, member.name)).split(path.sep).join('/');
    require(!member.isSymbolicLink(), 'Runtime links are not allowed');
    if (member.isDirectory() || relative === 'runtime.json' || relative.split('/').includes('__pycache__')) continue;
    require(Object.hasOwn(manifest.files, relative), `Unexpected Python runtime member: ${relative}`);
  }
  const searchPaths = await fs.readFile(path.join(directory, 'python312._pth'), 'utf8');
  require(/^python312\.zip\n\.\nui-packages\n\.\.\/\.\.\/tools\n(?:import site\n)?$/.test(searchPaths.replaceAll('\r\n', '\n')),
    'Unexpected Python search path');
  return { python: inside(directory, manifest.python), manifest: path.join(directory, 'runtime.json') };
}

export async function resolveNativeHighlightRuntime({ root = ROOT, ensure = false } = {}) {
  root = path.resolve(root);
  try { return await validateNativeHighlightRuntime(root); }
  catch (error) {
    if (!ensure || error.code !== 'ENOENT') throw error;
  }
  require(process.platform === 'win32' && process.arch === 'x64', 'The Python runtime requires 64-bit Windows');
  if (!preparing.has(root)) {
    preparing.set(root, execFile('powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File',
      path.join(root, 'tools', 'prepare-native-highlight-runtime.ps1'), '-AppRoot', root],
    { windowsHide: true, timeout: 300_000, maxBuffer: 64 * 1024 }).finally(() => preparing.delete(root)));
  }
  await preparing.get(root);
  return validateNativeHighlightRuntime(root);
}
