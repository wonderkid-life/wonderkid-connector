import { execFile as execFileCallback } from 'node:child_process';
import { lstat } from 'node:fs/promises';
import path from 'node:path';
import { promisify } from 'node:util';
import { parseCommentaryCatalog, createCommentaryResolver } from './football-life-commentary.mjs';

const execFile = promisify(execFileCallback);
export const NO_PLAYER_CALLNAME = 0xffffffff;
export const NO_TEAM_CALLNAME = 0xfffe;

// Catalogue extraction is read-only. A missing/unsupported catalogue uses the
// native no-name option, never the identity inherited from an editable slot.
export async function loadCommentaryCatalog(gameDir, { projectRoot, pythonPath, roots = [] } = {}) {
  try {
    const archive = await lstat(path.join(gameDir, 'Data', 'dt40_all.cpk'));
    if (!archive.isFile()) throw new Error('Missing commentary catalogue');
    const { stdout } = await execFile(pythonPath,
      ['-B', path.join(projectRoot, 'tools', 'extract-football-life-commentary.py'), '--game', gameDir, '--roots', JSON.stringify(roots)],
      { windowsHide: true, timeout: 45_000, maxBuffer: 8 * 1024 * 1024 });
    const result = JSON.parse(stdout);
    if (result?.schemaVersion !== 1 || result.language !== 'ENG'
      || typeof result.files?.player !== 'string' || typeof result.files?.team !== 'string') {
      throw new Error('Invalid commentary extraction');
    }
    return { ...parseCommentaryCatalog(Buffer.from(result.files.player, 'base64'), Buffer.from(result.files.team, 'base64')),
      status: 'available' };
  } catch {
    return { schemaVersion: 1, language: 'ENG', status: 'unavailable', players: [], teams: [] };
  }
}

export function buildCommentaryAssignment(plan, receipt, catalog) {
  const resolver = createCommentaryResolver(catalog);
  const players = [];
  const teams = {};
  for (const side of ['home', 'away']) {
    const team = resolver.team(plan[side].name);
    teams[side] = { ...team, callnameId: team.id ?? NO_TEAM_CALLNAME };
    for (const [index, gamePlayerId] of receipt[`${side}AllPlayerIds`].entries()) {
      const name = plan[side].players[index]?.name ?? `Yedek ${index + 1}`;
      const selection = index < 23 ? resolver.player(name)
        : { id: null, name: null, match: 'none', requestedName: name };
      players.push({ side, gamePlayerId, callnameId: selection.id ?? NO_PLAYER_CALLNAME,
        name, spokenName: selection.name, match: selection.match });
    }
  }
  return { schemaVersion: 1, language: 'ENG', policy: 'exact-or-none', catalogStatus: catalog.status ?? 'available',
    playerApplication: 'signature-gated-native-player-loader', players, teams,
    controlledPlayer: players.find(player => player.gamePlayerId === receipt.controlledPlayerId),
    namedPlayerCount: players.filter(player => player.match !== 'none').length,
    anonymousPlayerCount: players.filter(player => player.match === 'none').length };
}
