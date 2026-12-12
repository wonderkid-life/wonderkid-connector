import visuals from '../bridge/assets/match-visuals.json' with { type: 'json' };

export function getPlayerAppearance(id) {
  if (typeof id === 'string' && Object.hasOwn(visuals.appearances, id)) {
    return { id, native: visuals.appearances[id] };
  }
}
