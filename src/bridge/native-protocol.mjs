import { randomBytes } from 'node:crypto';
import { validMatchPlayerDetails, validPerformanceHeatmap as validMatchHeatmap, canonicalHeatmapValues } from '../shared/match-capture-fields.mjs';
import { getPlayerAppearance } from '../shared/player-appearance.mjs';
import { validPlayerCustomization } from '../shared/player-customization.mjs';
import { validFootballLifeBootId } from '../shared/customization-values.mjs';
import { validStadiumAssignment } from './stadiums.mjs';
import { gameProfile } from './game-profiles.mjs';

const REQUEST_ID = /^[a-f0-9]{32}$/;
const FINGERPRINT = /^[a-f0-9]{64}$/;
// Match the Sider Lua request reader and its signed integer formatting.
// Database IDs with the sign bit set are not supported by this bridge.
const MAX_GAME_ID = 0x7fffffff;
const NATIVE_FIELDS = new Set(['schemaVersion', 'source', 'requestId', 'captureId', 'homeTeamId', 'awayTeamId',
  'homeScore', 'awayScore', 'period', 'clockMinutes', 'clockSeconds', 'completionVerified',
  'controlledPlayerId', 'goals', 'assists', 'rating', 'played', 'nativeBuild', 'playerStats', 'playerHeatmap', 'individualRecords']);
const INDIVIDUAL_FIELDS = new Set(['playerId', 'side', 'played', 'goals', 'assists', 'rating', 'details', 'heatmap']);
const heatmapValues = canonicalHeatmapValues;

export class BridgeProtocolError extends Error {
  constructor(message, code = 'INVALID_BRIDGE_REQUEST') {
    super(message);
    this.name = 'BridgeProtocolError';
    this.code = code;
    this.status = 422;
  }
}

function assert(condition, message, code) {
  if (!condition) throw new BridgeProtocolError(message, code);
}

function record(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

function ownData(object, key) {
  if (object === null || typeof object !== 'object') return undefined;
  const descriptor = Object.getOwnPropertyDescriptor(object, key);
  return descriptor && Object.hasOwn(descriptor, 'value') ? descriptor.value : undefined;
}

function gameId(value) {
  return Number.isSafeInteger(value) && value > 0 && value <= MAX_GAME_ID;
}

function playerIds(value) {
  if (!Array.isArray(value) || value.length !== 23) return false;
  for (let index = 0; index < 23; index++) if (!gameId(ownData(value, String(index)))) return false;
  return true;
}

export function validateWireTree(receipt) {
  const stack = [{ value: receipt, depth: 0, leaving: false }];
  const ancestors = new WeakSet();
  let count = 0;
  while (stack.length) {
    const entry = stack.pop();
    if (entry.leaving) { ancestors.delete(entry.value); continue; }
    assert(++count <= 10000 && entry.depth <= 16, 'Team preparation data is too large or nested too deeply.');
    const value = entry.value;
    if (value === null || typeof value === 'string' || typeof value === 'boolean') continue;
    if (typeof value === 'number') {
      assert(Number.isFinite(value), 'Team preparation data must contain finite numbers.');
      continue;
    }
    assert(typeof value === 'object' && (Array.isArray(value)
      || [Object.prototype, null].includes(Object.getPrototypeOf(value))), 'Team preparation data must be valid JSON.');
    assert(!ancestors.has(value), 'Team preparation data cannot contain circular references.');
    ancestors.add(value);
    stack.push({ value, leaving: true });
    for (const key of Reflect.ownKeys(value)) {
      if (Array.isArray(value) && key === 'length') continue;
      assert(typeof key === 'string', 'Invalid team preparation key.');
      const descriptor = Object.getOwnPropertyDescriptor(value, key);
      assert(Object.hasOwn(descriptor, 'value'), 'Team preparation data cannot contain accessor fields.');
      stack.push({ value: descriptor.value, depth: entry.depth + 1, leaving: false });
    }
  }
}

export function validatePlanOptions(plan) {
  const controlled = ownData(plan, 'controlledPlayer');
  const planFingerprint = ownData(plan, 'requestFingerprint');
  assert(record(plan) && ownData(plan, 'schemaVersion') === 1
    && typeof planFingerprint === 'string' && FINGERPRINT.test(planFingerprint) && record(controlled),
  'Invalid career plan in the match request.');
  const side = ownData(controlled, 'side');
  const index = ownData(controlled, 'index');
  assert(['home', 'away'].includes(side) && Number.isInteger(index) && index >= 0 && index < 23,
    'The controlled player must be in the 23-player squad.');
  const starter = index < 11;
  const isStarter = ownData(controlled, 'isStarter');
  assert(isStarter === undefined ? starter : isStarter === starter, 'The player’s starting status does not match the squad slot.');
  const players = ownData(ownData(plan, side), 'players');
  const player = ownData(players, String(index));
  const isCaptain = ownData(controlled, 'isCaptain');
  assert(isCaptain === undefined || isCaptain === false || (isCaptain === true && starter
    && ownData(ownData(ownData(player, 'native'), 'skills'), 'captaincy') === true), 'Invalid captaincy request.');
  if (!starter) {
    const outIndex = ownData(controlled, 'substituteOutIndex');
    const outgoing = ownData(players, String(outIndex));
    const minute = ownData(controlled, 'substituteAfterMinute');
    assert(Number.isInteger(outIndex) && outIndex >= 0 && outIndex < 11
      && ownData(outgoing, 'isStarter') === true
      && ownData(outgoing, 'id') === ownData(controlled, 'substituteOutLogicalId')
      && ownData(outgoing, 'position') === ownData(controlled, 'position')
      && Number.isInteger(minute) && minute >= 45 && minute <= 85, 'Invalid substitution plan.');
  } else assert(['substituteOutIndex', 'substituteOutLogicalId', 'substituteAfterMinute']
    .every(key => ownData(controlled, key) === undefined), 'A substitute entry cannot be planned for a starting player.');
  const appearancePresetId = ownData(controlled, 'appearancePresetId');
  assert(appearancePresetId === undefined || getPlayerAppearance(appearancePresetId)?.native,
    'Invalid appearance for the controlled player.');
  const customization = ownData(controlled, 'customization');
  const bootId = ownData(controlled, 'footballLifeBootId');
  assert(bootId === undefined || validFootballLifeBootId(bootId), 'Invalid Football Life boot selection.');
  assert(validPlayerCustomization(customization)
    && (customization === undefined || Object.keys(customization).every(key => key === 'appearance' || key === 'gear')),
  'Invalid appearance settings for the controlled player.');
  const motion = ownData(ownData(ownData(ownData(plan, side), 'players'), String(index)), 'motion');
  assert(motion === undefined || validPlayerCustomization({ motion }),
    'Invalid motion settings for the controlled player.');
  const performance = ownData(plan, 'performance');
  if (performance !== undefined) {
    const shift = ownData(ownData(performance, 'condition'), 'requestedShift');
    const stamina = ownData(ownData(performance, 'initialStamina'), 'requestedPercent');
    assert(Number.isInteger(shift) && shift >= -2 && shift <= 2
      && Number.isInteger(stamina) && stamina >= 0 && stamina <= 100,
    'Invalid native match fitness request.');
    const affinity = ownData(performance, 'tacticalAffinity');
    if (affinity !== undefined) assert(Number.isInteger(ownData(affinity, 'requestedValue'))
      && affinity.requestedValue >= 90 && affinity.requestedValue <= 99
      && Number.isInteger(ownData(affinity, 'positionIndex')) && affinity.positionIndex >= 0 && affinity.positionIndex <= 12,
    'Invalid native tactical familiarity request.');
    const teamSpirit = ownData(performance, 'teamSpirit');
    const teamAffinity = ownData(teamSpirit, 'requestedAffinity');
    if (teamAffinity !== undefined) assert(affinity !== undefined
      && Number.isInteger(teamAffinity) && teamAffinity >= 90 && teamAffinity <= 99
      && ownData(teamSpirit, 'source') === 'native-derived-affinity'
      && ownData(teamSpirit, 'policy') === 'team-bounded-personal-mean-v1',
    'Invalid native team familiarity request.');
  }
  return { side, index, performance };
}

export function validateRequest(request) {
  const requestId = ownData(request, 'requestId');
  assert(record(request) && ownData(request, 'schemaVersion') === 1
    && typeof requestId === 'string' && REQUEST_ID.test(requestId),
  'Select a valid Football Life match request.');
  let profile;
  try { profile = gameProfile(ownData(request, 'gameProfileId') ?? 'fl26'); }
  catch { assert(false, 'Invalid game version in the match request.'); }
  const nativeBuild = ownData(request, 'nativeBuild');
  assert(nativeBuild === profile.nativeBuild || (nativeBuild === undefined && profile.id === 'fl26'),
    'The match request’s game version and native profile do not match.');
  const plan = ownData(request, 'plan');
  const { side, index, performance } = validatePlanOptions(plan);
  const receipt = ownData(request, 'receipt');
  const homeTeamId = ownData(receipt, 'homeTeamId');
  const awayTeamId = ownData(receipt, 'awayTeamId');
  const homePlayerIds = ownData(receipt, 'homePlayerIds');
  const awayPlayerIds = ownData(receipt, 'awayPlayerIds');
  const controlledPlayerId = ownData(receipt, 'controlledPlayerId');
  assert(record(receipt) && gameId(homeTeamId) && gameId(awayTeamId) && homeTeamId !== awayTeamId,
    'Football Life team IDs are invalid or identical.');
  assert(playerIds(homePlayerIds) && playerIds(awayPlayerIds),
    'Each Football Life team requires 23 valid player IDs.');
  const ids = Array.from({ length: 46 }, (_, index) => ownData(index < 23 ? homePlayerIds : awayPlayerIds, String(index % 23)));
  assert(new Set(ids).size === 46, 'Football Life player IDs must be unique.');
  const sideIds = side === 'home' ? homePlayerIds : awayPlayerIds;
  if (ownData(ownData(performance, 'teamSpirit'), 'requestedAffinity') !== undefined) {
    assert(homeTeamId <= 0x1ffff && awayTeamId <= 0x1ffff
      && sideIds.every(id => id <= 0x3ffff), 'The packed team/player ID limit for native team familiarity was exceeded.');
  }
  assert(gameId(controlledPlayerId) && controlledPlayerId === sideIds[index],
    'The controlled player ID does not match the prepared squad.');
  const commentary = ownData(receipt, 'commentary');
  if (commentary !== undefined) {
    validateWireTree(receipt);
    assert(record(commentary) && commentary.schemaVersion === 1 && commentary.language === 'ENG' && commentary.policy === 'exact-or-none'
      && homeTeamId <= 0x3ffff && awayTeamId <= 0x3ffff
      && Array.isArray(commentary.players) && commentary.players.length >= 46 && commentary.players.length <= 128
      && Array.from(commentary.players).every(record),
    'Invalid commentary name mapping record.');
    const all = [];
    for (const teamSide of ['home', 'away']) {
      const full = ownData(receipt, `${teamSide}AllPlayerIds`);
      const first = ownData(receipt, `${teamSide}PlayerIds`);
      assert(Array.isArray(full) && full.length >= 23 && full.length <= 64
        && Array.from(full).every(id => Number.isInteger(id) && id > 0 && id <= 0x3ffff)
        && first.every((id, order) => full[order] === id), 'Invalid full squad in the commentary name mapping.');
      all.push(...full);
      const team = commentary.teams?.[teamSide];
      assert(team && Number.isInteger(team.callnameId) && team.callnameId >= 0 && team.callnameId <= 0xfffe
        && ['exact', 'none'].includes(team.match)
        && (team.match === 'none' ? team.callnameId === 0xfffe : team.callnameId < 0xfffe),
      'Invalid team commentary name.');
    }
    assert(new Set(all).size === all.length && all.length === commentary.players.length
      && new Set(commentary.players.map(player => player.gamePlayerId)).size === all.length
      && commentary.players.every(player => all.includes(player.gamePlayerId)
        && ['home', 'away'].includes(player.side) && receipt[`${player.side}AllPlayerIds`].includes(player.gamePlayerId)
        && ['exact', 'surname', 'given-name', 'none'].includes(player.match) && Number.isInteger(player.callnameId)
        && (player.match === 'none' ? player.callnameId === 0xffffffff
          : player.callnameId > 0 && player.callnameId <= 0x3fffffff)),
    'Invalid player commentary name or squad binding.');
  }
  const stadium = ownData(receipt, 'stadium');
  if (stadium !== undefined) validateWireTree(stadium);
  assert(stadium === undefined || ownData(stadium, 'status') === 'unavailable'
    || validStadiumAssignment(stadium, ownData(ownData(plan, 'home'), 'stadium')),
  'Invalid Football Life stadium mapping.');
  return request;
}

export function createRequestFromPlan(plan, receipt, { gameProfileId = 'fl26' } = {}) {
  validateWireTree(receipt);
  const profile = gameProfile(gameProfileId);
  const request = {
    schemaVersion: 1,
    gameProfileId: profile.id,
    nativeBuild: profile.nativeBuild,
    requestId: randomBytes(16).toString('hex'),
    plan,
    receipt: structuredClone(receipt),
  };
  return validateRequest(request);
}

export function buildRequestIni(request) {
  validateRequest(request);
  const { controlledPlayer: player } = request.plan;
  const customization = ownData(player, 'customization');
  const appearance = ownData(customization, 'appearance');
  const players = ownData(ownData(request.plan, player.side), 'players');
  const celebration = ownData(ownData(ownData(players, String(player.index)), 'motion'), 'celebration2');
  const stadium = ownData(request.receipt, 'stadium');
  const performance = ownData(request.plan, 'performance');
  const commentary = ownData(request.receipt, 'commentary');
  return [
    'schema_version=1',
    ...(request.nativeBuild ? [`native_build=${request.nativeBuild}`] : []),
    `request_id=${request.requestId}`,
    `home_team_id=${request.receipt.homeTeamId}`,
    `away_team_id=${request.receipt.awayTeamId}`,
    `controlled_player_id=${request.receipt.controlledPlayerId}`,
    `controlled_player_side=${request.plan.controlledPlayer.side}`,
    `home_player_ids_hex=${request.receipt.homePlayerIds.map(id => id.toString(16).padStart(8, '0')).join('')}`,
    `away_player_ids_hex=${request.receipt.awayPlayerIds.map(id => id.toString(16).padStart(8, '0')).join('')}`,
    ...(player.isCaptain ? ['player_captain=1'] : []),
    ...(player.index >= 11 ? ['player_bench=1',
      `substitute_out_player_id=${request.receipt[player.side === 'home' ? 'homePlayerIds' : 'awayPlayerIds'][player.substituteOutIndex]}`,
      `substitute_after_minute=${player.substituteAfterMinute}`] : []),
    ...(ownData(player, 'appearancePresetId') || Object.keys(appearance ?? {}).length ? ['player_appearance=1'] : []),
    ...(ownData(player, 'footballLifeBootId') !== undefined ? [`selected_boot_id=${player.footballLifeBootId}`] : []),
    ...(celebration !== undefined ? [`celebration_two=${celebration}`] : []),
    ...(commentary ? [`commentary_players_hex=${commentary.players.map(entry =>
      entry.gamePlayerId.toString(16).padStart(8, '0') + entry.callnameId.toString(16).padStart(8, '0')).join('')}`,
    `commentary_home_callname=${commentary.teams.home.callnameId}`,
    `commentary_away_callname=${commentary.teams.away.callnameId}`] : []),
    ...(stadium?.status === 'assigned' ? [`stadium_id=${stadium.gameStadiumId}`,
      `stadium_name_hex=${Buffer.from(stadium.careerName, 'utf8').toString('hex')}`] : []),
    ...(performance ? [`condition_shift=${performance.condition.requestedShift}`,
      `initial_stamina=${performance.initialStamina.requestedPercent}`] : []),
    ...(performance?.tacticalAffinity ? [`tactical_affinity=${performance.tacticalAffinity.requestedValue}`,
      `position_index=${performance.tacticalAffinity.positionIndex}`] : []),
    ...(performance?.teamSpirit?.requestedAffinity !== undefined
      ? [`team_affinity=${performance.teamSpirit.requestedAffinity}`,
        `team_player_ids=${request.receipt[`${player.side}PlayerIds`].join(',')}`] : []),
    '',
  ].join('\n');
}

export function validateCapture(request, capture, ready) {
  validateRequest(request);
  const code = 'INVALID_BRIDGE_CAPTURE';
  const source = ownData(capture, 'source');
  assert(record(capture) && ownData(capture, 'schemaVersion') === 1
    && (source === 'sider-key' || source === 'sider-native'),
  'The result is not a valid Sider record.', code);
  assert(ownData(capture, 'requestId') === request.requestId,
    'This result belongs to another match preparation.', code);
  const captureId = ownData(capture, 'captureId');
  const capturePattern = new RegExp(`^capture-${request.requestId}-\\d+-\\d+$`);
  assert(typeof captureId === 'string' && captureId.length <= 140 && capturePattern.test(captureId),
    'Invalid result capture ID.', code);
  assert(ownData(capture, 'homeTeamId') === request.receipt.homeTeamId
    && ownData(capture, 'awayTeamId') === request.receipt.awayTeamId,
  'The result’s teams do not match the prepared fixture.', code);
  assert(['homeScore', 'awayScore'].every(key => {
    const score = ownData(capture, key);
    return Number.isInteger(score) && score >= 0 && score <= 20;
  }), 'Match scores must be integers between 0 and 20.', code);
  if (source === 'sider-native') {
    assert(Reflect.ownKeys(capture).every(key => NATIVE_FIELDS.has(key))
      && ownData(capture, 'completionVerified') === true
      && ownData(capture, 'nativeBuild') === gameProfile(ownData(request, 'gameProfileId') ?? 'fl26').nativeBuild,
    'Automatic match results must come from a supported game version at full time.', code);
    assert(ownData(capture, 'controlledPlayerId') === request.receipt.controlledPlayerId,
      'The player in the automatic result does not match the prepared squad.', code);
    const period = ownData(capture, 'period');
    const minutes = ownData(capture, 'clockMinutes');
    const seconds = ownData(capture, 'clockSeconds');
    assert((period === null || (Number.isInteger(period) && period >= 0 && period <= 5))
      && Number.isInteger(minutes) && minutes >= 90 && minutes <= 999
      && (seconds === null || (Number.isInteger(seconds) && seconds >= 0 && seconds <= 59)),
    'Invalid clock in the automatic match result.', code);
    const goals = ownData(capture, 'goals');
    const assists = ownData(capture, 'assists');
    const rating = ownData(capture, 'rating');
    const played = ownData(capture, 'played');
    assert(played === undefined || typeof played === 'boolean', 'Invalid appearance information.', code);
    const details = ownData(capture, 'playerStats');
    if (Object.hasOwn(capture, 'playerStats')) assert(validMatchPlayerDetails(details),
      'Invalid additional player statistics.', code);
    const heatmap = ownData(capture, 'playerHeatmap');
    if (Object.hasOwn(capture, 'playerHeatmap')) assert(played !== false && validMatchHeatmap(heatmap),
      'Invalid player heatmap.', code);
    const ownScore = ownData(capture, request.plan.controlledPlayer.side === 'home' ? 'homeScore' : 'awayScore');
    if (played === false) {
      assert(request.plan.controlledPlayer.index >= 11 && rating === null && goals === 0 && assists === 0
        && details?.minutesPlayed === 0 && Object.values(details).every(value => value === 0),
      'An unused substitute must have no rating, zero minutes and zero statistics.', code);
    } else {
      const playedMinutes = ownData(details, 'minutesPlayed');
      // Only an explicit finalized native appearance can be unrated. Missing
      // participation evidence must not turn a malformed rating into a result.
      const unrated = played === true && rating === null && Number.isInteger(playedMinutes)
        && playedMinutes >= 1 && playedMinutes <= 90;
      assert(Number.isInteger(goals) && goals >= 0 && Number.isInteger(assists) && assists >= 0
        && goals + assists <= ownScore && (unrated || (Number.isFinite(rating) && rating >= 1 && rating <= 10
          && Number.isInteger(rating * 10))),
      'Invalid player statistics in the automatic match result.', code);
    }
    if (Object.hasOwn(capture, 'individualRecords')) validateIndividualCapture(request, capture, code);
  } else {
    // The public score API cannot establish full time for a key capture.
    assert(ownData(capture, 'completionVerified') === false,
      'A Sider key capture cannot automatically confirm full time.', code);
  }
  assert(record(ready) && ownData(ready, 'schemaVersion') === 1
    && ownData(ready, 'requestId') === request.requestId
    && ownData(ready, 'captureId') === captureId,
  'The result file completion marker is missing or does not match.', 'CAPTURE_NOT_READY');
  return capture;
}

function validateIndividualCapture(request, capture, code) {
  const records = ownData(capture, 'individualRecords');
  assert(Array.isArray(records) && records.length === 46,
    'Individual match records must include all 46 players from the two prepared teams.', code);
  const seen = new Set();
  const totals = { home: { goals: 0, assists: 0 }, away: { goals: 0, assists: 0 } };
  for (let index = 0; index < records.length; index++) {
    const entry = ownData(records, String(index));
    assert(record(entry) && [Object.prototype, null].includes(Object.getPrototypeOf(entry))
      && Reflect.ownKeys(entry).length === (Object.hasOwn(entry, 'heatmap') ? INDIVIDUAL_FIELDS.size : INDIVIDUAL_FIELDS.size - 1)
      && Reflect.ownKeys(entry).every(key => INDIVIDUAL_FIELDS.has(key)
      && Object.hasOwn(Object.getOwnPropertyDescriptor(entry, key), 'value')),
    'Invalid individual match record fields.', code);
    const { playerId, side, played, goals, assists, rating, details } = entry;
    assert(['home', 'away'].includes(side) && request.receipt[`${side}PlayerIds`].includes(playerId)
      && !seen.has(playerId), 'The individual match record does not match the prepared player.', code);
    seen.add(playerId);
    const score = capture[`${side}Score`];
    assert(typeof played === 'boolean' && Number.isInteger(goals) && goals >= 0
      && Number.isInteger(assists) && assists >= 0 && goals + assists <= score
      && validMatchPlayerDetails(details), 'Invalid individual match statistics.', code);
    if (played) assert(rating === null || (Number.isFinite(rating) && rating >= 1 && rating <= 10 && Number.isInteger(rating * 10)),
      'Invalid individual match rating.', code);
    else assert(rating === null && goals === 0 && assists === 0 && details.minutesPlayed === 0
      && Object.values(details).every(value => value === 0), 'An unused player must have zero statistics.', code);
    if (Object.hasOwn(entry, 'heatmap')) assert(validMatchHeatmap(entry.heatmap)
      && (played || entry.heatmap.sampleCount === 0), 'Invalid individual record heatmap.', code);
    // PES records on-target and save events independently. Both increment
    // shots faced, so a native save need not increment shots faced on target.
    for (const [part, whole] of [['shotsOnTarget', 'shots'], ['successfulPasses', 'passes'],
      ['tacklesWon', 'tackles'], ['shotsFacedOnTarget', 'shotsFaced'], ['saves', 'shotsFaced']]) {
      assert(details[part] === undefined || details[whole] === undefined || details[part] <= details[whole],
        'Individual match statistic totals do not match.', code);
    }
    totals[side].goals += goals;
    totals[side].assists += assists;
    if (playerId === capture.controlledPlayerId) {
      assert(played === (capture.played !== false) && goals === capture.goals && assists === capture.assists
        && rating === capture.rating && Object.keys(details).length === Object.keys(capture.playerStats ?? {}).length
        && Object.entries(details).every(([key, value]) => capture.playerStats?.[key] === value),
      'The two match records for the controlled player do not match.', code);
      assert(!played || JSON.stringify(heatmapValues(entry.heatmap)) === JSON.stringify(heatmapValues(ownData(capture, 'playerHeatmap'))),
        'The two heatmaps for the controlled player do not match.', code);
    }
  }
  for (const side of ['home', 'away']) assert(totals[side].goals <= capture[`${side}Score`]
    && totals[side].assists <= capture[`${side}Score`], 'The team’s individual goal or assist total cannot exceed its score.', code);
}
