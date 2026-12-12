const MATCH_DETAIL_KEYS = new Set([
  'penaltiesScored', 'freeKicksScored', 'shots', 'shotsOnTarget', 'passes', 'successfulPasses',
  'crosses', 'fouls', 'offsides', 'freeKicks', 'cornerKicks', 'interceptions', 'minutesPlayed', 'touches',
  'distanceDribbledMeters', 'averageSpeedKmh', 'tackles', 'tacklesWon', 'clearances', 'shotsFaced',
  'shotsFacedOnTarget', 'saves',
]);

export function validMatchPlayerDetails(details) {
  if ((!details || typeof details !== 'object') || ![Object.prototype, null].includes(Object.getPrototypeOf(details))) return false;
  return Reflect.ownKeys(details).every(key => {
    if (!MATCH_DETAIL_KEYS.has(key)) return false;
    const descriptor = Object.getOwnPropertyDescriptor(details, key);
    if (!descriptor.enumerable || !Object.hasOwn(descriptor, 'value')) return false;
    const value = descriptor.value;
    if (key === 'distanceDribbledMeters' || key === 'averageSpeedKmh') {
      return Number.isFinite(value) && value >= 0 && value <= 1e6 && Math.abs(value * 10 - Math.round(value * 10)) < 0.00001;
    }
    return Number.isSafeInteger(value) && value >= 0 && value <= (key === 'minutesPlayed' ? 999 : 1e6);
  });
}

// FL native producer stores X*10+Z. The bridge transposes those exact counters
// into the browser's row-major Y*14+X layout; no inferred positions are added.
export const HEATMAP_LAYOUT = Object.freeze({ schemaVersion: 1, width: 14, height: 10,
  orientation: 'pes-normalized', source: 'pes-native', unit: 'samples' });
const heatmapKeys = new Set([...Object.keys(HEATMAP_LAYOUT), 'sampleCount', 'cells']);
export const LIVE_HEATMAP_LAYOUT = Object.freeze({ schemaVersion: 2, width: 64, height: 40,
  orientation: 'team-normalized', source: 'live-position', unit: 'samples', samplingHz: 10 });
const liveHeatmapKeys = new Set([...Object.keys(LIVE_HEATMAP_LAYOUT), 'sampleCount', 'bins']);
export function validPerformanceHeatmap(value) {
  if (!value || typeof value !== 'object' || ![Object.prototype, null].includes(Object.getPrototypeOf(value))) return false;
  const descriptors = Object.getOwnPropertyDescriptors(value);
  const version = descriptors.schemaVersion?.value;
  const layout = version === 1 ? HEATMAP_LAYOUT : version === 2 ? LIVE_HEATMAP_LAYOUT : null;
  if (!layout) return false;
  const keys = version === 1 ? heatmapKeys : liveHeatmapKeys;
  if (Reflect.ownKeys(descriptors).length !== keys.size || !Reflect.ownKeys(descriptors).every(key =>
    keys.has(key) && descriptors[key].enumerable && Object.hasOwn(descriptors[key], 'value'))) return false;
  if (!Object.entries(layout).every(([key, expected]) => descriptors[key].value === expected)
    || !Number.isInteger(value.sampleCount) || value.sampleCount < 0 || value.sampleCount > 0xffffffff
  ) return false;
  const values = version === 1 ? value.cells : value.bins;
  if (!Array.isArray(values) || (version === 1 ? values.length !== 140
    : values.length > layout.width * layout.height * 2 || values.length % 2 !== 0)) return false;
  const cells = Object.getOwnPropertyDescriptors(values);
  if (Reflect.ownKeys(cells).length !== values.length + 1) return false;
  let sum = 0;
  let previous = -1;
  for (let index = 0; index < values.length; index++) {
    const descriptor = cells[index];
    if (!descriptor?.enumerable || !Object.hasOwn(descriptor, 'value') || !Number.isInteger(descriptor.value)
      || descriptor.value < 0 || descriptor.value > 0xffffffff) return false;
    if (version === 2 && index % 2 === 0) {
      if (descriptor.value <= previous || descriptor.value >= layout.width * layout.height) return false;
      previous = descriptor.value;
      continue;
    }
    if (version === 2 && descriptor.value === 0) return false;
    sum += descriptor.value;
  }
  return sum === value.sampleCount;
}

// Canonicalize validated payloads for duplicate and primary/squad equality checks.
export function canonicalHeatmapValues(heatmap) {
  if (heatmap === undefined || heatmap === null) return null;
  return [heatmap.schemaVersion, heatmap.width, heatmap.height, heatmap.orientation,
    heatmap.source, heatmap.unit, heatmap.sampleCount, heatmap.samplingHz ?? null,
    heatmap.schemaVersion === 2 ? heatmap.bins : heatmap.cells];
}
