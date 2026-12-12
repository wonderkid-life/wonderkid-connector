import { readFile } from 'node:fs/promises';
import visuals from './assets/match-visuals.json' with { type: 'json' };

export const CREST_SIZES = [
  { pixels: 128, suffix: '' },
  { pixels: 256, suffix: '_l' },
  { pixels: 512, suffix: '_ll' },
];

export function crestPngUrl(club, pixels) {
  if (!club || !Object.hasOwn(visuals.crests, club.id)) throw new Error('Unknown club crest.');
  const design = visuals.crests[club.id];
  return new URL(`./assets/crests/${club.id}-${design}-${pixels}.png`, import.meta.url);
}

export async function buildFootballLifeCrests(plan, receipt) {
  const teams = [
    [plan?.home, receipt?.homeTeamId],
    [plan?.away, receipt?.awayTeamId],
  ];
  if (teams.some(([club, id]) => !club || !Object.hasOwn(visuals.crests, club.id) || !Number.isInteger(id) || id < 1 || id > 0x1ffff)
    || teams[0][1] === teams[1][1]) {
    throw new Error('Two valid clubs and team IDs are required for Football Life crests.');
  }

  // The bridge reuses editable clubs, whose emblem assets use the _f variant.
  const entries = await Promise.all(teams.flatMap(([club, id]) => CREST_SIZES.map(async ({ pixels, suffix }) => {
    const filename = `e_${String(id).padStart(6, '0')}_f${suffix}.png`;
    return [`common/render/symbol/flag/${filename}`, await readFile(crestPngUrl(club, pixels))];
  })));
  return new Map(entries);
}
