// Formats checked against the installed FL26 English edit-name catalogues in
// Data/dt40_all.cpk. These are menu labels, not a transcription of every audio cue.
const UTF8 = new TextDecoder('utf-8', { fatal: true });
const MAX_CATALOG_BYTES = 16 * 1024 * 1024;

export class FootballLifeCommentaryError extends Error {
  constructor(message) {
    super(message);
    this.name = 'FootballLifeCommentaryError';
    this.code = 'INVALID_COMMENTARY_CATALOG';
    this.status = 422;
  }
}

function check(condition, message) {
  if (!condition) throw new FootballLifeCommentaryError(message);
}

function readText(bytes, offset, length, label, ascii = false) {
  const slot = bytes.subarray(offset, offset + length);
  const end = slot.indexOf(0);
  check(end > 0, `${label}: empty or unterminated text.`);
  const value = slot.subarray(0, end);
  check(!ascii || value.every(byte => byte >= 0x20 && byte <= 0x7e), `${label}: invalid audio ID.`);
  let text;
  try { text = UTF8.decode(value); }
  catch { throw new FootballLifeCommentaryError(`${label}: invalid UTF-8 text.`); }
  check(!/[\p{Cc}\p{Cs}]/u.test(text) && text.trim().length > 0, `${label}: invalid text.`);
  return text;
}

function parseTable(bytes, kind) {
  const player = kind === 'player';
  const magic = player ? 'SEPD' : 'SETD';
  check(Buffer.isBuffer(bytes) && bytes.length >= 32 && bytes.length <= MAX_CATALOG_BYTES,
    `${kind}: a commentary name table is required.`);
  check(bytes.toString('ascii', 0, 4) === magic, `${kind}: unrecognised commentary name header.`);
  const count = bytes.readUInt32LE(0x10);
  const groups = bytes.readUInt16LE(player ? 0x0c : 0x0a);
  const header = player ? 32 + (groups + 1) * 4 : 32 + groups * 12;
  const stride = player ? 96 : 100;
  check(groups > 0 && groups <= 128 && count > 0 && count <= 100_000
    && bytes.length === header + count * stride, `${kind}: invalid commentary name table length.`);
  if (player) {
    let previous = 0;
    for (let index = 0; index <= groups; index++) {
      const boundary = bytes.readUInt32LE(32 + index * 4);
      check(boundary >= previous && boundary <= count && (index !== 0 || boundary === 0),
        'player: invalid alphabetical commentary name index.');
      previous = boundary;
    }
    check(previous === count, 'player: incomplete alphabetical commentary name index.');
  } else {
    let next = 0;
    for (let index = 0; index < groups; index++) {
      const offset = 32 + index * 12;
      const start = bytes.readUInt32LE(offset + 4);
      const length = bytes.readUInt32LE(offset + 8);
      check(start === next && start + length <= count, 'team: invalid commentary name group index.');
      next = start + length;
    }
    check(next === count, 'team: incomplete commentary name group index.');
  }
  const result = [];
  for (let index = 0; index < count; index++) {
    const offset = header + index * stride;
    const cueOffset = offset + (player ? 0 : 4);
    const cue = readText(bytes, cueOffset, 32, kind, true);
    const name = readText(bytes, cueOffset + 32, 64, kind);
    const matched = (player ? /^EN_A1_P0_R(\d{6})$/ : /^EN_A1_T0_E(\d{4})$/).exec(cue);
    check(matched, `${kind}: unsupported commentary audio ID.`);
    const id = Number(matched[1]);
    // Team selection zero is a real entry (Aberdeen), not a no-name sentinel.
    check((player ? id > 0 : bytes.readUInt32LE(offset) === id), `${kind}: commentary audio ID does not match.`);
    result.push({ id, name, cue });
  }
  return result;
}

export function parseCommentaryCatalog(playerBuffer, teamBuffer) {
  return { schemaVersion: 1, language: 'ENG',
    players: parseTable(playerBuffer, 'player'), teams: parseTable(teamBuffer, 'team') };
}

export function normalizeCommentaryName(value) {
  if (typeof value !== 'string') return '';
  return value.replace(/[Iİı]/g, 'i').normalize('NFKD').replace(/\p{M}/gu, '').toLowerCase()
    .replace(/['’‘ʼ]/gu, '').replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
}

function nameIndex(entries, minimumId) {
  check(Array.isArray(entries), 'A commentary name list is required.');
  const index = new Map();
  for (const entry of entries) {
    check(entry && Number.isInteger(entry.id) && entry.id >= minimumId && entry.id <= 0xffffffff
      && typeof entry.name === 'string' && entry.name.length <= 128, 'Invalid commentary name record.');
    const key = normalizeCommentaryName(entry.name);
    check(key.length > 0, 'Commentary name cannot be empty.');
    const existing = index.get(key);
    if (!index.has(key)) index.set(key, { id: entry.id, name: entry.name });
    else if (existing?.id !== entry.id) index.set(key, null);
  }
  return index;
}

export function createCommentaryResolver(catalog) {
  check(catalog?.schemaVersion === 1 && catalog.language === 'ENG', 'An English commentary name catalogue is required.');
  const players = nameIndex(catalog.players, 1);
  const teams = nameIndex(catalog.teams, 0);
  function resolve(requestedName, index, allowPlayerParts) {
    const none = { id: null, name: null, match: 'none', requestedName };
    const key = normalizeCommentaryName(requestedName);
    if (!key) return none;
    // An ambiguous full-name match cannot fall through to a less specific name.
    if (index.has(key)) {
      const entry = index.get(key);
      return entry ? { ...entry, match: 'exact', requestedName } : none;
    }
    if (allowPlayerParts) {
      const words = key.split(' ');
      for (let start = 1; start < words.length; start++) {
        const surname = words.slice(start).join(' ');
        if (surname.length < 2) continue;
        if (index.has(surname)) {
          const entry = index.get(surname);
          return entry ? { ...entry, match: 'surname', requestedName } : none;
        }
      }
      for (let end = words.length - 1; end >= 1; end--) {
        const givenName = words.slice(0, end).join(' ');
        if (givenName.length < 2) continue;
        if (index.has(givenName)) {
          const entry = index.get(givenName);
          return entry ? { ...entry, match: 'given-name', requestedName } : none;
        }
      }
    }
    return none;
  }
  // Never shorten a catalogue label: SEMIH KAYA does not establish that the
  // recording says only KAYA. Only the requested name may be reduced to its
  // surname or given name; each candidate must equal a whole catalogue label.
  return { player: name => resolve(name, players, true), team: name => resolve(name, teams, false) };
}
