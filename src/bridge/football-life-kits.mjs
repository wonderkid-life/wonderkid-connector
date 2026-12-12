import { execFile as execFileCallback } from 'node:child_process';
import { createHash } from 'node:crypto';
import { promises as fs } from 'node:fs';
import path from 'node:path';
import { promisify } from 'node:util';
import { deflateSync, inflateSync } from 'node:zlib';
import visuals from './assets/match-visuals.json' with { type: 'json' };

const execFile = promisify(execFileCallback);
const UNIFORM_DIR = 'common/character0/model/character/uniform/team';
const UNIFORM_ARCHIVE = `${UNIFORM_DIR}/UniformParameter.bin`;
export const HUD_COLORS = 'wonderkid-kit-colors.bin';
const SLOTS = ['1st', '2nd', 'GK1st'];
const MAX_ARCHIVE = 8 * 1024 * 1024;
const MAX_UNPACKED = 16 * 1024 * 1024;
const MAX_KIT = 8192;
const PLAIN_SIZE = 96;

// FL26 26.2.0.3: the 96-byte branch at RVA 0x1ea3a82 expands each six-bit
// color channel by << 2. RVA 0x1ea3da4..0x1ea3ec0 reads the five shirt
// pattern IDs at offsets 4 through 8. Fonts and other garments keep their IDs.
const SHIRT_PATTERN_OFFSET = 4;
const SHIRT_PATTERN_COUNT = 5;
const SHIRT = [[0x0c, 20], [0x0c, 26], [0x10, 20]];
const SHORTS = [[0x10, 26], [0x14, 20], [0x14, 26]];
const SOCKS = [[0x18, 20], [0x18, 26], [0x1c, 20]];
const SHIRT_LAYERS = [
  [[0x2c, 12], [0x30, 18], [0x37, 0]], [[0x2c, 18], [0x34, 0], [0x38, 0]],
  [[0x30, 0], [0x34, 6], [0x38, 6]], [[0x30, 6], [0x34, 12], [0x38, 12]],
  [[0x30, 12], [0x34, 18], [0x38, 18]],
];
const SHORTS_LAYERS = [
  [[0x3b, 0], [0x3c, 18], [0x40, 12]], [[0x3c, 0], [0x3f, 0], [0x40, 18]],
  [[0x3c, 6], [0x40, 0], [0x43, 0]], [[0x3c, 12], [0x40, 6], [0x44, 0]],
];
const SOCKS_LAYERS = [
  [[0x44, 6], [0x44, 24], [0x48, 12]], [[0x44, 12], [0x48, 0], [0x48, 18]],
  [[0x44, 18], [0x48, 6], [0x48, 24]],
];
const MENU_SHIRT = [[0x54, 12], [0x54, 18], [0x54, 24]];
const MENU_SHORTS = [[0x58, 0], [0x58, 6], [0x58, 12]];
const MENU_SOCKS = [[0x58, 18], [0x58, 24], [0x5c, 0]];
const GOALKEEPER_COLORS = ['#19BA46', '#FC7720', '#AD48D1', '#16BCC6', '#F6CD24', '#ED4888'];

class FootballLifeKitError extends Error {
  constructor(message) {
    super(message);
    this.name = 'FootballLifeKitError';
    this.code = 'UNSUPPORTED_FL26_KITS';
    this.status = 422;
  }
}

function check(condition, message) {
  if (!condition) throw new FootballLifeKitError(message);
}

function teamIds(teams) {
  check(Array.isArray(teams) && teams.length === 2 && teams[0]?.teamId !== teams[1]?.teamId
    && teams.every(team => Number.isInteger(team?.teamId) && team.teamId > 0 && team.teamId <= 16383
      && [team.colors?.primary, team.colors?.secondary].every(color =>
        typeof color === 'string' && /^#[0-9a-f]{6}$/i.test(color))),
  'Two valid teams and their colours are required to prepare kits.');
  return teams.map(team => team.teamId);
}

function kitName(id, slot, licensed = false) {
  return `${id}_DEF_${slot}${licensed ? '_realUni' : ''}.bin`;
}

function kitPath(id, slot, licensed = false) {
  return `${UNIFORM_DIR}/${id}/${kitName(id, slot, licensed)}`;
}

function unwrap(data, label) {
  check(Buffer.isBuffer(data) && data.length > 0 && data.length <= MAX_ARCHIVE, `${label} is invalid.`);
  if (data.toString('ascii', 3, 8) !== 'WESYS') return { raw: Buffer.from(data), prefix: null };
  check(data.length >= 17 && data.readUInt32LE(8) === data.length - 16, `${label} has an invalid WESYS header.`);
  const expected = data.readUInt32LE(12);
  check(expected > 0 && expected <= MAX_UNPACKED, `${label} exceeds the decompressed size limit.`);
  let raw;
  try { raw = inflateSync(data.subarray(16), { maxOutputLength: expected }); }
  catch { throw new FootballLifeKitError(`${label} WESYS data could not be decompressed.`); }
  check(raw.length === expected, `${label} WESYS size does not match.`);
  return { raw, prefix: data.subarray(0, 3) };
}

function wrap({ raw, prefix }) {
  if (!prefix) return raw;
  const compressed = deflateSync(raw, { level: 9 });
  const header = Buffer.alloc(16);
  prefix.copy(header);
  header.write('WESYS', 3, 'ascii');
  header.writeUInt32LE(compressed.length, 8);
  header.writeUInt32LE(raw.length, 12);
  return Buffer.concat([header, compressed]);
}

function uniformEntries(raw) {
  // UniformParameter.bin stores fixed 12-byte TOC records. See
  // Matozanato/FootballLife-new-leagues, modstudio-0.2.5.1, tools/mkkits.py.
  check(raw.length >= 20, 'UniformParameter.bin table is incomplete.');
  const count = raw.readUInt32LE(0);
  const endOfToc = 8 + count * 12;
  check(count > 0 && count <= 100000 && endOfToc < raw.length, 'Invalid UniformParameter.bin table size.');
  const entries = [];
  let firstPayload = raw.length;
  for (let at = 8; at < endOfToc; at += 12) {
    const offset = raw.readUInt32LE(at);
    const size = raw.readUInt32LE(at + 4);
    const nameAt = raw.readUInt32LE(at + 8);
    check(offset > endOfToc && size > 0 && offset + size <= raw.length,
      'UniformParameter.bin kit record is out of bounds.');
    firstPayload = Math.min(firstPayload, offset);
    entries.push({ offset, size, nameAt });
  }
  entries.sort((a, b) => a.offset - b.offset);
  const byName = new Map();
  let endOfPrevious = firstPayload;
  for (const entry of entries) {
    const { offset, size, nameAt } = entry;
    check(offset >= endOfPrevious && nameAt >= endOfToc && nameAt < firstPayload,
      'UniformParameter.bin record fields overlap.');
    endOfPrevious = offset + size;
    const nameEnd = raw.indexOf(0, nameAt);
    check(nameEnd > nameAt && nameEnd < firstPayload && nameEnd - nameAt <= 255,
      'Invalid UniformParameter.bin kit name.');
    const name = raw.toString('latin1', nameAt, nameEnd).toLowerCase();
    check(!byName.has(name), 'UniformParameter.bin contains a duplicate kit record.');
    byName.set(name, entry);
  }
  return byName;
}

function rgb(hex) {
  return [1, 3, 5].map(offset => Number.parseInt(hex.slice(offset, offset + 2), 16));
}

function distinctColor(used) {
  const distance = (one, two) => one.reduce((sum, channel, index) => sum + (channel - two[index]) ** 2, 0);
  const options = GOALKEEPER_COLORS.map(rgb);
  return options.reduce((best, next) => Math.min(...used.map(color => distance(next, color)))
    > Math.min(...used.map(color => distance(best, color))) ? next : best);
}

function applyColor(data, fields, color) {
  fields.forEach(([offset, shift], channel) => {
    const mask = 63 << shift;
    const packed = Math.min(63, Math.round(color[channel] / 4)) << shift;
    data.writeUInt32LE(((data.readUInt32LE(offset) & ~mask) | packed) >>> 0, offset);
  });
}

function paintKit(data, { shirt, patternColor, shorts, socks }) {
  for (const field of [SHIRT, MENU_SHIRT, ...SHORTS_LAYERS]) applyColor(data, field, shirt);
  for (const field of SHIRT_LAYERS) applyColor(data, field, patternColor);
  for (const field of [SHORTS, MENU_SHORTS, ...SOCKS_LAYERS]) applyColor(data, field, shorts);
  for (const field of [SOCKS, MENU_SOCKS]) applyColor(data, field, socks);
}

function setShirtDesign(data, design) {
  if (!design) return;
  data.fill(0, SHIRT_PATTERN_OFFSET, SHIRT_PATTERN_OFFSET + SHIRT_PATTERN_COUNT);
  data[SHIRT_PATTERN_OFFSET] = design.shirtMask;
}

function hudColors(id, palettes) {
  const data = Buffer.alloc(20);
  data.writeUInt16LE(id);
  for (const [index, { shirt, patternColor }] of palettes.entries()) {
    // Use the accent on a dark neutral shirt, where black dots are hard to see.
    const primary = Math.max(...shirt) < 75 && Math.max(...shirt) - Math.min(...shirt) < 20
      ? patternColor : shirt;
    data.set(primary, 2 + index * 6);
    data.set(primary === shirt ? patternColor : shirt, 5 + index * 6);
  }
  return data;
}

// Pure binary preparation. The stock game tries a licensed definition first;
// fail on one rather than claim an overridden plain definition will be used.
export function patchKitAssets(source, teams, { includeHudColors = false } = {}) {
  const ids = teamIds(teams);
  check(source instanceof Map, 'Football Life kit data is required.');
  const uniform = unwrap(source.get(UNIFORM_ARCHIVE), 'UniformParameter.bin');
  const entries = uniformEntries(uniform.raw);
  const output = new Map();
  const clubKits = teams.map(({ clubId }) => Object.hasOwn(visuals.kits, clubId) ? visuals.kits[clubId] : null);
  const outfield = teams.map(({ colors }, index) => {
    const palettes = clubKits[index]?.palettes;
    if (palettes) return [palettes.home, palettes.away].map(({ shirt, patternColor, shorts, socks }) => ({
      shirt: rgb(shirt), patternColor: rgb(patternColor), shorts: rgb(shorts), socks: rgb(socks),
    }));
    const nativeRgb = color => rgb(color).map(channel => Math.min(63, Math.round(channel / 4)) * 4);
    const primary = nativeRgb(colors.primary), secondary = nativeRgb(colors.secondary);
    return [
      { shirt: primary, patternColor: secondary, shorts: secondary, socks: primary },
      { shirt: secondary, patternColor: primary, shorts: primary, socks: secondary },
    ];
  });
  const used = outfield.flat().flatMap(kit => Object.values(kit));
  const colorRecords = [];
  for (const [index, id] of ids.entries()) {
    const clubKit = clubKits[index];
    const designs = clubKit ? [{ shirtMask: clubKit.homeMask }, { shirtMask: clubKit.awayMask }] : [];
    const goalkeeper = distinctColor(used);
    used.push(goalkeeper);
    const goalkeeperTrim = [28, 28, 32];
    const palettes = [...outfield[index], {
      shirt: goalkeeper, patternColor: goalkeeperTrim, shorts: goalkeeperTrim, socks: goalkeeper,
    }];
    if (includeHudColors) colorRecords.push(hudColors(id, palettes));
    for (const [slotIndex, slot] of SLOTS.entries()) {
      const name = kitName(id, slot);
      const file = kitPath(id, slot);
      check(!entries.has(kitName(id, slot, true).toLowerCase()) && !source.has(kitPath(id, slot, true)),
        `${id} uses a licensed kit in slot ${slot}. Plain kit colours could not be applied.`);
      const entry = entries.get(name.toLowerCase());
      check(entry?.size === PLAIN_SIZE, `The verified ${name} kit was not found in UniformParameter.bin.`);
      const inArchive = uniform.raw.subarray(entry.offset, entry.offset + entry.size);
      const standalone = source.has(file) ? unwrap(source.get(file), name) : { raw: Buffer.from(inArchive), prefix: null };
      check(standalone.raw.length === PLAIN_SIZE, `${name} is not a verified 96-byte plain kit.`);
      paintKit(inArchive, palettes[slotIndex]);
      paintKit(standalone.raw, palettes[slotIndex]);
      setShirtDesign(inArchive, designs[slotIndex]);
      setShirtDesign(standalone.raw, designs[slotIndex]);
      output.set(file, wrap(standalone));
    }
  }
  const archive = wrap(uniform);
  check(archive.length <= MAX_ARCHIVE, 'The prepared UniformParameter.bin exceeds the size limit.');
  output.set(UNIFORM_ARCHIVE, archive);
  if (includeHudColors) output.set(HUD_COLORS, Buffer.concat(colorRecords));
  return output;
}

// The verified native kit renderer resolves these named records inside the
// loaded UniformParameter archive. Standalone copies cover other asset paths;
// their individual LiveCPK load callbacks are not required by that renderer.
export function verifyKitArchiveRecords(source, ids) {
  check(source instanceof Map, 'Kit files are required for verification.');
  check(Array.isArray(ids) && ids.length === 2 && ids[0] !== ids[1]
    && ids.every(id => Number.isInteger(id) && id > 0 && id <= 16383),
  'Two different valid team IDs are required to verify kit records.');
  const archive = source.get(UNIFORM_ARCHIVE);
  const { raw } = unwrap(archive, 'UniformParameter.bin');
  const entries = uniformEntries(raw);
  const sha256 = bytes => createHash('sha256').update(bytes).digest('hex');
  const records = ids.flatMap(teamId => SLOTS.map(slot => {
    const name = kitName(teamId, slot);
    const standalonePath = kitPath(teamId, slot);
    check(!entries.has(kitName(teamId, slot, true).toLowerCase()) && !source.has(kitPath(teamId, slot, true)),
      `${teamId} has a licensed kit alternative in slot ${slot}.`);
    const entry = entries.get(name.toLowerCase());
    check(entry?.size === PLAIN_SIZE, `The verified ${name} kit was not found in UniformParameter.bin.`);
    const embedded = raw.subarray(entry.offset, entry.offset + entry.size);
    const standalone = unwrap(source.get(standalonePath), name).raw;
    check(standalone.length === PLAIN_SIZE && embedded.equals(standalone),
      `${name} archive record does not match the prepared standalone kit file.`);
    return { name, teamId, slot, size: PLAIN_SIZE, sha256: sha256(embedded), standalonePath };
  }));
  return { schemaVersion: 1, archivePath: UNIFORM_ARCHIVE, archiveSha256: sha256(archive), records };
}

async function findOverride(root, member, limit) {
  try {
    const candidate = path.join(root, ...member.split('/'));
    const [realRoot, realFile] = await Promise.all([fs.realpath(root), fs.realpath(candidate)]);
    const relative = path.relative(realRoot, realFile);
    check(relative !== '' && relative !== '..' && !relative.startsWith(`..${path.sep}`) && !path.isAbsolute(relative),
      `The kit file resolves outside the LiveCPK root: ${member}`);
    check((await fs.stat(realFile)).isFile(), `Invalid LiveCPK kit file: ${member}`);
    const file = await fs.open(realFile, 'r');
    try {
      const stat = await file.stat();
      check(stat.isFile() && stat.size > 0 && stat.size <= limit, `Invalid LiveCPK kit file: ${member}`);
      const data = Buffer.alloc(stat.size + 1);
      let length = 0;
      while (length < data.length) {
        const { bytesRead } = await file.read(data, length, data.length - length, length);
        if (bytesRead === 0) break;
        length += bytesRead;
      }
      check(length === stat.size, `The LiveCPK kit file changed while being read: ${member}`);
      return data.subarray(0, length);
    } finally { await file.close(); }
  } catch (error) {
    if (error.code === 'ENOENT') return null;
    throw error;
  }
}

export async function buildKitAssets(gameDir, teams, { pythonPath, projectRoot, roots = [], includeHudColors = false } = {}) {
  const ids = teamIds(teams);
  check(typeof pythonPath === 'string' && typeof projectRoot === 'string', 'The Football Life kit extractor is not configured.');
  const paths = [UNIFORM_ARCHIVE, ...ids.flatMap(id => SLOTS.flatMap(slot => [kitPath(id, slot), kitPath(id, slot, true)]))];
  let extracted;
  try {
    const { stdout } = await execFile(pythonPath, [path.join(projectRoot, 'tools', 'extract-football-life-kits.py'),
      '--game', gameDir, ...ids.flatMap(id => ['--team', String(id)])],
    { windowsHide: true, timeout: 60000, maxBuffer: 12 * 1024 * 1024 });
    extracted = JSON.parse(stdout);
  } catch (error) {
    throw new FootballLifeKitError(`Football Life kit files could not be read: ${(error.stderr || error.message).trim().slice(0, 500)}`);
  }
  check(extracted && typeof extracted === 'object' && !Array.isArray(extracted)
    && Object.keys(extracted).every(member => paths.includes(member)), 'Invalid response from the kit extractor.');
  const source = new Map();
  for (const member of paths) {
    const limit = member === UNIFORM_ARCHIVE ? MAX_ARCHIVE : MAX_KIT;
    const value = extracted[member];
    if (value !== undefined) {
      check(typeof value === 'string' && value.length <= 4 * Math.ceil(limit / 3), 'Invalid CPK kit data.');
      const data = Buffer.from(value, 'base64');
      check(data.length > 0 && data.length <= limit && data.toString('base64') === value, 'Invalid CPK kit data.');
      source.set(member, data);
    }
    for (const root of roots) {
      const override = await findOverride(root, member, limit);
      if (override) { source.set(member, override); break; }
    }
  }
  return patchKitAssets(source, teams, { includeHudColors });
}
