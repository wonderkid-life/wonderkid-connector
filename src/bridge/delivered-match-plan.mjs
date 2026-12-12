import { canonicalHash } from '../shared/platform-protocol.mjs';
import { getPlayerAppearance } from '../shared/player-appearance.mjs';
import { validPlayerCustomization } from '../shared/player-customization.mjs';
import { NATIVE_POSITIONS, validNativePlayer, validPesAttributes } from './native-player-fields.mjs';
import { validatePlanOptions, validateWireTree } from './native-protocol.mjs';

function check(condition, message, code = 'INVALID_MATCH_PLAN') {
  if (!condition) throw Object.assign(new Error(message), { code, status: 422 });
}

const validText = value => typeof value === 'string' && value.length > 0 && value.length <= 250 && !/[\p{Cc}\p{Cs}]/u.test(value);
const integer = (value, min, max) => Number.isInteger(value) && value >= min && value <= max;

export function validateNativeRoster(plan) {
  const skills = ['pace', 'dribbling', 'tackling', 'passing', 'heading', 'shooting', 'flair'];
  check(plan?.binding && ['careerId', 'saveEpoch', 'fixtureId', 'date'].every(key => validText(plan.binding[key]))
    && integer(plan.binding.revision, 0, Number.MAX_SAFE_INTEGER) && integer(plan.binding.season, 1, Number.MAX_SAFE_INTEGER)
    && integer(plan.binding.round, 1, Number.MAX_SAFE_INTEGER), 'The saved match plan has no valid career binding.', 'INVALID_BRIDGE_STATE');
  const ids = new Set();
  let controlledCount = 0;
  for (const side of ['home', 'away']) {
    const team = plan[side];
    check(team && validText(team.id) && validText(team.name) && validText(team.shortName)
      && team.formation === '4-3-3' && /^#[a-f0-9]{6}$/i.test(team.colors?.primary)
      && /^#[a-f0-9]{6}$/i.test(team.colors?.secondary) && Array.isArray(team.players) && team.players.length === 23,
    'A team in the saved match plan is missing or invalid.', 'INVALID_BRIDGE_STATE');
    const numbers = new Set();
    team.players.forEach((player, index) => {
      check(player && validText(player.id) && !ids.has(player.id) && validText(player.name)
        && integer(player.number, 1, 99) && !numbers.has(player.number) && NATIVE_POSITIONS.includes(player.position)
        && integer(player.age, 15, 78) && integer(player.height, 100, 227) && integer(player.weight, 30, 157)
        && ['R', 'L'].includes(player.foot) && player.isStarter === (index < 11) && typeof player.isControlled === 'boolean'
        && (!Object.hasOwn(player, 'motion') || (player.isControlled && validPlayerCustomization({ motion: player.motion })))
        && (!Object.hasOwn(player, 'native') || validNativePlayer(player.native))
        && (!Object.hasOwn(player, 'pesAttributes') || validPesAttributes(player.pesAttributes))
        && skills.every(skill => integer(player.skills?.[skill], 0, 100)),
      'A player in the saved match plan is missing or invalid.', 'INVALID_BRIDGE_STATE');
      ids.add(player.id); numbers.add(player.number);
      if (player.isControlled) controlledCount++;
    });
  }
  const controlled = plan[plan.controlledPlayer?.side]?.players?.[plan.controlledPlayer.index];
  check(controlled, 'Invalid controlled player slot.', 'INVALID_BRIDGE_STATE');
  check(controlledCount === 1 && controlled.isControlled && controlled.id === plan.controlledPlayer.logicalId
    && controlled.position === plan.controlledPlayer.position, 'Invalid saved controlled player.', 'INVALID_BRIDGE_STATE');
  check(!Object.hasOwn(plan.controlledPlayer, 'appearancePresetId')
    || getPlayerAppearance(plan.controlledPlayer.appearancePresetId)?.native,
  'Invalid saved player appearance.', 'INVALID_BRIDGE_STATE');
  const customization = plan.controlledPlayer.customization;
  check(validPlayerCustomization(customization)
    && (customization === undefined || Object.keys(customization).every(key => key === 'appearance' || key === 'gear')),
  'Invalid saved player customisation.', 'INVALID_BRIDGE_STATE');
}

export function matchAppearance(controlled) {
  const preset = getPlayerAppearance(controlled.appearancePresetId);
  const boot = controlled.footballLifeBootId;
  const selection = boot === undefined ? preset : { ...preset, footballLifeBootId: boot };
  const customization = controlled.customization;
  if (!customization?.appearance) return selection;
  const appearance = { ...customization.appearance };
  for (const color of ['browColor', 'beardColor']) {
    if (Object.hasOwn(appearance, color)) {
      appearance[color] = [1, 3, 5].map(offset => parseInt(appearance[color].slice(offset, offset + 2), 16) >> 2);
    }
  }
  for (const toggle of ['shirtUntucked', 'ankleTape', 'gloves']) {
    if (Object.hasOwn(appearance, toggle)) appearance[toggle] = Boolean(appearance[toggle]);
  }
  return { ...selection, customization: { appearance } };
}

// The server has already produced the roster and applied the career rules. Bind the
// exact delivered match to the local snapshot, even after JSON property reordering.
export function validateDeliveredMatchPlan(context, plan) {
  const expected = context?.matchPlan;
  check(context?.phase === 'preparation' && expected && plan, 'No active server match plan.', 'STALE_MATCH_PLAN');
  validateWireTree(plan);
  validatePlanOptions(plan);
  validateNativeRoster(plan);
  for (const team of [plan.home, plan.away]) {
    const stadium = team.stadium;
    check(stadium?.familyKey === team.id && validText(stadium.modelKey) && validText(stadium.name)
      && Buffer.byteLength(stadium.name, 'utf8') <= 150 && integer(stadium.capacity, 1, Number.MAX_SAFE_INTEGER)
      && integer(stadium.modelGeneration, 0, Number.MAX_SAFE_INTEGER),
      'Invalid stadium in the delivered match plan.');
  }
  const binding = plan.binding;
  const controlledTeam = plan[plan.controlledPlayer.side];
  check(binding.careerId === context.id && binding.saveEpoch === context.saveEpoch
    && binding.revision === context.revision && binding.round === context.round && binding.season === context.season
    && plan.home.id !== plan.away.id && controlledTeam.id === context.player?.clubId
    && controlledTeam.players[plan.controlledPlayer.index].name === context.player?.name,
    'The match plan belongs to another career or week.', 'STALE_MATCH_PLAN');
  if (expected !== plan) {
    validateWireTree(expected);
    check(canonicalHash(expected) === canonicalHash(plan), 'The delivered match plan has changed.', 'STALE_MATCH_PLAN');
  }
  if (context.matchPlanFingerprint) {
    check(canonicalHash(plan) === context.matchPlanFingerprint, 'The delivered match plan fingerprint has changed.', 'STALE_MATCH_PLAN');
  }
  return plan;
}
