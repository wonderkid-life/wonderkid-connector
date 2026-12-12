// Native field identifiers and bit positions are from playeredit.py, modstudio-0.2.5.1.
// Attribution and license: tools/vendor/cpk/PROVENANCE.md.
export const NATIVE_TRAIT_BITS = Object.freeze({
  scissorsFeint: 519,
  doubleTouch: 523,
  flipFlap: 485,
  marseilleTurn: 497,
  sombrero: 482,
  crossOverTurn: 287,
  cutBehindTurn: 528,
  scotchMove: 525,
  stepOnSkillControl: 500,
  headingSkill: 495,
  longRangeDrive: 527,
  chipShotControl: 506,
  longRangeShooting: 518,
  knuckleShot: 513,
  dippingShot: 494,
  risingShots: 499,
  acrobaticFinishing: 524,
  heelTrick: 505,
  firstTimeShot: 511,
  oneTouchPass: 507,
  throughPassing: 487,
  weightedPass: 484,
  pinpointCrossing: 483,
  outsideCurler: 493,
  rabona: 515,
  noLookPass: 512,
  lowLoftedPass: 488,
  gkLowPunt: 490,
  gkHighPunt: 496,
  longThrow: 521,
  gkLongThrow: 522,
  penaltySpecialist: 501,
  gkPenaltySaver: 502,
  gamesmanship: 491,
  manMarking: 504,
  trackBack: 517,
  interception: 503,
  acrobaticClear: 530,
  captaincy: 492,
  superSub: 516,
  fightingSpirit: 486,
});

export const NATIVE_REQUIRED_TRAIT_IDS = Object.freeze(['fightingSpirit', 'captaincy', 'superSub']);
const known = new Set(Object.keys(NATIVE_TRAIT_BITS));

export function validNativeSkills(value) {
  if (!value || typeof value !== 'object' || Array.isArray(value)
    || ![Object.prototype, null].includes(Object.getPrototypeOf(value))) return false;
  const entries = Object.getOwnPropertyDescriptors(value);
  return NATIVE_REQUIRED_TRAIT_IDS.every(id => Object.hasOwn(entries, id))
    && Reflect.ownKeys(entries).every(id => typeof id === 'string' && known.has(id)
      && Object.hasOwn(entries[id], 'value') && entries[id].enumerable && typeof entries[id].value === 'boolean');
}

export const NATIVE_POSITIONS = Object.freeze(['GK', 'CB', 'LB', 'RB', 'DMF', 'CMF', 'LMF', 'RMF', 'AMF', 'LWF', 'RWF', 'SS', 'CF']);
export const NATIVE_CAREER_SKILLS = NATIVE_REQUIRED_TRAIT_IDS;

export function defaultNativePlayer(position) {
  return { formConsistency: 5, injuryResistance: 2,
    familiarity: Object.fromEntries(NATIVE_POSITIONS.map(key => [key, key === position ? 2 : 0])),
    skills: Object.fromEntries(NATIVE_CAREER_SKILLS.map(key => [key, false])) };
}

export function validNativePlayer(value) {
  return value && typeof value === 'object' && !Array.isArray(value)
    && Object.keys(value).length === 4
    && Number.isInteger(value.formConsistency) && value.formConsistency >= 1 && value.formConsistency <= 8
    && Number.isInteger(value.injuryResistance) && value.injuryResistance >= 1 && value.injuryResistance <= 3
    && value.familiarity && Object.keys(value.familiarity).length === NATIVE_POSITIONS.length
    && NATIVE_POSITIONS.every(key => Number.isInteger(value.familiarity[key]) && value.familiarity[key] >= 0 && value.familiarity[key] <= 2)
    && validNativeSkills(value.skills);
}

const ATTRIBUTES = Object.freeze([
  'offensiveAwareness', 'ballControl', 'dribbling', 'tightPossession', 'lowPass',
  'loftedPass', 'finishing', 'heading', 'placeKicking', 'curl',
  'speed', 'acceleration', 'kickingPower', 'jump', 'physicalContact',
  'balance', 'stamina', 'defensiveAwareness', 'ballWinning', 'aggression',
  'gkAwareness', 'gkCatching', 'gkClearing', 'gkReflexes', 'gkReach',
]);
const record = value => value !== null && typeof value === 'object' && !Array.isArray(value);
export function exactAttributes(value) {
  if (!record(value) || ![Object.prototype, null].includes(Object.getPrototypeOf(value))) return false;
  const descriptors = Object.getOwnPropertyDescriptors(value);
  return Reflect.ownKeys(descriptors).length === ATTRIBUTES.length
    && ATTRIBUTES.every(id => Object.hasOwn(descriptors, id)
      && Object.hasOwn(descriptors[id], 'value') && descriptors[id].enumerable);
}

export function validPesAttributes(value) {
  return exactAttributes(value) && ATTRIBUTES.every(id => Number.isInteger(value[id]) && value[id] >= 40 && value[id] <= 99);
}

