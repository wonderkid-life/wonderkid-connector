import path from 'node:path';
import { execFile } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import fs from 'node:fs/promises';
import { atomicJson, readJson, requireConnector } from './storage.mjs';

const run = promisify(execFile);
const helperName = 'WonderkidSessionHelper.exe';
const bundledHelper = fileURLToPath(new URL('../../runtime/' + helperName, import.meta.url));
const helperSource = fileURLToPath(new URL('../../installer/WonderkidCredential.cs', import.meta.url));

export class WindowsCredentialStore {
  constructor(root, { protect, unprotect } = {}) {
    this.filename = path.join(root, 'device-credential.json');
    this.protect = protect ?? (text => this.dpapi('Protect', text));
    this.unprotect = unprotect ?? (text => this.dpapi('Unprotect', text));
  }
  async helper() {
    if (await fs.stat(bundledHelper).then(x => x.isFile(), () => false)) return bundledHelper;
    // Source checkout only: compile a direct Windows DPAPI helper without changing PowerShell policy.
    const output = path.join(path.dirname(this.filename), 'runtime', helperName);
    await fs.mkdir(path.dirname(output), { recursive: true });
    await run(path.join(process.env.WINDIR ?? 'C:/Windows', 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'),
      ['/nologo', '/target:exe', '/platform:x64', '/reference:System.Security.dll', '/out:' + output, helperSource], { windowsHide: true, timeout: 30000 });
    return output;
  }
  async dpapi(operation, input) {
    requireConnector(process.platform === 'win32', 'WINDOWS_CREDENTIAL_STORE_REQUIRED');
    this.helperPromise ??= this.helper(); const helper = await this.helperPromise;
    // Secrets travel over anonymous stdin, not command-line arguments or environment.
    return new Promise((resolve, reject) => {
      const child = execFile(helper, [operation],
        { windowsHide: true, timeout: 15000, maxBuffer: 1024 * 1024 }, (error, stdout) => error ? reject(Object.assign(new Error("The Windows credential store could not be opened."), { code: 'CREDENTIAL_STORE_FAILED' })) : resolve(stdout.trim()));
      child.stdin.end(input);
    });
  }
  async save(value) {
    const ciphertext = await this.protect(JSON.stringify(value));
    await atomicJson(this.filename, { schemaVersion: 1, protection: 'Windows-DPAPI-CurrentUser', ciphertext });
  }
  async load() {
    const stored = await readJson(this.filename);
    if (!stored) return null;
    requireConnector(stored.protection === 'Windows-DPAPI-CurrentUser' && typeof stored.ciphertext === 'string', 'CREDENTIAL_FORMAT_INVALID');
    return JSON.parse(await this.unprotect(stored.ciphertext));
  }
  async clear() { await atomicJson(this.filename, { schemaVersion: 1, protection: 'Windows-DPAPI-CurrentUser', ciphertext: await this.protect('null') }); }
}
