import fs from 'node:fs/promises';
import path from 'node:path';
import { NativeFootballLifeBridge } from '../bridge/native-football-life.mjs';
import { validateDeliveredMatchPlan } from '../bridge/delivered-match-plan.mjs';
import { validateCapture, validateRequest } from '../bridge/native-protocol.mjs';
import { gameProfile } from '../bridge/game-profiles.mjs';
import { projectConnectorCareer, MATCH_CONTEXT_VERSION } from '../shared/connector-match-context.mjs';
import { atomicJson, readJson, objectHash, requireConnector as check } from './storage.mjs';
import { captureHash, resultPayloadHash, publicBridgeRequest } from '../shared/platform-protocol.mjs';
import { beginInstallTracking } from './install-tracker.mjs';

export const publicRequest = publicBridgeRequest;
const CONNECTOR_GAME_PROFILE = 'fl27';
const selectGame = 'Select your SP Football Life 2027 folder containing FL_2027.exe.';

// Keep the plan once on disk. Older snapshots stored a full career alongside it.
function matchContext(snapshot) {
  const career = snapshot?.career;
  if (!career || career.phase !== 'preparation' || !snapshot.plan) return career ?? null;
  return { ...career, matchPlan: snapshot.plan, matchPlanFingerprint: snapshot.planFingerprint ?? objectHash(snapshot.plan) };
}

function commandContext(command, career, plan) {
  check(command.gameProfileId === CONNECTOR_GAME_PROFILE && command.nativeBuild === gameProfile(CONNECTOR_GAME_PROFILE).nativeBuild,
    'GAME_PROFILE_MISMATCH', selectGame);
  check(career.id === command.careerId && career.saveEpoch === command.saveEpoch && career.revision === command.expectedRevision,
    'CLOUD_SNAPSHOT_BINDING');
  check(command.fixtureId === plan?.binding?.fixtureId && command.planFingerprint, 'CLOUD_PLAN_MISMATCH');
  const context = matchContext({ career, plan, planFingerprint: command.planFingerprint });
  validateDeliveredMatchPlan(context, plan);
  // The compact career contains played fixtures only. Its current week and club
  // directory still identify the scheduled teams and the controlled player.
  check(plan.binding.date === career.date && command.fixtureId === `s${career.season}-r${career.round}-${plan.home.id}-${plan.away.id}`
    && [plan.home, plan.away].every(team => career.world.clubs.some(club => club.id === team.id && club.name === team.name))
    && plan.controlledPlayer.logicalId === `career:${career.id}:player`, 'CLOUD_FIXTURE_MISMATCH');
  return context;
}

function matchesPreparation(snapshot, command, userId) {
  return snapshot && !snapshot.completed && snapshot.matchSessionId === command.matchSessionId && userId
    && snapshot.userId === userId && snapshot.deviceId === command.deviceId && snapshot.bindingGeneration === command.bindingGeneration
    && snapshot.career.id === command.careerId && snapshot.career.saveEpoch === command.saveEpoch
    && snapshot.career.revision === command.expectedRevision && snapshot.plan.binding.fixtureId === command.fixtureId
    && (snapshot.planFingerprint ?? objectHash(snapshot.plan)) === command.planFingerprint;
}

function matchesRequest(request, command) {
  return request?.gameProfileId === CONNECTOR_GAME_PROFILE && request.nativeBuild === command.nativeBuild
    && objectHash(request.plan) === command.planFingerprint
    && (command.kind === 'prepare-match' || request.requestId === command.payload.requestId);
}

export class NativeMatchAdapter {
  constructor({ root, projectRoot, pythonPath, themeRoot, bridge } = {}) {
    this.root = path.resolve(root); this.projectRoot = path.resolve(projectRoot); this.snapshotFile = path.join(root, 'match-snapshot.json');
    const bridgeDir = path.join(root, 'football-life');
    this.bridge = bridge ?? new NativeFootballLifeBridge({ stateDir: bridgeDir, projectRoot, pythonPath, themeRoot,
      requiredMatchProfileId: CONNECTOR_GAME_PROFILE });
  }
  async load() { return readJson(this.snapshotFile); }
  async loadCareer() { return matchContext(await this.load()); }
  async configure(gameDir) { return this.bridge.configure(gameDir, await this.loadCareer(), CONNECTOR_GAME_PROFILE); }
  async configuredGame(requireSupportedBuild = true) {
    const game = await this.bridge.config(CONNECTOR_GAME_PROFILE);
    check(game?.gameDir && game.gameProfileId === CONNECTOR_GAME_PROFILE, 'GAME_NOT_CONFIGURED', selectGame);
    if (requireSupportedBuild) check(!game.unsupportedGameRelease, 'UNSUPPORTED_GAME_RELEASE', game.unsupportedGameRelease);
    return game;
  }
  async status() {
    const current = await this.load(), career = matchContext(current);
    const status = await this.bridge.getStatus(career, CONNECTOR_GAME_PROFILE);
    return { ...status, localMatchPending: Boolean(current && !current.completed),
      capabilities: { highlights: false, matchContextVersion: MATCH_CONTEXT_VERSION, bootAssignments: true } };
  }
  async gameRunning() {
    // An older installation may still be running when the player changes folders or recovers a result.
    const config = this.bridge.savedGameFolder ? await this.bridge.savedGameFolder() : await this.bridge.config();
    return Boolean(config && await this.bridge.isGameRunning(config.gameDir));
  }
  async busy() {
    const current = await this.load();
    return Boolean(current && !current.completed || await this.gameRunning());
  }
  async prepare(command, { userId } = {}) {
    const career = projectConnectorCareer(command.payload.context ?? command.payload.career);
    const plan = command.payload.plan;
    const context = commandContext(command, career, plan);
    const old = await this.load();
    check(!old || old.completed || old.matchSessionId === command.matchSessionId, 'CONNECTOR_MATCH_BUSY');
    const game = await this.configuredGame();
    if (old?.matchSessionId === command.matchSessionId) {
      check(matchesPreparation(old, command, userId), 'CLOUD_SNAPSHOT_BINDING');
      if (old.request) {
        check(old.request.gameProfileId === CONNECTOR_GAME_PROFILE, 'GAME_PROFILE_MISMATCH', selectGame);
        check(matchesRequest(old.request, command), 'PREPARED_CLOUD_PLAN_MISMATCH');
        return { request: publicRequest(validateRequest(old.request)), deviceStatus: await this.status() };
      }
    }
    const finishTracking = await beginInstallTracking(this.root, game.gameDir);
    const snapshot = { matchSessionId: command.matchSessionId, userId, deviceId: command.deviceId, bindingGeneration: command.bindingGeneration,
      career, plan, planFingerprint: command.planFingerprint, completed: false, previousRequestId: old?.request?.requestId ?? old?.previousRequestId };
    // loadCareer keeps the exact snapshot stable across long extraction/native calls.
    let request;
    try {
      await atomicJson(this.snapshotFile, snapshot);
      try { await this.bridge.prepare(context); }
      finally {
        request = await this.savedRequest(snapshot);
        if (!request) {
          if (old) await atomicJson(this.snapshotFile, old); else await fs.unlink(this.snapshotFile);
        }
      }
    } finally { await finishTracking(); }
    check(matchesRequest(request, command), 'PREPARED_CLOUD_PLAN_MISMATCH');
    return { request: publicRequest(validateRequest(request)), deviceStatus: await this.status() };
  }
  async launch(command, { userId } = {}) {
    const current = await this.load();
    check(current?.request, 'LAUNCH_SESSION_MISMATCH');
    check(current.request.gameProfileId === CONNECTOR_GAME_PROFILE, 'GAME_PROFILE_MISMATCH', selectGame);
    check(matchesPreparation(current, command, userId) && matchesRequest(current.request, command), 'LAUNCH_SESSION_MISMATCH');
    commandContext(command, current.career, current.plan);
    validateRequest(current.request);
    await this.configuredGame();
    const result = await this.bridge.launch(current.request.requestId, () => this.loadCareer());
    await atomicJson(this.snapshotFile, { ...current, launched: true });
    return { ...result, deviceStatus: await this.status() };
  }
  async recoverCommand(command, { userId } = {}) {
    const current = await this.load();
    if (command.gameProfileId !== CONNECTOR_GAME_PROFILE || !matchesPreparation(current, command, userId)) return null;
    const game = await this.bridge.config(CONNECTOR_GAME_PROFILE);
    if (game?.gameProfileId !== CONNECTOR_GAME_PROFILE) return null;
    if (command.kind === 'prepare-match') {
      const request = await this.savedRequest(current);
      if (matchesRequest(request, command)) {
        return { status: 'prepared', request: publicRequest(validateRequest(request)), deviceStatus: await this.status() };
      }
    }
    // An uncertain launch is never repeated. A committed launch record is safe to ACK again.
    if (command.kind === 'launch-match' && current.launched && matchesRequest(current.request, command)) return { status: 'launched', deviceStatus: await this.status() };
    return null;
  }
  async savedRequest(current) {
    if (current.request) return current.request;
    const matchesPlan = candidate => candidate && candidate.requestId !== current.previousRequestId && objectHash(candidate.plan) === objectHash(current.plan);
    const request = await this.bridge.active(await this.bridge.config());
    if (!matchesPlan(request)) return null;
    await atomicJson(this.snapshotFile, { ...current, request });
    return request;
  }
  async capture() {
    const current = await this.load(); if (!current || current.completed) return null;
    const request = await this.savedRequest(current); if (!request) return null;
    let captured = null;
    // Reuse all existing duplicate/conflicting-capture and plan checks without committing locally.
    const stop = Object.assign(new Error('Result transferred to Connector outbox.'), { code: 'CONNECTOR_CAPTURE_STAGED' });
    try { await this.bridge.consumeNativeResult(matchContext(current), async prepared => { captured = prepared; throw stop; }, request); }
    catch (error) { if (error !== stop) throw error; }
    if (!captured) return null;
    return { matchSessionId: current.matchSessionId, request: publicRequest(captured.request), capture: captured.capture, ready: captured.ready };
  }
  async acceptCommit(result, response, entry) {
    const current = await this.load();
    const { receipt } = response;
    const career = projectConnectorCareer(response.context ?? response.career);
    if (current?.matchSessionId !== result.matchSessionId) {
      const { request } = result, binding = request.plan.binding;
      check(entry && receipt?.matchSessionId === result.matchSessionId && receipt.requestId === request.requestId
        && receipt.captureId === result.capture.captureId && receipt.deviceId === entry.deviceId && receipt.careerId === career.id
        && binding.careerId === career.id && binding.saveEpoch === career.saveEpoch && receipt.saveEpoch === career.saveEpoch
        && career.revision === receipt.committedRevision && career.revision > binding.revision, 'CLOUD_RECEIPT_BINDING_INVALID');
      check(receipt.captureSha256 === captureHash(result.capture) && receipt.payloadHash === resultPayloadHash(result), 'CLOUD_RECEIPT_PAYLOAD_MISMATCH');
      validateCapture(request, result.capture, result.ready);
      // An older receipt must not overwrite the snapshot of a different match.
      return;
    }
    check(receipt?.matchSessionId === current.matchSessionId && receipt.requestId === current.request.requestId && receipt.captureId === result.capture.captureId
      && receipt.careerId === current.career.id && receipt.deviceId === current.deviceId && receipt.saveEpoch === current.career.saveEpoch
      && career?.id === current.career.id && career.saveEpoch === current.career.saveEpoch && career.revision === receipt.committedRevision
      && career.revision > current.request.plan.binding.revision, 'CLOUD_RECEIPT_BINDING_INVALID');
    check(receipt.captureSha256 === captureHash(result.capture) && receipt.payloadHash === resultPayloadHash(result), 'CLOUD_RECEIPT_PAYLOAD_MISMATCH');
    validateCapture(current.request, result.capture, result.ready);
    if (current.completed) { check(current.commitId === receipt.commitId, 'CLOUD_COMMIT_CHANGED'); return; }
    // Persist the accepted result before allowing Exit Game.
    const completed = { ...current, career, completed: true, commitId: receipt.commitId, committedCaptureId: receipt.captureId };
    await atomicJson(this.snapshotFile, completed);
  }
  async rebind(credential) {
    const current = await this.load(); check(current?.userId === credential.user.id && current.deviceId === credential.deviceId, 'RECOVERY_ACCOUNT_MISMATCH');
    await atomicJson(this.snapshotFile, { ...current, bindingGeneration: credential.bindingGeneration });
  }
  async restoreMatch(remote, credential, knownRequest) {
    const current = await this.load();
    check(!current || current.completed, 'CONNECTOR_MATCH_BUSY');
    const { session, request, plan, bindingGeneration } = remote;
    const career = projectConnectorCareer(remote.context ?? remote.career);
    check(session.deviceId === credential.deviceId && career.id === session.careerId && session.requestId === (request?.requestId ?? null)
      && plan.binding.saveEpoch === career.saveEpoch && plan.binding.revision === career.revision, 'RECOVERY_MISMATCH');
    const local = await this.findLocalRequest({ requestId: knownRequest.requestId });
    check(local && objectHash(publicRequest(local)) === objectHash(knownRequest) && objectHash(local.plan) === objectHash(plan), 'LOCAL_REQUEST_MISSING',
      'Connector could not find the prepared files for this match on this computer.');
    await atomicJson(this.snapshotFile, { matchSessionId: session.id, userId: credential.user.id, deviceId: credential.deviceId,
      bindingGeneration, career, plan, planFingerprint: objectHash(plan), request: local, completed: false,
      launched: ['launching', 'playing', 'result-pending'].includes(session.state) });
  }
  async findLocalRequest({ requestId, planFingerprint }) {
    const config = await this.bridge.config();
    const active = await this.bridge.active(config);
    if (active && active.gameDir === config?.gameDir
      && (requestId ? active.requestId === requestId : objectHash(active.plan) === planFingerprint)) return active;
  }
  async completeFromReceipt(remote, credential) {
    const current = await this.load();
    const { session, receipt } = remote;
    const career = projectConnectorCareer(remote.context ?? remote.career);
    check(current && !current.completed && current.userId === credential.user.id && current.deviceId === credential.deviceId
      && session.state === 'completed' && receipt.matchSessionId === current.matchSessionId && session.id === current.matchSessionId
      && receipt.requestId === current.request?.requestId && receipt.careerId === current.career.id && receipt.deviceId === current.deviceId
      && career.id === current.career.id && receipt.saveEpoch === current.career.saveEpoch && career.saveEpoch === receipt.saveEpoch
      && career.revision === receipt.committedRevision && career.revision > current.request.plan.binding.revision, 'CLOUD_RECEIPT_BINDING_INVALID');
    await atomicJson(this.snapshotFile, { ...current, career, completed: true, commitId: receipt.commitId,
      committedCaptureId: receipt.captureId });
  }
  async verifyInactive() {
    check(!await this.gameRunning(), 'GAME_STILL_RUNNING', 'Football Life is still running. Close it and try again. If the window is hidden, check Task Manager.');
  }
  async verifyStopped({ requestId, planFingerprint } = {}) {
    if (!requestId && planFingerprint) {
      const matching = await this.findLocalRequest({ planFingerprint });
      const current = await this.load();
      check(!matching || current?.completed && matching.requestId === current.request?.requestId,
        'LOCAL_REQUEST_AVAILABLE', 'Connector found a prepared match. Check for a saved result before cancelling.');
    }
    await this.verifyInactive();
    if (requestId) check(!await this.bridge.hasCaptureArtifacts(requestId), 'NATIVE_CAPTURE_PENDING', 'A saved result was found in Football Life. Recover it before cancelling this match.');
    check(!await this.capture(), 'NATIVE_CAPTURE_PENDING', 'A recorded result was found. Check for a saved result to sync it.');
  }
  async abandon() { const current = await this.load(); await atomicJson(this.snapshotFile, { ...current, completed: true, abandoned: true }); }
  async archiveMatch() {
    const current = await this.load();
    check(current && !current.completed && /^[a-zA-Z0-9_-]{8,120}$/.test(current.matchSessionId), 'NO_ACTIVE_LOCAL_MATCH');
    const filename = path.join(this.root, 'match-archive', `${current.matchSessionId}.json`);
    await atomicJson(filename, current);
    await atomicJson(this.snapshotFile, { ...current, completed: true, archived: true });
  }
  async poll() {
    const current = await this.load();
    const requestId = current?.request?.requestId;
    if (!current?.completed || !current.commitId || !requestId || current.abandoned || !this.bridge.allowResultExitAfterCommit) return;
    await this.bridge.allowResultExitAfterCommit(requestId);
  }
}
