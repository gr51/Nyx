// 创建局部 DOM、存储与通用 SDK 传输，在宿主门面及作者 ESM 加载完成后激活插件。
package app.nyx.nyx.plugins

import org.json.JSONObject

internal fun jsString(s: String): String = JSONObject.quote(s)
    .replace("\u2028", "\\u2028").replace("\u2029", "\\u2029")

internal fun pluginBootstrap(config: JSONObject) = """
(() => {
  'use strict';
  if (window !== window.top || window.__nyxReceive) return;
  const cfg = JSON.parse(${jsString(config.toString())});
  let closed = false;
  let transportSequence = 0;
  const wireRequests = new Map();
  const send = (method, capability, fields = {}) => {
    if (closed) throw new Error('plugin_closed');
    if (wireRequests.size >= 128 || !Number.isSafeInteger(transportSequence + 1))
      throw new Error('request_busy');
    const params = {
      ...fields, method, capability, sessionId: cfg.sessionId, instanceId: cfg.instanceId,
      sessionEpoch: cfg.sessionEpoch, run: cfg.run, epoch: cfg.epoch,
      generation: cfg.generationId, documentLeaseId: cfg.documentLeaseId
    };
    const requestId = cfg.documentLeaseId + ':' + (++transportSequence);
    const packet = JSON.stringify({
      sessionId: cfg.sessionId, epoch: cfg.epoch, generation: cfg.generationId,
      requestId, method: 'plugin.request', params
    });
    if (packet.length > 16 * 1024 * 1024 || new TextEncoder().encode(packet).length > 16 * 1024 * 1024)
      throw new Error('request_too_large');
    const request = {id: fields.id, timer: null};
    wireRequests.set(requestId, request);
    request.timer = setTimeout(() => {
      if (!wireRequests.delete(requestId)) return;
      completeHostReply({kind:'reply', id:request.id, ok:false, error:'host_timeout'});
    }, 31000);
    try { NyxBridge.postMessage(packet); }
    catch (error) {
      clearTimeout(request.timer);
      wireRequests.delete(requestId);
      throw error;
    }
  };
  // 不依赖资源请求回调去拦截实时通信或弹窗。CSP 同时禁用子文档与 worker。
  for (const key of ['RTCPeerConnection','webkitRTCPeerConnection','RTCIceGatherer',
                     'WebTransport','WebSocket','open','PaymentRequest','PresentationRequest']) {
    Object.defineProperty(window, key, {value: undefined, configurable: false, writable: false});
  }
  const pending = new Map(), listeners = new Map(), deltaListeners = new Set();
  let sequence = 0;
  let generation = null;
  const transfers = new Map();
  const failureCode = (value, fallback) =>
    typeof value === 'string' && /^[a-z_]{1,64}$/.test(value) ? value : fallback;
  ${pluginSdkBootstrap()}
  const generate = (method, config = {}) => new Promise((resolve, reject) => {
    if (closed) { reject(new Error('plugin_closed')); return; }
    if (generation) { reject(new Error('generation_busy')); return; }
    if (!config || typeof config !== 'object' || Array.isArray(config)) {
      reject(new Error('invalid_parameters')); return;
    }
    const {generation_id: label, ...params} = config;
    if (label !== undefined && (typeof label !== 'string' || !label.length || label.length > 128)) {
      reject(new Error('invalid_parameters')); return;
    }
    const id = ++sequence;
    generation = {id, label, resolve, reject};
    try { send(method, 'chat.generate', {id, config: params}); }
    catch (error) { generation = null; reject(error); }
  });
  const stopGeneration = (matchLabel, label) => {
    if (closed) throw new Error('plugin_closed');
    if (!generation || (matchLabel && generation.label !== label)) return false;
    send('stopGeneration', 'chat.generate', {id: generation.id});
    return true;
  };
  const storage = (operation, key, value) => new Promise((resolve, reject) => {
    if (closed) { reject(new Error('plugin_closed')); return; }
    if (typeof key !== 'string' || !/^[A-Za-z0-9_.-]{1,128}$/.test(key) ||
        (operation === 'set' && typeof value !== 'string')) {
      reject(new Error('invalid storage request')); return;
    }
    const id = ++sequence;
    pending.set(id, {resolve, reject});
    try { send(operation, 'storage.local', {id, key, value}); }
    catch (error) { pending.delete(id); reject(error); }
  });
  const completeHostReply = msg => {
    if (closed || !msg || msg.kind !== 'reply') return;
    if (generation && msg.id === generation.id) {
      const task = generation;
      generation = null;
      transfers.clear();
      if (msg.ok) task.resolve(msg.value);
      else task.reject(new Error(msg.error || 'generation_failed'));
      return;
    }
    const task = pending.get(msg.id); if (!task) return;
    pending.delete(msg.id);
    if (msg.ok !== true) {
      try { console.error('[nyx-plugin] sdk denied', task.operation, task.target, msg.error); } catch (_) {}
    }
    if (task.failure) {
      if (msg.ok === true) task.resolve(msg.value);
      else task.reject(new Error(failureCode(msg.error, task.failure)));
    } else if (msg.ok) task.resolve(msg.value);
    else task.reject(new Error('storage unavailable'));
  };
  Object.defineProperty(window, '__nyxReceive', {value: msg => {
    if (closed || !msg || typeof msg !== 'object' || Array.isArray(msg)) return;
    if (msg.kind === 'generationChunk' && generation && msg.id === generation.id &&
        Number.isSafeInteger(msg.transfer) && Number.isSafeInteger(msg.index) &&
        typeof msg.value === 'string' && msg.value.length <= 16384) {
      let transfer = transfers.get(msg.transfer);
      if (!transfer) {
        if (transfers.size >= 8) return;
        transfer = {next: 0, text: '', id: msg.id}; transfers.set(msg.transfer, transfer);
      }
      if (transfer.id !== msg.id || transfer.next !== msg.index || transfer.text.length + msg.value.length > 1024 * 1024) {
        transfers.delete(msg.transfer); return;
      }
      transfer.next++; transfer.text += msg.value;
      if (msg.final === true) {
        transfers.delete(msg.transfer);
        completeHostReply({kind:'reply', id:msg.id, ok:true, value:transfer.text});
      }
    } else if (msg.kind === 'generationDelta' && generation && msg.id === generation.id) {
      const label = generation.label;
      for (const fn of [...deltaListeners]) {
        Promise.resolve().then(() => { if (!closed) return fn(msg.text, label); })
          .catch(() => { if (!closed) send('failed','runtime.lifecycle'); });
      }
    } else if (msg.kind === 'reply') {
      completeHostReply(msg);
    } else if (msg.kind === 'event') {
      if (msg.capability === 'sdk.invoke') {
        if (!cfg.sdk || msg.name !== 'sdk.event' || !msg.payload ||
            typeof msg.payload !== 'object' || Array.isArray(msg.payload)) return;
        const payloadJson = JSON.stringify(msg.payload);
        if (payloadJson.length > 16777216 || new TextEncoder().encode(payloadJson).length > 16777216) {
          try { console.warn('[nyx-plugin] dropped oversized sdk.event', payloadJson.length); } catch (_) {}
          return;
        }
        for (const fn of [...sdkListeners]) {
          Promise.resolve().then(() => { if (!closed && sdkListeners.has(fn)) return fn(msg.payload); })
            .catch(() => { if (!closed) send('failed','runtime.lifecycle'); });
        }
        return;
      }
      for (const fn of [...(listeners.get(msg.name) || [])]) {
        Promise.resolve().then(() => { if (!closed) return fn(msg.payload); })
          .catch(() => { if (!closed) send('failed','runtime.lifecycle'); });
      }
    }
  }});
  // postWebMessage 的目标 origin 由原生精确指定；原生消息没有页面 window 作为 source。
  const receiveHostPush = event => {
    if (closed || !event.isTrusted || event.source !== null ||
        !['', 'null', location.origin].includes(event.origin)) return;
    try {
      const pushed = typeof event.data === 'string' ? JSON.parse(event.data) : null;
      if (pushed && pushed.sessionId === cfg.sessionId && pushed.epoch === cfg.epoch &&
          pushed.generation === cfg.generationId && pushed.documentLeaseId === cfg.documentLeaseId &&
          typeof pushed.requestId === 'string' && pushed.payload) {
        const msg = pushed.payload;
        if (msg.kind === 'event' && msg.capability === 'sdk.invoke' &&
            (msg.sessionId !== cfg.sessionId || msg.instanceId !== cfg.instanceId ||
             msg.sessionEpoch !== cfg.sessionEpoch || msg.run !== cfg.run ||
             msg.epoch !== cfg.epoch || msg.generation !== cfg.generationId ||
             msg.documentLeaseId !== cfg.documentLeaseId)) return;
        window.__nyxReceive(msg);
      }
    } catch (_) {}
  };
  addEventListener('message', receiveHostPush);
  NyxBridge.onmessage = event => {
    try {
      const reply = JSON.parse(event.data);
      if (closed || !reply || reply.sessionId !== cfg.sessionId || reply.epoch !== cfg.epoch ||
          reply.generation !== cfg.generationId || typeof reply.requestId !== 'string') return;
      const request = wireRequests.get(reply.requestId);
      if (!request) return;
      wireRequests.delete(reply.requestId);
      clearTimeout(request.timer);
      if (reply.ok !== true) {
        completeHostReply({kind:'reply', id:request.id, ok:false,
          error: typeof reply.error === 'string' ? reply.error : 'host_failure'});
        return;
      }
      const operation = reply.result;
      if (operation && operation.accepted === true) return;
      if (operation && operation.kind === 'reply' && operation.id === request.id)
        completeHostReply(operation);
      else completeHostReply({kind:'reply', id:request.id, ok:false, error:'host_failure'});
    } catch (_) {}
  };
  const dispose = () => {
    if (closed) return;
    closed = true;
    const error = new Error('plugin_closed');
    if (generation) { generation.reject(error); generation = null; }
    for (const task of pending.values()) task.reject(error);
    for (const request of wireRequests.values()) clearTimeout(request.timer);
    wireRequests.clear(); transfers.clear();
    removeEventListener('message', receiveHostPush);
    removeEventListener('pagehide', dispose);
    pending.clear(); listeners.clear(); deltaListeners.clear(); sdkListeners.clear();
    if (window.NyxBridge) window.NyxBridge.onmessage = null;
  };
  Object.defineProperty(window, '__nyxDispose', {value: dispose});
  addEventListener('pagehide', dispose);
  const ctx = {};
  if (cfg.ui) ctx.root = document.getElementById('panel');
  if (cfg.sdk) ctx.sdk = sdk;
  if (cfg.chat) {
    ctx.context = cfg.context;
    ctx.events = Object.freeze({on(name, fn) {
      if (closed) throw new Error('plugin_closed');
      if (!['draft.changed','turn.saved','reply.completed'].includes(name) || typeof fn !== 'function')
        throw new Error('unsupported event');
      if (!listeners.has(name)) listeners.set(name, new Set());
      listeners.get(name).add(fn); return () => listeners.get(name)?.delete(fn);
    }});
  }
  if (cfg.storage) ctx.storage = Object.freeze({
    initialState: Object.freeze(cfg.initialState), get: key => storage('get', key),
    set: (key,value) => storage('set',key,value)
  });
  if (cfg.generation) {
    ctx.generation = Object.freeze({
      generate: config => generate('generate', config),
      generateRaw: config => generate('generateRaw', config),
      stopGenerationById: async label => stopGeneration(true, label),
      stopAllGeneration: () => stopGeneration(false),
      onDelta(fn) {
        if (closed) throw new Error('plugin_closed');
        if (typeof fn !== 'function') throw new Error('invalid_listener');
        deltaListeners.add(fn);
        return () => deltaListeners.delete(fn);
      }
    });
  }
  (async () => {
    if (cfg.sdk) {
      const facade = await import(cfg.sdkEntry);
      if (closed) return;
      if (typeof facade.createNyxSdk !== 'function') throw new Error('sdk_unavailable');
      const publicSdk = facade.createNyxSdk(ctx.sdk, ctx.generation);
      if (!publicSdk || typeof publicSdk !== 'object' || Array.isArray(publicSdk))
        throw new Error('sdk_unavailable');
      ctx.sdk = Object.freeze(publicSdk);
      Object.defineProperty(window, 'Nyx', {value: ctx.sdk});
    }
    const module = await import(cfg.entry);
    if (closed) return;
    await module.activate(Object.freeze(ctx));
    if (!closed) send('ready','runtime.lifecycle');
  })().catch(error => {
    try {
      console.error('[nyx-plugin] load failed', error && error.message, error && error.stack);
    } catch (_) {}
    if (!closed) send('failed','runtime.lifecycle');
  });
})();
""".trimIndent()
