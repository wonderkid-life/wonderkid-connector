import { ConnectorJournal, canonical, objectHash, requireConnector as check } from './storage.mjs';
import { MATCH_CONTEXT_VERSION, projectConnectorCareer } from '../shared/connector-match-context.mjs';
import { PROTOCOL_VERSION, RULES_VERSION, COMMAND_KINDS, canonicalHash, resultPayloadHash, captureHash, publicBridgeRequest } from '../shared/platform-protocol.mjs';

export function publicDeviceStatus(status, connectorVersion) {
  const value = Object.fromEntries(['configured', 'gameProfileId', 'gameLabel', 'readyToPrepare', 'readyToLaunch', 'localMatchPending'].filter(k => status[k] !== undefined).map(k => [k, status[k]]));
  if (['closed', 'running', 'unknown'].includes(status.gameProcess)) value.gameProcess = status.gameProcess;
  value.checks = (status.checks ?? []).map(({ label, ok }) => ({ label, ok }));
  if(typeof status.capabilities?.highlights === 'boolean') value.capabilities = {highlights:status.capabilities.highlights};
  if (status.capabilities?.matchContextVersion === MATCH_CONTEXT_VERSION) {
    value.capabilities = { ...value.capabilities, matchContextVersion: MATCH_CONTEXT_VERSION };
  }
  if (status.capabilities?.bootAssignments === true) value.capabilities = { ...value.capabilities, bootAssignments: true };
  value.nativeReady = Boolean(status.configured && value.checks.length && value.checks.every(row => row.ok));
  if (status.request) value.request = Object.fromEntries(['requestId', 'fixtureId', 'homeName', 'awayName', 'controlledPlayerName', 'stale'].filter(k => status.request[k] !== undefined).map(k => [k, status.request[k]]));
  if (connectorVersion !== undefined) value.connectorVersion = connectorVersion;
  value.protocolVersion = PROTOCOL_VERSION; value.rulesVersion = RULES_VERSION;
  return value;
}

const stoppedProof = { nativeProcessStopped: true, noPendingCapture: true, noPendingResult: true, localSessionStopped: true };
const closedWithoutResult = session => ['cancelled', 'expired'].includes(session?.state);
const belongsTo = (entry, credential) => credential && entry.userId === credential.user.id && entry.deviceId === credential.deviceId;
const blockedResultErrors = new Set(['NOT_FOUND', 'MATCH_CLOSED', 'MATCH_NOT_PLAYING', 'RESULT_CONFLICT', 'RESULT_RECEIPT_HASH',
  'CLOUD_RECEIPT_PAYLOAD_MISMATCH', 'CLOUD_RECEIPT_BINDING_INVALID', 'REVISION_CONFLICT', 'RULES_UNSUPPORTED', 'REQUEST_MISMATCH']);
const mayArchiveResult = entry => entry.status === 'blocked' && ['NOT_FOUND', 'MATCH_CLOSED', 'MATCH_NOT_PLAYING'].includes(entry.errorCode);

export class ConnectorRuntime {
  constructor({ root, transport, adapter, connectorVersion, journal = new ConnectorJournal(root), now = Date.now, schedule = setTimeout, cancelSchedule = clearTimeout }) {
    Object.assign(this, { transport, adapter, connectorVersion, journal, now, schedule, cancelSchedule }); this.ticking = null; this.lastError = null; this.lastConnectedAt = null;
    this.nextSyncAt = 0; this.syncFailures = 0; this.fastUntil = now() + 60000; this.lastStatusHash = null;
    this.resultRetries = new Map();
  }
  async withNativeKeepalive(operation) {
    let stopped = false, timer, inFlight = null, controller = null;
    const schedule = () => {
      timer = this.schedule(async () => {
        timer = undefined;
        if (stopped) return;
        controller = new AbortController();
        // Empty status is an existing server heartbeat: it updates lastSeenAt
        // without overwriting readiness or command state. No native probe or
        // command polling runs concurrently with the owned native operation.
        inFlight = Promise.resolve().then(() => this.transport.request('/connector/v1/status', {
          method: 'POST', body: {}, signal: AbortSignal.any([controller.signal, AbortSignal.timeout(8000)]),
        })).then(() => { if (!stopped) this.lastConnectedAt = new Date(this.now()).toISOString(); }).catch(() => {});
        await inFlight; inFlight = null; controller = null;
        if (!stopped) schedule();
      }, 10000);
      timer?.unref?.();
    };
    schedule();
    try { return await operation(); }
    finally {
      stopped = true;
      if (timer !== undefined) this.cancelSchedule(timer);
      controller?.abort();
      // Drain cancellation before the terminal ACK. A keepalive failure never
      // changes native success/failure or makes the operation run again.
      await inFlight;
    }
  }
  async validate(command, allowExpired = false) {
    const credential = await this.transport.credential();
    check(command && command.protocolVersion === PROTOCOL_VERSION && command.rulesVersion === RULES_VERSION && COMMAND_KINDS.includes(command.kind), 'COMMAND_VERSION_UNSUPPORTED');
    check(typeof command.commandId === 'string' && /^[a-zA-Z0-9_-]{8,160}$/.test(command.commandId), 'COMMAND_ID_INVALID');
    check(command.deviceId === credential.deviceId && command.bindingGeneration === credential.bindingGeneration, 'COMMAND_DEVICE_MISMATCH');
    check(Number.isFinite(Date.parse(command.expiresAt)) && (allowExpired || Date.parse(command.expiresAt) > this.now()) && Date.parse(command.issuedAt) <= this.now() + 60000, 'COMMAND_EXPIRED');
    check(command.payload && command.matchSessionId && command.careerId && command.saveEpoch && Number.isSafeInteger(command.expectedRevision), 'COMMAND_MATCH_INVALID');
    if (command.kind === 'prepare-match') check(canonicalHash(command.payload.plan) === command.planFingerprint, 'COMMAND_PLAN_FINGERPRINT');
    return credential;
  }
  async ack(command, value) { return this.transport.request(`/connector/v1/commands/${encodeURIComponent(command.commandId)}/ack`, { method: 'POST', body: value }); }
  async command(command) {
    const hash = objectHash(command), state = await this.journal.load(), prior = state.commands[command.commandId];
    const credential = await this.validate(command, Boolean(prior?.ack || prior?.state === 'applying'));
    if (prior) {
      check(prior.hash === hash, 'COMMAND_REPLAY_CHANGED');
      if (prior.ack) return this.ack(command, prior.ack);
      if (prior.state === 'applying') {
      const recovered = await this.adapter.recoverCommand(command, { userId: credential.user.id });
      const ack = recovered ? { ...recovered, ...(recovered.deviceStatus ? { deviceStatus: publicDeviceStatus(recovered.deviceStatus, this.connectorVersion) } : {}) }
        : { status: 'failed', error: { code: 'COMMAND_OUTCOME_UNCERTAIN', message: "The previous operation's result could not be verified. Check the local connection." } };
      await this.journal.change(s => { s.commands[command.commandId].ack = ack; }); return this.ack(command, ack);
      }
    }
    if (!prior) await this.journal.change(s => { s.commands[command.commandId] = { hash, state: 'received' }; });
    await this.ack(command, { status: 'received' });
    // Recheck expiry and authorization after acknowledgement and before native writes.
    const current = await this.validate(command);
    check(current.user.id === credential.user.id, 'COMMAND_DEVICE_MISMATCH');
    await this.journal.change(s => { s.commands[command.commandId].state = 'applying'; });
    let ack;
    try {
      ack = await this.withNativeKeepalive(async () => {
        if (command.kind === 'prepare-match') return { status: 'prepared', ...await this.adapter.prepare(command, { userId: credential.user.id }) };
        if (command.kind === 'launch-match') return { ...await this.adapter.launch(command, { userId: credential.user.id }), status: 'launched' };
        check(false, 'COMMAND_VERSION_UNSUPPORTED');
      });
      if (ack.deviceStatus) ack.deviceStatus = publicDeviceStatus(ack.deviceStatus, this.connectorVersion);
      this.lastOperationError = null;
    } catch (error) {
      ack = { status: 'failed', error: { code: error.code ?? 'LOCAL_OPERATION_FAILED', message: "The local operation could not be completed. Check the Connector window." } };
      this.lastOperationError = this.lastError = { code: error.code ?? 'LOCAL_OPERATION_FAILED', message: error.message };
    }
    await this.journal.change(s => { s.commands[command.commandId].ack = ack; s.commands[command.commandId].state = 'finished'; });
    await this.ack(command, ack);
  }
  async stageCapture() {
    const result = await this.adapter.capture(); if (!result) return;
    const current = await this.adapter.load?.();
    const credential = current?.userId ? null : await this.transport.store.load();
    if (current?.userId) check(current.matchSessionId === result.matchSessionId, 'RESULT_SESSION_MISMATCH');
    const userId = current?.userId ?? credential?.user.id, deviceId = current?.deviceId ?? credential?.deviceId;
    const bindingGeneration = current?.bindingGeneration ?? credential?.bindingGeneration;
    check(userId && deviceId && Number.isSafeInteger(bindingGeneration), 'RESULT_BINDING_UNKNOWN');
    await this.journal.change(s => {
      const key = result.matchSessionId, hash = resultPayloadHash(result), old = s.results[key];
      check(!old || old.hash === hash, 'CONFLICTING_RESULT_OUTBOX');
      if (!old) s.results[key] = { hash, result, userId, deviceId, bindingGeneration, status: 'pending', createdAt: new Date(this.now()).toISOString() };
    });
  }
  async queuedResults() {
    return Object.entries((await this.journal.load()).results).filter(([, entry]) => !['delivered', 'archived'].includes(entry.status));
  }
  async flushResults({ credential, matchId, background = false } = {}) {
    const entries = await this.queuedResults();
    if (!entries.length) return;
    credential ??= await this.transport.credential();
    let firstError;
    for (const [id, entry] of entries) {
      if (!belongsTo(entry, credential) || entry.bindingGeneration !== credential.bindingGeneration || matchId && matchId !== id) continue;
      if (!matchId && entry.status === 'blocked' || background && this.now() < (this.resultRetries.get(id)?.at ?? 0)) continue;
      try {
        let response = entry.response;
        if (!response) {
          // A lost POST response must resolve to the same immutable receipt.
          const existing = await this.transport.request(`/connector/v1/match-sessions/${encodeURIComponent(id)}`, { credential });
          const committed = existing.receipt ? existing : await this.transport.request('/connector/v1/results', { method: 'POST', body: entry.result, credential });
          check(committed.receipt?.payloadHash === entry.hash && committed.receipt.captureSha256 === captureHash(entry.result.capture), 'RESULT_RECEIPT_HASH');
          response = { receipt: committed.receipt, context: projectConnectorCareer(committed.context ?? committed.career) };
          await this.journal.change(s => { s.results[id].response = response; s.results[id].status = 'cloud-committed'; });
        }
        await this.adapter.acceptCommit(entry.result, response, entry);
        await this.journal.change(s => {
          const row = s.results[id]; row.receipt = response.receipt; row.status = 'delivered'; row.deliveredAt = new Date(this.now()).toISOString(); delete row.errorCode;
        });
        this.resultRetries.delete(id);
      } catch (error) {
        firstError ??= error;
        if (blockedResultErrors.has(error.code)) {
          await this.journal.change(s => { s.results[id].status = 'blocked'; s.results[id].errorCode = error.code; });
          this.resultRetries.delete(id);
        } else {
          const attempts = (this.resultRetries.get(id)?.attempts ?? 0) + 1;
          this.resultRetries.set(id, { attempts, at: this.now() + Math.min(60000, 3000 * 2 ** Math.min(attempts - 1, 5)) });
        }
      }
    }
    if (firstError) throw firstError;
  }
  syncFailed() {
    this.syncFailures++;
    this.nextSyncAt = this.now() + Math.min(60000, 3000 * 2 ** Math.min(this.syncFailures - 1, 5));
  }
  async tick({ background = false } = {}) {
    if (this.userOperation) return;
    if (this.ticking) return this.ticking;
    this.ticking = (async () => {
      const tickStartedAt = this.now();
      // Native capture collection remains possible without internet. Tokens are
      // read locally here; refresh happens only while sending to the platform.
      let localError = null, deliveryError = null;
      try { await this.stageCapture(); } catch (error) { localError = error; }
      const stored = await this.transport.store.load();
      const pending = (await this.queuedResults()).filter(([, entry]) => belongsTo(entry, stored));
      const readyResult = pending.some(([id, entry]) => entry.status !== 'blocked' && entry.bindingGeneration === stored.bindingGeneration
        && (!background || this.now() >= (this.resultRetries.get(id)?.at ?? 0)));
      const cloudDue = !background || this.now() >= this.nextSyncAt || !this.syncFailures && readyResult;
      // A stopped game or failed native probe must never prevent durable result
      // delivery. Cloud receipt is persisted before native finalization is retried.
      if (cloudDue && readyResult) try { await this.flushResults({ background }); } catch (error) { deliveryError = error; }
      try { await this.adapter.poll(); } catch (error) { localError ??= error; }
      let deviceStatus;
      try { deviceStatus = publicDeviceStatus(await this.adapter.status(), this.connectorVersion); }
      catch (error) {
        localError ??= error;
        deviceStatus = publicDeviceStatus({ configured: false, readyToPrepare: false, readyToLaunch: false,
          checks: [{ label: 'Local game status', ok: false }] }, this.connectorVersion);
      }
      const current = await this.adapter.load?.();
      const activeMatchSessionId = current && !current.completed ? current.matchSessionId : null;
      const statusHash = objectHash({ deviceStatus, activeMatchSessionId });
      const changed = statusHash !== this.lastStatusHash;
      if (cloudDue || !this.syncFailures && changed) {
        try {
          const hasPending = pending.length > 0 && (await this.pending(stored)) > 0;
          const status = await this.transport.request('/connector/v1/status', { method: 'POST', body: { deviceStatus, activeMatchSessionId,
            includeCommands: true, reconcileUnprepared: !activeMatchSessionId && !hasPending && !localError,
            reconcileMissing: !activeMatchSessionId && !hasPending && !localError } });
          this.recoveryMatch = status?.recoveryMatch ?? null;
          if (status?.unpreparedMatchId) {
            try {
              const recovery = this.recoveryMatch?.id === status.unpreparedMatchId ? this.recoveryMatch : null;
              await this.adapter.verifyStopped({ planFingerprint: recovery?.planFingerprint });
              await this.transport.request(`/connector/v1/match-sessions/${encodeURIComponent(status.unpreparedMatchId)}/abandon`, { method: 'POST', body: {
                reason: 'unprepared-local-session', requestId: null, proof: stoppedProof,
              } });
              if (recovery) this.recoveryMatch = null;
            } catch (error) { localError ??= error; }
          }
          const response = status?.commands === undefined ? await this.transport.request('/connector/v1/commands') : status;
          check(Array.isArray(response.commands) && response.commands.length <= 32, 'INVALID_COMMAND_BATCH');
          for (const command of response.commands) await this.command(command);
          this.lastConnectedAt = new Date(this.now()).toISOString();
          this.syncFailures = 0; this.lastStatusHash = statusHash;
          if (changed || response.commands.length || hasPending) this.fastUntil = this.now() + 60000;
          const active = activeMatchSessionId || deviceStatus.localMatchPending || this.now() < this.fastUntil;
          // Local capture/probing still runs every three seconds. Only idle cloud
          // traffic slows down; twelve seconds stays within the presence lease.
          this.nextSyncAt = tickStartedAt + (active ? 3000 : 12000);
        } catch (error) { this.syncFailed(); throw error; }
      }
      if (deliveryError) throw deliveryError;
      if (localError) throw localError;
      if (!this.syncFailures) this.lastError = this.lastOperationError ?? null;
    })().catch(error => { this.lastError = { code: error.code ?? 'CONNECTION_FAILED', message: error.message }; throw error; }).finally(() => { this.ticking = null; });
    return this.ticking;
  }
  async pending(credential, matchId) {
    return (await this.queuedResults()).filter(([id, entry]) => (credential === undefined || belongsTo(entry, credential)) && (!matchId || matchId === id)).length;
  }
  async resultCounts(credential, matchId) {
    const entries = await this.queuedResults();
    const owned = entries.filter(([, entry]) => belongsTo(entry, credential));
    const blocked = owned.filter(([, entry]) => entry.status === 'blocked');
    return { pendingResults: owned.length, otherResults: entries.length - owned.length,
      pendingMatch: owned.some(([id]) => id === matchId), blockedResults: blocked.length, resultErrorCode: blocked[0]?.[1].errorCode,
      canArchiveResult: blocked.some(([id, entry]) => (!matchId || id === matchId) && mayArchiveResult(entry)) };
  }
  async userAction(fn) {
    check(!this.userOperation, 'CONNECTOR_OPERATION_BUSY', 'Another Connector action is still running. Try again in a moment.');
    this.userOperation = (async () => { await this.ticking?.catch(() => {}); return fn(); })();
    try { return await this.userOperation; } finally { this.userOperation = null; this.nextSyncAt = 0; this.fastUntil = this.now() + 60000; }
  }
  async rebindMatch(current, credential, entry, { detached = false } = {}) {
    const response = await this.transport.request(`/connector/v1/match-sessions/${encodeURIComponent(current.matchSessionId)}/recover`, { method: 'POST', body: {
      reason: 'local-user-recovery', requestId: current.request?.requestId ?? null, ...(current.request ? { request: publicBridgeRequest(current.request) } : {}), saveEpoch: current.career.saveEpoch,
      expectedRevision: current.request?.plan.binding.revision ?? current.career.revision, planFingerprint: canonicalHash(current.plan), ...(entry ? { payloadHash: entry.hash } : {}) }, credential });
    if (!detached && !closedWithoutResult(response?.session)) await this.adapter.rebind(credential);
    return response;
  }
  async recoverBinding() {
    return this.userAction(async () => {
      const credential = await this.transport.credential();
      let current = await this.adapter.load();
      const ownedQueue = (await this.queuedResults()).filter(([, entry]) => belongsTo(entry, credential));
      if ((!current || current.completed) && !ownedQueue.length && this.recoveryMatch?.deviceId === credential.deviceId) {
        const remote = await this.transport.request(`/connector/v1/match-sessions/${encodeURIComponent(this.recoveryMatch.id)}?restoreLocal=1`, { credential });
        const ack = (await this.journal.load()).commands[remote.prepareCommandId]?.ack;
        const knownRequest = remote.request ?? (ack?.status === 'prepared' ? ack.request : null);
        check(knownRequest, 'LOCAL_REQUEST_MISSING', 'Connector could not verify which local preparation belongs to this match.');
        await this.adapter.restoreMatch(remote, credential, knownRequest);
        current = await this.adapter.load();
      }
      const attached = current && !current.completed;
      let matchId, entry;
      if (attached) {
        check(belongsTo(current, credential), 'RECOVERY_ACCOUNT_MISMATCH', 'Sign in to the account that started this match.');
        await this.stageCapture();
        current = await this.adapter.load();
        matchId = current.matchSessionId;
        entry = (await this.journal.load()).results[matchId];
        if (!entry) {
          let remote;
          try { remote = await this.transport.request(`/connector/v1/match-sessions/${encodeURIComponent(matchId)}`, { credential }); }
          catch (error) { if (!['NOT_FOUND', 'MATCH_DEVICE_MISMATCH'].includes(error.code)) throw error; }
          if (remote?.receipt) {
            await this.adapter.completeFromReceipt(remote, credential);
            return { resultSynced: true };
          }
          if (closedWithoutResult(remote?.session)) {
            await this.adapter.verifyStopped();
            await this.adapter.abandon();
            return { resultSynced: false, matchClosed: true };
          }
          return { resultSynced: false };
        }
        check(belongsTo(entry, credential), 'RECOVERY_ACCOUNT_MISMATCH');
      } else {
        check(ownedQueue.length, 'NO_ACTIVE_LOCAL_MATCH', 'There is no pending match on this computer.');
        [matchId, entry] = ownedQueue.find(([, row]) => row.status !== 'blocked') ?? ownedQueue[0];
      }
      let response;
      if (attached && !entry.response || entry.bindingGeneration !== credential.bindingGeneration) {
        const request = entry.result?.request;
        const snapshot = attached ? current : { matchSessionId: matchId, request, plan: request?.plan, career: request?.plan?.binding };
        check(snapshot.plan && snapshot.career, 'RESULT_BINDING_UNKNOWN');
        response = await this.rebindMatch(snapshot, credential, entry, { detached: !attached });
        await this.journal.change(s => { s.results[matchId].bindingGeneration = credential.bindingGeneration; });
      }
      await this.flushResults({ credential, matchId });
      this.lastOperationError = this.lastError = null;
      return { ...response, resultSynced: true };
    });
  }
  async abandon() {
    return this.userAction(async () => {
      const credential = await this.transport.credential();
      let current = await this.adapter.load();
      if (!current || current.completed) {
        const match = this.recoveryMatch;
        check(match?.deviceId === credential.deviceId, 'NO_ACTIVE_LOCAL_MATCH', 'There is no pending match on this computer.');
        check(!await this.pending(credential, match.id), 'RESULT_PENDING_CANNOT_ABANDON', 'A recorded result is waiting to sync. Choose Sync saved result.');
        await this.adapter.verifyStopped({ requestId: match.requestId, planFingerprint: match.planFingerprint });
        await this.transport.request(`/connector/v1/match-sessions/${encodeURIComponent(match.id)}/abandon`, { method: 'POST', body: {
          requestId: match.requestId, planFingerprint: match.planFingerprint, reason: 'missing-local-session', proof: stoppedProof,
        } });
        this.recoveryMatch = this.lastOperationError = this.lastError = null;
        return;
      }
      check(current.userId === credential.user.id && current.deviceId === credential.deviceId, 'RECOVERY_ACCOUNT_MISMATCH', 'Sign in to the account that started this match.');
      await this.stageCapture(); check(!await this.pending(credential, current.matchSessionId), 'RESULT_PENDING_CANNOT_ABANDON', 'A recorded result is waiting to sync. Choose Sync saved result.');
      current = await this.adapter.load();
      await this.adapter.verifyStopped();
      const route = `/connector/v1/match-sessions/${encodeURIComponent(current.matchSessionId)}`;
      let remote;
      try {
        if (current.bindingGeneration !== credential.bindingGeneration) remote = await this.rebindMatch(current, credential);
        if (!closedWithoutResult(remote?.session)) remote = await this.transport.request(route);
      } catch (error) {
        if (error.code !== 'NOT_FOUND') throw error;
      }
      check(!remote?.receipt, 'RESULT_COMMITTED', 'This match is already saved. Check for a saved result to finish syncing.');
      if (remote && !closedWithoutResult(remote.session)) {
        await this.transport.request(`${route}/abandon`, { method: 'POST', body: {
          requestId: current.request?.requestId ?? remote.session?.requestId ?? null, ...(current.request ? { request: publicBridgeRequest(current.request) } : {}), reason: 'local-user-cancelled',
          proof: stoppedProof } });
      }
      await this.adapter.abandon();
      this.lastOperationError = this.lastError = null;
    });
  }
  async archiveLocalMatch() {
    return this.userAction(async () => {
      const current = await this.adapter.load();
      check(current && !current.completed, 'NO_ACTIVE_LOCAL_MATCH');
      await this.stageCapture();
      await this.adapter.verifyInactive();
      await this.adapter.archiveMatch();
      this.lastOperationError = this.lastError = null;
    });
  }
  async archiveBlockedResult() {
    return this.userAction(async () => {
      const credential = await this.transport.credential(), local = await this.adapter.load();
      const active = local && !local.completed ? local : null;
      const [id] = (await this.queuedResults()).find(([matchId, entry]) => belongsTo(entry, credential)
        && (!active || matchId === active.matchSessionId) && mayArchiveResult(entry)) ?? [];
      check(id, 'RESULT_ARCHIVE_UNAVAILABLE');
      let remote;
      try { remote = await this.transport.request(`/connector/v1/match-sessions/${encodeURIComponent(id)}`, { credential }); }
      catch (error) { if (error.code !== 'NOT_FOUND') throw error; }
      check(!remote || !remote.receipt && closedWithoutResult(remote.session), 'RESULT_ARCHIVE_UNAVAILABLE',
        'This result can still be recovered through Wonderkid Life. Try syncing it again.');
      await this.adapter.verifyInactive();
      if (active) await this.adapter.archiveMatch();
      await this.journal.change(s => { s.results[id].status = 'archived'; s.results[id].archivedAt = new Date(this.now()).toISOString(); });
      this.resultRetries.delete(id);
      this.lastOperationError = this.lastError = null;
    });
  }
}
