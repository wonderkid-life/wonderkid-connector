import fs from 'node:fs/promises';
import path from 'node:path';

const fl27ExecutableReleases = new Map([
  ['327c6df6c485f4993111f3dbb84315b49447aba5b120caf4267d7a0324983454', '27.1.0'],
  ['64382330cc98f0231dac69d4e977b1113a3b0aa244614a65b99415a36542a2c0', '27.1.1'],
  ['ef263e8533d7bf1470c7e67b33a3ccdb5b31114bdf57ea47c3cb75b6a09642d1', '27.1.2'],
]);

export function fl27ReleaseForExecutable(sha256) {
  return fl27ExecutableReleases.get(sha256);
}

export const FL27_MATCH_RELEASES = Object.freeze([...new Set(fl27ExecutableReleases.values())]);

// Only locally inspected layouts are supported by the native bridge.
// Discovery by filename is separate from the strict PE/signature checks in the
// native helpers and background preflight. Never infer compatibility from year.
export const GAME_PROFILES = Object.freeze([
  { id: 'fl26', year: 2026, label: 'Football Life 2026', executable: 'FL_2026.exe',
    launcher: 'FL 2026 start.exe', season: '2526', saveId: '2026', nativeBuild: 'fl26-26.2.0.3',
    pe: { machine: 0x8664, timestamp: 0x5f5ed4bf, imageSize: 0x1b9a6000, checksum: 0x1b5a9dae } },
  { id: 'fl27', year: 2027, label: 'Football Life 2027', executable: 'FL_2027.exe',
    launcher: 'FL 2027 start.exe', season: '2627', saveId: '2027', nativeBuild: 'fl27-27.0.0.0',
    pe: { machine: 0x8664, timestamp: 0x5f5ed4bf, imageSize: 0x1b9a6000, checksum: 0x1b5af980 },
    peAlternatives: [{ machine: 0x8664, timestamp: 0x5f5ed4bf, imageSize: 0x1bba6000,
      checksum: 0x1b7aea9c, sectionCount: 20 }] },
].map(profile => Object.freeze({ ...profile, pe: Object.freeze(profile.pe),
  ...(profile.peAlternatives && { peAlternatives: Object.freeze(profile.peAlternatives.map(Object.freeze)) }) })));

export function matchesGameProfilePe(profile, actual) {
  return [profile.pe, ...(profile.peAlternatives ?? [])]
    .some(expected => Object.entries(expected).every(([key, value]) => actual[key] === value));
}

export function gameProfile(id = 'fl26') {
  const profile = GAME_PROFILES.find(item => item.id === id);
  if (!profile) throw new Error('Unsupported Football Life version profile.');
  return profile;
}

export async function detectGameProfile(gameDir) {
  const found = [];
  for (const profile of GAME_PROFILES) {
    const stat = await fs.lstat(path.join(gameDir, profile.executable)).catch(error => {
      if (error.code === 'ENOENT' || error.code === 'ENOTDIR') return null;
      throw error;
    });
    if (stat?.isFile() && !stat.isSymbolicLink()) found.push(profile);
  }
  if (found.length > 1) throw Object.assign(new Error('This folder contains two Football Life versions. Select a separate installation folder.'),
    { code: 'INVALID_GAME_DIRECTORY', status: 422 });
  return found[0] ?? null;
}

export function requestGameProfile(request) {
  // Existing FL26 requests remain readable; new requests bind both fields.
  const profile = gameProfile(request?.gameProfileId ?? 'fl26');
  if ((request?.nativeBuild ?? (profile.id === 'fl26' ? profile.nativeBuild : null)) !== profile.nativeBuild) {
    throw new Error('The Football Life version in the match request does not match.');
  }
  return profile;
}
