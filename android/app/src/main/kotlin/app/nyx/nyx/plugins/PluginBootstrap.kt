// 创建局部 DOM 与异步存储 API，在 ESM 依赖及顶层 await 完成后激活插件。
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
  const send = (method, capability, fields = {}) => {
    if (closed) throw new Error('plugin_closed');
    const packet = JSON.stringify({
      sessionId: cfg.sessionId, instanceId: cfg.instanceId, sessionEpoch: cfg.sessionEpoch, run: cfg.run,
      method, capability, ...fields
    });
    if (packet.length > 65536 || new TextEncoder().encode(packet).length > 65536)
      throw new Error('request_too_large');
    NyxBridge.post(packet);
  };
  // 不依赖资源请求回调去拦截实时通信或弹窗。CSP 同时禁用子文档与 worker。
  for (const key of ['RTCPeerConnection','webkitRTCPeerConnection','RTCIceGatherer',
                     'WebTransport','WebSocket','open','PaymentRequest','PresentationRequest']) {
    Object.defineProperty(window, key, {value: undefined, configurable: false, writable: false});
  }
  const pending = new Map(), listeners = new Map(), deltaListeners = new Set();
  let sequence = 0;
  let generation = null;
  const generate = (method, config = {}) => new Promise((resolve, reject) => {
    if (generation) { reject(new Error('generation_busy')); return; }
    if (!config || typeof config !== 'object' || Array.isArray(config)) {
      reject(new Error('invalid_parameters')); return;
    }
    const {generation_id: label, ...params} = config;
    if (label !== undefined && (typeof label !== 'string' || !label.length || label.length > 128)) {
      reject(new Error('invalid_parameters')); return;
    }
    const id = ++sequence;
    send(method, 'chat.generate', {id, config: params});
    generation = {id, label, resolve, reject};
  });
  const stopGeneration = (matchLabel, label) => {
    if (!generation || (matchLabel && generation.label !== label)) return false;
    send('stopGeneration', 'chat.generate', {id: generation.id});
    return true;
  };
  const storage = (operation, key, value) => new Promise((resolve, reject) => {
    if (pending.size >= 16 || typeof key !== 'string' || !/^[A-Za-z0-9_.-]{1,128}$/.test(key) ||
        (operation === 'set' && (typeof value !== 'string' || value.length > 8192))) {
      reject(new Error('invalid storage request')); return;
    }
    const id = ++sequence;
    pending.set(id, {resolve, reject});
    try { send(operation, 'storage.local', {id, key, value}); }
    catch (error) { pending.delete(id); reject(error); }
  });
  Object.defineProperty(window, '__nyxReceive', {value: msg => {
    if (closed) return;
    if (msg.kind === 'generationDelta' && generation && msg.id === generation.id) {
      const label = generation.label;
      for (const fn of [...deltaListeners]) {
        Promise.resolve().then(() => fn(msg.text, label)).catch(() => {});
      }
    } else if (msg.kind === 'reply') {
      if (generation && msg.id === generation.id) {
        const task = generation;
        generation = null;
        if (msg.ok) task.resolve(msg.value);
        else task.reject(new Error(msg.error || 'generation_failed'));
        return;
      }
      const task = pending.get(msg.id); if (!task) return;
      pending.delete(msg.id);
      if (msg.ok) task.resolve(msg.value); else task.reject(new Error('storage unavailable'));
    } else if (msg.kind === 'event') {
      for (const fn of [...(listeners.get(msg.name) || [])]) {
        Promise.resolve().then(() => fn(msg.payload)).catch(() => send('failed','ui.render'));
      }
    }
  }});
  Object.defineProperty(window, '__nyxDispose', {value: () => {
    if (closed) return;
    closed = true;
    const error = new Error('plugin_closed');
    if (generation) { generation.reject(error); generation = null; }
    for (const task of pending.values()) task.reject(error);
    pending.clear(); listeners.clear(); deltaListeners.clear();
  }});
  const ctx = {root: document.getElementById('panel')};
  if (cfg.chat) {
    ctx.context = cfg.context;
    ctx.events = Object.freeze({on(name, fn) {
      if (!['draft.changed','turn.saved','reply.completed'].includes(name) || typeof fn !== 'function')
        throw new Error('unsupported event');
      if (!listeners.has(name)) listeners.set(name, new Set());
      listeners.get(name).add(fn); return () => listeners.get(name).delete(fn);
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
        if (typeof fn !== 'function') throw new Error('invalid_listener');
        deltaListeners.add(fn);
        return () => deltaListeners.delete(fn);
      }
    });
    Object.defineProperty(window, 'TavernHelper', {value: ctx.generation});
  }
  (async () => {
    const module = await import(cfg.entry);
    await module.activate(Object.freeze(ctx));
    send('ready','ui.render');
  })().catch(() => { if (!closed) send('failed','ui.render'); });
})();
""".trimIndent()
