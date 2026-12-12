import { createHash } from 'node:crypto';
import { execFile as execFileCallback } from 'node:child_process';
import { promises as fs } from 'node:fs';
import path from 'node:path';
import { promisify } from 'node:util';

// This asset changes the flow destination before TitleStart is constructed.
// ProcSystemDataLoad and every later system/EDIT loading step stay stock.
// Live acceptance is separate: TitleStart also has native initialization side
// effects, so passing these source checks alone does not establish safety.
export const STARTUP_FLOW_MEMBER = 'common/script/flow/Intro/MenuPreTitle.json';
export const STARTUP_FLOW_SOURCE_SHA256 = '52b5728a216e1f91bd1f74f838546adb748385940815cee10d3995395a6c0901';
export const RESULT_MENU_MEMBER = 'common/script/flow/Match/MatchResult.json';
export const RESULT_MENU_LABEL = 'MDSL1_W_652';
export const RESULT_LABEL_ROOT = 'wonderkid-result-menu';
export const HALFTIME_MENU_MEMBER = 'common/script/flow/Match/MatchHalfTime.json';
const RESULT_MENU_SHA256 = 'c3b2d6e66eb7d63039a6f961ab53211a22f1b81fcd1c0dfa9ab97728cf9be5c8';
const HALFTIME_MENU_SHA256 = 'dd5d8d9bb363a6b6b0533a09a4af64621a10361a371fe8f2b747373a96e51ec3';
const BUILD = 'fl27-27.0.0.0';
const SOURCE_BYTES = 244;
const ORIGINAL_TARGET = '"to":"Intro/MenuTitle"';
const NEXT_TARGET = '"to":"Intro/ProcSystemDataLoad"';
const sha256 = bytes => createHash('sha256').update(bytes).digest('hex');
const execFile = promisify(execFileCallback);

function invalid(message) {
  return Object.assign(new Error(message), { code: 'UNSUPPORTED_STARTUP_FLOW' });
}

// The caller extracts exactly STARTUP_FLOW_MEMBER from Data/dt00_x64.cpk,
// writes the returned bytes under the prepared request's isolated LiveCPK
// root, and registers this single member only after claiming its launch lease.
// Never write this larger replacement into the original in-memory buffer.
export function buildStartupFlow(profile, source) {
  if (profile?.id === 'fl26' && profile.nativeBuild === 'fl26-26.2.0.3') return null;
  if (profile?.id !== 'fl27' || profile.nativeBuild !== BUILD) {
    throw invalid('The startup flow has not been verified for this Football Life version.');
  }
  if (!Buffer.isBuffer(source) || source.length !== SOURCE_BYTES
      || sha256(source) !== STARTUP_FLOW_SOURCE_SHA256) {
    throw invalid('The Football Life startup flow source file could not be verified.');
  }
  const text = source.toString('utf8');
  if (text.indexOf(ORIGINAL_TARGET) < 0 || text.indexOf(ORIGINAL_TARGET) !== text.lastIndexOf(ORIGINAL_TARGET)) {
    throw invalid('The Football Life startup flow destination could not be verified.');
  }
  const data = Buffer.from(text.replace(ORIGINAL_TARGET, NEXT_TARGET), 'utf8');
  return {
    gamePath: STARTUP_FLOW_MEMBER,
    nativeBuild: BUILD,
    staticLogoBypass: true,
    data,
    bytes: data.length,
    sha256: sha256(data),
    sourceSha256: STARTUP_FLOW_SOURCE_SHA256,
    from: 'Intro/MenuTitle',
    to: 'Intro/ProcSystemDataLoad',
  };
}

export async function prepareStartupFlow(gameDir, { profile, outputPath, projectRoot, pythonPath, roots = [] } = {}) {
  if (profile?.id === 'fl26' && profile.nativeBuild === 'fl26-26.2.0.3') {
    return { status: 'disabled', reason: 'profile' };
  }
  let asset;
  try {
    if (profile?.id !== 'fl27' || profile.nativeBuild !== BUILD) throw invalid('Unsupported profile');
    const { stdout } = await execFile(pythonPath,
      ['-B', path.join(projectRoot, 'tools', 'extract-startup-flow.py'), '--game', gameDir, '--roots', JSON.stringify(roots)],
      { windowsHide: true, timeout: 15_000, maxBuffer: 32 * 1024 });
    const extracted = JSON.parse(stdout);
    if (extracted?.schemaVersion !== 1 || extracted.member !== STARTUP_FLOW_MEMBER || typeof extracted.data !== 'string') {
      throw invalid('Invalid startup extraction');
    }
    asset = buildStartupFlow(profile, Buffer.from(extracted.data, 'base64'));
  } catch {
    return { status: 'disabled', reason: 'unverified-source' };
  }
  // outputPath is the caller's new, request-owned LiveCPK directory. I/O errors
  // are preparation errors, not a reason to report an override as available.
  const filename = path.join(outputPath, ...asset.gamePath.split('/'));
  await fs.mkdir(path.dirname(filename), { recursive: true });
  await fs.writeFile(filename, asset.data, { flag: 'wx' });
  const { data, ...metadata } = asset;
  return { status: 'prepared', ...metadata };
}

export function buildResultMenu(source) {
  if (!Buffer.isBuffer(source) || sha256(source) !== RESULT_MENU_SHA256) {
    throw invalid('The Football Life result menu source file could not be verified.');
  }
  const menu = JSON.parse(source);
  // The exit handler consumes this action after result delivery.
  menu.events['00_match_rematch'].to = 'Match/MatchResult';
  menu.events['02_match_teamselect'].to = 'Match/MatchResult';
  menu.events['03_match_topmenu'].to = 'Match/MatchResult';
  menu.string.choice[0] = RESULT_MENU_LABEL;
  return Buffer.from(JSON.stringify(menu) + '\n');
}

export function buildHalftimeMenu(source) {
  if (!Buffer.isBuffer(source) || sha256(source) !== HALFTIME_MENU_SHA256) {
    throw invalid('The Football Life halftime menu source file could not be verified.');
  }
  const menu = JSON.parse(source);
  delete menu.events['5_match_topmenu'];
  menu.events['5_coop_stats'] = menu.events['6_coop_stats'];
  delete menu.events['6_coop_stats'];
  menu.string.choice.splice(5, 1);
  return Buffer.from(JSON.stringify(menu) + '\n');
}

export function prepareResultMenu(gameDir, options) {
  return prepareMatchMenu(gameDir, options, RESULT_MENU_MEMBER, '--result-menu', buildResultMenu);
}

export function prepareHalftimeMenu(gameDir, options) {
  return prepareMatchMenu(gameDir, options, HALFTIME_MENU_MEMBER, '--halftime-menu', buildHalftimeMenu);
}

async function prepareMatchMenu(gameDir, options, member, flag, build) {
  const { outputPath, projectRoot, pythonPath, roots = [] } = options;
  let data;
  const labels = [];
  try {
    const { stdout } = await execFile(pythonPath,
      ['-B', path.join(projectRoot, 'tools', 'extract-startup-flow.py'), '--game', gameDir,
        '--roots', JSON.stringify(roots), flag],
      { windowsHide: true, timeout: 15_000, maxBuffer: 32 * 1024 });
    const extracted = JSON.parse(stdout);
    if (extracted.schemaVersion !== 1 || extracted.member !== member) throw invalid('Invalid match menu extraction');
    data = build(Buffer.from(extracted.data, 'base64'));
    if (member === RESULT_MENU_MEMBER) {
      // Prefer the already prepared theme dictionaries so its loading tips and
      // other text survive. Use private output paths: the theme's own file
      // hashes and index remain intact, and the result handler owns routing.
      for (const language of ['eng', 'tur']) {
        const { stdout } = await execFile(pythonPath,
          ['-B', path.join(projectRoot, 'tools', 'extract-startup-flow.py'), '--game', gameDir,
            '--roots', JSON.stringify([outputPath, ...roots]), '--result-label', language],
          { encoding: 'buffer', windowsHide: true, timeout: 30_000, maxBuffer: 8 * 1024 * 1024 });
        if (!stdout.length) throw invalid('Missing result menu dictionary');
        labels.push({ language, member: `${RESULT_LABEL_ROOT}/${language}/string/all.str`, data: stdout });
      }
    }
  } catch {
    return { status: 'disabled', reason: 'unverified-source' };
  }
  const assets = [...labels, { member, data }];
  if (labels.length) assets.push({ member: `${RESULT_LABEL_ROOT}/labels.ini`,
    data: Buffer.from('return-to-career-v1\n' + labels.map(label => `${label.language}|${label.data.length}\n`).join('')) });
  for (const asset of assets) {
    const filename = path.join(outputPath, ...asset.member.split('/'));
    await fs.mkdir(path.dirname(filename), { recursive: true });
    await fs.writeFile(filename, asset.data, { flag: 'wx' });
  }
  return { status: 'prepared', bytes: data.length, sha256: sha256(data),
    ...(labels.length && { label: 'Return to Career', labelId: RESULT_MENU_LABEL,
      labels: labels.map(({ language, member, data }) => ({ language, member, bytes: data.length, sha256: sha256(data) })) }) };
}
