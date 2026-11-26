// 创建不执行来源脚本的 TH 同步镜像与内部 RPC 控制器，仅使用注入的字符串传输。
import {ABI, FEATURES, LIMITS, TAVERN_EVENTS, KernelFailure, checksum, copyJson,
  decode, encode, eventName, fail, keys, revision, snapshotFromWire, targetKey, token} from './kernel_protocol.mjs';
import {createEventBus} from './kernel_events.mjs';
import {createKernelResourceApi} from './kernel_resource_api.mjs';
import {IFRAME_GENERATION_EVENTS, installKernelGenerationApi} from './kernel_generation_api.mjs';

const generationEventNames = new Set([...Object.values(IFRAME_GENERATION_EVENTS),
  'js_generation_bridge_error']);

/** 宿主专用工厂：只把公开 TH 兼容对象交给来源层，不能暴露内部 controller。 */
export function createKernel({transport, frameId, features = FEATURES, timers = globalThis, generationHost = null}) {
  if (!transport || typeof transport.post !== 'function' || !token(frameId) || frameId.length > 96 ||
      !Array.isArray(features) || features.length > 32 || new Set(features).size !== features.length ||
      features.some(feature => !FEATURES.includes(feature)) || !features.includes('state.v1') ||
      (features.includes('vars.v1') && !features.includes('chat.read.v1')) ||
      typeof timers.setTimeout !== 'function' || typeof timers.clearTimeout !== 'function') { fail('invalid'); }
  const requested = [...features];
  const pending = new Map(), subscriptions = new Map();
  let phase = 'new', agreed = [], sequence = 0, operation = 0, epoch = 0;
  let state = null, mirror = null, sessionState = null;
  let resourceSnapshot = null;
  let writes = [], writeTail = Promise.resolve(), recovery = null, resetting = null;
  let lastWriteError = null, lastEventSequence = -1, eventTail = Promise.resolve(), eventQueued = 0;
  let emitWaiting = false, localDispatches = 0;
  let generationApi = null;
  const checkLive = () => { if (phase === 'closed') { fail('unavailable'); } };
  const requireGeneration = () => {
    checkLive();
    if (phase !== 'ready' || !generationApi) { fail('unavailable'); }
    return generationApi;
  };
  const localEventName = name => generationEventNames.has(name) ? `th:${name}` : name;
  const isGenerationEvent = name => typeof name === 'string' &&
    name.startsWith('th:') && generationEventNames.has(name.slice(3));
  const forwardGenerationEvent = event => {
    checkLive();
    const args = event.name === 'js_generation_started' || event.name === 'js_generation_stopped'
      ? [event.generation_id]
      : event.name === 'js_generation_bridge_error'
        ? [{code: event.code}]
        : [event.text, event.generation_id];
    return bus.dispatch(localEventName(event.name), args, false);
  };
  function feature(name, needState = false) {
    checkLive();
    if (phase !== 'ready') { fail('unavailable'); }
    if (!agreed.includes(name)) { fail('denied'); }
    if (needState && (!mirror || recovery || resetting || lastWriteError)) { fail('unavailable'); }
  }
  function postCancellation(id) {
    try {
      transport.post(encode({abi: ABI, frameId, id: `cancel:${++sequence}`,
        method: 'kernel.cancel', revision: state?.revision ?? 0, opId: null, params: {id}}));
    } catch (_) { /* 固定失败由原请求承担；不输出传输异常。 */ }
  }
  function finish(id, error, result, cancel = false) {
    const task = pending.get(id);
    if (!task) { return; }
    pending.delete(id);
    timers.clearTimeout(task.timer);
    task.signal?.removeEventListener('abort', task.abort);
    if (cancel) { postCancellation(id); }
    if (error) { task.reject(new KernelFailure(error)); } else { task.resolve(result); }
  }
  function request(method, params, {signal, opId = null, expectedRevision = state?.revision ?? 0} = {}) {
    checkLive();
    if (signal?.aborted) { return Promise.reject(new KernelFailure('unavailable')); }
    if (pending.size >= LIMITS.pending) { return Promise.reject(new KernelFailure('limit')); }
    const id = `rpc:${++sequence}`;
    const raw = encode({abi: ABI, frameId, id, method, revision: expectedRevision, opId, params});
    return new Promise((resolve, reject) => {
      const abort = () => finish(id, 'unavailable', null, true);
      const timer = timers.setTimeout(abort, LIMITS.timeout);
      pending.set(id, {resolve, reject, timer, abort, signal, method});
      try {
        signal?.addEventListener('abort', abort, {once: true});
        if (signal?.aborted) { abort(); return; }
        transport.post(raw);
      } catch (_) { finish(id, 'unavailable'); }
    });
  }
  function install(wire) {
    if (!agreed.includes('chat.read.v1')) { fail('unavailable'); }
    const next = snapshotFromWire(wire);
    if (!agreed.includes('vars.v1') && Object.keys(next.variables).length !== 0) { fail('denied'); }
    if (state && (next.revision < state.revision ||
        (next.revision === state.revision && checksum(next) !== checksum(state)))) { fail('stale'); }
    state = next;
    mirror = copyJson(next);
  }
  function rebuild() {
    const next = copyJson(state);
    for (const entry of writes) { next.variables[entry.key] = copyJson(entry.variables); }
    mirror = copyJson(next);
  }
  function invalidate() {
    epoch++;
    writes = [];
    mirror = null;
    for (const [id, task] of [...pending]) {
      if (task.method === 'vars.set') { finish(id, 'stale', null, true); }
    }
  }
  function recover() {
    if (resetting) { return resetting; }
    if (recovery || phase !== 'ready') { return recovery; }
    invalidate();
    recovery = request('state.reset', {}).then(wire => {
      checkLive();
      install(wire);
    }).catch(error => {
      lastWriteError = error instanceof KernelFailure ? error : new KernelFailure('unavailable');
      mirror = null;
    }).finally(() => { recovery = null; });
    return recovery;
  }
  function normalizeTarget(options) {
    const input = copyJson(options ?? {type: 'chat'});
    if (!input || typeof input !== 'object' || Array.isArray(input) ||
        Object.keys(input).some(key => !['type', 'messageId', 'swipeId'].includes(key))) { fail('invalid'); }
    const target = {type: input.type, messageId: input.messageId ?? null, swipeId: input.swipeId ?? null};
    targetKey(target, mirror);
    return target;
  }
  function getVariables(options) {
    feature('vars.v1', true);
    return copyJson(mirror.variables[targetKey(normalizeTarget(options), mirror)] ?? {});
  }
  function replaceVariables(variables, options) {
    feature('vars.v1', true);
    const target = normalizeTarget(options), key = targetKey(target, mirror);
    const values = copyJson(variables);
    if (!values || typeof values !== 'object' || Array.isArray(values)) { fail('invalid'); }
    if (operation >= LIMITS.operations || writes.length >= LIMITS.pending) { fail('limit'); }
    // 校验整个乐观投影，超限时不改变镜像或队列。
    const preview = copyJson({...mirror, variables: {...mirror.variables, [key]: values}});
    const entry = {opId: `${frameId}:op:${++operation}`, target, key, variables: values, epoch};
    writes.push(entry);
    mirror = preview;
    writeTail = writeTail.then(async () => {
      if (entry.epoch !== epoch || phase === 'closed') { return; }
      const base = state;
      const ack = await request('vars.set', {target, variables: values},
        {opId: entry.opId, expectedRevision: base.revision});
      if (entry.epoch !== epoch) { return; }
      keys(ack, ['opId', 'revision', 'checksum']);
      const next = copyJson({...base, revision: base.revision + 1,
        variables: {...base.variables, [key]: values}});
      if (ack.opId !== entry.opId || ack.revision !== next.revision || ack.checksum !== checksum(next)) { fail('stale'); }
      state = next;
      writes = writes.filter(write => write !== entry);
      rebuild();
    }).catch(error => {
      if (entry.epoch !== epoch || phase === 'closed') { return; }
      lastWriteError = error instanceof KernelFailure ? error : new KernelFailure('unavailable');
      recover();
    });
    return entry.opId;
  }
  const bus = createEventBus({timers,
    subscribe(name, id) {
      feature('events.v1');
      if (isGenerationEvent(name)) { return; }
      subscriptions.set(name, id);
      request('events.subscribe', {event: name, subscriptionId: id}).catch(() => {
        // 失败即移除本地监听，防止出现看似成功但永不投递的订阅。
        if (phase !== 'closed' && subscriptions.get(name) === id) { bus.clear(name); }
      });
    },
    unsubscribe(name) {
      const id = subscriptions.get(name);
      subscriptions.delete(name);
      if (id && phase !== 'closed') {
        request('events.unsubscribe', {event: name, subscriptionId: id}).catch(() => {});
      }
    },
  });
  async function emit(name, args, wait, options = {}) {
    feature('events.v1');
    if (!eventName(name)) { fail('invalid'); }
    if (!name.startsWith('th:') || isGenerationEvent(name)) { fail('denied'); }
    const safe = copyJson(args);
    if (!wait && emitWaiting) { fail('limit'); }
    if (localDispatches >= LIMITS.pending) { fail('limit'); }
    if (!wait) { emitWaiting = true; }
    localDispatches++;
    try {
      // 同步调用阶段立即执行；emit 在各监听器 Promise 完成后才进入下一监听器。
      const dispatched = bus.dispatch(name, safe, wait);
      await dispatched;
      checkLive();
      return await request(wait ? 'events.emit' : 'events.emitAndWait', {event: name, args: safe}, options);
    } finally {
      localDispatches--;
      if (!wait) { emitWaiting = false; }
    }
  }
  async function flush({signal} = {}) {
    feature('vars.v1');
    if (!state) { fail('unavailable'); }
    if (resetting) { fail('unavailable'); }
    const currentEpoch = epoch;
    await writeTail;
    if (recovery) { await recovery; }
    if (lastWriteError) { throw new KernelFailure(lastWriteError.code); }
    if (epoch !== currentEpoch) { fail('stale'); }
    const wire = await request('state.flush', {}, {signal});
    if (writes.length !== 0 || epoch !== currentEpoch) { fail('stale'); }
    install(wire);
    return state.revision;
  }
  // 资源快照只属于当前 mount；会话或资源选择变化由宿主撤销并重建。
  const resources = createKernelResourceApi({
    request,
    requireFeature: name => feature(name),
    readSnapshot() {
      feature('resources.read.v1');
      if (!resourceSnapshot || resourceSnapshot.sessionId !== sessionState?.sessionId) { fail('unavailable'); }
      return resourceSnapshot;
    },
    // 现有内部消息是 string id/swipes，不能冒充 TH 的数字楼层投影。
    readVariables: options => getVariables(options),
  });
  // 同步读取返回隔离副本；同步变量替换返回 opId，持久化确认由 flush 提供。
  const TavernHelper = Object.freeze({
    ...resources,
    iframe_events: IFRAME_GENERATION_EVENTS,
    async generate(config) { return requireGeneration().generate(config); },
    async generateRaw(config) { return requireGeneration().generateRaw(config); },
    injectPrompts(prompts, options) { return requireGeneration().injectPrompts(prompts, options); },
    uninjectPrompts(ids) { return requireGeneration().uninjectPrompts(ids); },
    stopGenerationById(id) { return requireGeneration().stopGenerationById(id); },
    getChatMessages() { feature('chat.read.v1', true); return copyJson(mirror.messages); },
    getVariables, replaceVariables,
    updateVariables(patch, options) {
      const next = copyJson(patch);
      if (!next || typeof next !== 'object' || Array.isArray(next)) { fail('invalid'); }
      return replaceVariables({...getVariables(options), ...next}, options);
    },
    eventOn(name, fn) { feature('events.v1'); return bus.on(localEventName(name), fn); },
    eventOnce(name, fn) { feature('events.v1'); return bus.on(localEventName(name), fn, {once: true}); },
    eventMakeFirst(name, fn) { feature('events.v1'); return bus.on(localEventName(name), fn, {position: 'first'}); },
    eventMakeLast(name, fn) { feature('events.v1'); return bus.on(localEventName(name), fn); },
    eventRemoveListener(name, fn) { feature('events.v1'); return bus.remove(localEventName(name), fn); },
    eventClearListener(name) { feature('events.v1'); return bus.clear(localEventName(name)); },
    emit(name, ...args) { return emit(name, args, true); },
    emitAndWait(name, ...args) { return emit(name, args, false); },
    flush,
    getRevision() {
      feature('state.v1');
      if (!sessionState || (agreed.includes('chat.read.v1') && !mirror)) { fail('unavailable'); }
      return state?.revision ?? sessionState.revision;
    },
    getFeatures() { feature('state.v1'); return [...agreed]; },
  });

  async function start({signal} = {}) {
    if (phase !== 'new') { fail('stale'); }
    phase = 'starting';
    try {
      const result = await request('kernel.negotiate', {abi: ABI, features: requested}, {signal});
      keys(result, ['abi', 'frameId', 'features']);
      if (result.abi !== ABI || result.frameId !== frameId || !Array.isArray(result.features) ||
          new Set(result.features).size !== result.features.length || !result.features.includes('state.v1') ||
          result.features.some(name => !requested.includes(name)) ||
          (result.features.includes('vars.v1') && !result.features.includes('chat.read.v1'))) { fail('invalid'); }
      agreed = [...result.features];
      const metadata = await request('session.state', {}, {signal});
      keys(metadata, ['sessionId', 'revision', 'updatedAt']);
      if (typeof metadata.sessionId !== 'string' || !metadata.sessionId.length ||
          !revision(metadata.revision) || typeof metadata.updatedAt !== 'string' ||
          !Number.isFinite(Date.parse(metadata.updatedAt))) { fail('invalid'); }
      checkLive();
      sessionState = copyJson(metadata);
      if (agreed.includes('chat.read.v1')) {
        install(await request('state.snapshot', {}, {signal}));
      }
      if (agreed.includes('resources.read.v1')) {
        const response = await request('resource.snapshot', {}, {signal});
        keys(response, ['snapshot']);
        const snapshot = copyJson(response.snapshot);
        if (!snapshot || snapshot.sessionId !== sessionState.sessionId ||
            !revision(snapshot.sessionRevision) || snapshot.sessionRevision < sessionState.revision) { fail('stale'); }
        resourceSnapshot = snapshot;
      }
      checkLive();
      if (generationHost != null) {
        // 持久化栅栏只在 Dart 执行；JS 先等待已经入队的变量写穿。
        generationApi = installKernelGenerationApi({
          host: generationHost, emit: forwardGenerationEvent, timers,
          beforeGenerate: async () => {
            const currentEpoch = epoch;
            await writeTail;
            checkLive();
            if (currentEpoch !== epoch || recovery || resetting || lastWriteError) { fail('stale'); }
          },
        });
      }
      phase = 'ready';
      return TavernHelper;
    } catch (error) {
      dispose();
      throw error instanceof KernelFailure ? error : new KernelFailure('unavailable');
    }
  }
  // 写失败后的显式恢复栅栏；成功才重新开放同步变量读写。
  function reset({signal} = {}) {
    feature('chat.read.v1');
    // 同时到达的 reset 共用栅栏，首个调用的 AbortSignal 管理该次恢复。
    if (resetting) { return resetting; }
    resetting = (async () => {
      if (recovery) { await recovery; }
      checkLive();
      invalidate();
      try {
        const wire = await request('state.reset', {}, {signal});
        checkLive();
        install(wire);
        lastWriteError = null;
        return state.revision;
      } catch (error) {
        mirror = null;
        lastWriteError = error instanceof KernelFailure ? error : new KernelFailure('unavailable');
        throw lastWriteError;
      }
    })().finally(() => { resetting = null; });
    return resetting;
  }
  function receive(raw) {
    if (phase === 'closed') { return false; }
    const message = decode(raw);
    if (!message || message.abi !== ABI || message.frameId !== frameId) { return false; }
    if (message.kind === 'response') {
      keys(message, ['abi', 'kind', 'frameId', 'id', 'ok', 'revision', 'result', 'error']);
      if ((!token(message.id) && message.id !== null) || !revision(message.revision) || typeof message.ok !== 'boolean' ||
          !message.result || typeof message.result !== 'object' || Array.isArray(message.result) ||
          (message.ok ? message.error !== null : !['denied', 'stale', 'invalid', 'unavailable', 'limit'].includes(message.error))) { fail('invalid'); }
      if (!pending.has(message.id)) { return false; }
      finish(message.id, message.ok ? null : message.error, message.result);
      return true;
    }
    if (phase !== 'ready') { return false; }
    if (message.kind === 'state.reset') {
      if (!agreed.includes('chat.read.v1')) { return false; }
      keys(message, ['abi', 'kind', 'frameId']);
      lastWriteError = new KernelFailure('stale');
      recover();
      return true;
    }
    if (message.kind === 'state.snapshot' || message.kind === 'state.patch') {
      if (!agreed.includes('chat.read.v1')) { return false; }
      resourceSnapshot = null;
      const patch = message.kind === 'state.patch';
      keys(message, ['abi', 'kind', 'frameId', 'revision', 'messages', 'variables', 'checksum',
        ...(patch ? ['baseRevision', 'opId'] : [])]);
      if (patch && (!revision(message.baseRevision) || message.revision <= message.baseRevision ||
          (message.opId !== null && !token(message.opId)))) { fail('invalid'); }
      if (writes.length || recovery || resetting || (patch && message.baseRevision !== state?.revision)) {
        lastWriteError = new KernelFailure('stale');
        if (!resetting) { recover(); }
        return false;
      }
      try {
        install({revision: message.revision, messages: message.messages,
          variables: message.variables, checksum: message.checksum});
      } catch (error) {
        lastWriteError = new KernelFailure('stale'); recover(); throw error;
      }
      return true;
    }
    if (message.kind === 'event') {
      keys(message, ['abi', 'kind', 'frameId', 'sequence', 'event', 'args']);
      if (!revision(message.sequence) || !eventName(message.event) || !Array.isArray(message.args)) { fail('invalid'); }
      if (!agreed.includes('events.v1') || !subscriptions.has(message.event) || message.sequence <= lastEventSequence) { return false; }
      if (eventQueued >= LIMITS.pending) { fail('limit'); }
      lastEventSequence = message.sequence;
      eventQueued++;
      eventTail = eventTail.then(() => bus.dispatch(message.event, message.args, true))
        .catch(() => {}).finally(() => { eventQueued--; });
      return true;
    }
    fail('invalid');
  }
  function dispose() {
    if (phase === 'closed') { return; }
    phase = 'closed';
    epoch++;
    writes = [];
    state = null;
    mirror = null;
    sessionState = null;
    resourceSnapshot = null;
    generationApi?.dispose();
    generationApi = null;
    agreed = [];
    subscriptions.clear();
    bus.dispose();
    for (const id of [...pending.keys()]) { finish(id, 'unavailable'); }
  }
  return Object.freeze({TavernHelper, TH: TavernHelper, tavern_events: TAVERN_EVENTS,
    iframe_events: IFRAME_GENERATION_EVENTS,
    start, receive, reset, dispose,
    // 内部取消入口不挂到 TH；上层未来的异步操作在这里传递 AbortSignal。
    request,
  });
}
