import { requireConnector } from './storage.mjs';
import { fileURLToPath } from 'node:url';
import { connectorPackageProof, readConnectorProofFiles } from '../shared/platform-protocol.mjs';

const installedRoot = fileURLToPath(new URL('../../', import.meta.url));

export function platformOrigin(value, allowLoopback = false) {
  const url = new URL(value);
  const local = ['127.0.0.1', '[::1]', 'localhost'].includes(url.hostname);
  requireConnector(!url.username && !url.password && !url.search && !url.hash && url.pathname === '/', 'INVALID_PLATFORM_ORIGIN');
  requireConnector(url.protocol === 'https:' || allowLoopback && local && url.protocol === 'http:', 'HTTPS_REQUIRED');
  return url.origin;
}

export class PlatformTransport {
  constructor({ origin, credentialStore, fetchImpl = fetch, allowLoopback = false, now = Date.now, connectorVersion, releaseId, packageRoot = installedRoot }) {
    this.origin = platformOrigin(origin, allowLoopback); this.store = credentialStore; this.fetch = fetchImpl; this.now = now; this.refreshing = null;
    this.releaseHeaders = {
      ...(connectorVersion ? { 'X-Wonderkid-Connector-Version': connectorVersion } : {}),
      ...(releaseId ? { 'X-Wonderkid-Connector-Release': releaseId } : {}),
    };
    this.packageRoot = packageRoot;
    this.credentialWrites = Promise.resolve();
  }
  async json(route, { method = 'GET', body, token, signal } = {}) {
    requireConnector(route.startsWith('/connector/') && !route.startsWith('//'), 'INVALID_CONNECTOR_ROUTE');
    const options = { method, redirect: 'error', signal: signal ?? AbortSignal.timeout(30000),
      headers: { Accept: 'application/json', ...this.releaseHeaders,
        ...(body === undefined ? {} : { 'Content-Type': 'application/json' }), ...(token ? { Authorization: 'Bearer ' + token } : {}) },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }) };
    const first = await this.fetch(this.origin + route, options);
    if (first.status !== 428) return this.readResponse(first);

    // Only a precondition sent before any server mutation can trigger a retry.
    const challenge = await this.readResponse(first, true);
    const version = this.releaseHeaders['X-Wonderkid-Connector-Version'];
    requireConnector(version && this.releaseHeaders['X-Wonderkid-Connector-Release'] &&
      typeof challenge?.nonce === 'string' && /^[a-f0-9]{64}$/.test(challenge.nonce), 'INVALID_CONNECTOR_CHALLENGE');
    options.signal.throwIfAborted();
    const files = await readConnectorProofFiles(this.packageRoot, version).catch(() => {
      throw Object.assign(new Error('Reinstall Wonderkid Connector to restore its application files.'), {code: 'CONNECTOR_PACKAGE_UNAVAILABLE'});
    });
    const headers = { ...options.headers, 'X-Wonderkid-Challenge': challenge.nonce,
      'X-Wonderkid-Proof': connectorPackageProof(challenge.nonce, files) };
    return this.readResponse(await this.fetch(this.origin + route, { ...options, headers }));
  }
  async readResponse(response, allowChallenge = false) {
    const text = await response.text(); requireConnector(text.length <= 64 * 1024 * 1024, 'PLATFORM_RESPONSE_TOO_LARGE');
    let data; try { data = JSON.parse(text); } catch { throw Object.assign(new Error("The platform returned an invalid response."), { code: 'INVALID_PLATFORM_RESPONSE' }); }
    if (allowChallenge && data?.code === 'CONNECTOR_CHALLENGE_REQUIRED') return data;
    if (!response.ok) throw Object.assign(new Error((typeof data?.error === 'string' ? data.error : data?.error?.message) ?? data?.message ?? "The platform request failed."), { code: data?.error?.code ?? data?.code ?? 'PLATFORM_ERROR', status: response.status });
    return data;
  }
  writeCredential(operation) {
    const write = this.credentialWrites.then(operation);
    this.credentialWrites = write.catch(() => {});
    return write;
  }
  storeToken(result, replacing) {
    requireConnector(typeof result.access_token === 'string' && typeof result.refresh_token === 'string' && result.deviceId && result.user?.id, 'INVALID_DEVICE_TOKEN');
    const credential = { ...result, origin: this.origin, expiresAt: this.now() + Number(result.expires_in) * 1000 };
    return this.writeCredential(async () => {
      if (replacing) {
        const current = await this.store.load();
        requireConnector(current?.origin === this.origin, 'DEVICE_NOT_CONNECTED');
        if (current.refresh_token !== replacing) return current;
      }
      await this.store.save(credential);
      return credential;
    });
  }
  clearToken() { return this.writeCredential(() => this.store.clear()); }
  async credential() {
    const current = await this.store.load();
    requireConnector(current && current.origin === this.origin, 'DEVICE_NOT_CONNECTED');
    if (current.expiresAt > this.now() + 30000) return current;
    if (!this.refreshing) this.refreshing = (async () => {
      const latest = await this.store.load();
      requireConnector(latest?.origin === this.origin, 'DEVICE_NOT_CONNECTED');
      if (latest.expiresAt > this.now() + 30000) return latest;
      try {
        const value = await this.json('/connector/v1/token', { method: 'POST', body: { grant_type: 'refresh_token', refresh_token: latest.refresh_token, client_id: 'wonderkid-connector' } });
        return await this.storeToken(value, latest.refresh_token);
      } catch (error) {
        const replacement = await this.store.load();
        if (replacement?.origin === this.origin && replacement.refresh_token !== latest.refresh_token) return replacement;
        throw error;
      }
    })().finally(() => { this.refreshing = null; });
    return this.refreshing;
  }
  async request(route, { credential, ...options } = {}) {
    credential ??= await this.credential();
    return this.json(route, { ...options, token: credential.access_token });
  }
}
