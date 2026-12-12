// Native source templates contain references only. Their bytes come from the
// supported game executable on this computer, before a final module is hashed.
import fs from 'node:fs/promises';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { fl27ReleaseForExecutable } from './game-profiles.mjs';

const CATALOG = fileURLToPath(new URL('./fl27-local-native-source.json', import.meta.url));
const PREFIX = '@WK_LOCAL_';
const TOKEN = /@WK_LOCAL_([a-f0-9]{64})_(HEX|SPACE)@/g;
const HEX = /^[a-f0-9]{64}$/;
const DOMAIN = Buffer.from('wonderkid/reference-review/v1\0');
const MAX_SOURCE = 2 * 1024 * 1024;
const MAX_IMAGE = 1024 * 1024 * 1024;
const stamp = value => [value.dev, value.ino, value.size, value.mtimeNs, value.ctimeNs].map(String).join(':');
const digest = value => createHash('sha256').update(value).digest('hex');
const fail = code => { throw Object.assign(new Error(code), { code }); };
const check = (condition, code) => { if (!condition) fail(code); };
const integer = (value, min, max) => Number.isSafeInteger(value) && value >= min && value <= max;

// Pure validation is exported for structural regression tests. It cannot
// provide the executable identity required by the file-backed hydrator.
export function parseFl27PeHeaders(header, fileBytes) {
  check(Buffer.isBuffer(header) && integer(fileBytes, 64, MAX_IMAGE)
    && header.length >= 64 && header.subarray(0, 2).toString('ascii') === 'MZ', 'FL27_LOCAL_PE_INVALID');
  const pe = header.readUInt32LE(60);
  check(pe >= 64 && pe <= 1024 * 1024 && pe + 24 <= header.length
    && header.readUInt32LE(pe) === 0x4550, 'FL27_LOCAL_PE_INVALID');
  const machine = header.readUInt16LE(pe + 4);
  const sectionCount = header.readUInt16LE(pe + 6);
  const optionalSize = header.readUInt16LE(pe + 20);
  const optional = pe + 24;
  const sectionTable = optional + optionalSize;
  check(machine === 0x8664 && integer(sectionCount, 1, 96) && optionalSize >= 112
    && sectionTable + sectionCount * 40 <= header.length
    && header.readUInt16LE(optional) === 0x20b, 'FL27_LOCAL_PE_INVALID');
  const imageSize = header.readUInt32LE(optional + 56);
  const headersSize = header.readUInt32LE(optional + 60);
  check(integer(imageSize, headersSize, MAX_IMAGE) && headersSize >= sectionTable + sectionCount * 40
    && headersSize <= fileBytes, 'FL27_LOCAL_PE_INVALID');
  const sections = [];
  for (let index = 0; index < sectionCount; index++) {
    const at = sectionTable + index * 40;
    const virtualSize = header.readUInt32LE(at + 8);
    const rva = header.readUInt32LE(at + 12);
    const rawSize = header.readUInt32LE(at + 16);
    const rawOffset = header.readUInt32LE(at + 20);
    check(rva >= headersSize && rva + Math.max(virtualSize, rawSize) <= imageSize
      && (!rawSize || rawOffset >= headersSize && rawOffset + rawSize <= fileBytes), 'FL27_LOCAL_PE_INVALID');
    sections.push({ rva, virtualSize, rawSize, rawOffset });
  }
  return { machine, sectionCount, imageSize, sections };
}

export function fl27FileOffsetForRange(image, rva, length) {
  check(integer(rva, 0, MAX_IMAGE) && integer(length, 1, 8192)
    && rva + length <= image.imageSize, 'FL27_LOCAL_RANGE_INVALID');
  const sections = image.sections.filter(section => rva >= section.rva
    && rva + length <= section.rva + section.rawSize);
  check(sections.length === 1, 'FL27_LOCAL_RANGE_INVALID');
  return sections[0].rawOffset + rva - sections[0].rva;
}

async function exactRead(handle, position, size) {
  const output = Buffer.allocUnsafe(size);
  let offset = 0;
  while (offset < size) {
    const { bytesRead } = await handle.read(output, offset, size - offset, position + offset);
    check(bytesRead > 0, 'FL27_LOCAL_EXECUTABLE_CHANGED');
    offset += bytesRead;
  }
  return output;
}

async function currentFile(filename) {
  const stat = await fs.lstat(filename, { bigint: true });
  check(stat.isFile() && !stat.isSymbolicLink() && stat.size > 0n && stat.size <= BigInt(MAX_IMAGE),
    'FL27_LOCAL_EXECUTABLE_INVALID');
  check((await fs.realpath(filename)).toLowerCase() === filename.toLowerCase(), 'FL27_LOCAL_EXECUTABLE_INVALID');
  return stat;
}

async function catalogProfile(expectedSha256) {
  const stat = await fs.lstat(CATALOG);
  check(stat.isFile() && !stat.isSymbolicLink() && stat.size <= 512 * 1024, 'FL27_LOCAL_CATALOG_INVALID');
  check((await fs.realpath(CATALOG)).toLowerCase() === CATALOG.toLowerCase(), 'FL27_LOCAL_CATALOG_INVALID');
  const catalog = JSON.parse(await fs.readFile(CATALOG, 'utf8'));
  const profile = catalog.profiles?.[expectedSha256];
  check(catalog.schemaVersion === 1 && profile?.release === fl27ReleaseForExecutable(expectedSha256)
    && profile.machine === 0x8664 && integer(profile.sections, 1, 96)
    && integer(profile.imageSize, 64, MAX_IMAGE) && Array.isArray(profile.entries)
    && profile.entries.length > 0 && profile.entries.length <= 512, 'FL27_LOCAL_CATALOG_INVALID');
  const entries = new Map();
  for (const entry of profile.entries) {
    check(HEX.test(entry.id ?? '') && HEX.test(entry.sha256 ?? '') && !entries.has(entry.id)
      && integer(entry.rva, 0, profile.imageSize) && integer(entry.length, 1, 8192), 'FL27_LOCAL_CATALOG_INVALID');
    entries.set(entry.id, entry);
  }
  return { ...profile, entries };
}

export async function hydrateFl27NativeSource({ source, executablePath, expectedSha256 } = {}) {
  check(Buffer.isBuffer(source) && source.length <= MAX_SOURCE, 'FL27_LOCAL_SOURCE_INVALID');
  const text = source.toString('utf8');
  check(Buffer.from(text).equals(source), 'FL27_LOCAL_SOURCE_INVALID');
  const tokens = [...text.matchAll(TOKEN)];
  // Never let an unknown or misspelled token reach a Lua hex decoder.
  check(!text.replace(TOKEN, '').includes(PREFIX), 'FL27_LOCAL_REFERENCE_INVALID');
  if (!tokens.length) return Buffer.from(source);
  check(HEX.test(expectedSha256 ?? '') && Boolean(fl27ReleaseForExecutable(expectedSha256)), 'FL27_LOCAL_BUILD_UNSUPPORTED');
  check(typeof executablePath === 'string' && path.isAbsolute(executablePath)
    && path.basename(executablePath).toLowerCase() === 'fl_2027.exe', 'FL27_LOCAL_EXECUTABLE_INVALID');
  const filename = path.resolve(executablePath);
  const profile = await catalogProfile(expectedSha256);
  const requested = new Set(tokens.map(token => token[1]));
  for (const id of requested) check(profile.entries.has(id), 'FL27_LOCAL_REFERENCE_UNKNOWN');
  const before = await currentFile(filename);
  const handle = await fs.open(filename, 'r');
  try {
    const opened = await handle.stat({ bigint: true });
    check(opened.isFile() && stamp(opened) === stamp(before), 'FL27_LOCAL_EXECUTABLE_CHANGED');
    const fileBytes = Number(opened.size);
    const hash = createHash('sha256');
    const buffer = Buffer.allocUnsafe(1024 * 1024);
    let position = 0;
    while (position < fileBytes) {
      const { bytesRead } = await handle.read(buffer, 0, Math.min(buffer.length, fileBytes - position), position);
      check(bytesRead > 0, 'FL27_LOCAL_EXECUTABLE_CHANGED');
      hash.update(buffer.subarray(0, bytesRead));
      position += bytesRead;
    }
    check(hash.digest('hex') === expectedSha256, 'FL27_LOCAL_EXECUTABLE_MISMATCH');
    const dos = await exactRead(handle, 0, 64);
    const pe = dos.readUInt32LE(60);
    check(pe >= 64 && pe <= 1024 * 1024 && pe + 24 <= fileBytes, 'FL27_LOCAL_PE_INVALID');
    const coff = await exactRead(handle, pe, 24);
    const headerBytes = pe + 24 + coff.readUInt16LE(20) + coff.readUInt16LE(6) * 40;
    check(headerBytes <= 1024 * 1024 + 65536 && headerBytes <= fileBytes, 'FL27_LOCAL_PE_INVALID');
    const image = parseFl27PeHeaders(await exactRead(handle, 0, headerBytes), fileBytes);
    check(image.machine === profile.machine && image.sectionCount === profile.sections
      && image.imageSize === profile.imageSize, 'FL27_LOCAL_PE_MISMATCH');
    const values = new Map();
    for (const id of requested) {
      const entry = profile.entries.get(id);
      const offset = fl27FileOffsetForRange(image, entry.rva, entry.length);
      const bytes = await exactRead(handle, offset, entry.length);
      check(digest(bytes) === entry.sha256 && digest(Buffer.concat([DOMAIN, bytes])) === id, 'FL27_LOCAL_RANGE_MISMATCH');
      values.set(id, bytes.toString('hex'));
    }
    const after = await handle.stat({ bigint: true });
    check(stamp(after) === stamp(before) && stamp(await currentFile(filename)) === stamp(before), 'FL27_LOCAL_EXECUTABLE_CHANGED');
    const result = text.replace(TOKEN, (_, id, format) => {
      const hex = values.get(id);
      return format === 'SPACE' ? hex.match(/../g).join(' ') : hex;
    });
    check(!result.includes(PREFIX) && Buffer.byteLength(result) <= MAX_SOURCE, 'FL27_LOCAL_SOURCE_INVALID');
    return Buffer.from(result);
  } finally {
    await handle.close();
  }
}
