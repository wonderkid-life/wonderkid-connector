import visuals from '../bridge/assets/match-visuals.json' with { type: 'json' };
import { validEntries, validLegacyEquipment } from './customization-values.mjs';

export function validPlayerCustomization(value) {
  if (value === undefined) return true;
  return validEntries(value, (group, fields) => {
    if (group === 'gear') return validEntries(fields, validLegacyEquipment);
    if (!Object.hasOwn(visuals.fields, group)) return false;
    const rules = visuals.fields[group];
    return validEntries(fields, (name, setting) => {
      if (!Object.hasOwn(rules, name)) return false;
      const { min, max, options } = rules[name];
      return options ? options.includes(setting) : Number.isInteger(setting) && setting >= min && setting <= max;
    });
  });
}
