import fs from 'node:fs/promises';
import path from 'node:path';
import { createHash } from 'node:crypto';
import retiredModules from './retired-web-modules.json' with { type: 'json' };

const entries = ['connector.mjs', 'tools/connector/installer-maintenance.mjs', 'tools/connector/verify-installed-package.mjs'];
const fontAssets = new Set(['public/assets/fonts/barlow-condensed-extrabold-italic-latin.woff2', 'public/assets/fonts/OFL.txt']);
const permittedSource = /^(?:src\/(?:bridge|connector|shared|storage)\/|tools\/(?:connector|lib)\/)/;
const privateHashes = new Set(Object.entries(retiredModules)
  .filter(([member]) => member.startsWith('src/core/') || member.startsWith('public/'))
  .flatMap(([, hashes]) => hashes));

export function assertConnectorPath(member) {
  if (/^(?:src\/(?:core|platform)|api|deployment)(?:\/|$)/i.test(member) ||
      /^public\//i.test(member) && !fontAssets.has(member) ||
      /^(?:server\.mjs|platform-server\.mjs|src\/storage\/store\.mjs)$/i.test(member)) {
    throw new Error('Private web file in Connector: ' + member);
  }
}

// The application and the two standalone installer entry points use literal
// relative ESM imports, including JSON modules and deferred worker imports.
export async function connectorModuleFiles(sourceRoot, roots = entries) {
  const root = path.resolve(sourceRoot);
  const visited = new Set();
  async function visit(member) {
    if (visited.has(member)) return;
    assertConnectorPath(member);
    if (member !== 'connector.mjs' && !permittedSource.test(member) || !/\.(?:mjs|json)$/.test(member)) {
      throw new Error('Unexpected Connector import: ' + member);
    }
    const filename = path.resolve(root, member);
    if (path.relative(filename, await fs.realpath(filename))) throw new Error('Connector import uses a filesystem link: ' + member);
    visited.add(member);
    if (member.endsWith('.json')) return;
    const source = await fs.readFile(filename, 'utf8');
    for (const text of [source, source.replaceAll('\r\n', '\n'), source.replace(/\r?\n/g, '\r\n')]) {
      if (privateHashes.has(createHash('sha256').update(text).digest('hex'))) {
        throw new Error('Retired browser module in Connector: ' + member);
      }
    }
    for (const match of source.matchAll(/(?:\bfrom\s*|\bimport\s*(?:\(\s*)?)(['"])(\.[^'"\r\n]+)\1/g)) {
      const dependency = path.posix.join(path.posix.dirname(member), match[2]);
      await visit(dependency);
    }
  }
  for (const member of roots) await visit(member);
  return [...visited].sort();
}

export async function verifyConnectorPackageImports(root, roots = entries) {
  const allowed = new Set(await connectorModuleFiles(root, roots));
  async function inspect(directory) {
    for (const entry of await fs.readdir(path.join(root, directory), { withFileTypes: true })) {
      const member = path.posix.join(directory, entry.name);
      if (entry.isSymbolicLink()) throw new Error('Connector payload contains a link: ' + member);
      if (entry.isDirectory()) { await inspect(member); continue; }
      assertConnectorPath(member);
      if (/\.(?:js|mjs|cjs)$/i.test(member) && !allowed.has(member)) throw new Error('Unreachable JavaScript in Connector: ' + member);
    }
  }
  await inspect('');
  return { modules: [...allowed].filter(member => member.endsWith('.mjs')).length, publicModules: [] };
}
