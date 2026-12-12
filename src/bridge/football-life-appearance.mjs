import { execFile as execFileCallback } from 'node:child_process';
import { promises as fs } from 'node:fs';
import path from 'node:path';
import { promisify } from 'node:util';
import { deflateSync, inflateSync } from 'node:zlib';
import { validFootballLifeBootId } from '../shared/customization-values.mjs';

export const PLAYER_APPEARANCE_PATH = 'common/character0/model/character/appearance/PlayerAppearance.bin';
export const BOOT_ASSIGNMENTS_PATH = 'common/character0/model/character/boots/BootsList.bin';

const execFile = promisify(execFileCallback);
const HEADER_SIZE = 16;
const RECORD_SIZE = 60;
const MAX_TABLE_SIZE = 4 * 1024 * 1024;
const MAX_RECORDS = 30023;
const WESYS_SIGNATURE = Buffer.from('ff10815745535953', 'hex');

// The same stock generic morphology is used regardless of the game's current
// editable team and roster slot. Verified in FL26 26.2.0.3, data_s25262b.cpk.
const BASE_PLAYER_ID = 91;

// FL26 reflection descriptors at RVA 0x351b010. Disk offsets are eight bytes
// earlier than the descriptor getters because of the native loader's row layout.
const FIELDS = {
  skinTone: [0x24, 8, 3, 1, 6],     // 0x50
  eyeColor: [0x38, 0, 4, 0, 10],    // 0x76, renderer also indexes color 0
  hairStyle: [0x30, 0, 4, 1, 7],   // 0x65
  hairLength: [0x34, 0, 3, 1, 5],  // 0x6d
  hairWave: [0x34, 3, 3, 1, 7],    // 0x6e
  hairFront: [0x38, 16, 3, 1, 3],  // 0x79
  hairPart: [0x38, 19, 3, 0, 6],   // 0x7a
  hairCropped: [0x38, 22, 3, 0, 4], // 0x7b
  hairLine: [0x38, 25, 3, 1, 3],   // 0x7c
  hairCropVariant: [0x30, 4, 4, 1, 6], // 0x66
  hairVariant: [0x38, 4, 8, 0, 29], // 0x77
  jawline: [0x0c, 20, 4, 0, 14],   // 0x23
  jawHeight: [0x0c, 24, 4, 0, 14], // 0x24
  cheekbones: [0x10, 0, 4, 0, 14], // 0x26
  templeWidth: [0x14, 0, 4, 0, 14], // 0x2e
  eyeCornerHeight: [0x18, 0, 4, 0, 14], // 0x36
  eyeSpacing: [0x18, 28, 4, 0, 14], // 0x3d
  eyeHeight: [0x1c, 0, 4, 0, 14], // 0x3e
  noseHeight: [0x1c, 4, 4, 0, 14], // 0x3f
  noseWidth: [0x1c, 24, 4, 0, 14], // 0x44
  lipWidth: [0x20, 20, 4, 0, 14], // 0x4b
  chinWidth: [0x20, 28, 4, 0, 14], // 0x4d
  chinHeight: [0x24, 0, 4, 0, 14], // 0x4e
  chinDepth: [0x24, 4, 4, 0, 14],  // 0x4f
  faceSize: [0x28, 24, 4, 0, 14],  // 0x5c
  faceHeight: [0x28, 28, 4, 0, 14], // 0x5d
  foreheadWidth: [0x38, 28, 2, 1, 3], // 0x7d
  beardType: [0x24, 19, 5, 0, 19], // 0x53
  beardThickness: [0x34, 30, 2, 0, 3], // 0x75
  browStyle: [0x30, 14, 2, 0, 2],  // 0x68
  browDensity: [0x30, 22, 2, 0, 3], // 0x6a
  browThickness: [0x30, 30, 2, 0, 2], // 0x6c
  neckLength: [0x04, 0, 4, 0, 14],
  neckSize: [0x04, 4, 4, 0, 14],
  shoulderHeight: [0x04, 8, 4, 0, 14],
  shoulderWidth: [0x04, 12, 4, 0, 14],
  chestSize: [0x04, 16, 4, 0, 14],
  waistSize: [0x04, 20, 4, 0, 14],
  armSize: [0x04, 24, 4, 0, 14],
  armLength: [0x04, 28, 4, 0, 14],
  thighSize: [0x08, 0, 4, 0, 14],
  calfSize: [0x08, 4, 4, 0, 14],
  legLength: [0x08, 8, 4, 0, 14],
  headLength: [0x08, 12, 4, 0, 14],
  headWidth: [0x08, 16, 4, 0, 14],
  headDepth: [0x08, 20, 4, 0, 14],
  wristTapeColor: [0x08, 24, 3, 0, 3],
  wristTape: [0x08, 30, 2, 0, 3],
  sleeves: [0x0c, 6, 2, 0, 2],
  undershirt: [0x0c, 8, 2, 0, 2],
  sockLength: [0x0c, 10, 2, 0, 2],
  undershorts: [0x0c, 12, 2, 0, 3],
  shirtUntucked: [0x0c, 14, 1],
  ankleTape: [0x0c, 15, 1],
  gloves: [0x0c, 16, 1],
  gloveColor: [0x0c, 17, 3, 0, 7],
};
const COLORS = {
  hairColor: [[0x2c, 14, 6], [0x2c, 20, 6], [0x2c, 26, 6]],
  browColor: [[0x30, 8, 6], [0x30, 16, 6], [0x30, 24, 6]],
  beardColor: [[0x34, 12, 6], [0x34, 18, 6], [0x34, 24, 6]],
};

class FootballLifeAppearanceError extends Error {
  constructor(message) {
    super(message);
    this.name = 'FootballLifeAppearanceError';
    this.code = 'UNSUPPORTED_FL26_APPEARANCE';
    this.status = 422;
  }
}

function check(condition, message) {
  if (!condition) throw new FootballLifeAppearanceError(message);
}

const isRecord = value => value !== null && typeof value === 'object' && !Array.isArray(value);
const hasFields = value => isRecord(value) && Object.keys(value).length > 0;
const validNumber = (value, min, max) => Number.isInteger(value) && value >= min && value <= max;
const validColor = value => Array.isArray(value) && value.length === 3
  && [0, 1, 2].every(index => validNumber(value[index], 0, 63));

export function appearanceAssetPaths(appearance) {
  const paths = [];
  if (appearance?.native || hasFields(appearance?.customization?.appearance)) paths.push(PLAYER_APPEARANCE_PATH);
  if (appearance?.footballLifeBootId !== undefined) paths.push(BOOT_ASSIGNMENTS_PATH);
  return paths;
}

function validateFields(fields) {
  check(isRecord(fields), 'Unrecognised Football Life appearance fields.');
  for (const [key, value] of Object.entries(fields)) {
    if (Object.hasOwn(COLORS, key)) {
      check(validColor(value), `Invalid Football Life appearance colour: ${key}.`);
      continue;
    }
    const field = Object.hasOwn(FIELDS, key) ? FIELDS[key] : null;
    check(field && (field.length === 3 ? typeof value === 'boolean' : validNumber(value, field[3], field[4])),
      `Invalid Football Life appearance value: ${key}.`);
  }
}

function appearanceFields(appearance) {
  check(isRecord(appearance), 'Unrecognised Football Life appearance profile.');
  const { native, customization = {} } = appearance;
  check(isRecord(customization) && Object.keys(customization).every(key => key === 'appearance' || key === 'gear'),
    'Unrecognised Football Life customisation fields.');
  if (native !== undefined) {
    check(isRecord(native) && validNumber(native.skinTone, 1, 6)
      && validNumber(native.eyeColor, 0, 10) && validColor(native.hairColor),
    'The Football Life skin, eye or hair colour is outside the native value range.');
    validateFields(native);
  }
  const { appearance: overrides = {} } = customization;
  validateFields(overrides);
  // Legacy saves can still carry gear IDs. They are deliberately ignored so
  // direct native callers cannot reintroduce the retired equipment overrides.
  return { native, fields: { ...native, ...overrides } };
}

function writeField(record, [offset, shift, width], value) {
  const mask = ((1 << width) - 1) << shift;
  record.writeUInt32LE(((record.readUInt32LE(offset) & ~mask) | (value << shift)) >>> 0, offset);
}

function applyNative(record, fields) {
  for (const [key, value] of Object.entries(fields)) {
    if (Object.hasOwn(COLORS, key)) {
      COLORS[key].forEach((field, index) => writeField(record, field, value[index]));
    } else {
      writeField(record, FIELDS[key], Number(value));
    }
  }
  if (Object.hasOwn(fields, 'jawline')) writeField(record, [0x0c, 28, 4], fields.jawline);
  if (Object.hasOwn(fields, 'cheekbones')) writeField(record, [0x10, 8, 4], fields.cheekbones);
  if (Object.hasOwn(fields, 'wristTapeColor')) writeField(record, [0x08, 27, 3], fields.wristTapeColor);
  // The hair colour menu clears the named swatch when setting custom channels.
  if (Object.hasOwn(fields, 'hairColor')) writeField(record, [0x38, 12, 4], 0);
}

function readTable(data, recordSize, maxRecords, table, allowEmpty = false) {
  check(Buffer.isBuffer(data) && data.length > HEADER_SIZE && data.length <= MAX_TABLE_SIZE
    && data.subarray(0, WESYS_SIGNATURE.length).equals(WESYS_SIGNATURE)
    && data.readUInt32LE(8) === data.length - HEADER_SIZE, `${table} has an invalid WESYS header.`);
  const size = data.readUInt32LE(12);
  check((size > 0 || allowEmpty) && size % recordSize === 0 && size / recordSize <= maxRecords,
    `${table} exceeds Football Life record limits.`);
  let raw;
  try { raw = inflateSync(data.subarray(HEADER_SIZE), { maxOutputLength: Math.max(1, size) }); }
  catch { throw new FootballLifeAppearanceError(`${table} data could not be decompressed.`); }
  check(raw.length === size, `${table} decompressed size does not match.`);
  const records = new Map();
  let previous = 0;
  for (let offset = 0; offset < raw.length; offset += recordSize) {
    const id = raw.readUInt32LE(offset);
    check(id > previous, `${table} player IDs must be sorted and unique.`);
    records.set(id, offset);
    previous = id;
  }
  return { raw, records };
}

function writeTable(original, raw) {
  const compressed = deflateSync(raw, { level: 9 });
  const header = Buffer.from(original.subarray(0, HEADER_SIZE));
  header.writeUInt32LE(compressed.length, 8);
  header.writeUInt32LE(raw.length, 12);
  return Buffer.concat([header, compressed]);
}

export function assignPlayerBoot(table, playerId, modelId) {
  const stride = 8;
  check(validNumber(playerId, 1, 0x7fffffff) && validFootballLifeBootId(modelId), 'Invalid player boot assignment.');
  const { raw, records } = readTable(table, stride, MAX_TABLE_SIZE / stride, 'BootsList.bin', true);
  const offset = records.get(playerId);
  if (offset !== undefined) {
    raw.writeUInt32LE(modelId, offset + 4);
    return writeTable(table, raw);
  }
  check(raw.length + stride <= MAX_TABLE_SIZE, 'The Football Life boot assignment table is full.');
  let insertion = raw.length;
  for (const [id, position] of records) {
    if (id > playerId) { insertion = position; break; }
  }
  const row = Buffer.alloc(stride);
  row.writeUInt32LE(playerId);
  row.writeUInt32LE(modelId, 4);
  return writeTable(table, Buffer.concat([raw.subarray(0, insertion), row, raw.subarray(insertion)]));
}

// The installed loader (RVA 0x14bd7f2 and 0x1e587e0) copies disk bytes 4..59
// to the runtime appearance payload at +0x0c. The leading disk ID is separate.
// https://github.com/Matozanato/FootballLife-new-leagues/blob/modstudio-0.2.5.1/tools/native/fl26regen.c#L346
export function patchAppearanceTable(stock, controlledPlayerId, appearance, effective = stock) {
  const { native, fields } = appearanceFields(appearance);
  const readAppearance = data => readTable(data, RECORD_SIZE, MAX_RECORDS, 'PlayerAppearance.bin');
  const effectiveTable = readAppearance(effective);
  const destination = effectiveTable.records.get(controlledPlayerId);
  check(destination !== undefined, 'The controlled player’s Football Life appearance record was not found.');
  if (native) {
    const stockTable = stock === effective ? effectiveTable : readAppearance(stock);
    const donor = stockTable.records.get(BASE_PLAYER_ID);
    check(donor !== undefined, 'The appearance template’s base record was not found in the Football Life season archive.');
    stockTable.raw.copy(effectiveTable.raw, destination + 4, donor + 4, donor + RECORD_SIZE);
  }
  applyNative(effectiveTable.raw.subarray(destination, destination + RECORD_SIZE), fields);
  return writeTable(effective, effectiveTable.raw);
}

async function readOverride(root, asset) {
  const table = path.posix.basename(asset);
  try {
    const [realRoot, realFile] = await Promise.all([
      fs.realpath(root), fs.realpath(path.join(root, ...asset.split('/'))),
    ]);
    const relative = path.relative(realRoot, realFile);
    check(relative !== '' && relative !== '..' && !relative.startsWith(`..${path.sep}`) && !path.isAbsolute(relative),
      `${table} resolves outside the LiveCPK root.`);
    check((await fs.stat(realFile)).isFile(), 'Invalid LiveCPK appearance file.');
    const file = await fs.open(realFile, 'r');
    try {
      const stat = await file.stat();
      check(stat.isFile() && stat.size > 0 && stat.size <= MAX_TABLE_SIZE, 'Invalid LiveCPK appearance file.');
      const data = Buffer.alloc(stat.size + 1);
      let length = 0;
      while (length < data.length) {
        const { bytesRead } = await file.read(data, length, data.length - length, length);
        if (bytesRead === 0) break;
        length += bytesRead;
      }
      check(length === stat.size, 'The LiveCPK appearance file changed while being read.');
      return data.subarray(0, length);
    } finally { await file.close(); }
  } catch (error) {
    if (error.code === 'ENOENT') return null;
    throw error;
  }
}

async function firstOverride(roots, asset) {
  for (const root of roots) {
    const override = await readOverride(root, asset);
    if (override) return override;
  }
  return null;
}

export async function buildAppearanceAssets(gameDir, controlledPlayerId, appearance,
  { pythonPath, projectRoot, roots = [] } = {}) {
  if (appearance == null) return new Map();
  const { fields } = appearanceFields(appearance);
  const bootId = appearance.footballLifeBootId;
  if (!hasFields(fields) && bootId === undefined) return new Map();
  check(bootId === undefined || validFootballLifeBootId(bootId), 'Invalid Football Life boot model ID.');
  check(typeof pythonPath === 'string' && typeof projectRoot === 'string',
    'The Football Life appearance extractor is not configured.');
  const readStock = async (...args) => {
    try {
      const { stdout } = await execFile(pythonPath,
        [path.join(projectRoot, 'tools', 'extract-football-life-appearance.py'), '--game', gameDir, ...args],
        { windowsHide: true, timeout: 60000, encoding: 'buffer', maxBuffer: MAX_TABLE_SIZE });
      return stdout;
    } catch (error) {
      const detail = String(error.stderr || error.message).trim().slice(0, 500);
      throw new FootballLifeAppearanceError(`The Football Life appearance table could not be read: ${detail}`);
    }
  };
  const assets = [];
  if (hasFields(fields)) assets.push((async () => {
    const [stock, override] = await Promise.all([
      readStock(), firstOverride(roots, PLAYER_APPEARANCE_PATH),
    ]);
    return [PLAYER_APPEARANCE_PATH, patchAppearanceTable(stock, controlledPlayerId, appearance, override ?? stock)];
  })());
  if (bootId !== undefined) assets.push((async () => {
    const [stock, override] = await Promise.all([
      readStock('--boot', String(bootId)), firstOverride(roots, BOOT_ASSIGNMENTS_PATH),
    ]);
    return [BOOT_ASSIGNMENTS_PATH, assignPlayerBoot(override ?? stock, controlledPlayerId, bootId)];
  })());
  return new Map(await Promise.all(assets));
}
