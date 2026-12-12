import { createHash } from 'node:crypto';
import { requestGameProfile } from './game-profiles.mjs';

export const DIRECT_MATCH_STAGES = Object.freeze(['off', 'top', 'top-side', 'all']);
export function directMatchStage(profile, stage = 'off') {
  if (!DIRECT_MATCH_STAGES.includes(stage)) throw new Error('Invalid direct-match preparation stage');
  return profile.id === 'fl27' && profile.nativeBuild === 'fl27-27.0.0.0' ? stage : 'off';
}

export function buildDirectMatchMarker(request, stage = 'off') {
  stage = directMatchStage(requestGameProfile(request), stage);
  if (stage === 'off') return null;
  const { requestId, nativeBuild, receipt, plan } = request;
  if (!/^[a-f0-9]{32}$/.test(requestId ?? '') || !receipt || !plan
      || !['home', 'away'].includes(plan.controlledPlayer?.side)
      || ![receipt.homeTeamId, receipt.awayTeamId].every(id => Number.isSafeInteger(id) && id > 0 && id <= 0x3ffff)
      || receipt.homeTeamId === receipt.awayTeamId) throw new Error('Invalid direct-match request');
  const data = Buffer.from(['schema_version=1', `request_id=${requestId}`, `native_build=${nativeBuild}`,
    `stage=${stage}`, `home_id=${receipt.homeTeamId}`, `away_id=${receipt.awayTeamId}`,
    `player_side=${plan.controlledPlayer.side}`, ''].join('\n'));
  return { stage, data, sha256: createHash('sha256').update(data).digest('hex') };
}
