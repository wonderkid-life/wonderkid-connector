import http from 'node:http';
import { randomBytes, createHash } from 'node:crypto';
import { requireConnector } from './storage.mjs';

export function parseConnectionUri(input, origin) {
  const url = new URL(input);
  requireConnector(url.protocol === 'wonderkid:' && url.hostname === 'connect' && (!url.pathname || url.pathname === '/') && !url.username && !url.password && !url.hash, 'INVALID_CONNECTION_LINK');
  requireConnector([...url.searchParams.keys()].every(k => ['intent', 'server'].includes(k)) && url.searchParams.getAll('intent').length === 1, 'INVALID_CONNECTION_LINK');
  const intentId = url.searchParams.get('intent');
  requireConnector(typeof intentId === 'string' && /^[a-zA-Z0-9_-]{16,160}$/.test(intentId), 'INVALID_CONNECTION_INTENT');
  if (url.searchParams.has('server')) requireConnector(url.searchParams.getAll('server').length === 1 && new URL(url.searchParams.get('server')).origin === origin, 'CONNECTION_ORIGIN_MISMATCH');
  return intentId;
}

export class NativeAuthorization {
  constructor({ transport, installationId, deviceName, onConnected = () => {}, onFailure = () => {} }) {
    Object.assign(this, { transport, installationId, deviceName, onConnected, onFailure }); this.pending = null;
  }
  async begin(intentId, { expectedUserId } = {}) {
    requireConnector(!this.pending, 'AUTH_IN_PROGRESS', 'Finish or cancel the current sign-in first.');
    const verifier = randomBytes(48).toString('base64url'), state = randomBytes(32).toString('base64url');
    const challenge = createHash('sha256').update(verifier).digest('base64url');
    const pending = { state, verifier, intentId }; this.pending = pending;
    const server = http.createServer(async (request, response) => {
      let ownsCallback = false;
      try {
        const url = new URL(request.url, pending.redirectUri);
        requireConnector(request.method === 'GET' && url.pathname === '/callback' && request.headers.host === `127.0.0.1:${server.address().port}` && url.searchParams.get('state') === state && this.pending === pending, 'AUTH_CALLBACK_INVALID');
        requireConnector(!pending.consuming, 'AUTH_CALLBACK_IN_PROGRESS');
        pending.consuming = ownsCallback = true;
        requireConnector(!url.searchParams.has('error') && url.searchParams.getAll('code').length === 1 && url.searchParams.get('code'), 'AUTH_CODE_MISSING', 'Sign-in was cancelled or no authorization code was returned. Start again from Connector.');
        const result = await this.transport.json('/connector/v1/token', { method: 'POST', body: { grant_type: 'authorization_code', client_id: 'wonderkid-connector', code: url.searchParams.get('code'), code_verifier: verifier, redirect_uri: pending.redirectUri } });
        requireConnector(this.pending === pending, 'AUTH_CALLBACK_INVALID');
        requireConnector(!expectedUserId || result.user?.id === expectedUserId, 'RECOVERY_ACCOUNT_MISMATCH', 'Sign in to the account that started this match.');
        const credential = await this.transport.storeToken(result);
        await this.onConnected(credential);
        response.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store', 'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'" });
        response.end("<!doctype html><html lang=\"en\"><meta charset=\"utf-8\"><title>Wonderkid connected</title><p>Your computer is connected to your Wonderkid account. You can return to the game tab.</p></html>");
        this.cancel();
      } catch (error) {
        const code = error.code ?? 'AUTH_EXCHANGE_FAILED';
        const message = {
          RECOVERY_ACCOUNT_MISMATCH: 'Sign in to the account that started this match.',
          AUTH_CODE_MISSING: 'Sign-in was cancelled or no authorization code was returned. Start again from Connector.',
          AUTH_CALLBACK_IN_PROGRESS: 'Connector is already completing this sign-in.',
          INVALID_INTENT: 'This browser link expired. Open a new link from Wonderkid Life.',
          INVALID_GRANT: 'This sign-in attempt expired or was already used. Start again from Connector.',
        }[code] ?? 'The connection could not be completed. Try again from the Connector window.';
        response.writeHead(400, { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' }); response.end(message);
        if (ownsCallback && this.pending === pending) {
          this.onFailure({ code, message, intentId }); this.cancel();
        }
      }
    });
    pending.server = server;
    try { await new Promise((resolve, reject) => { server.once('error', reject); server.listen(0, '127.0.0.1', resolve); }); }
    catch (error) { if (this.pending === pending) this.cancel(); throw error; }
    pending.redirectUri = `http://127.0.0.1:${server.address().port}/callback`;
    pending.timer = setTimeout(() => {
      this.onFailure({ code: 'AUTH_TIMED_OUT', message: 'Sign-in timed out. Start again from Connector.', intentId }); this.cancel();
    }, 5 * 60 * 1000); pending.timer.unref();
    const url = new URL('/connector/authorize', this.transport.origin);
    for (const [key, value] of Object.entries({ client_id: 'wonderkid-connector', redirect_uri: pending.redirectUri, code_challenge: challenge, code_challenge_method: 'S256', state, installation_id: this.installationId, device_name: this.deviceName, ...(intentId ? { intent: intentId } : {}) })) url.searchParams.set(key, value);
    return url.href;
  }
  cancel() { if (!this.pending) return; clearTimeout(this.pending.timer); this.pending.server?.close(); this.pending = null; }
}
