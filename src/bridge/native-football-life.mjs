// Isolated production candidate; not installed.
import { execFile as execFileCallback, spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { createHash, randomBytes } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { promises as fs } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { inspectDatabase, patchDatabase } from './football-life-database.mjs';
import { loadCommentaryCatalog, buildCommentaryAssignment } from './football-life-commentary-loader.mjs';
import { assignStadium, readStadiumCatalog } from './stadiums.mjs';
import { buildFootballLifeCrests } from './football-life-crests.mjs';
import { buildKitAssets, HUD_COLORS } from './football-life-kits.mjs';
import { appearanceAssetPaths, buildAppearanceAssets } from './football-life-appearance.mjs';
import { canonicalHeatmapValues } from '../shared/match-capture-fields.mjs';
import { matchAppearance, validateDeliveredMatchPlan, validateNativeRoster } from './delivered-match-plan.mjs';
import { buildRequestIni, createRequestFromPlan, validateCapture } from './native-protocol.mjs';
import { detectGameProfile, fl27ReleaseForExecutable, FL27_MATCH_RELEASES, gameProfile, requestGameProfile } from './game-profiles.mjs';
import { createExecutableIdentityReader } from './executable-identity.mjs';
import { prepareHalftimeMenu, prepareResultMenu, prepareStartupFlow, HALFTIME_MENU_MEMBER, RESULT_MENU_MEMBER } from './startup-flow.mjs';
import { prepareWonderkidUi, resolveWonderkidCandidateRoot } from './wonderkid-ui.mjs';
import { buildDirectMatchMarker } from './direct-match.mjs';
import { hydrateFl27NativeSource } from './fl27-local-native-source.mjs';

const execFile = promisify(execFileCallback);
const PROJECT_ROOT = fileURLToPath(new URL('../../', import.meta.url));
// Each released fixture starts its own Football Life process.
export const WARM_SESSION_RELEASE_ENABLED = false;
const OWNER = 'wonderkid-career-bridge-v1';
const OWNER_FILE = '.wonderkid-career-owner.json';
const BEGIN = '; BEGIN WONDERKID CAREER BRIDGE';
const END = '; END WONDERKID CAREER BRIDGE';
const LUA_SIGNATURE = '-- Wonderkid Career score capture for Sider 7.';
const LEGACY_LUA_SESSION_SIGNATURE = '-- Wonderkid Career isolated match assets v4.';
const PORTRAIT_LUA_SESSION_SIGNATURE = '-- Wonderkid Career isolated match assets v5.';
const MOTION_LUA_SESSION_SIGNATURE = '-- Wonderkid Career isolated match assets v6.';
const LUA_SESSION_SIGNATURE = '-- Wonderkid Career isolated match assets v7.';
const HIGHLIGHT_LUA_SIGNATURE = '-- Wonderkid Career automatic goal videos v4.';
// Installed requests keep their original namespace until their score is recovered.
const PREVIOUS_NAMESPACE = 'nss-career';
const PREVIOUS_BEGIN = '; BEGIN NSS CAREER BRIDGE';
const PREVIOUS_END = '; END NSS CAREER BRIDGE';
const PREVIOUS_SIGNATURE = '-- NSS Career score capture for Sider 7.';
const REQUEST_ID = /^[a-f0-9]{32}$/;
const MENU_ARM_SECONDS = 90;
const MENU_ARM_FORMAT = /^schema_version=1\nrequest_id=([a-f0-9]{32})\nissued_at=(\d{1,12})\nexpires_at=(\d{1,12})\nlauncher_pid=([1-9]\d{0,9})\nedit_prefix=Z[A-Z]{3}\n$/;
const TABLES = { team: 'Team.bin', player: 'Player.bin', assignment: 'PlayerAssignment.bin' };
const MAX_JSON_BYTES = 1024 * 1024;
const MAX_VISUAL_BYTES = 8 * 1024 * 1024;
const MAX_NATIVE_MODULE_BYTES = 2 * 1024 * 1024;
const UTF8 = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });

export class FootballLifeError extends Error {
  constructor(message, code = 'FOOTBALL_LIFE_ERROR', status = 422) {
    super(message); this.name = 'FootballLifeError'; this.code = code; this.status = status;
  }
}

function check(condition, message, code, status) {
  if (!condition) throw new FootballLifeError(message, code, status);
}

async function detectAllowedGameProfile(gameDir, requiredProfileId) {
  if (!requiredProfileId) return detectGameProfile(gameDir);
  try {
    const profile = await detectGameProfile(gameDir);
    return profile?.id === requiredProfileId ? profile : null;
  } catch (error) {
    if (error.code === 'INVALID_GAME_DIRECTORY') return null; // Both editions are present.
    throw error;
  }
}

async function statOrNull(filename) {
  try { return await fs.lstat(filename); }
  catch (error) { if (error.code === 'ENOENT') return null; throw error; }
}

async function boundedRead(filename, max = MAX_JSON_BYTES) {
  const stat = await statOrNull(filename);
  check(stat?.isFile() && !stat.isSymbolicLink() && stat.size <= max,
    `File missing, linked or too large: ${path.basename(filename)}`, 'INVALID_BRIDGE_FILE');
  const contents = await fs.readFile(filename);
  check(contents.length <= max, 'The bridge file exceeds the size limit.', 'INVALID_BRIDGE_FILE');
  return contents;
}

async function optionalRead(filename, max) {
  if (!await statOrNull(filename)) return null;
  return boundedRead(filename, max);
}

async function readJson(filename, max = MAX_JSON_BYTES) {
  const contents = await optionalRead(filename, max);
  if (contents === null) return null;
  try { return JSON.parse(contents.toString('utf8')); }
  catch { throw new FootballLifeError(`The bridge JSON file could not be read: ${path.basename(filename)}`, 'INVALID_BRIDGE_STATE'); }
}

function inside(root, target) {
  const relative = path.relative(root, target);
  return relative === '' || (!relative.startsWith(`..${path.sep}`) && relative !== '..' && !path.isAbsolute(relative));
}

function requestNamespace(config, request) {
  check(typeof config?.gameDir === 'string' && REQUEST_ID.test(request?.requestId ?? ''),
    'Invalid saved match request.', 'INVALID_BRIDGE_STATE');
  const overlay = path.join(config.gameDir, 'SiderAddons', 'livecpk');
  if (request.outputPath === path.join(overlay, PREVIOUS_NAMESPACE, request.requestId)) return PREVIOUS_NAMESPACE;
  check(request.outputPath === undefined || request.outputPath === path.join(overlay, 'wonderkid-career', request.requestId),
    'The saved match request resolves outside the game folder.', 'UNSAFE_BRIDGE_PATH');
  return 'wonderkid-career';
}

async function previousNamespaceOwned(directory) {
  const stat = await statOrNull(directory);
  if (!stat?.isDirectory() || stat.isSymbolicLink() || path.relative(directory, await fs.realpath(directory)) !== '') return false;
  let marker;
  try { marker = await readJson(path.join(directory, '.nss-career-owner.json'), 1024); }
  catch (error) {
    if (['INVALID_BRIDGE_FILE', 'INVALID_BRIDGE_STATE'].includes(error.code)) return false;
    throw error;
  }
  return marker?.schemaVersion === 1 && marker.owner === 'nss-career-bridge-v1';
}

function resultSignal(request, name) {
  // coldResultMenuRequest already verified the active request's output path.
  const previous = path.basename(path.dirname(request.outputPath)) === PREVIOUS_NAMESPACE;
  return path.join(request.outputPath, (previous ? 'nss-result-' : 'wonderkid-result-') + name + '.ini');
}

// Refuse existing symlinks/junctions before any game write. No recursive removal
// is used; abandoned immutable request directories can safely remain unreferenced.
async function safeParent(root, filename) {
  root = path.resolve(root); filename = path.resolve(filename);
  check(inside(root, filename) && filename !== root, 'The write path is outside the bridge directory.', 'UNSAFE_BRIDGE_PATH');
  const rootStat = await statOrNull(root);
  check(!rootStat?.isSymbolicLink(), 'The bridge root directory cannot be a link.', 'UNSAFE_BRIDGE_PATH');
  let current = root;
  for (const component of path.relative(root, filename).split(path.sep)) {
    current = path.join(current, component);
    const stat = await statOrNull(current);
    check(!stat?.isSymbolicLink(), 'The bridge write path contains a link.', 'UNSAFE_BRIDGE_PATH');
    if (stat) check(inside(root, await fs.realpath(current)), 'The bridge write path leaves the root directory.', 'UNSAFE_BRIDGE_PATH');
  }
  await fs.mkdir(path.dirname(filename), { recursive: true });
}

async function atomicWrite(root, filename, contents) {
  await safeParent(root, filename);
  const temporary = `${filename}.tmp-${randomBytes(8).toString('hex')}`;
  try {
    await fs.writeFile(temporary, contents, { flag: 'wx' });
    await fs.rename(temporary, filename);
  } catch (error) {
    await fs.unlink(temporary).catch(() => {});
    throw error;
  }
}

function json(value) { return `${JSON.stringify(value, null, 2)}\n`; }
function digest(value) { return createHash('sha256').update(value).digest('hex'); }

function matchVisualPaths({ receipt: { homeTeamId, awayTeamId }, plan, visualAssetHashes }) {
  const kitDirectory = 'common/character0/model/character/uniform/team';
  const paths = [`${kitDirectory}/UniformParameter.bin`];
  if (visualAssetHashes?.[HUD_COLORS]) paths.push(HUD_COLORS);
  for (const id of [homeTeamId, awayTeamId]) {
    const crest = `common/render/symbol/flag/e_${String(id).padStart(6, '0')}_f`;
    for (const suffix of ['', '_l', '_ll']) paths.push(`${crest}${suffix}.png`);
    for (const slot of ['1st', '2nd', 'GK1st']) paths.push(`${kitDirectory}/${id}/${id}_DEF_${slot}.bin`);
  }
  return paths.concat(appearanceAssetPaths(matchAppearance(plan.controlledPlayer)));
}

function iniText(contents) {
  try { return UTF8.decode(contents); }
  catch { throw new FootballLifeError('sider.ini is not valid UTF-8; its encoding was left unchanged.', 'INVALID_SIDER_INI'); }
}

function storedPlanShape(request) {
  validateNativeRoster(request.plan);
  for (const side of ['home', 'away']) {
    const count = request.receipt[`${side}RosterCount`];
    check(Number.isInteger(count) && count >= 23 && count <= 64, 'Invalid saved squad count.', 'INVALID_BRIDGE_STATE');
  }
}

function stripOwnBlock(contents) {
  let endMarker;
  const seen = new Set();
  const lines = [];
  for (const line of contents.split(/\r?\n/)) {
    const marker = line.trim();
    if (marker === BEGIN || marker === PREVIOUS_BEGIN) {
      check(!endMarker && !seen.has(marker), 'Duplicate Sider bridge block.', 'INVALID_SIDER_INI');
      endMarker = marker === BEGIN ? END : PREVIOUS_END;
      seen.add(marker);
    } else if (marker === END || marker === PREVIOUS_END) {
      check(marker === endMarker, 'Invalid Sider bridge block.', 'INVALID_SIDER_INI');
      endMarker = undefined;
    } else if (!endMarker) lines.push(line);
    else if (endMarker === PREVIOUS_END) {
      // Old releases owned only these five settings. Never discard a user
      // addition inside that block while switching to the new module.
      if (!/^\s*(?:(?:lua\.enabled|luajit\.ext\.enabled|match-stats\.enabled|livecpk\.enabled)\s*=\s*1|lua\.module\s*=\s*"nss-career\.lua")\s*$/i.test(line)) lines.push(line);
    }
  }
  check(!endMarker, 'Incomplete Sider bridge block.', 'INVALID_SIDER_INI');
  return lines;
}

function updateIni(contents, { previous = false, disablePrevious = false } = {}) {
  const bom = contents.startsWith('\ufeff') ? '\ufeff' : '';
  const newline = contents.includes('\r\n') ? '\r\n' : '\n';
  const lines = stripOwnBlock(contents.replace(/^\ufeff/, ''));
  let inSider = false;
  let insertion = -1;
  const updated = lines.map((line, index) => {
    const section = /^\s*\[([^\]]+)\]\s*(?:[;#].*)?$/.exec(line);
    if (section) {
      inSider = section[1].toLowerCase() === 'sider';
      if (inSider) { check(insertion < 0, 'Duplicate Sider section.', 'INVALID_SIDER_INI'); insertion = index + 1; }
    }
    if (inSider && (/^\s*(?:lua\.enabled|luajit\.ext\.enabled|match-stats\.enabled|livecpk\.enabled)\s*=/i.test(line)
      || /^\s*lua\.module\s*=\s*"wonderkid-career\.lua"\s*(?:[;#].*)?$/i.test(line)
      || ((disablePrevious || previous) && /^\s*lua\.module\s*=\s*"nss-career\.lua"\s*(?:[;#].*)?$/i.test(line)))) {
      return `; Wonderkid Career previous setting: ${line}`;
    }
    return line;
  });
  check(insertion >= 0, 'The [sider] section was not found in sider.ini.', 'INVALID_SIDER_INI');
  const block = [previous ? PREVIOUS_BEGIN : BEGIN, 'lua.enabled = 1', 'luajit.ext.enabled = 1', 'match-stats.enabled = 1', 'livecpk.enabled = 1',
    previous ? 'lua.module = "nss-career.lua"' : 'lua.module = "wonderkid-career.lua"', previous ? PREVIOUS_END : END];
  updated.splice(insertion, 0, ...block);
  return bom + updated.join(newline);
}

async function activeRoots(contents, siderDir) {
  let inSider = false;
  const currentRoot = path.join(siderDir, 'livecpk', 'wonderkid-career');
  const previousRoot = path.join(siderDir, 'livecpk', PREVIOUS_NAMESPACE);
  const previousOwned = await previousNamespaceOwned(previousRoot);
  return stripOwnBlock(contents.replace(/^\ufeff/, '')).flatMap(line => {
    const section = /^\s*\[([^\]]+)\]\s*(?:[;#].*)?$/.exec(line);
    if (section) inSider = section[1].toLowerCase() === 'sider';
    if (!inSider) return [];
    const match = /^\s*cpk\.root\s*=\s*"([^"]+)"\s*(?:[;#].*)?$/i.exec(line);
    if (!match) return [];
    const root = path.resolve(siderDir, match[1].replace(/[\\/]/g, path.sep));
    return inside(currentRoot, root) || (previousOwned && inside(previousRoot, root)) ? [] : [root];
  });
}

async function defaultGameRunning() {
  if (process.platform !== 'win32') return false;
  let result;
  try { result = await execFile('tasklist.exe', ['/FO', 'CSV', '/NH'], { windowsHide: true, timeout: 10000 }); }
  catch { throw new FootballLifeError('Running game processes could not be checked.', 'PROCESS_CHECK_FAILED'); }
  return result.stdout.split(/\r?\n/).some(line => /^"(?:FL[_ ]?202[67][^"\\/]*|PES2021)\.exe",/i.test(line));
}

async function defaultLaunchGame(launcher, gameDir, resolvePython) {
  check(process.platform === 'win32', 'The Football Life launcher requires Windows.', 'UNSUPPORTED_PLATFORM');
  if (path.basename(launcher).toLowerCase() === gameProfile('fl27').launcher.toLowerCase()) {
    const python = await resolvePython();
    const observer = fileURLToPath(new URL('./fl27-window-exit.py', import.meta.url));
    // The helper returns the official launcher's PID immediately and retains
    // the handles it needs to observe this one game after Connector closes.
    return new Promise((resolve, reject) => {
      const child = spawn(python, ['-I', '-B', observer, gameDir], {
        windowsHide: true, stdio: ['ignore', 'pipe', 'inherit'],
      });
      const output = createInterface({ input: child.stdout });
      const failed = () => {
        clearTimeout(timeout);
        reject(new FootballLifeError('The Football Life launcher could not open. Check Windows alerts and the game folder.', 'GAME_LAUNCH_FAILED'));
      };
      const timeout = setTimeout(() => { child.kill(); failed(); }, 60000);
      child.once('error', failed);
      child.once('exit', failed);
      output.once('line', line => {
        const pid = Number(line);
        if (!/^\d+$/.test(line) || !Number.isSafeInteger(pid) || pid < 1 || pid > 0xffffffff) {
          child.kill(); failed(); return;
        }
        clearTimeout(timeout);
        child.removeListener('exit', failed);
        output.close(); child.stdout.destroy(); child.unref();
        resolve(pid);
      });
    });
  }
  const script = '$ErrorActionPreference = "Stop"; '
    // The official launcher otherwise restarts itself elevated, changing the game process's parent PID.
    + '$launcher = Start-Process -FilePath $env:WONDERKID_CAREER_FL26_LAUNCHER -WorkingDirectory $env:WONDERKID_CAREER_FL26_GAME_DIR -Verb RunAs -WindowStyle Normal -PassThru; '
    + '[Console]::WriteLine($launcher.Id)';
  try {
    const { stdout } = await execFile('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', script], {
      windowsHide: true, timeout: 60000, env: { ...process.env,
        WONDERKID_CAREER_FL26_LAUNCHER: launcher, WONDERKID_CAREER_FL26_GAME_DIR: gameDir },
    });
    return Number(stdout.trim());
  } catch {
    throw new FootballLifeError('The Football Life launcher could not open. Check Windows alerts and the game folder.', 'GAME_LAUNCH_FAILED');
  }
}

async function defaultDocuments() {
  if (process.platform !== 'win32') return path.join(os.homedir(), 'Documents');
  const { stdout } = await execFile('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command',
    "[Environment]::GetFolderPath('MyDocuments')"], { windowsHide: true, timeout: 10000 });
  const folder = stdout.trim();
  check(folder && path.isAbsolute(folder), 'The Windows Documents folder could not be resolved.', 'DOCUMENTS_PATH_UNAVAILABLE');
  return folder;
}

function summary(request, stale = false) {
  const player = request.plan[request.plan.controlledPlayer.side].players[request.plan.controlledPlayer.index];
  return { requestId: request.requestId, fixtureId: request.plan.binding.fixtureId,
    gameProfileId: requestGameProfile(request).id, nativeBuild: requestGameProfile(request).nativeBuild,
    homeName: request.plan.home.name, awayName: request.plan.away.name,
    homeTeamId: request.receipt.homeTeamId, awayTeamId: request.receipt.awayTeamId,
    controlledPlayerName: player.name, controlledPlayerId: request.receipt.controlledPlayerId,
    isStarter: request.plan.controlledPlayer.index < 11, isCaptain: request.plan.controlledPlayer.isCaptain === true,
    stadium: request.receipt.stadium ?? null, performance: request.receipt.performance ?? null,
    commentary: request.receipt.commentary ?? null,
    homeRosterCount: request.receipt.homeRosterCount, awayRosterCount: request.receipt.awayRosterCount,
    homeExtraPlayerCount: request.receipt.homeExtraPlayerCount, awayExtraPlayerCount: request.receipt.awayExtraPlayerCount,
    formationApplied: false, kitsApplied: Boolean(request.visualAssetHashes), stale, createdAt: request.createdAt,
    outputPath: request.outputPath, editBackupPath: request.editBackupPath, editMovedPath: request.editMovedPath };
}

export class NativeFootballLifeBridge {
  readMatchPlan(context) { return validateDeliveredMatchPlan(context, context?.matchPlan); }
  validateMatchPlan(context, plan) { return validateDeliveredMatchPlan(context, plan); }

  constructor({ stateDir, projectRoot = PROJECT_ROOT, pythonPath, themeRoot, extractor, kitBuilder, appearanceBuilder, commentaryLoader,
    isGameRunning = defaultGameRunning, launchGame = defaultLaunchGame, documentsDir, highlightJobs = null, requiredMatchProfileId = null,
    materializeNativeSource = hydrateFl27NativeSource } = {}) {
    check(typeof stateDir === 'string' && stateDir.length > 0, 'A bridge data directory is required.', 'INVALID_BRIDGE_STATE');
    this.stateDir = path.resolve(stateDir);
    this.requiredMatchProfileId = requiredMatchProfileId;
    this.projectRoot = path.resolve(projectRoot);
    this.pythonPath = pythonPath;
    this.themeRoot = themeRoot;
    check(extractor === undefined || typeof extractor === 'function', 'The table extractor must be a function.', 'INVALID_BRIDGE_STATE');
    check(kitBuilder === undefined || typeof kitBuilder === 'function', 'The kit builder must be a function.', 'INVALID_BRIDGE_STATE');
    check(appearanceBuilder === undefined || typeof appearanceBuilder === 'function', 'The appearance builder must be a function.', 'INVALID_BRIDGE_STATE');
    check(commentaryLoader === undefined || typeof commentaryLoader === 'function', 'The commentary name loader must be a function.', 'INVALID_BRIDGE_STATE');
    check(typeof isGameRunning === 'function', 'The game process checker must be a function.', 'INVALID_BRIDGE_STATE');
    check(typeof launchGame === 'function', 'The game launcher must be a function.', 'INVALID_BRIDGE_STATE');
    check(typeof materializeNativeSource === 'function', 'The native source reader must be a function.', 'INVALID_BRIDGE_STATE');
    this.materializeNativeSource = materializeNativeSource;
    this.extractor = extractor;
    this.kitBuilder = kitBuilder ?? (async (gameDir, teams, options) =>
      buildKitAssets(gameDir, teams, { ...options, pythonPath: await this.resolvePython(), projectRoot: this.projectRoot }));
    this.appearanceBuilder = appearanceBuilder ?? (async (gameDir, playerId, appearance, options) =>
      buildAppearanceAssets(gameDir, playerId, appearance, { ...options, pythonPath: await this.resolvePython(), projectRoot: this.projectRoot }));
    this.commentaryLoader = commentaryLoader ?? (async (gameDir, roots) => loadCommentaryCatalog(gameDir,
      { roots, pythonPath: await this.resolvePython(), projectRoot: this.projectRoot }));
    this.launchPendingUntil = 0;
    this.isGameRunning = async gameDir => performance.now() < this.launchPendingUntil || await isGameRunning(gameDir);
    this.launchGame = launchGame;
    this.documentsDir = documentsDir;
    this.highlightJobs = highlightJobs;
    this.queue = Promise.resolve();
    this.warmRuntime = null;
    this.inspectWarmSession = null;
    this.readExecutableIdentity = createExecutableIdentityReader();
  }

  async exclusive(operation) {
    const result = this.queue.then(operation);
    this.queue = result.catch(() => {});
    return result;
  }

  async savedGameFolder() {
    const config = await readJson(path.join(this.stateDir, 'football-life-config.json'));
    if (!config) return null;
    check(config.schemaVersion === 1 && typeof config.gameDir === 'string' && path.isAbsolute(config.gameDir),
      'Invalid Football Life folder setting.', 'INVALID_BRIDGE_STATE');
    return config;
  }

  async executableIdentity(gameDir) {
    try { return await this.readExecutableIdentity(path.join(gameDir, 'FL_2027.exe')); }
    catch (error) { if (error.code === 'ENOENT' || error.code === 'ENOTDIR') return null; throw error; }
  }

  // Compatibility for older callers that use the original identity API.
  async warmExecutableIdentity(gameDir) { return this.executableIdentity(gameDir); }

  async fl27Build(gameDir) {
    // The release marker may be missing in a base install. If present, it must
    // agree with the executable. The native protocol version is independent.
    const marker = (await optionalRead(path.join(gameDir, 'version.ini'), 128))?.toString('utf8').trim();
    const gameRelease = marker && /^\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(marker) ? marker : undefined;
    const identity = await this.executableIdentity(gameDir);
    const gameExecutableSha256 = identity?.sha256;
    const release = fl27ReleaseForExecutable(gameExecutableSha256);
    const matchSupported = Boolean(release && (marker === undefined || marker === release));
    const unsupportedGameRelease = matchSupported ? undefined :
      `This Football Life installation${gameRelease ? ' (' + gameRelease + ')' : ''} does not match a supported game build. Supported FL27 releases: ${FL27_MATCH_RELEASES.join(', ')}.`;
    return { gameRelease, gameExecutableSha256, unsupportedGameRelease, warmSessionSupported: false };
  }

  async config(requiredProfileId = null) {
    const config = await this.savedGameFolder();
    if (!config) return null;
    const detected = await detectAllowedGameProfile(config.gameDir, requiredProfileId);
    if (requiredProfileId && (!detected || (config.gameProfileId ?? detected.id) !== requiredProfileId)) return null;
    const profile = gameProfile(config.gameProfileId ?? detected?.id ?? 'fl26');
    check(!detected || detected.id === profile.id, 'The installed game version has changed. Select the game folder again.', 'INVALID_GAME_DIRECTORY');
    const build = profile.id === 'fl27' ? await this.fl27Build(config.gameDir) : { warmSessionSupported: false };
    // Do not reactivate a retired session setting from a previous installation.
    return { ...config, gameProfileId: profile.id, ...build, warmSessionEnabled: false };
  }

  async getStadiumCatalog(gameDir) {
    if (this.stadiumRead?.gameDir === gameDir) return this.stadiumRead.pending;
    const pending = readStadiumCatalog(gameDir, async () => {
      const script = path.join(this.projectRoot, 'tools', 'extract-football-life-appearance.py');
      try {
        const { stdout } = await execFile(await this.resolvePython(), ['-I', '-B', script, '--game', gameDir, '--stadiums'],
          { windowsHide: true, timeout: 30_000, maxBuffer: 512 * 1024 });
        return JSON.parse(stdout);
      } catch (error) {
        // The stadium is optional. A missing or unsupported local table leaves
        // the match using its stock venue.
        if (error.code === 1 || error.code === 'PYTHON_NOT_FOUND') return [];
        throw error;
      }
    });
    this.stadiumRead = { gameDir, pending };
    try { return await pending; }
    finally { if (this.stadiumRead?.pending === pending) this.stadiumRead = null; }
  }

  async gameChecks(gameDir, requiredProfileId = null, build = null) {
    const profile = await detectAllowedGameProfile(gameDir, requiredProfileId);
    if (requiredProfileId && !profile) {
      const required = gameProfile(requiredProfileId);
      throw new FootballLifeError(`Connector requires SP ${required.label}. Select its folder containing ${required.executable}.`, 'INVALID_GAME_DIRECTORY');
    }
    const files = [[profile?.executable ?? 'FL_2026.exe or FL_2027.exe', path.join(gameDir, profile?.executable ?? 'FL_2026.exe')],
      ['Sider sider.ini', path.join(gameDir, 'SiderAddons', 'sider.ini')],
      ['Sider sider.dll', path.join(gameDir, 'SiderAddons', 'sider.dll')]];
    const checks = [];
    for (const [label, filename] of files) {
      const stat = await statOrNull(filename);
      checks.push({ label, ok: Boolean(stat?.isFile() && !stat.isSymbolicLink()) });
    }
    if (requiredProfileId === 'fl27') {
      const { unsupportedGameRelease } = build ?? await this.fl27Build(gameDir);
      checks.push(unsupportedGameRelease ? { label: unsupportedGameRelease, ok: false, code: 'UNSUPPORTED_GAME_RELEASE' }
        : { label: 'Supported Football Life release', ok: true });
    }
    const download = path.join(gameDir, 'download');
    const stat = await statOrNull(download);
    const cpks = stat?.isDirectory() && !stat.isSymbolicLink() ? (await fs.readdir(download))
      .filter(name => profile && new RegExp(`^data_s${profile.season}\\d*[a-z]*\\.cpk$`, 'i').test(name)) : [];
    let archiveCount = 0;
    for (const name of cpks) {
      const archive = await statOrNull(path.join(download, name));
      if (archive?.isFile() && !archive.isSymbolicLink()) archiveCount++;
    }
    checks.push({ label: `${profile?.label ?? 'Football Life'} database CPK archives`, ok: archiveCount > 0 });
    const sider = path.join(gameDir, 'SiderAddons');
    const siderStat = await statOrNull(sider);
    checks.push({ label: 'Sider folder belongs to this installation', ok: Boolean(siderStat?.isDirectory()
      && !siderStat.isSymbolicLink() && inside(gameDir, await fs.realpath(sider))) });
    return checks;
  }

  async editPath() {
    const documents = this.documentsDir ?? await defaultDocuments();
    const profile = gameProfile((await this.config())?.gameProfileId ?? 'fl26');
    return path.join(documents, 'KONAMI', 'eFootball PES 2021 SEASON UPDATE', profile.saveId, 'save', 'EDIT00000000');
  }

  async vacantEditPrefix() {
    const saveDir = path.dirname(await this.editPath());
    let names;
    try { names = await fs.readdir(saveDir); }
    catch (error) {
      if (error.code !== 'ENOENT') throw error;
      names = [];
    }
    const occupied = new Set();
    for (const filename of names) {
      const name = filename.toUpperCase();
      if (name.startsWith('Z')) occupied.add(name.slice(0, 4));
      if (name.startsWith('BZ')) occupied.add(name.slice(1, 5));
    }
    const count = 26 ** 3;
    const start = randomBytes(2).readUInt16LE() % count;
    for (let offset = 0; offset < count; offset++) {
      const index = (start + offset) % count;
      const prefix = `Z${String.fromCharCode(65 + Math.floor(index / (26 ** 2)),
        65 + Math.floor(index / 26) % 26, 65 + index % 26)}`;
      if (!occupied.has(prefix)) return prefix;
    }
    throw new FootballLifeError('No unused EDIT name was found for the career session.', 'EDIT_ISOLATION_UNAVAILABLE');
  }

  async active(config) {
    const request = await readJson(path.join(this.stateDir, 'active-request.json'));
    if (!request || request.gameDir !== config?.gameDir) return null;
    check(REQUEST_ID.test(request.requestId), 'Invalid saved match request ID.', 'INVALID_BRIDGE_STATE');
    check(typeof request.outputPath === 'string', 'The saved match folder is missing.', 'UNSAFE_BRIDGE_PATH');
    if (requestNamespace(config, request) === PREVIOUS_NAMESPACE) {
      check(await previousNamespaceOwned(path.dirname(request.outputPath)), 'The previous match folder is not owned by the Connector.', 'BRIDGE_PATH_COLLISION');
    }
    buildRequestIni(request);
    check(requestGameProfile(request).id === gameProfile(config.gameProfileId ?? 'fl26').id,
      'This match preparation belongs to another Football Life version. Prepare the match again.', 'INVALID_BRIDGE_STATE');
    storedPlanShape(request);
    return request;
  }

  async verifyPreparedLaunch(config, request) {
    check(WARM_SESSION_RELEASE_ENABLED || !(request?.warmSession || ['warm-staged', 'warm-active'].includes(request?.mode)),
      'Prepare this fixture again before opening Football Life.', 'WARM_PREPARED_MODE_CHANGED', 409);
    if (this.requiredMatchProfileId === 'fl27') check(!config.unsupportedGameRelease, config.unsupportedGameRelease, 'UNSUPPORTED_GAME_RELEASE');
    const profile = gameProfile(config.gameProfileId ?? 'fl26');
    check(requestGameProfile(request).id === profile.id, 'The game version for this match preparation has changed.', 'INVALID_BRIDGE_STATE');
    if (profile.id === 'fl27' && (request.gameRelease || config.gameRelease)) {
      // Requests written before release tracking were prepared for the base game.
      check((request.gameRelease ?? '27.1.0') === config.gameRelease,
        'Football Life was updated after this match was prepared. Prepare the match again.',
        'PREPARED_GAME_RELEASE_CHANGED', 409);
    }
    const gameDir = await fs.realpath(config.gameDir).catch(() => null);
    check(gameDir && path.relative(config.gameDir, gameDir) === '',
      'The Football Life installation path has changed. Select the game folder again.', 'INVALID_GAME_DIRECTORY');
    const launcher = path.join(gameDir, profile.launcher);
    const sider = path.join(gameDir, 'SiderAddons');
    const iniPath = path.join(sider, 'sider.ini');
    const namespace = requestNamespace(config, request);
    const previous = namespace === PREVIOUS_NAMESPACE;
    const luaPath = path.join(sider, 'modules', namespace + '.lua');
    const requestPath = path.join(sider, 'content', namespace, 'request.ini');
    if (previous) {
      check(await previousNamespaceOwned(path.dirname(requestPath)), 'The previous match content folder is not owned by the Connector.', 'BRIDGE_PATH_COLLISION');
    }
    const directFile = async filename => {
      const stat = await statOrNull(filename);
      if (!stat?.isFile() || stat.isSymbolicLink()) return false;
      const real = await fs.realpath(filename).catch(() => null);
      return real !== null && path.relative(filename, real) === '';
    };
    check(await directFile(launcher), `${profile.launcher} was not found in the configured game folder.`, 'GAME_LAUNCHER_MISSING');
    const required = [path.join(gameDir, profile.executable), path.join(sider, 'sider.dll'),
      luaPath, iniPath, requestPath,
      ...Object.values(TABLES).map(filename => path.join(request.outputPath, 'common', 'etc', 'pesdb', filename))];
    check((await Promise.all(required.map(directFile))).every(Boolean),
      'The prepared match files are missing or have moved. Prepare the match again.', 'PREPARED_MATCH_FILES_CHANGED', 409);
    const ini = iniText(await boundedRead(iniPath));
    const module = await boundedRead(luaPath, MAX_NATIVE_MODULE_BYTES);
    const lua = module.toString('utf8');
    const preparedWarm = await this.hasInitialWarmBundle(request.requestId);
    check(preparedWarm === (config.warmSessionEnabled === true),
      'The session preference has changed. Prepare the match again.', 'WARM_PREPARED_MODE_CHANGED', 409);
    if (preparedWarm) {
      check(!previous, 'Prepare this fixture again before opening a new game session with the updated Connector.', 'PREPARED_MATCH_FILES_CHANGED', 409);
      check(profile.id === 'fl27' && typeof this.warmRuntime?.verifyPreparedBundle === 'function',
        'The verified session component is not ready.', 'WARM_ADAPTER_UNAVAILABLE', 409);
      await this.warmRuntime.verifyPreparedBundle({config,request,module});
    }
    const { controlledPlayer: player } = request.plan;
    const celebration = request.plan[player.side].players[player.index].motion?.celebration2;
    const signatures = [LUA_SESSION_SIGNATURE];
    if (!request.plan.performance && !request.receipt.stadium) {
      signatures.push(MOTION_LUA_SESSION_SIGNATURE);
      if (!player.customization && celebration === undefined) {
        signatures.push(PORTRAIT_LUA_SESSION_SIGNATURE);
        if (!player.appearancePresetId) signatures.push(LEGACY_LUA_SESSION_SIGNATURE);
      }
    }
    const installedSignature = text => previous ? text.replace('Wonderkid Career', 'NSS Career') : text;
    check(updateIni(ini, { previous }) === ini && (preparedWarm || signatures.some(signature => lua.startsWith(`${installedSignature(LUA_SIGNATURE)}\n${installedSignature(signature)}\n`)))
      && (await boundedRead(requestPath, 4096)).equals(Buffer.from(buildRequestIni(request))),
    'Sider is no longer configured for this match. Prepare the match again.', 'PREPARED_MATCH_FILES_CHANGED', 409);
    check(preparedWarm || !this.highlightJobs || lua.includes(installedSignature(HIGHLIGHT_LUA_SIGNATURE)),
      'Prepare the match again to enable automatic goal videos.', 'PREPARED_MATCH_FILES_CHANGED', 409);
    const visualFilesValid = await Promise.all(matchVisualPaths(request).map(async relative => {
      const filename = path.join(request.outputPath, relative);
      const expected = request.visualAssetHashes?.[relative];
      return typeof expected === 'string' && await directFile(filename)
        && digest(await boundedRead(filename, MAX_VISUAL_BYTES)) === expected;
    }));
    check(visualFilesValid.every(Boolean), 'The prepared match visuals are missing or have changed. Prepare the match again.',
      'PREPARED_MATCH_FILES_CHANGED', 409);
    if (request.resultMenu?.status === 'prepared') {
      const filename = path.join(request.outputPath, ...RESULT_MENU_MEMBER.split('/'));
      check(await directFile(filename) && digest(await boundedRead(filename, 8192)) === request.resultMenu.sha256,
        'The prepared result menu has changed. Prepare the match again.', 'PREPARED_MATCH_FILES_CHANGED', 409);
    }
    if (request.halftimeMenu?.status === 'prepared') {
      const filename = path.join(request.outputPath, ...HALFTIME_MENU_MEMBER.split('/'));
      check(await directFile(filename) && digest(await boundedRead(filename, 8192)) === request.halftimeMenu.sha256,
        'The prepared halftime menu has changed. Prepare the match again.', 'PREPARED_MATCH_FILES_CHANGED', 409);
    }
    return launcher;
  }

  async hasInitialWarmBundle(requestId) {
    return (await statOrNull(path.join(this.stateDir, 'warm-bundles', requestId + '.json'))) !== null;
  }

  async coldResultMenuRequest(requestId) {
    const config = await this.config();
    if (config?.gameProfileId !== 'fl27' || config.warmSessionEnabled) return null;
    const request = await this.active(config);
    if (!request || request.requestId !== requestId || request.resultMenu?.status !== 'prepared') return null;
    // Legacy captures may still need recovery. A result from a former
    // multi-fixture session must never arm a single-match exit signal.
    if (request.warmSession || ['warm-staged', 'warm-active'].includes(request.mode)
        || await this.hasInitialWarmBundle(requestId)) return null;
    return request;
  }

  async allowResultExitAfterCommit(requestId) {
    const request = await this.coldResultMenuRequest(requestId);
    if (!request) return;
    const ready = resultSignal(request, 'exit-ready');
    const contents = Buffer.from(`request_id=${requestId}\nready=1\n`, 'ascii');
    const previous = await optionalRead(ready, 128);
    if (previous?.equals(contents)) return;
    check(previous === null, 'The match exit acknowledgment changed.', 'INVALID_BRIDGE_STATE');
    await atomicWrite(request.gameDir, ready, contents);
  }

  async resultVideoFinalizationMode(requestId) {
    const request = await this.coldResultMenuRequest(requestId);
    if (!request) return false;
    const started = await optionalRead(resultSignal(request, 'replays-started'), 128);
    if (started?.toString('ascii') === `request_id=${requestId}\nreplays_started=1\n`) return 'replays';
    const exit = await optionalRead(resultSignal(request, 'exit-requested'), 128);
    if (exit?.toString('ascii') === `request_id=${requestId}\nexit_requested=1\n`) return 'direct';
    return null;
  }

  async launch(requestId, loadCurrentCareer) {
    return this.exclusive(async () => {
      const config = await this.config(this.requiredMatchProfileId);
      check(config, 'Select the Football Life installation folder first.', 'GAME_NOT_CONFIGURED');
      const request = await this.active(config);
      check(request && request.requestId === requestId, 'Select the current match preparation.', 'STALE_BRIDGE_REQUEST', 409);
      check(!await this.isGameRunning(config.gameDir), 'Football Life is already open or starting.', 'GAME_RUNNING', 409);
      const launcher = await this.verifyPreparedLaunch(config, request);
      if (request.wonderkidUi?.gameExecutableSha256) {
        const executable = path.join(config.gameDir, gameProfile(config.gameProfileId).executable);
        const hash = createHash('sha256');
        for await (const chunk of createReadStream(executable)) hash.update(chunk);
        check(hash.digest('hex') === request.wonderkidUi.gameExecutableSha256,
          'The game executable has changed. Prepare the match again.', 'PREPARED_GAME_RELEASE_CHANGED', 409);
      }
      this.validateMatchPlan(await loadCurrentCareer(), request.plan);
      check(!await this.isGameRunning(config.gameDir), 'Football Life is already open or starting.', 'GAME_RUNNING', 409);
      const armPath = path.join(config.gameDir, 'SiderAddons', 'content', requestNamespace(config, request), `menu-${request.requestId}.ini`);
      const previous = await optionalRead(armPath, 256);
      if (previous) {
        const contents = previous.toString('latin1');
        const match = MENU_ARM_FORMAT.exec(contents);
        check(match?.[0] === contents && match[1] === request.requestId
          && Number(match[3]) - Number(match[2]) === MENU_ARM_SECONDS && Number(match[4]) <= 0xffffffff,
          'The match menu launch marker is unrecognised. Prepare the match again.', 'MENU_ARM_COLLISION', 409);
      }
      // Check the actual Documents directory before Sider enters the game's startup thread.
      const editPrefix = await this.vacantEditPrefix();
      check(!await this.isGameRunning(config.gameDir), 'Football Life is already open or starting.', 'GAME_RUNNING', 409);
      let highlightsPrepared = false;
      if (this.highlightJobs) {
        try {
          const highlights = await this.highlightJobs.prepare(request, { gameDir: config.gameDir,
            siderDir: path.join(config.gameDir, 'SiderAddons'),
            liveMatch: config.gameProfileId === 'fl27' });
          highlightsPrepared = highlights?.disabled !== true;
        } catch (error) {
          await this.highlightJobs.fail(request.requestId, error).catch(() => {});
        }
      }
      const warmIntent = config.warmSessionEnabled ? await this.warmRuntime.beforeLaunch({request,config,editPrefix}) : null;
      let launcherPid, warmIssuedAt;
      try {
        if (warmIntent) {
          const launched = await this.warmRuntime.launchOfficial({intent:warmIntent,launcherPath:launcher,gameDir:config.gameDir});
          check(Number.isSafeInteger(launched?.launcherPid) && launched.launcherPid>0 && Number.isSafeInteger(launched.issuedAt) && launched.issuedAt>0, 'Official launch attestation missing.', 'WARM_OFFICIAL_LAUNCH_ATTESTATION');
          launcherPid=launched.launcherPid;warmIssuedAt=launched.issuedAt;
        } else launcherPid = await this.launchGame(launcher, config.gameDir, () => this.resolvePython());
        check(Number.isInteger(launcherPid) && launcherPid > 0 && launcherPid <= 0xffffffff,
          'The Football Life launcher process ID could not be verified.', 'GAME_LAUNCH_FAILED');
      } catch (error) {
        await this.highlightJobs?.cancel(request.requestId, 'The game could not be started.').catch(() => {});
        throw error;
      }
      // The launcher can briefly hand off between processes before the game appears.
      this.launchPendingUntil = performance.now() + 10000;
      const issuedAt = warmIntent ? warmIssuedAt : Math.floor(Date.now() / 1000);
      const arm = Buffer.from(`schema_version=1\nrequest_id=${request.requestId}\nissued_at=${issuedAt}\nexpires_at=${issuedAt + MENU_ARM_SECONDS}\nlauncher_pid=${launcherPid}\nedit_prefix=${editPrefix}\n`, 'ascii');
      try {
        if(warmIntent) await this.warmRuntime.afterLaunch({intent:warmIntent,launcherPid,issuedAt});
        await atomicWrite(config.gameDir, armPath, arm);
      }
      catch (error) {
        await this.highlightJobs?.cancel(request.requestId, 'The match launch marker could not be written.').catch(() => {});
        throw error;
      }
      if (highlightsPrepared) {
        try {
          await this.highlightJobs.start(request.requestId, { launcherPid,
            issuedAt: new Date(issuedAt * 1000).toISOString(),
            expiresAt: new Date((issuedAt + MENU_ARM_SECONDS) * 1000).toISOString() });
        } catch (error) {
          await this.highlightJobs.fail(request.requestId, error).catch(() => {});
        }
      }
      return { status: 'launched' };
    });
  }

  async runWithoutLiveMatch(fixtureId, loadCurrentCareer, commit) {
    // Reserve the same queue as launch and native result consumption until the save commits.
    return this.exclusive(async () => {
      const career = await loadCurrentCareer();
      const config = await this.config();
      if (config) {
        const binding = (await this.active(config))?.plan.binding;
        // Preparation may predate a training/rest action on the same match.
        if (binding?.careerId === career.id && binding.saveEpoch === career.saveEpoch && binding.fixtureId === fixtureId) {
          check(!await this.isGameRunning(config.gameDir),
            'This match is open or starting in Football Life. Close Football Life before playing a quick match.', 'GAME_RUNNING', 409);
        }
      }
      return commit();
    });
  }

  async hasCaptureArtifacts(requestId) {
    check(REQUEST_ID.test(requestId ?? ''), 'Invalid saved match request ID.', 'INVALID_BRIDGE_STATE');
    const config = await this.savedGameFolder();
    check(config, 'The previous game folder is unavailable. Connector cannot check for a saved result.', 'NATIVE_CAPTURE_STATUS_UNKNOWN');
    const sider = path.join(config.gameDir, 'SiderAddons');
    check((await statOrNull(sider))?.isDirectory(), 'The previous game folder is unavailable. Connector cannot check for a saved result.', 'NATIVE_CAPTURE_STATUS_UNKNOWN');
    const match = new RegExp(`^capture-${requestId}-\\d+-\\d+\\.(ready|json)$`);
    for (const namespace of ['wonderkid-career', PREVIOUS_NAMESPACE]) {
      const directory = path.join(sider, 'content', namespace);
      const info = await statOrNull(directory);
      if (!info) continue;
      check(info.isDirectory() && !info.isSymbolicLink() && path.relative(directory, await fs.realpath(directory)) === '',
        'The saved result folder could not be verified.', 'NATIVE_CAPTURE_STATUS_UNKNOWN');
      if ((await fs.readdir(directory)).some(name => match.test(name))) return true;
    }
    return false;
  }

  async captures(config, request) {
    if (!request) return [];
    const namespace = requestNamespace(config, request);
    const directory = path.join(config.gameDir, 'SiderAddons', 'content', namespace);
    const stat = await statOrNull(directory);
    if (!stat?.isDirectory() || stat.isSymbolicLink()
      || path.relative(directory, await fs.realpath(directory)) !== '') return [];
    if (namespace === PREVIOUS_NAMESPACE && !await previousNamespaceOwned(directory)) return [];
    const expression = new RegExp(`^capture-${request.requestId}-\\d+-\\d+\\.ready$`);
    const names = (await fs.readdir(directory)).filter(name => expression.test(name));
    check(names.length <= 2000, 'Too many result records.', 'TOO_MANY_CAPTURES');
    const result = [];
    for (const name of names) {
      try {
        const captureId = name.slice(0, -6);
        const pair = await this.capturePair(config, request, captureId);
        const stat = await fs.stat(path.join(directory, name));
        result.push({ ...pair, modified: stat.mtimeMs });
      } catch { /* Incomplete/malformed captures are never offered as results. */ }
    }
    return result.sort((left, right) => right.modified - left.modified || right.capture.captureId.localeCompare(left.capture.captureId));
  }

  async captureFile(config, request, captureId) {
    const namespace = requestNamespace(config, request);
    check(typeof captureId === 'string' && captureId.length <= 140
      && new RegExp(`^capture-${request.requestId}-\\d+-\\d+$`).test(captureId),
    'Invalid result capture ID.', 'INVALID_BRIDGE_CAPTURE');
    const directory = path.join(config.gameDir, 'SiderAddons', 'content', namespace);
    check(path.relative(directory, await fs.realpath(directory)) === '', 'The result folder has moved.', 'UNSAFE_BRIDGE_PATH');
    if (namespace === PREVIOUS_NAMESPACE) {
      check(await previousNamespaceOwned(directory), 'The previous result folder is not owned by the Connector.', 'BRIDGE_PATH_COLLISION');
    }
    const filename = path.join(directory, captureId + '.json');
    const stat = await statOrNull(filename);
    check(!stat?.isSymbolicLink(), 'The result file is a link.', 'UNSAFE_BRIDGE_PATH');
    check(!stat || (stat.isFile() && stat.size <= 2 * 1024 * 1024), 'The result file is not a bounded capture.', 'INVALID_BRIDGE_FILE');
    return filename;
  }

  async capturePair(config, request, captureId) {
    const filename = await this.captureFile(config, request, captureId);
    // Includes 46 bounded sparse position maps and the controlled-player copy.
    const capture = await readJson(filename, 2 * 1024 * 1024);
    const ready = await readJson(path.join(path.dirname(filename), `${captureId}.ready`), 1024);
    validateCapture(request, capture, ready);
    check(capture.captureId === captureId, 'The result ID does not match the filename.', 'INVALID_BRIDGE_CAPTURE');
    for (const [key, maximum] of [['period', 5], ['clockMinutes', 999], ['clockSeconds', 59]]) {
      const value = capture[key];
      check(value === null || (Number.isInteger(value) && value >= 0 && value <= maximum),
        'Invalid match clock in the result record.', 'INVALID_BRIDGE_CAPTURE');
    }
    return { capture, ready };
  }

  async consumeNativeResult(career, commit, savedRequest = null) {
    if (career?.phase !== 'preparation') return null;
    return this.exclusive(async () => {
      const config = await this.config();
      if (!config) return null;
      const request = savedRequest ?? await this.active(config);
      if (!request || request.gameDir !== config.gameDir || request.plan.binding.saveEpoch !== career.saveEpoch
        || request.plan.binding.revision !== career.revision) return null;
      try { this.validateMatchPlan(career, request.plan); }
      catch { return null; }

      const captures = (await this.captures(config, request)).filter(pair => pair.capture.source === 'sider-native');
      if (captures.length === 0) return null;
      const [{ capture, ready }] = captures;
      const resultFields = ['homeScore', 'awayScore', 'goals', 'assists', 'rating', 'played'];
      const details = item => JSON.stringify(Object.entries(item.playerStats ?? {}).sort(([a], [b]) => a.localeCompare(b)));
      const expectedDetails = details(capture);
      const heatmap = canonicalHeatmapValues;
      const individualRecords = item => JSON.stringify(item.individualRecords?.map(entry => [
        entry.side, entry.playerId, entry.played, entry.goals, entry.assists, entry.rating,
        Object.entries(entry.details).sort(([a], [b]) => a.localeCompare(b)),
        heatmap(entry.heatmap),
      ]).sort((left, right) => left[0].localeCompare(right[0]) || left[1] - right[1]) ?? null);
      const expectedRecords = individualRecords(capture);
      const expectedHeatmap = JSON.stringify(heatmap(capture.playerHeatmap));
      check(captures.every(pair => resultFields.every(field => pair.capture[field] === capture[field])
        && details(pair.capture) === expectedDetails && individualRecords(pair.capture) === expectedRecords
        && JSON.stringify(heatmap(pair.capture.playerHeatmap)) === expectedHeatmap),
        'Conflicting automatic results were found for the same match.', 'CONFLICTING_NATIVE_RESULTS');
      // Keep the request active until the serialized career commit completes.
      const saved = await commit({ request, capture, ready });
      if (this.highlightJobs) {
        try { await this.highlightJobs.result({ request, capture, career: saved }); }
        catch (error) { await this.highlightJobs.fail(request.requestId, error).catch(() => {}); }
      }
      return saved;
    });
  }

  describePreparedRequest(request) { return summary(request, false); }

  async getStatus(career = null, requiredProfileId = this.requiredMatchProfileId) {
    const warnings = [];
    let config;
    try { config = await this.config(requiredProfileId); }
    catch (error) { warnings.push(error.message); }
    let plan = null;
    if (career) { try { plan = this.readMatchPlan(career); } catch (error) { warnings.push(error.message); } }
    if (!config) return { configured: false, gameDir: null, readyToPrepare: false, readyToLaunch: false,
      checks: [], warnings, request: null, captures: [], plan };
    if (requiredProfileId === 'fl27' && config.unsupportedGameRelease) return {
      configured: false, gameDir: config.gameDir, gameProfileId: config.gameProfileId,
      gameLabel: ['Football Life 2027', config.gameRelease].filter(Boolean).join(' · '),
      readyToPrepare: false, readyToLaunch: false, unsupportedGameRelease: config.unsupportedGameRelease,
      checks: [{ label: config.unsupportedGameRelease, ok: false }], warnings: [config.unsupportedGameRelease],
      request: null, captures: [], plan };
    const checks = await this.gameChecks(config.gameDir, requiredProfileId, config);
    if (this.extractor) checks.push({ label: 'Football Life table extraction tool', ok: true });
    else {
      try { await this.resolvePython(); checks.push({ label: 'Python runtime', ok: true }); }
      catch (error) { checks.push({ label: 'Python runtime', ok: false }); warnings.push(error.message); }
      const script = await statOrNull(path.join(this.projectRoot, 'tools', 'extract-football-life.py'));
      checks.push({ label: 'Football Life table extraction tool', ok: Boolean(script?.isFile() && !script.isSymbolicLink()) });
    }
    try {
      updateIni(iniText(await boundedRead(path.join(config.gameDir, 'SiderAddons', 'sider.ini'))));
      checks.push({ label: 'sider.ini UTF-8 settings', ok: true });
    } catch (error) { checks.push({ label: 'sider.ini UTF-8 settings', ok: false }); warnings.push(error.message); }
    let gameProcess = 'unknown';
    try { gameProcess = await this.isGameRunning(config.gameDir) ? 'running' : 'closed'; checks.push({ label: 'Football Life is closed', ok: gameProcess === 'closed' }); }
    catch (error) { checks.push({ label: 'Football Life is closed', ok: false }); warnings.push(error.message); }
    warnings.push('Check the starting lineup and 4-3-3 formation on the Local Match screen.');
    let request = null;
    let stale = false;
    let readyToLaunch = false;
    let captures = [];
    try {
      request = await this.active(config);
      if (request && !career) { stale = true; warnings.push('The previous match result cannot be imported without an active career.'); }
      if (request && career) {
        try { this.validateMatchPlan(career, request.plan); }
        catch { stale = true; warnings.push('The career has changed. Prepare the match again.'); }
      }
      if (request && !stale) captures = await this.captures(config, request);
    } catch (error) { warnings.push(error.message); request = null; }
    if (request && !stale && gameProcess === 'closed') {
      try { await this.verifyPreparedLaunch(config, request); readyToLaunch = true; }
      catch (error) { warnings.push(error.message); }
    }
    return { configured: true, gameDir: config.gameDir, gameProfileId: config.gameProfileId,
      gameLabel: [gameProfile(config.gameProfileId).label, config.gameRelease].filter(Boolean).join(' · '),
      readyToPrepare: checks.every(item => item.ok) && Boolean(plan),
      readyToLaunch, gameProcess, checks, warnings, request: request ? summary(request, stale) : null,
      captures: captures.filter(({ capture }) => capture.source === 'sider-key').slice(0, 50)
        .map(({ capture }) => ({ captureId: capture.captureId, homeScore: capture.homeScore,
        awayScore: capture.awayScore, period: capture.period, clockMinutes: capture.clockMinutes, clockSeconds: capture.clockSeconds })),
      plan: plan ?? (career ? request?.plan : null) ?? null };
  }

  async configure(gameDir, career = null, requiredProfileId = this.requiredMatchProfileId) {
    return this.exclusive(async () => {
      check(typeof gameDir === 'string' && gameDir.trim().length > 0, 'Select the Football Life installation folder.', 'INVALID_GAME_DIRECTORY');
      let resolved;
      try { resolved = await fs.realpath(path.resolve(gameDir.trim())); }
      catch { throw new FootballLifeError('The Football Life installation folder was not found.', 'INVALID_GAME_DIRECTORY'); }
      check((await fs.stat(resolved)).isDirectory(), 'A Football Life folder is required.', 'INVALID_GAME_DIRECTORY');
      const checks = await this.gameChecks(resolved, requiredProfileId);
      const unsupported = checks.find(item => item.code === 'UNSUPPORTED_GAME_RELEASE');
      check(!unsupported, unsupported?.label, 'UNSUPPORTED_GAME_RELEASE');
      check(checks.every(item => item.ok), `The Football Life installation is incomplete: ${checks.filter(item => !item.ok).map(item => item.label).join(', ')}`,
        'INVALID_GAME_DIRECTORY');
      const previous = await this.savedGameFolder();
      const profile = requiredProfileId ? gameProfile(requiredProfileId) : await detectGameProfile(resolved);
      check(profile, 'The installed game version has changed. Select the game folder again.', 'INVALID_GAME_DIRECTORY');
      check(!this.warmRuntime || await this.warmRuntime.canReconfigure(resolved, profile.id), 'An owned match is active.', 'WARM_SESSION_BUSY', 409);
      if (requiredProfileId) check(await detectAllowedGameProfile(resolved, requiredProfileId),
        `Select the SP ${profile.label} installation folder containing ${profile.executable}.`, 'INVALID_GAME_DIRECTORY');
      const enabled = WARM_SESSION_RELEASE_ENABLED && previous?.gameDir === resolved && previous.gameProfileId === profile.id && previous.warmSessionEnabled === true;
      await atomicWrite(this.stateDir, path.join(this.stateDir, 'football-life-config.json'),
        json({ schemaVersion: 1, gameDir: resolved, gameProfileId: profile.id, ...(enabled ? {warmSessionEnabled:true} : {}) }));
      return this.getStatus(career, requiredProfileId);
    });
  }

  async resolvePython() {
    if (this.pythonPath) {
      check(typeof this.pythonPath === 'string' && (await statOrNull(this.pythonPath))?.isFile(),
        'The configured Python runtime was not found.', 'PYTHON_NOT_FOUND');
      return this.pythonPath;
    }
    const candidates = [
      process.env.USERPROFILE && path.join(process.env.USERPROFILE, '.cache', 'codex-runtimes', 'codex-primary-runtime', 'dependencies', 'python', 'python.exe'),
      path.resolve(path.dirname(process.execPath), '..', 'python', 'python.exe'),
      path.resolve(path.dirname(process.execPath), '..', '..', 'python', 'python.exe'),
    ].filter(Boolean);
    for (const filename of candidates) if ((await statOrNull(filename))?.isFile()) return filename;

    const names = process.platform === 'win32' ? ['python.exe'] : ['python3', 'python'];
    const directories = (process.env.PATH ?? '').split(path.delimiter)
      .map(entry => entry.trim().replace(/^"(.*)"$/, '$1')).filter(entry => path.isAbsolute(entry));
    for (const directory of new Set(directories)) {
      // Windows' Store placeholder opens an installer instead of running Python.
      if (process.platform === 'win32' && path.basename(directory).toLowerCase() === 'windowsapps') continue;
      for (const name of names) {
        const filename = path.join(directory, name);
        if (!(await fs.stat(filename).catch(() => null))?.isFile()) continue;
        try {
          await execFile(filename, ['-I', '-c', 'import sys; sys.exit(sys.version_info < (3, 9))'],
            { windowsHide: true, timeout: 5000 });
          return filename;
        } catch { /* A different PATH entry may have a compatible interpreter. */ }
      }
    }
    throw new FootballLifeError('Install Python 3.9 or later and add it to PATH, then restart the career app.', 'PYTHON_NOT_FOUND');
  }

  async extract(gameDir, outputDir) {
    if (this.extractor) return this.extractor({ gameDir, outputDir, pythonPath: this.pythonPath, projectRoot: this.projectRoot });
    const python = await this.resolvePython();
    const script = path.join(this.projectRoot, 'tools', 'extract-football-life.py');
    check((await statOrNull(script))?.isFile(), 'The Football Life table extraction tool was not found.', 'EXTRACTOR_NOT_FOUND');
    try { await execFile(python, [script, '--game', gameDir, '--output', outputDir],
      { windowsHide: true, timeout: 180000, maxBuffer: 2 * 1024 * 1024 }); }
    catch (error) { throw new FootballLifeError(`Football Life tables could not be extracted: ${(error.stderr || error.message).slice(0, 1000)}`, 'EXTRACTION_FAILED'); }
    return null;
  }

  async namespace(sider, directory) {
    await safeParent(sider, path.join(directory, OWNER_FILE));
    const stat = await statOrNull(directory);
    if (stat) {
      const names = await fs.readdir(directory);
      const marker = await readJson(path.join(directory, OWNER_FILE));
      check(names.length === 0 || marker?.owner === OWNER,
        `This folder contains other files: ${path.relative(sider, directory)}`, 'BRIDGE_PATH_COLLISION');
    }
    await atomicWrite(sider, path.join(directory, OWNER_FILE), json({ schemaVersion: 1, owner: OWNER }));
  }

  async prepareSiderSettings(sider, contents) {
    let previousModuleOwned = false;
    if (contents.includes(PREVIOUS_BEGIN) || /^\s*lua\.module\s*=\s*"nss-career\.lua"/im.test(contents)) {
      const filename = path.join(sider, 'modules', PREVIOUS_NAMESPACE + '.lua');
      const previousLua = await optionalRead(filename, MAX_NATIVE_MODULE_BYTES);
      if (previousLua) {
        const firstLine = previousLua.subarray(0, PREVIOUS_SIGNATURE.length + 2).toString('ascii').split(/\r?\n/)[0];
        previousModuleOwned = firstLine === PREVIOUS_SIGNATURE;
        check(previousModuleOwned || !contents.includes(PREVIOUS_BEGIN),
          'The previous managed module was replaced. Its settings were left intact.', 'BRIDGE_PATH_COLLISION');
      }
    }
    return updateIni(contents, { disablePrevious: previousModuleOwned });
  }

  async _buildPreparedAssets(career, {config,sider,decodedIni,isolatedSiderDir,directMatchStage='all'}) {
    const plan = this.readMatchPlan(career);
    const work = path.join(this.stateDir, 'work', randomBytes(16).toString('hex'));
    await safeParent(this.stateDir, path.join(work, 'placeholder'));
    const extracted = await this.extract(config.gameDir, work);
    const installedSider = path.join(config.gameDir, 'SiderAddons');
    const roots = isolatedSiderDir === undefined ? await activeRoots(decodedIni, sider)
      : await activeRoots(iniText(await boundedRead(path.join(installedSider, 'sider.ini'))), installedSider);
    const input = {};
    for (const [kind, filename] of Object.entries(TABLES)) {
      let contents = extracted?.[kind] ?? await boundedRead(path.join(work, 'common', 'etc', 'pesdb', filename), 128 * 1024 * 1024);
      for (const root of roots) {
        const override = await optionalRead(path.join(root, 'common', 'etc', 'pesdb', filename), 128 * 1024 * 1024);
        if (override) { contents = override; break; }
      }
      input[kind] = contents;
    }
    const information = inspectDatabase(input);
    check(information.eligibleTeamCount >= 2, 'Each of the two editable teams must have at least 23 unshared players.', 'FL26_ROSTER_UNSAFE');
    // Only Wonderkid-owned FL27 launches use the reduced match database. FL26
    // retains its existing full-table preparation and normal game starts
    // never select this request-owned overlay.
    const patched = patchDatabase(input, plan, {
      databaseScope: config.gameProfileId === 'fl27' ? 'match-only' : 'full',
    });
    const commentaryCatalog = await this.commentaryLoader(config.gameDir, roots);
    patched.receipt.commentary = buildCommentaryAssignment(plan, patched.receipt, commentaryCatalog);
    patched.receipt.stadium = assignStadium(plan.home.stadium, await this.getStadiumCatalog(config.gameDir));
    const request = createRequestFromPlan(plan, patched.receipt, { gameProfileId: config.gameProfileId });
    const directMatch = buildDirectMatchMarker(request, directMatchStage);
    const teams = ['home', 'away'].map(side => ({
      teamId: request.receipt[`${side}TeamId`], clubId: plan[side].id, colors: plan[side].colors,
    }));
    const preset = matchAppearance(plan.controlledPlayer);
    const [crests, kits, appearance] = await Promise.all([
      buildFootballLifeCrests(plan, request.receipt),
      this.kitBuilder(config.gameDir, teams, { outputDir: work, roots, includeHudColors: config.gameProfileId === 'fl27' }),
      preset ? this.appearanceBuilder(config.gameDir, request.receipt.controlledPlayerId, preset, { roots }) : new Map(),
    ]);
    const visuals = new Map([...crests, ...kits, ...appearance]);
    const visualPaths = matchVisualPaths(request);
    if (kits.has(HUD_COLORS)) visualPaths.push(HUD_COLORS);
    check(visuals.size === visualPaths.length && visualPaths.every(relative => {
      const data = visuals.get(relative);
      return Buffer.isBuffer(data) && data.length > 0 && data.length <= MAX_VISUAL_BYTES;
    }), 'The match visuals could not be prepared.', 'FL26_VISUALS_INCOMPLETE');
    const visualAssetHashes = Object.fromEntries(visualPaths.map(relative => [relative, digest(visuals.get(relative))]));
    return {plan,work,roots,patched,request,directMatch,visuals,visualPaths,visualAssetHashes};
  }

  // Compatibility only. Older callers can clear a saved preference, but no
  // call can start, stage or activate a second fixture in a running process.
  async configureWarmSession(enabled) {
    return this.exclusive(async () => {
      check(typeof enabled === 'boolean', 'Warm session preference must be boolean.', 'INVALID_WARM_SESSION_CONFIG');
      check(!enabled, 'This Connector starts Football Life separately for each match.', 'WARM_SESSION_RELEASE_DISABLED');
      const config = await this.config(this.requiredMatchProfileId);
      check(config, 'Configure the game first.', 'GAME_NOT_CONFIGURED');
      const next = { schemaVersion: 1, gameDir: config.gameDir, gameProfileId: config.gameProfileId };
      await atomicWrite(this.stateDir, path.join(this.stateDir, 'football-life-config.json'), json(next));
      return { ...next, warmSessionEnabled: false };
    });
  }

  async _warmStagingAuthorization() {
    throw new FootballLifeError('Prepare each fixture with Football Life closed.', 'WARM_SESSION_DISABLED', 409);
  }


  async _prepareMatchMenus(config, outputPath, roots) {
    if (config.gameProfileId !== 'fl27') return {};
    const options = { outputPath, roots, projectRoot: this.projectRoot, pythonPath: await this.resolvePython() };
    const resultMenu = await prepareResultMenu(config.gameDir, options);
    const halftimeMenu = await prepareHalftimeMenu(config.gameDir, options);
    return { resultMenu, halftimeMenu };
  }

  async _writePreparedAssetFiles(assets, write) {
    for (const [kind, filename] of Object.entries(TABLES)) {
      await write(`common/etc/pesdb/${filename}`, assets.patched[kind]);
    }
    for (const relative of assets.visualPaths) await write(relative, assets.visuals.get(relative));
  }

  async stageWarm() {
    throw new FootballLifeError('Prepare each fixture with Football Life closed.', 'WARM_SESSION_DISABLED', 409);
  }

  async prepare(career, { isolatedSiderDir, directMatchStage = 'all', wonderkidUiRoot } = {}) {
    return this.exclusive(async () => {
      check(wonderkidUiRoot === undefined || isolatedSiderDir !== undefined,
        'The candidate theme can only be used in isolated validation.', 'UNSAFE_BRIDGE_PATH');
      const themeRoot = wonderkidUiRoot === undefined ? this.themeRoot : resolveWonderkidCandidateRoot(this.projectRoot, wonderkidUiRoot);
      const config = await this.config(this.requiredMatchProfileId);
      check(config, 'Select the Football Life installation folder first.', 'GAME_NOT_CONFIGURED');
      if (this.requiredMatchProfileId === 'fl27') check(!config.unsupportedGameRelease, config.unsupportedGameRelease, 'UNSUPPORTED_GAME_RELEASE');
      check((await this.gameChecks(config.gameDir, this.requiredMatchProfileId, config)).every(item => item.ok), 'The Football Life installation is incomplete or has moved.', 'INVALID_GAME_DIRECTORY');
      check(!await this.isGameRunning(config.gameDir), 'Close Football Life before preparing the teams.', 'GAME_RUNNING', 409);
      const plan = this.readMatchPlan(career);
      const installedSider = path.join(config.gameDir, 'SiderAddons');
      const sider = isolatedSiderDir === undefined ? installedSider : path.resolve(isolatedSiderDir);
      if (isolatedSiderDir !== undefined) {
        check(inside(this.stateDir, sider) && sider !== this.stateDir,
          'Isolated Sider can only be prepared in the test bridge data directory.', 'UNSAFE_BRIDGE_PATH');
        await safeParent(this.stateDir, path.join(sider, 'sider.ini'));
      }
      const iniPath = path.join(sider, 'sider.ini');
      const oldIni = await boundedRead(iniPath);
      const decodedIni = iniText(oldIni);
      const nextIni = await this.prepareSiderSettings(sider, decodedIni);
      const luaPath = path.join(sider, 'modules', 'wonderkid-career.lua');
      const oldLua = await optionalRead(luaPath, MAX_NATIVE_MODULE_BYTES);
      check(!oldLua || oldLua.toString('utf8').startsWith(LUA_SIGNATURE),
        'modules/wonderkid-career.lua contains another module and was not overwritten.', 'BRIDGE_PATH_COLLISION');
      const moduleDir = path.join(this.projectRoot, 'integrations', 'sider');
      const fragments = [
        ['wonderkid-game-profile.lua', 'wonderkid_game_profile'],
        ['wonderkid-startup-flow.lua', 'wonderkid_startup_flow'],
        ['wonderkid-ui.lua', 'wonderkid_ui'],
        ['wonderkid-startup-native.lua', 'wonderkid_startup_native'],
        ['wonderkid-startup-logo-native.lua', 'wonderkid_startup_logo_native'],
        ['wonderkid-native-stats.lua', 'wonderkid_native_stats'],
        ['wonderkid-position-tracking.lua', 'wonderkid_position_tracking'],
        ['wonderkid-menu-native.lua', 'wonderkid_menu_native'],
        ['wonderkid-web-heatmap-field.lua', 'wonderkid_web_heatmap_field'],
        ['wonderkid-ui-heatmap.lua', 'wonderkid_ui_heatmap'],
        ['wonderkid-kickoff-exit.lua', 'wonderkid_kickoff_exit'],
        ['wonderkid-direct-top.lua', 'wonderkid_direct_top'],
        ['wonderkid-direct-side.lua', 'wonderkid_direct_side'],
        ['wonderkid-direct-teams.lua', 'wonderkid_direct_teams'],
        ['wonderkid-direct-dispatch.lua', 'wonderkid_direct_dispatch'],
        ['wonderkid-direct-match.lua', 'wonderkid_direct_match'],
        ['wonderkid-menu-input.lua', 'wonderkid_menu_input'],
        ['wonderkid-menu-navigation.lua', 'wonderkid_menu_navigation'],
        ['wonderkid-edit-isolation.lua', 'wonderkid_edit_isolation'],
        ['wonderkid-fixed-player.lua', 'wonderkid_fixed_player'],
        ['wonderkid-match-roles.lua', 'wonderkid_match_roles'],
        ['wonderkid-game-plan.lua', 'wonderkid_game_plan'],
        ['wonderkid-celebration.lua', 'wonderkid_celebration'],
        ['wonderkid-team-commentary.lua', 'wonderkid_team_commentary'],
        ['wonderkid-performance.lua', 'wonderkid_performance'],
        ['wonderkid-mental.lua', 'wonderkid_mental'],
        ['wonderkid-emotion-probe.lua', 'wonderkid_emotion_probe'],
        ['wonderkid-diagnostics.lua', 'wonderkid_diagnostics'],
      ];
      const [bridgeLua, ...sources] = await Promise.all([
        boundedRead(path.join(moduleDir, 'wonderkid-career.lua'), MAX_NATIVE_MODULE_BYTES),
        ...fragments.map(([name]) => boundedRead(path.join(moduleDir, name))),
      ]);
      const bridgeSource = bridgeLua.toString('utf8');
      check(bridgeSource.startsWith(LUA_SIGNATURE) && sources.every((fragment, index) =>
        new RegExp(`^local ${fragments[index][1]}\\b`, 'm').test(fragment.toString('utf8'))),
        'Unrecognised Wonderkid Sider module.', 'INVALID_BRIDGE_FILE');
      const highlightSources = [];
      if (this.highlightJobs && isolatedSiderDir === undefined) {
        const [video, events] = await Promise.all(['wonderkid-highlight-video.lua', 'wonderkid-highlight-events.lua']
          .map(name => boundedRead(path.join(moduleDir, name))));
        check(/\breturn m\s*$/.test(video.toString('utf8'))
          && /^local wonderkid_highlight_events\b/m.test(events.toString('utf8')),
        'Unrecognised goal video module.', 'INVALID_BRIDGE_FILE');
        highlightSources.push(HIGHLIGHT_LUA_SIGNATURE,
          `local wonderkid_highlight_video = (function()\n${video.toString('utf8')}\nend)()`, events.toString('utf8'));
      }
      // Sider isolates each Lua module and does not expose require/dofile.
      // Keep the original ownership line so previous installations can update.
      let lua = Buffer.from([LUA_SIGNATURE, LUA_SESSION_SIGNATURE, ...sources.map(source => source.toString('utf8')), ...highlightSources,
        bridgeSource.slice(LUA_SIGNATURE.length)].join('\n'));
      if(!config.warmSessionEnabled) {
        lua = await this.materializeNativeSource({source:lua,
          executablePath:path.join(config.gameDir,gameProfile(config.gameProfileId).executable),
          expectedSha256:config.gameExecutableSha256});
      }
      const {work,roots,patched,request,directMatch,visuals,visualPaths,visualAssetHashes} = await this._buildPreparedAssets(career,{config,sider,decodedIni,isolatedSiderDir,directMatchStage});
      if(config.warmSessionEnabled) {
        check(this.warmRuntime, 'Verified warm runtime unavailable.', 'WARM_ADAPTER_UNAVAILABLE');
        lua = await this.warmRuntime.buildColdModule({source:lua,request,config,siderDir:sider});
      }
      const overlayBase = path.join(sider, 'livecpk', 'wonderkid-career');
      const content = path.join(sider, 'content', 'wonderkid-career');
      const outputPath = path.join(overlayBase, request.requestId);
      await this.namespace(sider, overlayBase);
      await this.namespace(sider, content);
      check(!await statOrNull(outputPath), 'The match output folder already exists.', 'BRIDGE_PATH_COLLISION');
      const metadata = { ...request, gameDir: config.gameDir, gameRelease: config.gameRelease, createdAt: new Date().toISOString(), outputPath, visualAssetHashes,
        editBackupPath: null, editMovedPath: null };
      const backups = path.join(this.stateDir, 'backups');
      const rollback = [];
      let complete = false;
      const mutate = async (root, filename, contents, expected = undefined) => {
        const maxBytes = filename === luaPath ? MAX_NATIVE_MODULE_BYTES : MAX_JSON_BYTES;
        const before = await optionalRead(filename, maxBytes);
        if (expected !== undefined) check((before === null && expected === null)
          || (before !== null && expected !== null && before.equals(expected)),
        `${path.basename(filename)} changed during preparation; its new contents were not overwritten.`, 'BRIDGE_FILE_CHANGED', 409);
        await atomicWrite(root, filename, contents);
        rollback.push({ root, filename, maxBytes, before, writtenHash: digest(contents) });
      };
      try {
        for (const [kind, filename] of Object.entries(TABLES)) {
          await atomicWrite(sider, path.join(outputPath, 'common', 'etc', 'pesdb', filename), patched[kind]);
        }
        for (const relative of visualPaths) {
          await atomicWrite(sider, path.join(outputPath, relative), visuals.get(relative));
        }
        metadata.startupFlow = await prepareStartupFlow(config.gameDir, {
          profile: gameProfile(config.gameProfileId), outputPath, projectRoot: this.projectRoot,
          pythonPath: await this.resolvePython(), roots,
        });
        metadata.wonderkidUi = await prepareWonderkidUi({ projectRoot: this.projectRoot,
          outputPath, profile: gameProfile(config.gameProfileId), gameDir: config.gameDir, themeRoot,
          pythonPath: await this.resolvePython(), cacheRoot: path.join(this.stateDir, 'ui-cache'),
          scoreboardTeams: [request.receipt.homeTeamId, request.receipt.awayTeamId] });
        Object.assign(metadata, await this._prepareMatchMenus(config, outputPath, roots));
        if (directMatch) {
          await atomicWrite(sider, path.join(outputPath, 'wonderkid-direct-match.ini'), directMatch.data);
          metadata.directMatch = { stage: directMatch.stage, sha256: directMatch.sha256 };
        }
        await atomicWrite(sider, path.join(outputPath, 'wonderkid-career-request.json'), json(request));
        await atomicWrite(this.stateDir, path.join(backups, `${request.requestId}-sider.ini`), oldIni);
        await mutate(sider, luaPath, lua, oldLua);
        await mutate(sider, path.join(content, 'request.ini'), buildRequestIni(request));
        await atomicWrite(this.stateDir, path.join(this.stateDir, 'requests', `${request.requestId}.json`), json(metadata));
        check(!await this.isGameRunning(config.gameDir), 'Football Life opened during preparation; changes were rolled back.', 'GAME_RUNNING', 409);
        // The module selects the prepared files only after a career launch.
        await mutate(sider, iniPath, nextIni, oldIni);
        await atomicWrite(this.stateDir, path.join(this.stateDir, 'active-request.json'), json(metadata));
        complete = true;
      } finally {
        if (!complete) {
          for (const { root, filename, maxBytes, before, writtenHash } of rollback.reverse()) {
            const current = await optionalRead(filename, maxBytes);
            // Another tool's later changes take precedence over rollback.
            if (current === null || digest(current) !== writtenHash) continue;
            if (before === null) { await safeParent(root, filename); await fs.unlink(filename).catch(() => {}); }
            else await atomicWrite(root, filename, before);
          }
        }
      }
      return isolatedSiderDir === undefined ? this.getStatus(career) : metadata;
    });
  }

  async publishWarmActivation() {
    throw new FootballLifeError('Prepare each fixture with Football Life closed.', 'WARM_SESSION_DISABLED', 409);
  }
}
