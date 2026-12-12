import { createHash } from 'node:crypto';
import { deflateSync, inflateSync } from 'node:zlib';
import { defaultNativePlayer, validNativePlayer, validPesAttributes, NATIVE_TRAIT_BITS } from './native-player-fields.mjs';

// FL26 formats verified against Matozanato/FootballLife-new-leagues,
// tag modstudio-0.2.5.1: tools/{pesdb,playeredit,rename,mkkits}.py.
// https://github.com/Matozanato/FootballLife-new-leagues/tree/modstudio-0.2.5.1/tools
// The font conversion below is adapted from pesdb.py (MIT, copyright 2026
// Matozanato). Attribution and license: tools/vendor/cpk/LICENSE (repo root).
// Legacy/NPC attribute translation is our prototype policy, not an NSS/PES
// equivalence. Career-owned PES attributes bypass that translation.

const RECORD = { team: 1532, player: 312, assignment: 16 };
const MAX_TABLE_BYTES = 128 * 1024 * 1024;
const POSITIONS = ['GK', 'CB', 'LB', 'RB', 'DMF', 'CMF', 'LMF', 'RMF', 'AMF', 'LWF', 'RWF', 'SS', 'CF'];
const POSITION_BITS = [350, 468, 318, 474, 414, 456, 466, 460, 464, 472, 476, 478, 470];
const SKILLS = ['pace', 'dribbling', 'tackling', 'passing', 'heading', 'shooting', 'flair'];
// Verified Player.bin fields from playeredit.py, modstudio-0.2.5.1.
// Remove the borrowed editable team's hidden skills before assigning career
// skills; otherwise a newly created player can silently inherit Super-sub etc.
const NATIVE_SKILL_BITS = Object.values(NATIVE_TRAIT_BITS);
// FL26 26.2.0.3: stock row converter 0x14c78e0 and Motion menu
// selectors at 0x2707a70. Motion UI slots are one-based except celebrations.
const PLAYER_MOTIONS = {
  celebration1: [242, 8, 0, 162],
  runPosture: [448, 3, 1, 5],
  dribblePosture: [441, 3, 1, 5],
  runArms: [430, 4, 1, 10],
  dribbleArms: [426, 4, 1, 10],
  freeKick: [123, 5, 1, 20],
  penalty: [444, 3, 1, 7],
  corner: [422, 4, 1, 10],
};
const ABILITIES = [
  ['offensiveAwareness', 370, ['shooting', 'flair']],
  ['ballControl', 281, ['dribbling', 'flair']],
  ['dribbling', 352, ['dribbling']],
  ['tightPossession', 416, ['dribbling', 'flair']],
  ['lowPass', 263, ['passing']], ['loftedPass', 402, ['passing']],
  ['finishing', 396, ['shooting']], ['heading', 288, ['heading']],
  ['placeKicking', 250, ['shooting', 'flair']], ['curl', 332, ['flair']],
  ['speed', 306, ['pace']], ['acceleration', 344, ['pace']],
  ['kickingPower', 358, ['shooting']], ['jump', 294, ['heading']],
  ['physicalContact', 390, ['heading', 'tackling']], ['balance', 376, ['flair']],
  ['stamina', 338, ['pace', 'tackling']],
  ['defensiveAwareness', 275, ['tackling']], ['ballWinning', 312, ['tackling']],
  ['aggression', 384, ['tackling']],
  ['gkAwareness', 326, ['tackling', 'passing', 'pace']],
  ['gkCatching', 364, ['tackling', 'passing', 'pace']],
  ['gkClearing', 269, ['tackling', 'passing', 'pace']],
  ['gkReflexes', 320, ['tackling', 'passing', 'pace']],
  ['gkReach', 300, ['tackling', 'passing', 'pace']],
];
const FONT_RANGES = [
  [0x00a1, 0x017f], [0x018f, 0x018f], [0x0192, 0x0192], [0x01ce, 0x01ce], [0x01d0, 0x01d0],
  [0x01d2, 0x01d2], [0x01d4, 0x01d4], [0x01d6, 0x01d6], [0x01d8, 0x01d8], [0x01da, 0x01da],
  [0x01dc, 0x01dc], [0x02c6, 0x02c7], [0x02d9, 0x02d9], [0x02dc, 0x02dc], [0x0384, 0x0386],
  [0x0388, 0x038a], [0x038c, 0x038c], [0x038e, 0x03a1], [0x03a3, 0x03ce], [0x0401, 0x040c],
  [0x040e, 0x044f], [0x0451, 0x045c], [0x045e, 0x045f], [0x0490, 0x0491], [0x2010, 0x2010],
  [0x2013, 0x2016], [0x2018, 0x201a], [0x201c, 0x201e], [0x2020, 0x2022], [0x2025, 0x2026],
  [0x2030, 0x2030], [0x2032, 0x2033], [0x2039, 0x203b], [0x203e, 0x203e], [0x20ac, 0x20ac],
];
const FONT_SPELL = new Map(Object.entries({
  'ə': 'a', 'Ș': 'Ş', 'ș': 'ş', 'Ț': 'Ţ', 'ț': 'ţ', 'ǧ': 'ğ', 'Ǧ': 'Ğ',
  'ӧ': 'ö', 'Ӧ': 'Ö', 'ә': 'a', 'Ә': 'Ə', '\u00a0': ' ',
}));
const UTF8 = new TextDecoder('utf-8', { fatal: true });

export class FootballLifeDatabaseError extends Error {
  constructor(message, code = 'UNSUPPORTED_FL26_DATABASE') {
    super(message);
    this.name = 'FootballLifeDatabaseError';
    this.code = code;
    this.status = 422;
  }
}

function check(condition, message, code) {
  if (!condition) throw new FootballLifeDatabaseError(message, code);
}

function fontHas(character) {
  const point = character.codePointAt(0);
  if (point < 0xa0 || point > 0x20ff) return point >= 0x20 || [9, 10, 13].includes(point);
  return FONT_RANGES.some(([start, end]) => point >= start && point <= end);
}

function combinations(values, count) {
  if (!count) return [[]];
  return values.flatMap((value, index) => combinations(values.slice(index + 1), count - 1).map(rest => [value, ...rest]));
}

function gameText(text) {
  let result = '';
  for (let character of text.normalize('NFC')) {
    character = FONT_SPELL.get(character) ?? character;
    if (fontHas(character)) { result += character; continue; }
    if (/[\p{Mn}\p{Me}\p{Cf}\p{Cc}]/u.test(character)) continue;
    const [base, ...marks] = [...character.normalize('NFD')];
    let replacement;
    for (let count = marks.length; count >= 0 && replacement === undefined; count--) {
      replacement = combinations(marks, count).map(chosen => (base + chosen.join('')).normalize('NFC'))
        .find(value => [...value].length === 1 && fontHas(value));
    }
    result += replacement ?? character;
  }
  return result;
}

function nameText(value, limit, label) {
  check(typeof value === 'string' && value.trim().length > 0 && value.length <= 250
    && !/[\p{Cc}\p{Cs}]/u.test(value), `${label}: a valid name is required.`, 'INVALID_MATCH_PLAN');
  const text = gameText(value.trim());
  check(text.length > 0 && Buffer.byteLength(text, 'utf8') <= limit,
    `${label}: the name converted for the game font must not exceed ${limit} UTF-8 bytes.`, 'INVALID_MATCH_PLAN');
  return text;
}

function abbreviation(value) {
  check(typeof value === 'string', 'A team abbreviation is required.', 'INVALID_MATCH_PLAN');
  const text = gameText(value).replace(/ı/g, 'i').normalize('NFD').replace(/\p{M}/gu, '').toUpperCase();
  check(/^[A-Z0-9]{3}$/.test(text), 'The team abbreviation must contain three Latin letters or digits.', 'INVALID_MATCH_PLAN');
  return text;
}

function cString(raw, start, length, label) {
  const slot = raw.subarray(start, start + length);
  const end = slot.indexOf(0);
  check(end >= 0, `${label}: unterminated name field.`);
  try { return UTF8.decode(slot.subarray(0, end)); }
  catch { throw new FootballLifeDatabaseError(`${label}: invalid UTF-8 name field.`); }
}

function unpack(buffer, kind) {
  check(Buffer.isBuffer(buffer) && buffer.length >= 16 && buffer.length <= MAX_TABLE_BYTES,
    `${kind}: a WESYS table file is required.`);
  check(buffer.toString('ascii', 3, 8) === 'WESYS', `${kind}: unrecognised WESYS header.`);
  const compressed = buffer.readUInt32LE(8);
  const expected = buffer.readUInt32LE(12);
  check(compressed > 0 && compressed === buffer.length - 16 && expected > 0 && expected <= MAX_TABLE_BYTES,
    `${kind}: invalid WESYS lengths.`);
  let raw;
  try { raw = inflateSync(buffer.subarray(16), { maxOutputLength: expected }); }
  catch { throw new FootballLifeDatabaseError(`${kind}: WESYS data could not be decompressed.`); }
  check(raw.length === expected && raw.length % RECORD[kind] === 0,
    `${kind}: does not match the verified Football Life record size.`);
  return { raw, prefix: Buffer.from(buffer.subarray(0, 3)) };
}

function pack({ raw, prefix }) {
  const compressed = deflateSync(raw, { level: 9 });
  const header = Buffer.alloc(16);
  prefix.copy(header);
  header.write('WESYS', 3, 'ascii');
  header.writeUInt32LE(compressed.length, 8);
  header.writeUInt32LE(raw.length, 12);
  return Buffer.concat([header, compressed]);
}

function editableKind(name) {
  const key = name.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replace(/[^a-z0-9]/g, '');
  if (['ceresnegros', 'ceresnegrosfc', 'fcceresnegros'].includes(key)) return 'ceres-negros';
  if (['zalgiris', 'zalgirisvilnius', 'fkzalgiris', 'fkzalgirisvilnius'].includes(key)) return 'zalgiris-vilnius';
  if (['zamorafc', 'fczamora'].includes(key)) return 'zamora-fc';
  return null;
}

function decodeDatabase(input) {
  check(input && typeof input === 'object', 'Football Life database tables are required.');
  const tables = Object.fromEntries(Object.keys(RECORD).map(kind => [kind, unpack(input[kind], kind)]));
  const teams = new Map();
  const players = new Map();
  for (let offset = 0; offset < tables.team.raw.length; offset += RECORD.team) {
    const id = tables.team.raw.readUInt32LE(offset + 8);
    check(!teams.has(id), 'Team.bin: duplicate team ID.');
    teams.set(id, { id, offset, name: cString(tables.team.raw, offset + 0x170, 70, 'Team.bin'),
      national: Boolean(tables.team.raw[offset + 0x53] & 0x80), rows: [] });
  }
  for (let offset = 0; offset < tables.player.raw.length; offset += RECORD.player) {
    const id = tables.player.raw.readUInt32LE(offset + 8);
    check(!players.has(id), 'Player.bin: duplicate player ID.');
    players.set(id, { id, offset, rows: [] });
  }
  const assignmentIds = new Set();
  for (let offset = 0; offset < tables.assignment.raw.length; offset += RECORD.assignment) {
    const raw = tables.assignment.raw;
    const id = raw.readUInt32LE(offset);
    check(!assignmentIds.has(id), 'PlayerAssignment.bin: duplicate assignment ID.');
    assignmentIds.add(id);
    const row = { id, offset, playerId: raw.readUInt32LE(offset + 4), teamId: raw.readUInt32LE(offset + 8),
      packed: raw.readUInt32LE(offset + 12) };
    row.order = (row.packed & 0xfc00) >>> 10;
    teams.get(row.teamId)?.rows.push(row);
    players.get(row.playerId)?.rows.push(row);
  }
  const priority = ['ceres-negros', 'zalgiris-vilnius', 'zamora-fc'];
  const candidates = [...teams.values()].filter(team => editableKind(team.name)).map(team => {
    const unique = new Set(team.rows.map(row => row.playerId));
    const missing = [...unique].filter(id => !players.has(id));
    const shared = [...unique].filter(id => players.get(id)?.rows.some(row => row.teamId !== team.id));
    const safe = [...unique].filter(id => players.has(id) && !shared.includes(id));
    const reasons = [];
    if (team.national) reasons.push('national-team');
    if (unique.size < 23) reasons.push('fewer-than-23-players');
    if (team.rows.length > 64) reasons.push('more-than-64-assignment-orders');
    if (team.rows.length !== unique.size) reasons.push('duplicate-player-assignments');
    if (missing.length) reasons.push('missing-player-records');
    if (shared.length) reasons.push('shared-player-records');
    return { teamId: team.id, name: team.name, kind: editableKind(team.name),
      rosterCount: team.rows.length, uniquePlayerCount: unique.size, safePlayerCount: safe.length,
      sharedPlayerCount: shared.length, sharedPlayerIds: shared, missingPlayerCount: missing.length,
      duplicatePlayerCount: team.rows.length - unique.size, eligible: reasons.length === 0, reasons };
  }).sort((left, right) => priority.indexOf(left.kind) - priority.indexOf(right.kind) || left.teamId - right.teamId);
  return { tables, teams, players, candidates, assignmentCount: assignmentIds.size };
}

function inspection(database) {
  return { format: 'FL26-WESYS-1532-312-16', teamCount: database.teams.size, playerCount: database.players.size,
    assignmentCount: database.assignmentCount, candidates: database.candidates,
    editableCandidates: database.candidates, eligibleTeamCount: database.candidates.filter(team => team.eligible).length };
}

export function inspectDatabase(input) {
  return inspection(decodeDatabase(input));
}

function integer(value, min, max, label) {
  check(Number.isInteger(value) && value >= min && value <= max,
    `${label}: an integer between ${min}–${max} is required.`, 'INVALID_MATCH_PLAN');
  return value;
}

function playerMotion(motion, controlled) {
  if (motion === undefined) return undefined;
  check(motion && typeof motion === 'object' && !Array.isArray(motion),
    'Invalid Football Life player motions.', 'INVALID_MATCH_PLAN');
  for (const [key, value] of Object.entries(motion)) {
    if (key === 'celebration2') {
      check(controlled, 'The second goal celebration can only be prepared for the controlled player.', 'INVALID_MATCH_PLAN');
      integer(value, 0, 162, key);
    } else {
      check(Object.hasOwn(PLAYER_MOTIONS, key), `Unrecognised Football Life player motion: ${key}.`, 'INVALID_MATCH_PLAN');
      const [, , minimum, maximum] = PLAYER_MOTIONS[key];
      integer(value, minimum, maximum, key);
    }
  }
  return motion;
}

function preparedTeam(team, side) {
  check(team && Array.isArray(team.players) && team.players.length === 23,
    `${side}: a 23-player squad is required.`, 'INVALID_MATCH_PLAN');
  const ids = new Set();
  const numbers = new Set();
  const players = team.players.map((player, index) => {
    check(player && typeof player.id === 'string' && player.id.length > 0 && !ids.has(player.id),
      `${side}: logical player IDs must be unique.`, 'INVALID_MATCH_PLAN');
    ids.add(player.id);
    const number = integer(player.number, 1, 99, 'Shirt number');
    check(!numbers.has(number), `${side}: shirt numbers must be unique.`, 'INVALID_MATCH_PLAN');
    numbers.add(number);
    check(POSITIONS.includes(player.position), 'Unrecognised player position.', 'INVALID_MATCH_PLAN');
    check(['R', 'L'].includes(player.foot), 'Invalid player dominant foot.', 'INVALID_MATCH_PLAN');
    check(player.isStarter === (index < 11) && typeof player.isControlled === 'boolean',
      'Invalid starting lineup or controlled player information.', 'INVALID_MATCH_PLAN');
    const skills = Object.fromEntries(SKILLS.map(skill => [skill, integer(player.skills?.[skill], 0, 100, skill)]));
    check(!Object.hasOwn(player, 'pesAttributes') || validPesAttributes(player.pesAttributes),
      'Player attribute values are missing or invalid.', 'INVALID_MATCH_PLAN');
    const native = player.native ?? defaultNativePlayer(player.position);
    check(validNativePlayer(native), 'The player’s native Form, position or skill record is invalid.', 'INVALID_MATCH_PLAN');
    return { ...player, name: nameText(player.name, 60, 'Player name'), number, skills,
      native,
      motion: playerMotion(player.motion, player.isControlled),
      age: integer(player.age, 15, 78, 'Age'), height: integer(player.height, 100, 227, 'Height'),
      weight: integer(player.weight, 30, 157, 'Weight') };
  });
  return { name: nameText(team.name, 69, 'Team name'), abbreviation: abbreviation(team.shortName), players };
}

function writeText(raw, offset, length, text) {
  raw.fill(0, offset, offset + length);
  raw.write(text, offset, length, 'utf8');
}

function truncateUtf8(text, limit) {
  let result = '';
  for (const character of text) {
    if (Buffer.byteLength(result + character, 'utf8') > limit) break;
    result += character;
  }
  return result;
}

function setBits(record, bit, width, value) {
  for (let index = 0; index < width; index++) {
    const target = bit + index;
    const mask = 1 << (target % 8);
    const byte = Math.floor(target / 8);
    record[byte] = (record[byte] & ~mask) | (((value >>> index) & 1) ? mask : 0);
  }
}

function patchPlayer(record, player) {
  const space = player.name.indexOf(' ');
  const shirt = truncateUtf8((space >= 0 ? player.name.slice(space + 1) : player.name).toUpperCase(), 60);
  [player.name, shirt, shirt, player.name].forEach((text, index) => writeText(record, 0x44 + index * 61, 61, text));
  setBits(record, 434, 4, POSITIONS.indexOf(player.position));
  POSITION_BITS.forEach((bit, index) => setBits(record, bit, 2, player.native.familiarity[POSITIONS[index]]));
  setBits(record, 438, 3, player.native.formConsistency - 1);
  setBits(record, 458, 2, player.native.injuryResistance - 1);
  NATIVE_SKILL_BITS.forEach(bit => setBits(record, bit, 1, 0));
  for (const [id, bit] of Object.entries(NATIVE_TRAIT_BITS)) setBits(record, bit, 1, player.native.skills[id] ? 1 : 0);
  // Playing style is deliberately neutral until career-owned role selection is
  // available. COM styles / weak-foot attributes are reported as retained below.
  setBits(record, 155, 5, 0);
  setBits(record, 408, 6, player.age - 15);
  setBits(record, 216, 7, player.height - 100);
  setBits(record, 256, 7, player.weight - 30);
  setBits(record, 514, 1, player.foot === 'L' ? 1 : 0);
  for (const [id, bit, skills] of ABILITIES) {
    const value = player.pesAttributes ? player.pesAttributes[id]
      : id.startsWith('gk') && player.position !== 'GK' ? 40
        : Math.round(40 + (skills.reduce((sum, skill) => sum + player.skills[skill], 0) / skills.length) * 59 / 100);
    setBits(record, bit, 6, value - 40);
  }
  if (player.motion) {
    for (const [key, [bit, width, minimum]] of Object.entries(PLAYER_MOTIONS)) {
      if (Object.hasOwn(player.motion, key)) setBits(record, bit, width, player.motion[key] - minimum);
    }
  }
}

function hash(buffer) { return createHash('sha256').update(buffer).digest('hex'); }

export function patchDatabase(input, plan, { homeTeamId, awayTeamId, databaseScope = 'full' } = {}) {
  check(databaseScope === 'full' || databaseScope === 'match-only',
    'Unrecognised database scope.', 'INVALID_MATCH_PLAN');
  const matchOnly = databaseScope === 'match-only';
  const database = decodeDatabase(input);
  check(plan?.schemaVersion === 1, 'Unrecognised match preparation version.', 'INVALID_MATCH_PLAN');
  const prepared = { home: preparedTeam(plan.home, 'Home'), away: preparedTeam(plan.away, 'Away') };
  check(new Set([...prepared.home.players, ...prepared.away.players].map(player => player.id)).size === 46,
    'Logical player IDs must be unique across both teams.', 'INVALID_MATCH_PLAN');
  const controlled = plan.controlledPlayer;
  check(controlled && ['home', 'away'].includes(controlled.side) && Number.isInteger(controlled.index)
    && controlled.index >= 0 && controlled.index < 23
    && (controlled.isStarter === undefined ? controlled.index < 11 : controlled.isStarter === (controlled.index < 11)),
  'A controlled match-squad player is required.', 'INVALID_MATCH_PLAN');
  const controlledPlayer = plan[controlled.side].players[controlled.index];
  check(controlledPlayer.id === controlled.logicalId && controlledPlayer.position === controlled.position
    && controlledPlayer.isControlled && [...plan.home.players, ...plan.away.players].filter(player => player.isControlled).length === 1,
  'The controlled player does not match the squad.', 'INVALID_MATCH_PLAN');
  const eligible = database.candidates.filter(team => team.eligible);
  const chosen = { home: homeTeamId, away: awayTeamId };
  for (const side of ['home', 'away']) {
    const other = side === 'home' ? 'away' : 'home';
    if (chosen[side] === undefined) chosen[side] = eligible.find(team => team.teamId !== chosen[other])?.teamId;
    check(Number.isInteger(chosen[side]) && eligible.some(team => team.teamId === chosen[side]),
      'Two verified editable Football Life teams with at least 23 unshared players each are required.', 'FL26_ROSTER_UNSAFE');
  }
  check(chosen.home !== chosen.away, 'Select two different Football Life teams.', 'FL26_ROSTER_UNSAFE');
  const receipt = { format: 'FL26-WESYS-1532-312-16', homeTeamId: chosen.home, awayTeamId: chosen.away,
    formationApplied: false, kitsApplied: false, requestedFormation: { home: plan.home.formation, away: plan.away.formation },
    attributeMapping: 'wonderkid-prototype-linear-40-99-v1', retainedTemplateTraits: false,
    nativePlayerFieldsApplied: ['formConsistency', 'injuryResistance', 'familiarity', ...Object.keys(NATIVE_TRAIT_BITS)],
    nativeSkillActivation: { ...Object.fromEntries(Object.keys(NATIVE_TRAIT_BITS).map(id => [id, 'native-conditional'])),
      captaincy: 'signature-gated-native-captain-assignment',
      superSub: 'native-second-half-substitution-only' },
    normalizedTemplateFields: ['playerSkills', 'playingStyle'], retainedTemplateFields: ['comStyles', 'weakFootUsage', 'weakFootAccuracy'],
    performance: plan.performance ? structuredClone(plan.performance) : null,
    ...Object.fromEntries(Object.keys(RECORD).map(kind => [`${kind}Count`, database.tables[kind].raw.length / RECORD[kind]])),
    playerBindings: [], originalHashes: Object.fromEntries(Object.keys(RECORD).map(kind => [kind, hash(input[kind])])) };
  const retainedOffsets = { team: new Set(), player: new Set(), assignment: new Set() };
  if (matchOnly) {
    receipt.databaseScope = databaseScope;
    receipt.sourceCounts = Object.fromEntries(Object.keys(RECORD).map(kind => [kind, receipt[`${kind}Count`]]));
  }
  for (const side of ['home', 'away']) {
    const team = database.teams.get(chosen[side]);
    const target = prepared[side];
    const orderedRows = [...team.rows].sort((left, right) => left.order - right.order || left.id - right.id || left.playerId - right.playerId);
    const rows = matchOnly ? orderedRows.slice(0, 23) : orderedRows;
    if (matchOnly) retainedOffsets.team.add(team.offset);
    receipt[`${side}OriginalName`] = team.name;
    receipt[`${side}Name`] = target.name;
    receipt[`${side}Abbreviation`] = target.abbreviation;
    receipt[`${side}RosterCount`] = rows.length;
    receipt[`${side}ExtraPlayerCount`] = rows.length - 23;
    receipt[`${side}PlayerIds`] = rows.slice(0, 23).map(row => row.playerId);
    receipt[`${side}AllPlayerIds`] = rows.map(row => row.playerId);
    writeText(database.tables.team.raw, team.offset + 0x170, 70, target.name);
    database.tables.team.raw.write(target.abbreviation, team.offset + 0x372, 3, 'ascii');
    const numbers = new Set(target.players.map(player => player.number));
    rows.forEach((row, index) => {
      let player = target.players[index];
      if (!player) {
        const number = Array.from({ length: 99 }, (_, value) => value + 1).find(value => !numbers.has(value));
        numbers.add(number);
        const { pesAttributes, ...reserveTemplate } = target.players[(index - 23) % 23];
        player = { ...reserveTemplate, name: `Yedek ${index + 1}`, number,
          id: `reserve:${side}:${index + 1}`, native: defaultNativePlayer(reserveTemplate.position),
          motion: undefined, isControlled: false, isStarter: false };
      }
      const source = database.players.get(row.playerId);
      if (matchOnly) {
        retainedOffsets.player.add(source.offset);
        retainedOffsets.assignment.add(row.offset);
      }
      patchPlayer(database.tables.player.raw.subarray(source.offset, source.offset + RECORD.player), player);
      const packed = ((row.packed & 0xffff0000) | (index << 10) | (player.number - 1)) >>> 0;
      database.tables.assignment.raw.writeUInt32LE(packed, row.offset + 12);
      if (index < 23) receipt.playerBindings.push({ side, logicalId: player.id, gamePlayerId: row.playerId,
        order: index, number: player.number, name: player.name, position: player.position });
    });
  }
  receipt.controlledPlayerId = receipt[`${controlled.side}PlayerIds`][controlled.index];
  if (matchOnly) {
    check(retainedOffsets.team.size === 2 && retainedOffsets.player.size === 46 && retainedOffsets.assignment.size === 46,
      'The match database requires two teams and 46 independent squad records.', 'FL26_ROSTER_UNSAFE');
    for (const kind of Object.keys(RECORD)) {
      const table = database.tables[kind];
      // Filter in source-file order. Runtime loaders rebuild their own ID and
      // row indexes; the retained records keep all normal patch bytes and IDs.
      table.raw = Buffer.concat([...retainedOffsets[kind]].sort((left, right) => left - right)
        .map(offset => table.raw.subarray(offset, offset + RECORD[kind])));
      receipt[`${kind}Count`] = table.raw.length / RECORD[kind];
    }
  }
  const output = Object.fromEntries(Object.keys(RECORD).map(kind => [kind, pack(database.tables[kind])]));
  receipt.patchedHashes = Object.fromEntries(Object.keys(RECORD).map(kind => [kind, hash(output[kind])]));
  return { ...output, receipt };
}
