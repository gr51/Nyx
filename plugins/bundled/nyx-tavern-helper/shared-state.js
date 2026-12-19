// @nyx-sandbox-bridge-module
// 协调同页面所有作者帧的公开会话事务，统一修订、同步镜像广播和保存屏障。
export function createSharedStateClient({seed, request, check, fail, clone}) {
  const own = (value, key) => Object.prototype.hasOwnProperty.call(value, key);
  const validate = snapshot => {
    if (!Number.isSafeInteger(snapshot?.revision) || snapshot.revision < 0 || !snapshot.variables ||
        typeof snapshot.variables !== 'object' || Array.isArray(snapshot.variables)) fail('invalid_response');
    if (!Number.isSafeInteger(snapshot.presetCatalogRevision) || snapshot.presetCatalogRevision < 0) fail('invalid_response');
    for (const key of ['scopeRevisions', 'scopeOwners']) {
      if (snapshot[key] != null && (typeof snapshot[key] !== 'object' || Array.isArray(snapshot[key]))) fail('invalid_response');
    }
    if (Object.values(snapshot.scopeRevisions ?? {}).some(revision => !Number.isSafeInteger(revision) || revision < 0)) fail('invalid_response');
    const scopedKeys = new Set([...Object.keys(snapshot.variables), ...Object.keys(snapshot.scopeRevisions ?? {}),
      ...Object.keys(snapshot.scopeOwners ?? {})].filter(key => key === 'preset' || key.startsWith('script:') || key.startsWith('extension:')));
    for (const key of scopedKeys) {
      const exists = own(snapshot.variables, key), owner = snapshot.scopeOwners?.[key], values = snapshot.variables[key];
      if (exists !== own(snapshot.scopeRevisions ?? {}, key) || exists !== own(snapshot.scopeOwners ?? {}, key) ||
          exists && (typeof owner !== 'string' || !owner || owner.length > 1024 || !values || typeof values !== 'object' || Array.isArray(values))) fail('invalid_response');
      if (key.startsWith('extension:') && owner !== key) fail('invalid_response');
    }
    return snapshot;
  };
  const characterOwner = snapshot => snapshot.context?.characterId ?? snapshot.context?.characterAvatar ?? null;
  const scopeChanged = (previous, next, key) => previous.scopeOwners?.[key] !== next.scopeOwners?.[key];
  const presetChanged = (previous, next) => scopeChanged(previous, next, 'preset');
  const selectionChanged = (previous, next) => presetChanged(previous, next) || previous.presetCatalogRevision !== next.presetCatalogRevision;
  const regresses = (previous, next) => next.revision < previous.revision || next.presetCatalogRevision < previous.presetCatalogRevision ||
    presetChanged(previous, next) && next.revision === previous.revision && next.presetCatalogRevision === previous.presetCatalogRevision ||
    Object.entries(previous.scopeRevisions ?? {}).some(([key, revision]) =>
      !scopeChanged(previous, next, key) && next.scopeRevisions?.[key] !== undefined && next.scopeRevisions[key] < revision);
  const advanced = (previous, next) => next.revision > previous.revision || selectionChanged(previous, next) ||
    characterOwner(previous) !== characterOwner(next) ||
    Number(next.buttonEventSerial ?? 0) > Number(previous.buttonEventSerial ?? 0) ||
    Object.entries(next.scopeRevisions ?? {}).some(([key, revision]) => scopeChanged(previous, next, key) || revision > (previous.scopeRevisions?.[key] ?? -1)) ||
    Object.keys(previous.scopeRevisions ?? {}).some(key => !own(next.scopeRevisions ?? {}, key));
  const snapshotFrom = (previous, value) => {
    const next = validate({...previous, ...clone(value)});
    for (const [key, revision] of Object.entries(previous.scopeRevisions ?? {})) {
      if (!scopeChanged(previous, next, key) && next.scopeRevisions?.[key] < revision) {
        next.variables[key] = clone(previous.variables[key]);
        next.scopeRevisions = {...next.scopeRevisions, [key]: revision};
        next.scopeOwners = {...next.scopeOwners, [key]: previous.scopeOwners?.[key]};
      }
    }
    return next;
  };
  validate(seed);
  const identity = window.NyxSandbox?.context;
  if (!identity) fail('unavailable');
  let host = window;
  try { if (window.parent?.document) host = window.parent; } catch (_) {}
  const key = Symbol.for('nyx.helper.state.coordinator.v2');
  if (!host[key]) Object.defineProperty(host, key, {value: new Map(), configurable: true});
  const registry = host[key], id = JSON.stringify([identity.sessionId, identity.cardId, identity.protocol]);
  let shared = registry.get(id), seeded = false;
  const joinExisting = !!shared;
  if (!shared) {
    shared = {snapshot: clone(seed), owners: new Set(), tail: Promise.resolve(), fault: null, presetEpoch: 0,
      characterEpoch: 0, scopeEpochs: new Map()};
    registry.set(id, shared);
  }
  shared.presetEpoch ??= 0; shared.characterEpoch ??= 0; shared.scopeEpochs ??= new Map();
  const accept = (next, ownPresetWrite = false) => {
    if (presetChanged(shared.snapshot, next) || selectionChanged(shared.snapshot, next) && !ownPresetWrite) shared.presetEpoch++;
    if (characterOwner(shared.snapshot) !== characterOwner(next)) shared.characterEpoch++;
    for (const key of new Set([...Object.keys(shared.snapshot.scopeOwners ?? {}), ...Object.keys(next.scopeOwners ?? {})])) {
      if (scopeChanged(shared.snapshot, next, key)) shared.scopeEpochs.set(key, (shared.scopeEpochs.get(key) ?? 0) + 1);
    }
    shared.snapshot = next;
  };
  // 首帧刚用同一份 seed 创建镜像，只有后续帧才需要合并修订。
  if (joinExisting) {
    const nextSeed = snapshotFrom(shared.snapshot, seed);
    if (!regresses(shared.snapshot, nextSeed) && advanced(shared.snapshot, nextSeed)) {
      accept(nextSeed); shared.fault = null; seeded = true;
    }
  }
  const owner = {receive: null, live: true};
  shared.owners.add(owner);
  const live = () => { check(); if (!owner.live) fail('stale_context'); };
  const publish = snapshot => {
    const failures = [];
    for (const member of [...shared.owners]) {
      if (!member.live) continue;
      try { member.receive?.(clone(snapshot)); } catch (error) { failures.push(error); }
    }
    for (const error of failures) console.error('[TavernHelper state delivery]', error);
  };
  const pinScope = change => {
    if (change?.type !== 'variables.replace') return {characterEpoch: shared.characterEpoch};
    const key = change.scopeId ? `${change.scope}:${change.scopeId}` : change.scope;
    const missingExtension = change.scope === 'extension' && !own(shared.snapshot.variables, key);
    return {key, owner: shared.snapshot.scopeOwners?.[key] ?? (missingExtension ? key : undefined),
      epoch: shared.scopeEpochs.get(key) ?? 0,
      ...(['character', 'chat', 'message', 'script'].includes(change.scope) ? {characterEpoch: shared.characterEpoch} : {}),
      ...(change.scope === 'preset' ? {presetEpoch: shared.presetEpoch} : {})};
  };
  const matchesScope = (pin, snapshot) => (pin.key === undefined ||
      pin.owner === (snapshot.scopeOwners?.[pin.key] ?? (pin.key.startsWith('extension:') && !own(snapshot.variables, pin.key) ? pin.key : undefined)) &&
      pin.epoch === (shared.scopeEpochs.get(pin.key) ?? 0)) &&
    (pin.characterEpoch === undefined || pin.characterEpoch === shared.characterEpoch) &&
    (pin.presetEpoch === undefined || pin.presetEpoch === shared.presetEpoch);
  if (seeded) publish(shared.snapshot);
  // 状态 API 已从独立副本初始化。绑定前若有其他帧更新快照，仍需补发最新版本。
  let initialSnapshot = shared.snapshot;
  return {
    seed: clone(initialSnapshot),
    bind(receive) {
      live(); if (typeof receive !== 'function') fail('invalid');
      owner.receive = receive;
      const changed = initialSnapshot !== shared.snapshot;
      initialSnapshot = null;
      if (changed) receive(clone(shared.snapshot));
    },
    update(snapshot) {
      live();
      const next = snapshotFrom(shared.snapshot, snapshot);
      if (regresses(shared.snapshot, next)) return false;
      if (advanced(shared.snapshot, next)) shared.fault = null;
      accept(next); publish(shared.snapshot); return true;
    },
    request(method, params = {}) {
      live();
      if (method !== 'state.commit') return request(method, params);
      const pin = pinScope(params.change);
      const result = shared.tail.then(async () => {
        live(); if (shared.fault) throw shared.fault;
        if (!matchesScope(pin, shared.snapshot) || params.expectedRevision > shared.snapshot.revision) fail('conflict');
        const change = clone(params.change), variable = change.type === 'variables.replace';
        const scoped = variable && (['preset', 'script', 'extension'].includes(change.scope) ||
          (change.scope === 'character' && pin.owner != null));
        if ((scoped && change.expectedScopeOwner !== pin.owner) || (variable && change.scope === 'preset' &&
            change.expectedPresetCatalogRevision !== shared.snapshot.presetCatalogRevision)) fail('conflict');
        if (variable) {
          const key = change.scopeId ? `${change.scope}:${change.scopeId}` : change.scope;
          const revision = shared.snapshot.scopeRevisions?.[key] ?? (change.scope === 'extension' ? 0 : undefined);
          if (revision !== undefined && change.expectedScopeRevision !== revision) fail('conflict');
        }
        let receipt;
        let expectedRevision = shared.snapshot.revision;
        for (let attempt = 0; attempt < 5; attempt++) {
          try {
            receipt = await request(method, {...params, expectedRevision, change});
            break;
          } catch (error) {
            // 会话资源写入（例如后台脚本更新世界书）会推进 session.revision，但不改变消息/变量本身。
            // 遇到 invalid_state / conflict 时拉取最新快照，确认未冲突后用新 revision 重试。
            if ((error?.code !== 'invalid_state' && error?.code !== 'conflict') || attempt >= 4) throw error;
            const fresh = await request('state.read', {});
            live();
            if (!fresh || fresh.unchanged || !Number.isSafeInteger(fresh.revision)) throw error;
            const next = snapshotFrom(shared.snapshot, fresh);
            if (regresses(shared.snapshot, next) || !matchesScope(pin, next)) throw error;
            if (variable) {
              const key = change.scopeId ? `${change.scope}:${change.scopeId}` : change.scope;
              const latestScopeRev = next.scopeRevisions?.[key];
              if (latestScopeRev !== undefined && change.expectedScopeRevision !== latestScopeRev) throw error;
              if (change.scope === 'preset' && change.expectedPresetCatalogRevision !== next.presetCatalogRevision) throw error;
            } else if (JSON.stringify(next.messages) !== JSON.stringify(shared.snapshot.messages)) {
              throw error;
            }
            accept(next, variable && change.scope === 'preset');
            if (variable && change.expectedScopeRevision === expectedRevision &&
                !['preset', 'character', 'script', 'extension'].includes(change.scope)) {
              change.expectedScopeRevision = next.revision;
            }
            expectedRevision = next.revision;
          }
        }
        live();
        if (!matchesScope(pin, shared.snapshot)) fail('conflict');
        if (!receipt?.snapshot || receipt.revision !== receipt.snapshot.revision) fail('invalid_response');
        const next = snapshotFrom(shared.snapshot, receipt.snapshot);
        if (!matchesScope(pin, next)) fail('conflict');
        // 提交已在宿主成功；若并发的 state.read 已把共享快照推进到更新修订，保留更新后的快照，不把成功提交判为冲突。
        const effective = regresses(shared.snapshot, next) ? shared.snapshot : next;
        if (effective === next) accept(next, variable && change.scope === 'preset');
        // 发起者先由其自己的回执队列落地，再向其他帧广播，不能用同修订覆盖乐观草稿。
        const failures = [];
        for (const member of [...shared.owners]) {
          if (member !== owner && member.live) {
            try { member.receive?.(clone(shared.snapshot)); } catch (error) { failures.push(error); }
          }
        }
        for (const error of failures) console.error('[TavernHelper state delivery]', error);
        return {...receipt, revision: effective.revision, snapshot: clone(effective)};
      });
      shared.tail = result.catch(error => {
        const transient = error?.code === 'conflict' || error?.code === 'invalid_state' || error?.code === 'stale';
        if (!transient && matchesScope(pin, shared.snapshot)) shared.fault = error;
      });
      return result;
    },
    async flush() { live(); await shared.tail; live(); if (shared.fault) throw shared.fault; },
    dispose() {
      if (!owner.live) return;
      owner.live = false; owner.receive = null; shared.owners.delete(owner);
      if (!shared.owners.size) { registry.delete(id); if (!registry.size) delete host[key]; }
    },
  };
}
