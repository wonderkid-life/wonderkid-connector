import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import fs from 'node:fs/promises';
import { randomUUID, randomBytes, timingSafeEqual } from 'node:crypto';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { fileURLToPath } from 'node:url';
import { atomicJson, readJson, acquireLock, requireConnector as check } from './storage.mjs';
import { PlatformTransport, platformOrigin } from './transport.mjs';
import { WindowsCredentialStore } from './credentials.mjs';
import { NativeAuthorization, parseConnectionUri } from './auth.mjs';
import { NativeMatchAdapter } from './native-adapter.mjs';
import { ConnectorRuntime } from './runtime.mjs';
import { localPage } from './local-ui.mjs';
import { installedFeatures } from './features.mjs';
import { pickWindowsFolder } from '../shared/windows-folder-picker.mjs';

const run = promisify(execFile);
const CONNECTOR_PORT = 47921;
const same = (a, b) => typeof a === 'string' && a.length === b.length && timingSafeEqual(Buffer.from(a), Buffer.from(b));
const rejectedCredentials = new Set(['DEVICE_NOT_CONNECTED', 'DEVICE_REVOKED', 'TOKEN_EXPIRED', 'INVALID_GRANT', 'REFRESH_REUSED', 'UNAUTHENTICATED']);
export async function openExternal(url) {
  check(process.platform === 'win32', 'WINDOWS_REQUIRED');
  const parsed = new URL(url); check(['https:', 'http:'].includes(parsed.protocol), 'INVALID_OPEN_URL');
  await run('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', 'Start-Process -FilePath $env:WONDERKID_OPEN_URL'], { windowsHide: true, env: { ...process.env, WONDERKID_OPEN_URL: parsed.href }, timeout: 10000 });
}

export async function startConnector({ root = path.join(process.env.LOCALAPPDATA ?? os.homedir(), 'Wonderkid', 'Connector'), projectRoot = fileURLToPath(new URL('../../', import.meta.url)), allowLoopback = false, open = openExternal, credentialStore, adapter, servePort } = {}) {
  root = path.resolve(root); projectRoot = path.resolve(projectRoot);
  const unlock = await acquireLock(root);
  try {
  const product = await readJson(path.join(projectRoot, 'connector-config.json'), {});
  const manifest = await readJson(path.join(projectRoot, 'package-manifest.json'));
  const connectorVersion = manifest?.product === 'Wonderkid Connector' && typeof manifest.version === 'string' ? manifest.version : undefined;
  const releaseId = connectorVersion && typeof manifest.releaseId === 'string' ? manifest.releaseId : undefined;
  const features = await installedFeatures(projectRoot, product);
  let config = await readJson(path.join(root, 'settings.json'));
  if (!config) {
    config = { schemaVersion: 1, installationId: randomUUID(), origin: product.serverOrigin ?? null };
    await atomicJson(path.join(root, 'settings.json'), config);
  }
  check(config.schemaVersion === 1 && typeof config.installationId === 'string', 'CONNECTOR_SETTINGS_INVALID');
  check(!product.serverOrigin || !config.origin || platformOrigin(config.origin, allowLoopback) === platformOrigin(product.serverOrigin), 'RELEASE_ORIGIN_CHANGED', "The installation's website address has changed. Disconnect your account using the previous installation first.");
  if (!config.origin && product.serverOrigin) { config.origin = platformOrigin(product.serverOrigin); await atomicJson(path.join(root, 'settings.json'), config); }
  const secret = randomBytes(32).toString('hex'), cookie = randomBytes(32).toString('hex');
  const credentials = credentialStore ?? new WindowsCredentialStore(root);
  const native = adapter ?? new NativeMatchAdapter({ root, projectRoot,
    pythonPath: await fs.stat(path.join(projectRoot, 'runtime/python/python.exe')).then(() => path.join(projectRoot, 'runtime/python/python.exe'), () => undefined),
    themeRoot: await fs.stat(path.join(projectRoot, 'assets/wonderkid-ui/manifest.json')).then(() => path.join(projectRoot, 'assets/wonderkid-ui'), () => undefined) });
  let transport, runtime, auth, authError, pendingIntent = null, binding = false, timer, stopped = false, stopRequested = false, pickingFolder = false;
  async function chooseFolder(pick) {
    check(!pickingFolder, 'FOLDER_PICKER_BUSY', 'Finish choosing a folder in the open Windows dialog.');
    pickingFolder = true;
    try { return await pick(); }
    finally { pickingFolder = false; }
  }
  function configureTransport() {
    auth?.cancel();
    authError = null;
    if (!config.origin) { transport = runtime = auth = null; return; }
    transport = new PlatformTransport({ origin: config.origin, credentialStore: credentials, allowLoopback, connectorVersion, releaseId, packageRoot: projectRoot });
    runtime = new ConnectorRuntime({ root, transport, adapter: native, connectorVersion });
    auth = new NativeAuthorization({ transport, installationId: config.installationId, deviceName: os.hostname(), onConnected: () => {
      if (pendingIntent === auth.pending?.intentId) pendingIntent = null;
      if (rejectedCredentials.has(runtime.lastError?.code)) runtime.lastError = null;
      runtime.nextSyncAt = 0;
      authError = null;
    }, onFailure: ({ code, message, intentId }) => {
      if (intentId && intentId === pendingIntent) pendingIntent = null;
      authError = { code, message };
    } });
  }
  configureTransport();
  async function acceptUri(uri) {
    if (uri === 'wonderkid://open?section=videos') return '';
    if (uri === 'wonderkid://open?section=recovery') return '?section=recovery';
    if (uri === 'wonderkid://open?section=setup') return '?section=setup';
    check(config.origin, 'PLATFORM_NOT_CONFIGURED'); pendingIntent = parseConnectionUri(uri, config.origin); return '';
  }
  const busy = async () => Boolean(await native.busy() || runtime && await runtime.pending(await credentials.load()));
  const gameRunning = () => native.gameRunning ? native.gameRunning() : native.busy();
  async function connectionState() {
    let credential = null, credentialError = null;
    try {
      const stored = await credentials.load();
      if (stored?.origin === config.origin) credential = stored;
    } catch (error) { credentialError = { code: error.code, message: error.message }; }
    const account = credential ? { id: credential.user.id, email: credential.user.email, deviceId: credential.deviceId } : null;
    const snapshot = await native.load?.();
    const activeSnapshot = snapshot && !snapshot.completed ? snapshot : null;
    const recoveryMatch = account && runtime?.recoveryMatch?.deviceId === account.deviceId ? runtime.recoveryMatch : null;
    const { pendingResults = 0, otherResults = 0, pendingMatch = false, blockedResults = 0, resultErrorCode, canArchiveResult } =
      await runtime?.resultCounts(credential, activeSnapshot?.matchSessionId ?? recoveryMatch?.id) ?? {};
    const unfinished = Boolean(activeSnapshot || pendingResults || recoveryMatch);
    const wrongAccount = Boolean(activeSnapshot?.userId && account && (activeSnapshot.userId !== account.id || activeSnapshot.deviceId !== account.deviceId));
    const signInRequired = wrongAccount || Boolean(account && rejectedCredentials.has(runtime?.lastError?.code)) || unfinished && !account;
    const matchBusy = unfinished || await Promise.resolve().then(() => native.busy()).catch(() => true);
    const authorizing = Boolean(auth?.pending), operating = Boolean(runtime?.userOperation);
    const authReady = Boolean(auth && !authorizing && !operating && !binding);
    const canRecover = Boolean(account && !signInRequired && !authorizing && !operating && unfinished);
    return { account, credentialError, pendingResults, otherResults, blockedResults, resultErrorCode, unfinished, recoverySessionId: activeSnapshot?.matchSessionId ?? recoveryMatch?.id ?? null, matchLaunched: activeSnapshot?.launched === true, signInRequired, busy: matchBusy, authorizing, operating,
      expectedUserId: activeSnapshot?.userId ?? (pendingResults || recoveryMatch ? account?.id : undefined),
      actions: {
        connect: authReady && !account && !matchBusy && !pendingIntent,
        reauthorize: authReady && signInRequired,
        bind: authReady && Boolean(pendingIntent) && !signInRequired && (Boolean(account) || !matchBusy),
        reject: Boolean(pendingIntent) && !authorizing && !binding,
        cancelSignIn: authorizing && !auth.pending.consuming,
        disconnect: Boolean(account) && !matchBusy && !authorizing && !operating && !binding,
        recover: canRecover,
        abandon: canRecover && Boolean(activeSnapshot || recoveryMatch) && !pendingMatch,
        archive: authReady && Boolean(activeSnapshot) && signInRequired,
        archiveResult: canRecover && Boolean(canArchiveResult),
      } };
  }
  async function openAuthorization(intent, options) {
    const target = await auth.begin(intent, options);
    authError = null;
    try { await open(target); } catch (error) { auth.cancel(); throw error; }
  }
  async function localStatus() {
    const connection = await connectionState();
    let nativeStatus = null, nativeError = null;
    try { nativeStatus = await native.status(); } catch (error) { nativeError = { code: error.code, message: error.message }; }
    const gameClosed = nativeStatus?.checks?.find(check => check.label === 'Football Life is closed')?.ok;
    const running = nativeStatus?.gameProcess === 'unknown' ? null : nativeStatus?.gameProcess === 'running' || nativeStatus?.gameProcess === 'closed'
      ? nativeStatus.gameProcess === 'running' : gameClosed === undefined
      ? await Promise.resolve().then(gameRunning).catch(() => null) : !gameClosed;
    const stopped = running === false;
    const { account, pendingResults, otherResults, blockedResults, resultErrorCode, unfinished, matchLaunched, signInRequired, busy: matchBusy, authorizing, operating, actions } = connection;
    return { origin: config.origin, developmentSetup: !product.serverOrigin, capabilities:features, account, native: nativeStatus, pendingIntent: Boolean(pendingIntent), pendingResults,
      unfinished, recoverySessionId: connection.recoverySessionId, matchLaunched, signInRequired, busy: matchBusy, authorizing, operating, otherResults, blockedResults, resultErrorCode, gameRunning: running,
      actions: { ...actions, abandon: actions.abandon && stopped, archive: actions.archive && stopped,
        archiveResult: actions.archiveResult && stopped, stop: stopped && !runtime?.userOperation },
      lastError: authError ?? connection.credentialError ?? nativeError ?? runtime?.lastError, lastConnectedAt: runtime?.lastConnectedAt ?? null };
  }
  async function readBody(request) {
    check(request.headers['content-type']?.startsWith('application/json'), 'JSON_REQUIRED');
    let text = ''; for await (const chunk of request) { text += chunk; check(Buffer.byteLength(text) < 16384, 'REQUEST_TOO_LARGE'); } return JSON.parse(text);
  }
  const server = http.createServer(async (request, response) => {
    const nonce = randomBytes(18).toString('base64');
    response.setHeader('Cache-Control', 'no-store'); response.setHeader('X-Content-Type-Options', 'nosniff'); response.setHeader('X-Frame-Options', 'DENY');
    response.setHeader('Content-Security-Policy', `default-src 'self'; script-src 'nonce-${nonce}'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'`);
    const send = (status, value) => { response.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' }); response.end(JSON.stringify(value)); };
    try {
      const origin = `http://127.0.0.1:${server.address().port}`;
      check(request.headers.host === `127.0.0.1:${server.address().port}`, 'LOCAL_HOST_INVALID');
      const url = new URL(request.url, origin);
      if (url.pathname.startsWith('/web-media/')) return send(410, { code: 'MATCH_VIDEOS_DISABLED' });
      if (request.method === 'GET' && url.pathname === '/') { response.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' }); response.end(localPage(nonce)); return; }
      if (request.method === 'GET' && url.pathname === '/assets/fonts/barlow-condensed-extrabold-italic-latin.woff2') {
        const font = await fs.readFile(new URL('../../public/assets/fonts/barlow-condensed-extrabold-italic-latin.woff2', import.meta.url));
        response.writeHead(200, { 'Content-Type': 'font/woff2' }); response.end(font); return;
      }
      const trustedLauncher = same(request.headers['x-wonderkid-local'], secret);
      if (request.method !== 'GET' && !trustedLauncher) check(request.headers.origin === origin, 'LOCAL_ORIGIN_INVALID');
      const body = request.method === 'POST' ? await readBody(request) : undefined;
      if (url.pathname === '/api/session' && request.method === 'POST') {
        check(same(body.token, secret), 'LOCAL_AUTH_REQUIRED');
        response.setHeader('Set-Cookie', `wonderkid_local=${cookie}; HttpOnly; SameSite=Strict; Path=/`); return send(200, { ok: true });
      }
      const authenticated = trustedLauncher || (request.headers.cookie ?? '').split(';').some(part => part.trim() === `wonderkid_local=${cookie}`);
      check(authenticated, 'LOCAL_AUTH_REQUIRED');
      if (url.pathname === '/api/status' && request.method === 'GET') return send(200, await localStatus());
      if (/^\/api\/(videos|highlights)(?:\/|$)/.test(url.pathname)) return send(410, { code: 'MATCH_VIDEOS_DISABLED', message: 'Match videos are unavailable.' });
      check(request.method === 'POST', 'LOCAL_ROUTE_INVALID');
      check(!stopped && !stopRequested, 'CONNECTOR_CLOSING', 'Connector is closing. Open it again to continue.');
      if (url.pathname === '/api/config') {
        check(!auth?.pending && !binding, 'AUTH_IN_PROGRESS');
        check(!await busy(), 'CONNECTOR_MATCH_BUSY');
        const origin = platformOrigin(body.origin, allowLoopback);
        check(!product.serverOrigin || origin === platformOrigin(product.serverOrigin), 'RELEASE_ORIGIN_FIXED');
        if (origin !== config.origin) { check(!await credentials.load(), 'DISCONNECT_BEFORE_SITE_CHANGE'); config.origin = origin; await atomicJson(path.join(root, 'settings.json'), config); configureTransport(); }
      } else if (url.pathname === '/api/game') { check(!await busy(), 'CONNECTOR_MATCH_BUSY'); await native.configure(body.gameDir); }
      else if (url.pathname === '/api/connect') {
        check(auth, 'PLATFORM_NOT_CONFIGURED');
        const connection = await connectionState();
        check(connection.actions.connect, 'CONNECTOR_CONNECT_UNAVAILABLE', 'Check the current connection and match status before connecting an account.');
        await openAuthorization();
      } else if (url.pathname === '/api/reauthorize') {
        check(auth, 'PLATFORM_NOT_CONFIGURED');
        const connection = await connectionState();
        check(connection.actions.reauthorize, 'CONNECTOR_REAUTHORIZE_UNAVAILABLE', 'The current connection does not need a new sign-in.');
        await openAuthorization(undefined, { expectedUserId: connection.expectedUserId });
      } else if (url.pathname === '/api/cancel-sign-in') {
        check(auth?.pending && !auth.pending.consuming, 'AUTH_NOT_CANCELLABLE', 'There is no sign-in waiting for confirmation.');
        auth.cancel();
      }
      else if (url.pathname === '/api/recover') { check(runtime, 'PLATFORM_NOT_CONFIGURED'); const result = await runtime.recoverBinding(); return send(200, { resultSynced: result.resultSynced, matchClosed: result.matchClosed }); }
      else if (url.pathname === '/api/abandon') { check(runtime, 'PLATFORM_NOT_CONFIGURED'); await runtime.abandon(); }
      else if (url.pathname === '/api/archive-match') {
        check(runtime && (await connectionState()).actions.archive, 'CONNECTOR_ARCHIVE_UNAVAILABLE');
        await runtime.archiveLocalMatch();
      }
      else if (url.pathname === '/api/archive-result') {
        check(runtime && (await connectionState()).actions.archiveResult, 'RESULT_ARCHIVE_UNAVAILABLE');
        await runtime.archiveBlockedResult();
      }
      else if (url.pathname === '/api/open-site') { check(config.origin, 'PLATFORM_NOT_CONFIGURED'); await open(config.origin + '/careers'); }
      else if (url.pathname === '/api/open-uri') {
        const section = await acceptUri(body.uri);
        if (trustedLauncher && body.launcherOpensPage === true) return send(200, { ok: true, section });
        await open(origin + '/' + section + '#' + secret);
      }
      else if (url.pathname === '/api/bind') {
        check(pendingIntent && transport, 'CONNECTION_INTENT_MISSING');
        const intent = pendingIntent, connection = await connectionState();
        check(connection.actions.bind && pendingIntent === intent, 'CONNECTOR_BIND_UNAVAILABLE', 'Check the current account and browser connection request.');
        if (!connection.account) await openAuthorization(intent);
        else {
          binding = true;
          try { await transport.request('/connector/v1/bind-browser', { method: 'POST', body: { intentId: intent } }); }
          catch (error) {
            if (error.code === 'INVALID_INTENT' && pendingIntent === intent) pendingIntent = null;
            throw error;
          } finally { binding = false; }
          if (pendingIntent === intent) pendingIntent = null;
        }
      } else if (url.pathname === '/api/reject') {
        check(!auth?.pending && !binding, 'AUTH_IN_PROGRESS');
        pendingIntent = null;
      } else if (url.pathname === '/api/disconnect') {
        const connection = await connectionState();
        check(!connection.busy, 'CONNECTOR_MATCH_BUSY');
        check(connection.actions.disconnect, 'CONNECTOR_DISCONNECT_UNAVAILABLE', 'There is no connected account available to sign out.');
        await runtime.userAction(async () => {
          const latest = await connectionState();
          check(!latest.busy, 'CONNECTOR_MATCH_BUSY');
          check(!auth.pending && !binding && latest.account?.id === connection.account.id, 'CONNECTOR_DISCONNECT_UNAVAILABLE');
          await transport.clearToken(); pendingIntent = null; authError = null;
        });
      }
      else if (url.pathname === '/api/choose-folder') {
        const initialDirectory = typeof body.initialDirectory === 'string' ? body.initialDirectory.trim() : '';
        const directory = await chooseFolder(() => pickWindowsFolder({
          description: 'Choose the folder containing FL_2027.exe',
          initialDirectory: path.isAbsolute(initialDirectory) ? initialDirectory : null,
        }));
        return send(200, { path: directory ?? '' });
      } else if (url.pathname === '/api/stop') {
        const requestStop = async () => {
          check(!await gameRunning(), 'GAME_STILL_RUNNING', 'Close Football Life before closing Connector. If the game window is hidden, check Task Manager.');
          stopRequested = true;
        };
        if (runtime) await runtime.userAction(requestStop); else await requestStop();
        send(200, { ok: true }); setTimeout(() => stop(), 20); return;
      }
      else throw Object.assign(new Error("Action not found."), { code: 'LOCAL_ROUTE_INVALID' });
      send(200, { ok: true });
    } catch (error) { if (response.headersSent) { response.destroy(); return; } send(error.code === 'LOCAL_AUTH_REQUIRED' || error.code === 'LOCAL_ORIGIN_INVALID' ? 403 : 400, { code: error.code ?? 'LOCAL_ERROR', message: error.message }); }
  });
  const listen = port => new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(port, '127.0.0.1', () => { server.off('error', reject); resolve(); });
  });
  const port = servePort ?? (product.serverOrigin && !allowLoopback ? CONNECTOR_PORT : 0);
  try { await listen(port); }
  catch (error) {
    if (servePort !== undefined || port !== CONNECTOR_PORT || error.code !== 'EADDRINUSE') throw error;
    await listen(0);
  }
  const url = `http://127.0.0.1:${server.address().port}`;
  await atomicJson(path.join(root, 'connection-info.json'), { pid: process.pid, url, token: secret });
  timer = setInterval(async () => {
    if (!runtime || stopped || stopRequested || runtime.ticking) return;
    const credential = await credentials.load().catch(() => null); if (!credential) return;
    if (!stopped && !stopRequested) runtime.tick({ background: true }).catch(() => {});
  }, 3000); timer.unref();
  let stopResolve; const closed = new Promise(resolve => { stopResolve = resolve; });
  async function stop() {
    if (stopped) return; stopped = true; clearInterval(timer); auth?.cancel();
    await runtime?.ticking?.catch(() => {});
    await runtime?.userOperation?.catch(() => {});
    await new Promise(resolve => { server.close(resolve); server.closeAllConnections(); });
    await fs.unlink(path.join(root, 'connection-info.json')).catch(() => {}); await unlock(); stopResolve();
  }
  return { url, uiUrl: url + '/#' + secret, stop, closed, status: localStatus, openUri: acceptUri, root };
  } catch (error) { await unlock(); throw error; }
}
