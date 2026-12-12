import fs from 'node:fs/promises';
import path from 'node:path';
import { createHash } from 'node:crypto';

// These selectors belong to Wonderkid. The digests bind saved receipts to the
// model metadata verified in FL27 without shipping the game's stadium table.
const modelBands = [[45], [16, 41, 44, 47], [40, 19, 42, 17], [46, 20], [54, 13]];
const legacyBands = modelBands.map(ids => ids.filter(id => id !== 16 && id !== 41));
const metadataDigests = new Map([
  [13, 'c7864e57c325c8445080c7c3a6c9ea300ccfbdf21975239e23099e5990fac27c'],
  [16, 'f32c314d4c7a043d28cd28496785d5e47b50a766510dc9372abbef14f6d9d062'],
  [17, 'e117dfce8f51d9ec392d4f2cab30e16beea08602b2c8791341ed25ef59a4cd1a'],
  [19, '3cbb5efc208f444de0b9e931c1a4810b7bac834d38b51c0c116815c8b8a6e3c2'],
  [20, '862fbb1147b94e517c15ff6548eb228073d493087c127276b0bc9b7e902b9efb'],
  [40, '4a0fc3f077fd726b8b89f7c65bad38f4771b136b0192bfc8ee9bf5ba894006df'],
  [41, '645a52ff0d69237fb13933fafd3c317a0bce720f92ce6fc57eaa3ecab99517fe'],
  [42, '229f532253958255c36f9c28c4e4cfbcc15da647cc138743b68450cd8e022abb'],
  [44, '1b47ca3286e84e5d599de82c79cf147d75af3583c3f48658a54c1ab37469143e'],
  [45, 'e1e92c440f416e742f35d7936d7a8b319b1f556c81e3010a3df5bd41c9003334'],
  [46, 'dd8fa43f7699b3ddd71d25164d8ed71786c413ee7fb50d68b9c64acadb9b3311'],
  [47, '8186143f818e12c7a64f2c713af74935fb329108f5a4fb819d08aee4ae2c3c05'],
  [54, 'f9b055d5979fe94ccdeb24ab7112a8dc1b7ceb612e0035b9dbf33ce4dece8e08'],
]);
// Stable wire identifiers shared with older Connectors and the platform.
const legacyPolicy = 'fl26-stock-family-v1';
const clubPolicy = 'fl26-club-home-v2';

function verifiedModel(id, name, capacity) {
  if (!metadataDigests.has(id) || typeof name !== 'string' || !Number.isSafeInteger(capacity)) return false;
  return createHash('sha256').update(`${id}:${name}:${capacity}`).digest('hex') === metadataDigests.get(id);
}

// Starting models follow the clubs' stadium scale, from the local ground to
// the strongest club's larger venue. Each ID belongs to one club, including
// models reserved for funded, completed expansions.
const clubVenues = new Map([
  ['ovakent', [45]],
  ['yalikent', [16, 46]],
  ['bogaz', [41]],
  ['toros', [44, 17]],
  ['cinar', [47]],
  ['kuzey', [40, 20]],
  ['korfez', [19, 54]],
  ['demir', [42, 13]],
]);

export function stadiumThumbnailPath(gameDir, model) {
  return path.join(gameDir, 'SiderAddons', 'content', 'stadiums', 'common', model.name,
    'common', 'render', 'thumbnail', 'stadium', `st${String(model.id).padStart(3, '0')}.dds`);
}

export async function readStadiumCatalog(gameDir, readCatalog) {
  const directory = path.join(gameDir, 'SiderAddons', 'content', 'stadiums', 'common');
  const folders = await fs.stat(directory).catch(error => {
    if (['ENOENT', 'ENOTDIR'].includes(error.code)) return null;
    throw error;
  });
  if (!folders?.isDirectory()) return [];
  const rows = await readCatalog(gameDir);
  const models = new Map(rows.filter(row => verifiedModel(row.id, row.name, row.nominalCapacity)).map(row => [row.id, row]));
  const ordered = modelBands.flatMap((ids, index) => ids.filter(id => models.has(id)).map(id => ({ ...models.get(id), band: index + 1 })));
  return Promise.all(ordered.map(async model => {
    const filename = stadiumThumbnailPath(gameDir, model);
    let handle;
    try {
      handle = await fs.open(filename, 'r');
      const header = Buffer.alloc(128);
      const { bytesRead } = await handle.read(header, 0, 128, 0);
      const installed = bytesRead === 128 && header.toString('ascii', 0, 4) === 'DDS ' && header.readUInt32LE(4) === 124;
      return { ...model, installed };
    } catch (error) {
      if (['ENOENT', 'ENOTDIR'].includes(error.code)) return { ...model, installed: false };
      throw error;
    } finally { await handle?.close(); }
  }));
}

function clubCandidates(stadium, [starting, expansion], requiredCapacity) {
  return expansion && stadium.modelGeneration > 0 && stadium.capacity >= requiredCapacity
    ? [expansion, starting] : [starting];
}

function legacyCandidates(stadium) {
  const family = createHash('sha256').update(stadium.familyKey).digest().readUInt32LE(0);
  const limits = [8000, 25000, 40000, 60000, Infinity];
  const desiredBand = limits.findIndex(limit => stadium.capacity <= limit) + 1;
  return Array.from({ length: desiredBand }, (_, index) => {
    const models = legacyBands[desiredBand - index - 1];
    return models[family % models.length];
  });
}

export function assignStadium(stadium, catalog) {
  const venue = clubVenues.get(stadium.familyKey);
  const base = { policy: venue ? clubPolicy : legacyPolicy, modelKey: stadium.modelKey, familyKey: stadium.familyKey,
    modelGeneration: stadium.modelGeneration, careerName: stadium.name, careerCapacity: stadium.capacity,
    runtimeVerified: false };
  const models = new Map(catalog.map(model => [model.id, model]));
  const candidates = venue ? clubCandidates(stadium, venue, models.get(venue[1])?.nominalCapacity) : legacyCandidates(stadium);
  const [desired] = candidates;
  const model = candidates.map(id => models.get(id)).find(row => row && row.installed !== false);
  const requestedModelName = models.get(desired)?.name ?? null;
  if (!model) return { ...base, status: 'unavailable', requestedModelName,
    reason: 'installed-stock-model-missing' };
  return { ...base, status: 'assigned', gameStadiumId: model.id, modelName: model.name,
    modelNominalCapacity: model.nominalCapacity,
    requestedModelName, retainedSmallerModel: model.id !== desired,
    availabilityEvidence: 'installed-stock-thumbnail', visualBand: model.band };
}

export function validStadiumAssignment(value, stadium) {
  if (!value || value.status !== 'assigned' || !stadium) return false;
  const venue = clubVenues.get(stadium.familyKey);
  // Existing prepared matches may still finish using their original stadium.
  const candidates = value.policy === legacyPolicy ? legacyBands.flat()
    : value.policy === clubPolicy && venue ? clubCandidates(stadium, venue, value.modelNominalCapacity) : [];
  return value.modelKey === stadium.modelKey
    && value.familyKey === stadium.familyKey && value.modelGeneration === stadium.modelGeneration
    && value.careerCapacity === stadium.capacity && value.careerName === stadium.name
    && typeof value.careerName === 'string' && Buffer.byteLength(value.careerName, 'utf8') <= 150
    && !/[\p{Cc}\p{Cs}]/u.test(value.careerName)
    && candidates.includes(value.gameStadiumId)
    && verifiedModel(value.gameStadiumId, value.modelName, value.modelNominalCapacity);
}
