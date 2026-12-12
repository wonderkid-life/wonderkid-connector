import path from 'node:path';
import { readJson, requireConnector as check } from './storage.mjs';

export async function installedFeatures(projectRoot, product = {}) {
  const value = await readJson(path.join(projectRoot,'installed-features.json'));
  if (!value && !product.featureSelectionRequired) return { highlights:false };
  check(value?.schemaVersion === 1 && typeof value.highlights === 'boolean', 'INSTALL_FEATURES_INVALID', "The installed components could not be verified. Run Wonderkid setup again.");
  return { highlights:false };
}
