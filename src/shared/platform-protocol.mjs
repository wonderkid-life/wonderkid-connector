import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import path from 'node:path';

export const PROTOCOL_VERSION = 1;
export const RULES_VERSION = 'wonderkid-0.4.0';
export const CONNECTOR_CLIENT_ID = 'wonderkid-connector';
export const COMMAND_KINDS = Object.freeze(['prepare-match', 'launch-match']);
export const ACTIVE_MATCH_STATES = Object.freeze(['requested', 'preparing', 'ready', 'launching', 'playing', 'result-pending', 'blocked']);

// Fixed core files only. A server challenge can never select a local path.
export function connectorProofFiles(version) {
  return [
    'Wonderkid Connector.exe',
    version === '0.1.10' ? 'runtime/WonderkidCredential.exe' : 'runtime/WonderkidSessionHelper.exe',
    'connector.mjs',
    'src/shared/platform-protocol.mjs',
    'src/connector/auth.mjs',
    version === '0.1.10' ? 'src/connector/career-window-return.mjs' : 'src/bridge/executable-identity.mjs',
    'src/connector/credentials.mjs',
    'src/connector/features.mjs',
    'src/connector/host.mjs',
    'src/connector/install-tracker.mjs',
    'src/connector/local-ui.mjs',
    'src/connector/native-adapter.mjs',
    'src/connector/runtime.mjs',
    'src/connector/storage.mjs',
    'src/connector/transport.mjs',
  ];
}

export async function readConnectorProofFiles(root, version) {
  return Promise.all(connectorProofFiles(version).map(file => readFile(path.join(root, file))));
}

// This checks possession of the package bytes. It cannot attest the running process.
export function connectorPackageProof(nonce, files) {
  const hash = createHash('sha256').update(Buffer.from(nonce, 'hex'));
  const length = Buffer.alloc(4);
  for (const file of files) {
    length.writeUInt32BE(file.length);
    hash.update(length).update(file);
  }
  return hash.digest('hex');
}

// JSON objects are canonicalized by key; arrays retain order. This is an
// integrity/deduplication representation, never an authentication mechanism.
export function canonicalJson(value) {
  if (value === null || typeof value !== 'object') {
    if (typeof value === 'number' && !Number.isFinite(value)) throw new TypeError('Non-finite JSON number');
    const json = JSON.stringify(value);
    if (json === undefined) throw new TypeError('Value is not JSON');
    return json;
  }
  if (Array.isArray(value)) return '[' + value.map(canonicalJson).join(',') + ']';
  return '{' + Object.keys(value).sort().map(key => JSON.stringify(key) + ':' + canonicalJson(value[key])).join(',') + '}';
}
export const canonicalHash = value => createHash('sha256').update(canonicalJson(value)).digest('hex');
export const captureHash = capture => canonicalHash(capture);
export const resultPayloadHash = ({ matchSessionId, request, capture, ready }) => canonicalHash({ matchSessionId, request, capture, ready });
export function publicBridgeRequest(request) {
  return Object.fromEntries(['schemaVersion', 'requestId', 'gameProfileId', 'nativeBuild', 'createdAt', 'plan', 'receipt']
    .filter(key => request[key] !== undefined).map(key => [key, structuredClone(request[key])]));
}
