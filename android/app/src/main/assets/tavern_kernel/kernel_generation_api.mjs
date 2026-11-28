// 将公开生成调用接到有界宿主队列，隔离每个 frame 的身份、事件和撤销生命周期。
import {LIMITS} from './kernel_protocol.mjs';

const encoder = new TextEncoder();
const MAX_MUTATIONS = 256;
const MAX_TEXT_BYTES = 1024 * 1024;
const MAX_PUBLIC_INJECTIONS = 256;
// A terminal packet repeats the bounded body. JSON escaping can require six
// bytes per body byte; allow that packet without relaxing public input limits.
const MAX_EVENT_BYTES = MAX_TEXT_BYTES * 6 + LIMITS.bytes;
const DEADLINE = 30 * 60 * 1000;
const failure = code => Object.assign(new Error('generation unavailable'), {name: 'GenerationFailure', code});
const validId = value => typeof value === 'string' && /^[0-9a-f]{48}$/.test(value);
const object = value => value !== null && typeof value === 'object' && !Array.isArray(value);
const errorCode = error => ['denied', 'stale', 'invalid', 'unavailable', 'limit'].includes(error?.code)
  ? error.code : 'unavailable';

export const IFRAME_GENERATION_EVENTS = Object.freeze({
  GENERATION_STARTED: 'js_generation_started',
  STREAM_TOKEN_RECEIVED_FULLY: 'js_stream_token_received_fully',
  STREAM_TOKEN_RECEIVED_INCREMENTALLY: 'js_stream_token_received_incrementally',
  GENERATION_ENDED: 'js_generation_ended',
  GENERATION_STOPPED: 'js_generation_stopped',
});

// Count serialized UTF-8 bytes before retaining input. Never invoke toJSON,
// accessors or array iterators; reject holes, cycles and non-JSON values.
function clone(value, maxBytes = LIMITS.bytes) {
  let bytes = 0, nodes = 0;
  const ancestors = new Set();
  const count = size => { if ((bytes += size) > maxBytes) { throw failure('limit'); } };
  const string = text => {
    if (text.length > maxBytes) { throw failure('limit'); }
    count(encoder.encode(JSON.stringify(text)).length);
    return text;
  };
  const visit = (input, depth) => {
    if (++nodes > 16384 || depth > 24) { throw failure('limit'); }
    if (input === null || typeof input === 'boolean') { count(input === false ? 5 : 4); return input; }
    if (typeof input === 'string') { return string(input); }
    if (typeof input === 'number' && Number.isFinite(input)) { count(JSON.stringify(input).length); return input; }
    if (!input || typeof input !== 'object' || ancestors.has(input)) { throw failure('invalid'); }
    ancestors.add(input);
    const keys = Reflect.ownKeys(input);
    let result;
    if (Array.isArray(input)) {
      if (input.length > 2048) { throw failure('limit'); }
      if (keys.length !== input.length + 1) { throw failure('invalid'); }
      count(2 + Math.max(0, input.length - 1));
      result = [];
      for (let index = 0; index < input.length; index++) {
        const descriptor = Object.getOwnPropertyDescriptor(input, String(index));
        if (!descriptor || !Object.hasOwn(descriptor, 'value') || !descriptor.enumerable) { throw failure('invalid'); }
        result.push(visit(descriptor.value, depth + 1));
      }
    } else {
      if (![null, Object.prototype].includes(Object.getPrototypeOf(input))) { throw failure('invalid'); }
      if (keys.length > 1024) { throw failure('limit'); }
      count(2 + Math.max(0, keys.length * 2 - 1));
      result = {};
      for (const key of keys) {
        if (typeof key !== 'string' || key.length === 0 || key.length > 128 ||
            ['__proto__', 'prototype', 'constructor'].includes(key)) { throw failure('invalid'); }
        const descriptor = Object.getOwnPropertyDescriptor(input, key);
        if (!descriptor.enumerable || !Object.hasOwn(descriptor, 'value')) { throw failure('invalid'); }
        string(key);
        result[key] = visit(descriptor.value, depth + 1);
      }
    }
    ancestors.delete(input);
    return result;
  };
  return visit(value, 0);
}

function prompt(value, withId) {
  const required = ['role', 'content', 'position', ...(withId ? ['id'] : [])];
  if (!object(value) || required.some(key => !Object.hasOwn(value, key)) ||
      Object.keys(value).some(key => ![...required, 'depth'].includes(key)) ||
      value.position !== 'in_chat' || !['system', 'user', 'assistant'].includes(value.role) ||
      typeof value.content !== 'string' ||
      (withId && (typeof value.id !== 'string' || !value.id.length || value.id.length > 128)) ||
      (value.depth !== undefined && (!Number.isSafeInteger(value.depth) || value.depth < 0 || value.depth > 10000))) {
    throw failure('invalid');
  }
}

function configSubset(config) {
  if (!object(config) || Object.keys(config).some(key => ![
    'user_input', 'should_stream', 'should_silence', 'ordered_prompts', 'injects', 'custom_api', 'overrides',
  ].includes(key))) { throw failure('invalid'); }
  for (const key of ['should_stream', 'should_silence']) {
    if (Object.hasOwn(config, key) && typeof config[key] !== 'boolean') { throw failure('invalid'); }
  }
  if (Object.hasOwn(config, 'user_input') && typeof config.user_input !== 'string') { throw failure('invalid'); }
  if (Object.hasOwn(config, 'injects')) {
    if (!Array.isArray(config.injects) || config.injects.length > MAX_MUTATIONS) { throw failure('invalid'); }
    config.injects.forEach(value => prompt(value, false));
  }
  if (Object.hasOwn(config, 'ordered_prompts')) {
    if (!Array.isArray(config.ordered_prompts) || config.ordered_prompts.length > MAX_MUTATIONS) { throw failure('invalid'); }
    for (const value of config.ordered_prompts) {
      if (value === 'user_input' && typeof config.user_input === 'string') { continue; }
      if (!object(value) || Object.keys(value).length !== 2 ||
          !['system', 'user', 'assistant'].includes(value.role) || typeof value.content !== 'string') {
        // chat_history requires history separate from preset assembly. Only
        // user_input and explicit RolePrompt objects are supported here.
        throw failure('invalid');
      }
    }
    if (typeof config.user_input === 'string' && !config.ordered_prompts.includes('user_input')) {
      throw failure('invalid');
    }
  }
  if (Object.hasOwn(config, 'overrides') && (!object(config.overrides) || Object.keys(config.overrides).length)) {
    throw failure('invalid');
  }
  if (Object.hasOwn(config, 'custom_api')) {
    if (!object(config.custom_api) || Object.entries(config.custom_api).some(([key, value]) =>
      !['temperature', 'top_p', 'frequency_penalty', 'presence_penalty', 'max_tokens'].includes(key) ||
      typeof value !== 'number' || !Number.isFinite(value))) { throw failure('invalid'); }
  }
}

/**
 * One installation per granted frame. host.invoke(method, params, onEvent?)
 * returns a value or Promise from KernelGenerationAdapter.invoke. start callbacks
 * contain INTERNAL packets, including kind and sequence. emit receives only a
 * frozen public event envelope: {name, generation_id, text?}; the host maps it to
 * eventOn's positional arguments (text, id), or (id) for started, in this frame.
 * should_stream defaults to false. should_silence controls the upstream stop
 * button binding, not script events; this bridge has no stop-button binding.
 * It is forwarded without suppressing lifecycle or requested stream events.
 * Public subset:
 *   generate(config?) / generateRaw(config?) -> Promise<string|null>
 *   injectPrompts([{id, role, content, position:'in_chat', depth}], {once}?)
 *     -> {uninject():void}; uninjectPrompts(ids:string[]) -> void
 *   stopGenerationById(hostId:string) -> boolean; dispose() -> void
 * generate.injects omits IDs; the Dart adapter maps stable public prompt IDs to isolated IDs.
 * Re-registering a public ID atomically replaces it; an older handle cannot remove the replacement.
 * ordered_prompts accepts {role,content} and
 * 'user_input' (requires user_input). Adapter generates all private prompt IDs.
 * Raw never loads history in this restricted implementation. chat_history,
 * other preset builtins, filter, should_scan, none, nonempty overrides and
 * custom API routing/secrets are rejected, not simulated. Only numeric sampling
 * custom_api fields are accepted. Requested/before-end/reasoning events and
 * editable generation config callbacks are not implemented.
 * js_generation_bridge_error({code}) is a local bridge extension for an async
 * mutation failure; subsequent mutations throw and generation returns null.
 * Inputs/mutation backlog use LIMITS.bytes; 16 operations/RPCs/listeners,
 * 256 queued mutations, 4096 received packets per operation and queued globally,
 * 1 MiB body per operation. RPC admission times out at 10s, operations at 30min.
 * emit may return a Promise but must synchronously scope delivery to this frame.
 * This API cannot interrupt synchronous JS or undo callbacks already invoked.
 * This module does not install globals, provide preset expansion or bind UI.
 */
export function installKernelGenerationApi({host, emit, timers = globalThis, beforeGenerate = () => {}}) {
  if (!host || typeof host.invoke !== 'function' || typeof emit !== 'function' ||
      typeof timers.setTimeout !== 'function' || typeof timers.clearTimeout !== 'function') { throw failure('unavailable'); }
  const operations = new Set(), active = new Map(), closeWaiters = new Set();
  const registered = new Map();
  const injectionIds = new Map();
  let closed = false, mutationFailed = false, mutationTail = Promise.resolve();
  let mutations = 0, mutationBytes = 0, queuedEvents = 0, queuedBytes = 0;
  let hostCalls = 0, stopCalls = 0, emitCalls = 0, admissions = 0;
  const ensureOpen = () => { if (closed) { throw failure('unavailable'); } };

  const requireAvailable = () => {
    ensureOpen();
    if (mutationFailed) { throw failure('unavailable'); }
  };
  const stopBestEffort = operation => {
    if (!operation.id || operation.stopSent || stopCalls >= LIMITS.pending) { return false; }
    operation.stopSent = true;
    stopCalls++;
    // The separate bounded cleanup pool remains usable when all result calls hang.
    try {
      Promise.resolve(host.invoke('tavern.generation.stop', {generationId: operation.id}))
        .then(ack => {
          stopCalls--;
          if (typeof ack !== 'boolean') { operation.finish(null, 'unavailable'); }
          else if (operation.stopping && !operation.done) {
            operation.terminal = 'stopped';
            operation.receivedStarted = operation.id !== null;
            operation.receivedEnded = true;
            operation.endedText = operation.text;
            operation.receiveEnd();
          }
        }, () => { stopCalls--; operation.finish(null, 'unavailable'); });
    } catch (_) { stopCalls--; operation.finish(null, 'unavailable'); }
    return true;
  };
  const invoke = async (method, params, {onEvent = null, operation = null, timeout = LIMITS.timeout} = {}) => {
    ensureOpen();
    if (operation?.done || hostCalls >= LIMITS.pending) { throw failure('limit'); }
    hostCalls++;
    let call, abandoned = false, startValue;
    const isStart = method.endsWith('.start') || method.endsWith('.startRaw');
    const stopLateStart = value => {
      if (validId(value) && (!active.has(value) || active.get(value) === operation)) {
        operation.id = value;
        stopBestEffort(operation);
      }
    };
    try { call = Promise.resolve(host.invoke(method, params, onEvent)); }
    catch (error) { hostCalls--; throw failure(errorCode(error)); }
    call.then(value => {
      hostCalls--;
      if (operation && isStart) {
        startValue = value;
        if (operation.done || abandoned) { stopLateStart(value); }
      }
    }, () => { hostCalls--; });
    let timer, revoke;
    const revoked = new Promise((_, reject) => { revoke = () => reject(failure('unavailable')); });
    closeWaiters.add(revoke);
    if (closed) { revoke(); }
    try {
      return await Promise.race([
        call, revoked,
        ...(operation ? [operation.finished.then(() => { throw failure('unavailable'); })] : []),
        ...(timeout === null ? [] : [new Promise((_, reject) => {
          timer = timers.setTimeout(() => reject(failure('unavailable')), timeout);
        })]),
      ]);
    } catch (error) {
      abandoned = true;
      if (operation && isStart) { stopLateStart(startValue); }
      throw error;
    } finally {
      closeWaiters.delete(revoke);
      if (timer !== undefined) { timers.clearTimeout(timer); }
    }
  };
  const emitTracked = event => {
    if (closed || emitCalls >= LIMITS.pending) { throw failure('limit'); }
    emitCalls++;
    let pending;
    try { pending = Promise.resolve(emit(Object.freeze(event))); }
    catch (_) { emitCalls--; throw failure('unavailable'); }
    pending.then(() => { emitCalls--; }, () => { emitCalls--; });
    return pending;
  };
  const reportMutationFailure = () => {
    if (mutationFailed) { return; }
    mutationFailed = true;
    if (!closed) {
      try { emitTracked({name: 'js_generation_bridge_error', code: 'unavailable'}).catch(() => {}); }
      catch (_) { /* Sticky failure also blocks every later generation. */ }
    }
  };
  const enqueueMutation = (bytes, task) => {
    ensureOpen();
    if (mutationFailed) { throw failure('unavailable'); }
    if (mutations >= MAX_MUTATIONS || mutationBytes + bytes > LIMITS.bytes) { throw failure('limit'); }
    mutations++;
    mutationBytes += bytes;
    const result = mutationTail.then(() => {
      ensureOpen();
      if (mutationFailed) { throw failure('unavailable'); }
      return task();
    });
    // Public mutations are synchronous. Surface rejection through the sticky
    // bridge error and the next generate barrier, never as an unhandled promise.
    void result.catch(() => {});
    mutationTail = result.then(() => {}, reportMutationFailure).finally(() => {
      mutations--;
      mutationBytes -= bytes;
    });
    return result;
  };

  const generation = (method, config = {}) => {
    let safe;
    try {
      ensureOpen();
      if (operations.size >= LIMITS.pending || admissions >= LIMITS.pending || hostCalls >= LIMITS.pending ||
          emitCalls >= LIMITS.pending || stopCalls >= LIMITS.pending) { throw failure('limit'); }
      safe = clone(config);
      configSubset(safe);
    } catch (error) { return Promise.reject(error); }
    let writesReady;
    try { writesReady = Promise.resolve(beforeGenerate()); }
    catch (error) { return Promise.reject(failure(errorCode(error))); }
    void writesReady.catch(() => {});
    let resolve, finishWait, receiveEnd;
    const result = new Promise(done => { resolve = done; });
    const operation = {
      id: null, eventId: null, done: false, stopSent: false, timer: null, sealing: false,
      sequence: 0, eventCount: 0, receivedStarted: false, receivedEnded: false,
      stopping: false, terminal: null, failureCode: null,
      queue: [], pump: null, text: '', textBytes: 0, endedText: null,
      finished: new Promise(done => { finishWait = done; }),
      endReceived: new Promise(done => { receiveEnd = done; }),
    };
    operation.receiveEnd = receiveEnd;
    const live = () => !closed && !operation.done;
    const release = entry => { queuedEvents--; queuedBytes -= entry.bytes; };
    operation.finish = (value, code) => {
      if (operation.done) { return; }
      operation.done = true;
      timers.clearTimeout(operation.timer);
      for (const entry of operation.queue) { release(entry); }
      operation.queue.length = 0;
      if (active.get(operation.id) === operation) { active.delete(operation.id); }
      operations.delete(operation);
      finishWait();
      // Invalid input/admission rejects before an operation exists. Once admitted,
      // host failed/stopped results and revoked work settle null. Malformed internal
      // transport also fails closed as null, never successful text or a public ended
      // event; its code remains internal and cleanup still revokes the host lease.
      resolve(code ? null : value);
    };
    const cancel = (code = 'unavailable') => { operation.finish(null, code); stopBestEffort(operation); };
    operation.cancel = cancel;
    operations.add(operation);
    operation.timer = timers.setTimeout(() => cancel(), DEADLINE);
    const publish = async event => {
      if (!live()) { return false; }
      try { await Promise.race([emitTracked(event), operation.finished]); }
      catch (_) { cancel(); return false; }
      return live();
    };
    const pump = () => {
      if (operation.pump || !operation.id || !live()) { return; }
      operation.pump = Promise.resolve().then(async () => {
        while (live() && operation.queue.length) {
          const entry = operation.queue.shift();
          release(entry);
          const event = entry.event;
          if (event.kind === 'started') {
            if (!(await publish({name: 'js_generation_started', generation_id: operation.id}))) { return; }
          } else if (event.kind === 'delta' && event.event.type === 'text') {
            operation.text += event.event.text;
            if (safe.should_stream === true && !operation.stopping) {
              if (!(await publish({name: 'js_stream_token_received_fully', text: operation.text,
                generation_id: operation.id}))) { return; }
              if (!(await publish({name: 'js_stream_token_received_incrementally', text: event.event.text,
                generation_id: operation.id}))) { return; }
            }
          }
        }
      }).catch(cancel).finally(() => { operation.pump = null; if (live() && operation.queue.length) { pump(); } });
    };
    const queueEvent = input => {
      if (!live()) { return; }
      if (operation.sealing) { cancel(); return; }
      try {
        // Inspect a data descriptor only; do not execute a packet getter.
        const terminalPacket = object(input) && Object.getOwnPropertyDescriptor(input, 'kind')?.value === 'ended';
        const event = clone(input, terminalPacket ? MAX_EVENT_BYTES : LIMITS.bytes);
        if (!object(event) || !validId(event.generation_id) ||
            (operation.id !== null && event.generation_id !== operation.id) ||
            (operation.eventId !== null && event.generation_id !== operation.eventId) ||
            !Number.isSafeInteger(event.sequence) || event.sequence !== operation.sequence ||
            operation.receivedEnded || !['started', 'delta', 'completed', 'failed', 'stopped', 'ended'].includes(event.kind)) {
          throw failure('invalid');
        }
        if (event.kind === 'started') {
          if (operation.receivedStarted || operation.sequence !== 0) { throw failure('invalid'); }
          operation.receivedStarted = true;
        } else if (event.kind === 'delta') {
          if (!operation.receivedStarted || operation.terminal || !object(event.event) ||
              !['text', 'reasoning'].includes(event.event.type) || typeof event.event.text !== 'string') { throw failure('invalid'); }
          if (event.event.type === 'text') {
            operation.textBytes += encoder.encode(event.event.text).length;
            if (operation.textBytes > MAX_TEXT_BYTES) { throw failure('limit'); }
          }
        } else if (event.kind === 'ended') {
          if (!operation.terminal) { throw failure('invalid'); }
          if (typeof event.text !== 'string' || encoder.encode(event.text).length > MAX_TEXT_BYTES) { throw failure('invalid'); }
          operation.endedText = event.text;
          operation.receivedEnded = true;
          operation.receiveEnd();
        } else {
          if (operation.terminal || (!operation.receivedStarted && event.kind === 'completed')) { throw failure('invalid'); }
          operation.terminal = event.kind;
          operation.failureCode = event.failure === 'unavailable' || event.failure === 'notConfigured'
            ? 'unavailable' : null;
        }
        const bytes = encoder.encode(JSON.stringify(event)).length;
        if (++operation.eventCount > LIMITS.operations || queuedEvents >= LIMITS.operations ||
            queuedBytes + bytes > MAX_EVENT_BYTES) { throw failure('limit'); }
        operation.sequence++;
        operation.eventId = event.generation_id;
        operation.queue.push({event, bytes});
        queuedEvents++;
        queuedBytes += bytes;
        pump();
      } catch (error) {
        cancel(errorCode(error));
      }
    };
    // Admit start at this position in the host mutation queue. A subsequent
    // uninject must not overtake generate while its registration ack is pending.
    const barrier = mutationTail;
    let releaseAdmission;
    const admission = new Promise(done => { releaseAdmission = done; });
    admissions++;
    // Keep a cancelled admission charged until its predecessor drains. Merely
    // cancelling queued jobs must not permit an unbounded promise backlog.
    mutationTail = barrier.then(() => admission).finally(() => { admissions--; });
    void operation.finished.then(releaseAdmission);
    void (async () => {
      await Promise.race([barrier.then(() => writesReady), operation.finished]);
      if (!live()) { return; }
      if (mutationFailed) { cancel(); return; }
      const id = await invoke(method, {config: safe}, {onEvent: queueEvent, operation});
      if (operation.done && validId(id)) {
        operation.id = id;
        stopBestEffort(operation);
        return;
      }
      if (!validId(id) || (operation.eventId !== null && operation.eventId !== id) || active.has(id)) {
        if (validId(id) && !active.has(id)) { operation.id = id; }
        cancel(); return;
      }
      operation.id = id;
      if (!live()) { stopBestEffort(operation); return; }
      // Only one-shot registrations whose acknowledgement preceded this
      // start can be consumed. Later queued registrations are not represented
      // in this set until their host call succeeds.
      for (const [publicId, entry] of registered) {
        if (!entry.once) { continue; }
        registered.delete(publicId);
        if (injectionIds.get(publicId) === entry) { injectionIds.delete(publicId); }
      }
      active.set(id, operation);
      releaseAdmission();
      pump();
      // result is allowed the full operation deadline; start/mutations use the
      // shorter RPC timeout. Neither deadline waits for emit or cleanup.
      const response = await invoke('tavern.generation.result', {generationId: id}, {operation, timeout: null});
      const value = typeof response === 'string' ? response : response?.text ?? null;
      if (!live()) { return; }
      if (value !== null && (typeof value !== 'string' || value.length > MAX_TEXT_BYTES ||
          encoder.encode(value).length > MAX_TEXT_BYTES)) { cancel('unavailable'); return; }
      // The owned adapter settles result only after its terminal packet. A
      // result without that lifecycle is malformed, not a second wait channel.
      if (!operation.receivedEnded) { cancel('unavailable'); return; }
      while (live() && operation.pump) { await Promise.race([operation.pump, operation.finished]); }
      if (!live()) { return; }
      if (!operation.terminal || !operation.receivedEnded ||
          (operation.terminal === 'completed' && !operation.receivedStarted)) { cancel('unavailable'); return; }
      if (operation.terminal === 'failed' && !operation.failureCode) {
        operation.failureCode = 'unavailable';
      }
      if (operation.endedText !== null && operation.endedText !== operation.text) { cancel('unavailable'); return; }
      if (typeof value === 'string' && (operation.terminal === 'failed' || operation.terminal === 'stopped' ||
          value !== (operation.endedText ?? operation.text))) { cancel('unavailable'); return; }
      operation.sealing = true;
      const text = operation.endedText ?? value ?? operation.text;
      if (operation.terminal === 'stopped' && operation.receivedStarted &&
          !(await publish({name: 'js_generation_stopped', generation_id: id}))) { return; }
      if (!(await publish({name: 'js_generation_ended', text, generation_id: id}))) { return; }
      operation.finish(value === '' ? null : value, operation.failureCode);
    })().catch(error => cancel(errorCode(error)));
    return result;
  };

  const uninjectOwned = entries => {
    ensureOpen();
    if (mutationFailed) { throw failure('unavailable'); }
    // 句柄的身份是注册对象，不是可被后续注册复用的公开 ID。
    const owned = entries.filter(entry => injectionIds.get(entry.id) === entry);
    if (!owned.length) { return; }
    const ids = owned.map(entry => entry.id);
    for (const entry of owned) { injectionIds.delete(entry.id); }
    const mutation = enqueueMutation(encoder.encode(JSON.stringify(ids)).length, async () => {
      for (const entry of owned) {
        if (registered.get(entry.id) !== entry) { continue; }
        const removed = await invoke('tavern.generation.uninjectPrompts', {id: entry.id});
        if (removed !== true) { throw failure('unavailable'); }
        registered.delete(entry.id);
      }
    });
    void mutation.catch(() => {
      for (const entry of owned) {
        if (registered.get(entry.id) === entry) { registered.delete(entry.id); }
      }
    });
  };
  const uninjectPrompts = ids => {
    const safe = clone(ids);
    if (!Array.isArray(safe) || safe.length > MAX_MUTATIONS ||
        safe.some(id => typeof id !== 'string' || !id.length || id.length > 128) ||
        new Set(safe).size !== safe.length) { throw failure('invalid'); }
    uninjectOwned(safe.map(id => injectionIds.get(id)).filter(Boolean));
  };
  const injectPrompts = (prompts, options = {}) => {
    const safe = clone({prompts, options});
    if (!Array.isArray(safe.prompts) || safe.prompts.length > MAX_MUTATIONS || !object(safe.options) ||
        Object.keys(safe.options).some(key => key !== 'once') ||
        (Object.hasOwn(safe.options, 'once') && typeof safe.options.once !== 'boolean')) { throw failure('invalid'); }
    safe.prompts.forEach(value => prompt(value, true));
    const publicIds = safe.prompts.map(value => value.id);
    if (new Set(publicIds).size !== publicIds.length) { throw failure('invalid'); }
    const newIds = publicIds.filter(id => !injectionIds.has(id)).length;
    if (newIds + injectionIds.size > MAX_PUBLIC_INJECTIONS) { throw failure('limit'); }
    const once = safe.options.once === true;
    const entries = publicIds.map(id => ({id, once}));
    const mutation = enqueueMutation(encoder.encode(JSON.stringify(safe)).length, async () => {
      // The Dart adapter atomically replaces each stable public ID. Only an
      // acknowledged registration belongs to a subsequently admitted start.
      if (await invoke('tavern.generation.injectPrompts', {prompts: safe.prompts, once}) !== true) {
        throw failure('unavailable');
      }
      ensureOpen();
      for (const entry of entries) { registered.set(entry.id, entry); }
    });
    for (const entry of entries) { injectionIds.set(entry.id, entry); }
    void mutation.catch(() => {
      for (const entry of entries) {
        if (injectionIds.get(entry.id) === entry) { injectionIds.delete(entry.id); }
      }
    });
    return Object.freeze({uninject: () => uninjectOwned(entries)});
  };
  const stopGenerationById = id => {
    if (!validId(id)) { return false; }
    const operation = active.get(id);
    if (!operation || operation.done || operation.stopping || operation.terminal) { return false; }
    operation.stopping = true;
    // Revoke locally before awaiting any untrusted host acknowledgement.
    operation.cancel();
    return true;
  };
  const dispose = () => {
    if (closed) { return; }
    closed = true;
    for (const revoke of closeWaiters) { revoke(); }
    closeWaiters.clear();
    for (const operation of [...operations]) { operation.cancel(); }
    active.clear();
    injectionIds.clear();
    registered.clear();
  };
  return Object.freeze({generate: config => { requireAvailable(); return generation('tavern.generation.start', config); },
    generateRaw: config => { requireAvailable(); return generation('tavern.generation.startRaw', config); },
    stopGenerationById: id => { requireAvailable(); return stopGenerationById(id); },
    injectPrompts: (prompts, options) => { requireAvailable(); return injectPrompts(prompts, options); },
    uninjectPrompts: ids => { requireAvailable(); return uninjectPrompts(ids); }, dispose});
}
