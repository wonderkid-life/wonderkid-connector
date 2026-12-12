import fs from 'node:fs/promises';
import path from 'node:path';
import { canonical } from './distribution-guard.mjs';
import { assertEmbeddedCore } from './distribution-provenance.mjs';

export async function verifyInstallerIncludes(buildRoot, manifest) {
  // Pass merged provenance rows so the component and origin are independently checked.
  assertEmbeddedCore(manifest);
  const expected = manifest.files.map(row => {
    const member = row.path.replaceAll('/', '\\');
    const directory = path.posix.dirname(row.path).replaceAll('/', '\\');
    return `Source: "{#StageRoot}\\${member}"; DestDir: "{app}${directory === '.' ? '' : '\\' + directory}"; Hash: "${row.sha256}"; Components: core; Flags: ignoreversion`;
  });
  expected.push('Source: "{#StageRoot}\\distribution-provenance.json"; DestDir: "{app}"; Flags: ignoreversion');
  const actual = (await fs.readFile(path.join(buildRoot, 'embedded-files.iss'), 'utf8')).trim().split(/\r?\n/).map(line => line.trim()).filter(Boolean);
  if (canonical(actual) !== canonical(expected)) throw new Error('Installer embedded file directives differ from reviewed exact file list.');
  const entries = await fs.readdir(buildRoot);
  if (entries.some(entry => ['runtime-downloads.iss', 'retained-video-checks.iss', 'features-highlights.json'].includes(entry.toLowerCase()))) {
    throw new Error('Obsolete optional installer inputs must not be present.');
  }
  const bytes = await fs.readFile(path.join(buildRoot, 'features-basic.json'), 'utf8');
  if (bytes !== JSON.stringify({schemaVersion:1,highlights:false}) + '\n') throw new Error('Installer feature selection metadata changed.');
  return { embedded:manifest.files.length, externalArchives:0, featureVariants:1 };
}
