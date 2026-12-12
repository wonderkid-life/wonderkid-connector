export function validFootballLifeBootId(value) {
  return Number.isInteger(value) && value >= 1 && value <= 9999;
}

export function validLegacyEquipment(key, value) {
  if (!Number.isInteger(value)) return false;
  if (key === 'boots') return value === 62 || (value >= 1010 && value <= 1039)
    || (value >= 2010 && value <= 2040) || (value >= 3010 && value <= 3028)
    || (value >= 4010 && value <= 4018) || (value >= 5010 && value <= 5019);
  return key === 'gkGloves' && [111, 112, 113, 114, 115, 116, 118, 119,
    212, 213, 214, 215, 218, 219, 306, 307, 308, 309, 317, 318, 319, 320,
    602, 603, 604, 605, 606, 701, 803, 901].includes(value);
}

export function validEntries(value, validate) {
  if (!value || ![Object.prototype, null].includes(Object.getPrototypeOf(value))) return false;
  return Reflect.ownKeys(value).every(key => {
    if (typeof key !== 'string') return false;
    const descriptor = Object.getOwnPropertyDescriptor(value, key);
    return descriptor.enumerable && Object.hasOwn(descriptor, 'value') && validate(key, descriptor.value);
  });
}
