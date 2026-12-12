import { createHash } from 'node:crypto';
import { createReadStream, promises as fs } from 'node:fs';
import path from 'node:path';

function failure(code) { return Object.assign(new Error(code), { code }); }
const fingerprint = stat => [stat.dev, stat.ino, stat.size, stat.mtimeNs, stat.ctimeNs].map(String).join(':');

// Reuse a digest while polling the same, unchanged executable. Launch still
// verifies the executable hash bound to the prepared theme independently.
export function createExecutableIdentityReader() {
  let cached;
  return async function readIdentity(executablePath) {
    const filename = path.resolve(executablePath);
    const before = await fs.lstat(filename, { bigint: true });
    if (!before.isFile() || before.isSymbolicLink()) throw failure('GAME_EXECUTABLE_INVALID');
    if ((await fs.realpath(filename)).toLowerCase() !== filename.toLowerCase()) throw failure('GAME_EXECUTABLE_INVALID');
    const stamp = fingerprint(before);
    if (cached?.filename === filename && cached.stamp === stamp) return cached.identity;
    const digest = createHash('sha256');
    for await (const chunk of createReadStream(filename)) digest.update(chunk);
    const after = await fs.lstat(filename, { bigint: true });
    if (!after.isFile() || after.isSymbolicLink() || fingerprint(after) !== stamp) throw failure('GAME_EXECUTABLE_CHANGED');
    const identity = Object.freeze({ executablePath: filename, sha256: digest.digest('hex') });
    cached = { filename, stamp, identity };
    return identity;
  };
}
