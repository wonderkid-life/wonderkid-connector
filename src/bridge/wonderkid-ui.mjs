import { promises as fs } from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { prepareLocalUiRecipe, validMatchFont } from './wonderkid-ui-local.mjs';

const BUILD = 'fl27-27.0.0.0';
const MAX_FILE_BYTES = 32 * 1024 * 1024;
const MAX_TOTAL_BYTES = 256 * 1024 * 1024;
const SCOREBOARD = 'common/menu/licence/game2dPes.bin';
const OPENING_WALLPAPER = 'common/menu/system/systemBg_tex/systemBgMlFavoritePlayers.bin';
const BLACK_WALLPAPER_SHA256 = 'cd2153624bafee7fdbec9b8772da0e7ba6b4723f33e20afbfe4e642154b60e51';
const run = promisify(execFile);
const hash = bytes => createHash('sha256').update(bytes).digest('hex');
export function resolveWonderkidCandidateRoot(projectRoot, candidateRoot) {
  if (candidateRoot === undefined) return undefined;
  if (typeof candidateRoot !== 'string') throw invalid('invalid candidate theme root.');
  const resolved = path.resolve(candidateRoot);
  if (path.dirname(resolved) !== path.join(path.resolve(projectRoot), '.local', 'wonderkid-ui', 'candidates')
      || !/^[a-z][a-z0-9-]{0,63}$/.test(path.basename(resolved))) throw invalid('the candidate theme must be in the local candidates folder.');
  return resolved;
}
const memberPattern = /^common\/menu\/(?:system|general|licence|mode)\/[A-Za-z0-9_-]+(?:\/[A-Za-z0-9_-]+)*\.bin$/;
const localizedMembers = new Set(['eng/menu/system/cmnIcon.bin', 'tur/menu/system/cmnIcon.bin', 'eng/string/all.str', 'tur/string/all.str']);
export function validWonderkidUiMember(member) {
  return typeof member === 'string' && (memberPattern.test(member) || localizedMembers.has(member) || validMatchFont(member))
    && !/\/CameraSetting(?:_tex)?\/|\/camera[^/]*\.bin$|\/[^/]*cameraSetting[^/]*\.bin$/i.test(member);
}
function invalid(message) {
  return Object.assign(new Error(`Wonderkid UI: ${message}`), { code: 'INVALID_WONDERKID_UI' });
}
async function directFile(root, filename) {
  const realRoot = await fs.realpath(root);
  const realFile = await fs.realpath(filename);
  const relative = path.relative(realRoot, realFile);
  if (!relative || relative.startsWith('..') || path.isAbsolute(relative)
      || path.resolve(filename) !== realFile || !(await fs.lstat(filename)).isFile()) {
    throw invalid('the theme file must be directly inside the source root.');
  }
  return realFile;
}

// The caller supplies its freshly-created request root. No installed CPK or
// ordinary Sider cpk.root is changed. A missing/disabled theme is optional.
export async function prepareWonderkidUi({ projectRoot, outputPath, profile, gameDir, themeRoot, pythonPath, cacheRoot,
  scoreboardTeams } = {}) {
  if (profile?.nativeBuild !== BUILD || profile.id !== 'fl27') return { status: 'disabled', reason: 'profile' };
  let source = themeRoot ?? path.join(projectRoot, '.local', 'wonderkid-ui');
  const manifestPath = path.join(source, 'manifest.json');
  let contents;
  try { contents = await fs.readFile(manifestPath); }
  catch (error) { if (error.code === 'ENOENT') return { status: 'disabled', reason: 'not-installed' }; throw error; }
  if (contents.length > 128 * 1024) throw invalid('manifest is too large.');
  await directFile(source, manifestPath);
  let manifest;
  try { manifest = JSON.parse(contents.toString('utf8')); } catch { throw invalid('invalid manifest JSON.'); }
  if (manifest.enabled === false) return { status: 'disabled', reason: 'disabled' };
  if (manifest.schemaVersion === 3) {
    const generated = await prepareLocalUiRecipe({projectRoot,source,manifest,contents,gameDir,pythonPath,cacheRoot});
    source = generated.source; contents = generated.contents; manifest = JSON.parse(contents);
  }
  const portable = manifest.schemaVersion === 2;
  if (![1, 2].includes(manifest.schemaVersion) || manifest.enabled !== true || manifest.nativeBuild !== BUILD
      || !/^[a-z0-9-]{1,40}$/.test(manifest.themeId ?? '')
      || ('recordsBackdrop' in manifest && !['records-paper-v2', 'records-studio-v3', 'matchday-print-v4', 'matchday-print-v5'].includes(manifest.recordsBackdrop))
      || ('webHeatmap' in manifest && manifest.webHeatmap !== 'web-density-v1')
      || (!portable && typeof manifest.sourceGameDir !== 'string')
      || (portable && !/^[a-f0-9]{64}$/.test(manifest.gameExecutableSha256 ?? ''))) {
    throw invalid('theme identity could not be verified.');
  }
  if (portable) {
    const executable = path.join(gameDir, 'FL_2027.exe');
    await directFile(gameDir, executable);
    if (hash(await fs.readFile(executable)) !== manifest.gameExecutableSha256) throw invalid('this theme does not support this Football Life version.');
  } else if (path.resolve(manifest.sourceGameDir).toLowerCase() !== path.resolve(gameDir).toLowerCase()) {
    return { status: 'disabled', reason: 'different-installation' };
  }
  if (!Array.isArray(manifest.files) || manifest.files.length < 1 || manifest.files.length > 256) throw invalid('invalid file count.');
  const files = [], names = new Set(); let total = 0;
  for (const record of manifest.files) {
    if (!validWonderkidUiMember(record.member) || names.has(record.member.toLowerCase())
        || !Number.isSafeInteger(record.bytes) || record.bytes < 1 || record.bytes > MAX_FILE_BYTES
        || !/^[a-f0-9]{64}$/.test(record.sha256 ?? '')) throw invalid('invalid file record.');
    names.add(record.member.toLowerCase()); total += record.bytes;
    if (total > MAX_TOTAL_BYTES) throw invalid('theme size limit exceeded.');
    const filename = await directFile(path.join(source, 'livecpk'), path.join(source, 'livecpk', ...record.member.split('/')));
    if ((await fs.stat(filename)).size !== record.bytes) throw invalid(`${record.member} size has changed.`);
    let data = await fs.readFile(filename);
    if (hash(data) !== record.sha256) throw invalid(`${record.member} contents have changed.`);
    if (record.member === SCOREBOARD && scoreboardTeams && pythonPath) {
      const crests = await Promise.all(scoreboardTeams.map(id => directFile(outputPath,
        path.join(outputPath, 'common/render/symbol/flag', `e_${String(id).padStart(6, '0')}_f.png`))));
      const { stdout } = await run(pythonPath, ['-B', path.join(projectRoot, 'tools/wonderkid_scoreboard_crests.py'),
        filename, ...crests, record.sha256], { encoding: 'buffer', windowsHide: true, timeout: 30000, maxBuffer: MAX_FILE_BYTES });
      if (stdout.length) data = stdout;
    }
    total += data.length - record.bytes;
    if (total > MAX_TOTAL_BYTES) throw invalid('theme size limit exceeded.');
    files.push({ member: record.member, bytes: data.length, sha256: hash(data), data });
  }
  if (pythonPath && !names.has(OPENING_WALLPAPER.toLowerCase())) {
    const { stdout } = await run(pythonPath,
      ['-B', path.join(projectRoot, 'tools/extract-startup-flow.py'), '--game', gameDir, '--prematch-background'],
      { encoding: 'buffer', windowsHide: true, timeout: 30000, maxBuffer: MAX_FILE_BYTES });
    if (stdout.length) {
      if (hash(stdout) !== BLACK_WALLPAPER_SHA256) throw invalid('the pre-match background could not be verified.');
      total += stdout.length;
      if (files.length >= 256 || total > MAX_TOTAL_BYTES) throw invalid('theme size limit exceeded.');
      files.push({ member: OPENING_WALLPAPER, bytes: stdout.length, sha256: BLACK_WALLPAPER_SHA256,
        data: stdout, openingOnly: true });
    }
  }
  // Validate the complete package before producing any request-owned asset.
  const manifestSha256 = hash(contents);
  for (const file of files) {
    const filename = path.join(outputPath, ...file.member.split('/'));
    await fs.mkdir(path.dirname(filename), { recursive: true });
    await fs.writeFile(filename, file.data, { flag: 'wx' });
  }
  const index = `wonderkid-ui-v1|${manifestSha256}\n` + files.map(file =>
    `${file.member}|${file.bytes}${file.openingOnly ? '|opening' : ''}\n`).join('');
  await fs.writeFile(path.join(outputPath, 'wonderkid-ui.ini'), index, { flag: 'wx' });
  if (manifest.webHeatmap === 'web-density-v1') {
    await fs.writeFile(path.join(outputPath, 'wonderkid-web-heatmap.ini'), `wonderkid-web-heatmap-v1|${manifestSha256}${manifest.recordsBackdrop ? '|' + manifest.recordsBackdrop : ''}\n`, { flag: 'wx' });
  }
  return { status: 'prepared', themeId: manifest.themeId, manifestSha256, files: files.length, bytes: total,
    ...(manifest.gameExecutableSha256 && { gameExecutableSha256: manifest.gameExecutableSha256 }),
    ...(manifest.webHeatmap === 'web-density-v1' ? { webHeatmap: manifest.webHeatmap } : {}),
    assets: files.map(({ member, bytes, sha256 }) => ({ member, bytes, sha256 })) };
}
