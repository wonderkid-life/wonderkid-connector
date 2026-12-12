// Match plans travel separately. This snapshot contains only the identity and
// completed-fixture data needed for match binding and the local video gallery.
export const MATCH_CONTEXT_VERSION = 1;

export function representedClubId(career, fixture, season = career.season, fallbackClubId = career.player?.clubId) {
  if (fixture.playerClubId) return fixture.playerClubId;
  const stints = career.player?.clubHistory;
  if (!stints?.length) return career.player?.clubId ?? fallbackClubId;
  let low = 0, high = stints.length;
  while (low < high) {
    const index = Math.floor((low + high) / 2), stint = stints[index];
    if (stint.season < season || (stint.season === season && stint.round <= fixture.round)) low = index + 1;
    else high = index;
  }
  return stints[Math.max(0, low - 1)].clubId;
}

function requireContext(condition) {
  if (!condition) throw Object.assign(new Error('Invalid Connector match context.'), { code: 'INVALID_MATCH_CONTEXT' });
}
const bounded = (value, max) => Array.isArray(value) && value.length <= max;
const integer = (value, min, max) => Number.isSafeInteger(value) && value >= min && value <= max;
const id = value => typeof value === 'string' && /^[a-z0-9][a-z0-9_-]{0,99}$/i.test(value);
const text = (value, max) => typeof value === 'string' && value.length > 0 && value.length <= max && !/[\u0000-\u001f\u007f]/u.test(value);
const date = value => typeof value === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(value) && Number.isFinite(Date.parse(value))
  && new Date(value).toISOString().slice(0, 10) === value;

export function validateConnectorCareer(context) {
  requireContext(context?.matchContextVersion === MATCH_CONTEXT_VERSION && id(context.id) && text(context.saveEpoch, 100)
    && integer(context.revision, 0, Number.MAX_SAFE_INTEGER) && integer(context.season, 1, 1000) && integer(context.round, 1, 256)
    && date(context.date) && ['preparation', 'review'].includes(context.phase) && text(context.player?.name, 100)
    && bounded(context.world?.clubs, 256) && bounded(context.seasonHistory, 1000));
  const clubs = new Set();
  for (const club of context.world.clubs) {
    requireContext(id(club?.id) && text(club.name, 150) && !clubs.has(club.id));
    clubs.add(club.id);
  }
  requireContext(clubs.has(context.player.clubId));
  const fixtureIds = new Set();
  function validateFixtures(fixtures) {
    requireContext(bounded(fixtures, 256));
    for (const fixture of fixtures) {
      requireContext(id(fixture?.id) && !fixtureIds.has(fixture.id) && fixture.status === 'played'
        && integer(fixture.round, 1, 256) && date(fixture.date)
        && clubs.has(fixture.homeId) && clubs.has(fixture.awayId) && fixture.homeId !== fixture.awayId
        && (fixture.playerClubId === fixture.homeId || fixture.playerClubId === fixture.awayId)
        && integer(fixture.homeScore, 0, 99) && integer(fixture.awayScore, 0, 99) && integer(fixture.playerStats?.goals, 0, 99));
      fixtureIds.add(fixture.id);
    }
  }
  validateFixtures(context.world.fixtures);
  for (const season of context.seasonHistory) {
    requireContext(integer(season?.season, 1, context.season - 1) && clubs.has(season.clubId));
    validateFixtures(season.matches);
  }
  return context;
}

export function projectConnectorCareer(career) {
  requireContext(career && (career.matchContextVersion === undefined || career.matchContextVersion === MATCH_CONTEXT_VERSION)
    && bounded(career.world?.clubs, 256) && bounded(career.world.fixtures, 4096)
    && bounded(career.seasonHistory, 1000) && career.player
    && (career.player.clubHistory === undefined || bounded(career.player.clubHistory, 256000)));
  function fixtures(rows, season, clubId) {
    requireContext(bounded(rows, 4096));
    return rows.filter(row => row.status === 'played' && row.playerStats).map(row => ({
      id: row.id, date: row.date, round: row.round, status: 'played',
      homeId: row.homeId, awayId: row.awayId, homeScore: row.homeScore, awayScore: row.awayScore,
      playerClubId: representedClubId(career, row, season, clubId), playerStats: { goals: row.playerStats.goals },
    }));
  }
  return validateConnectorCareer({
    matchContextVersion: MATCH_CONTEXT_VERSION, id: career.id, saveEpoch: career.saveEpoch,
    phase: career.phase, revision: career.revision, date: career.date, season: career.season, round: career.round,
    player: { name: career.player.name, clubId: career.player.clubId },
    world: {
      clubs: career.world.clubs.map(({ id, name }) => ({ id, name })),
      fixtures: fixtures(career.world.fixtures, career.season, career.player.clubId),
    },
    seasonHistory: career.seasonHistory.map(season => ({
      season: season.season, clubId: season.clubId, matches: fixtures(season.matches ?? [], season.season, season.clubId),
    })),
  });
}
