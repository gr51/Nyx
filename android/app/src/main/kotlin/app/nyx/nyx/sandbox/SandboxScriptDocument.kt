// 在作者脚本前安装同源帧传输、旧 WebView 补丁与测高；生成与密钥留在原生宿主，卡片只经消息桥请求。
package app.nyx.nyx.sandbox

import org.json.JSONObject

internal fun compatibilityScriptDocument(
    document: SandboxDocument,
    documentUrl: String,
    bridgeScript: String,
    stylesheet: String?,
    backgroundModuleUrls: List<String> = emptyList(),
    offlineLibraries: Map<String, String> = emptyMap(),
    scope: Map<String, Any>,
    initialDataUrl: String,
): String {
    val prelude = compatibilityScriptPrelude(document.messageIndex, documentUrl, offlineLibraries, scope)
    fun script(source: String) = "<script>" +
        source.replace(Regex("</script", RegexOption.IGNORE_CASE)) { "<\\/script" } + "</script>"
    val link = stylesheet?.let { "<link rel='stylesheet' href='$it'>" } ?: ""
    // 数据优先复用同源父页已解析的 __nyxSandboxInitialData，未就绪时再回退到本帧独立解析阻塞脚本。
    val dataLoader = "(()=>{if(window.__nyxSandboxInitialData!==undefined)return;" +
        "try{if(window.parent&&window.parent!==window&&window.parent.__nyxSandboxInitialData!==undefined){" +
        "Object.defineProperty(window,'__nyxSandboxInitialData',{value:window.parent.__nyxSandboxInitialData,writable:false,configurable:false});return;}}catch(_){}" +
        "document.write('<script src='+${compatibilityHtmlString(initialDataUrl)}+'><'+'/script>');})()"
    val prefix = injectedClassicScript(prelude) + script(dataLoader) +
        injectedClassicScript(bridgeScript) + link
    // 在真正的 head 中先装桥，不让浏览器提前创建隐式 head 丢掉作者属性。
    val html = document.html.trim()
    val at = compatibilityHeadInsertionIndex(html)
    val close = compatibilityDocumentEnd.find(html)?.range?.first ?: html.length
    // 后台脚本使用独立响应加载，源码不经过 HTML script tokenizer。
    val background = backgroundModuleUrls.joinToString("") { "<script type='module' src='$it'></script>" }
    val content = html.substring(0, at) + prefix + html.substring(at, close) + background + html.substring(close)
    if (offlineLibraries.isEmpty()) return content

    // 先在同一个沙箱文档加载审核过的 ESM（优先复用同源父页预载模块与 initialData），再把原文交还 HTML 解析器。
    // 保留作者脚本的解析顺序及 document.write 语义，不改写作者标签或库字节。
    val preload = """
(() => {
  'use strict';
  const libraries = JSON.parse(${compatibilityHtmlString(JSONObject(offlineLibraries).toString())});
  const loaded = Object.create(null);
  let finished = false;
  const finish = (shared) => {
    if (finished) return;
    finished = true;
    clearTimeout(deadline);
    window.removeEventListener('pagehide', cancel);
    try {
      if (window.parent && window.parent !== window && window.parent.__nyxSandboxInitialData !== undefined) {
        Object.defineProperty(window, '__nyxSandboxInitialData', {
          value: window.parent.__nyxSandboxInitialData, writable: false, configurable: false,
        });
      }
    } catch (_) {}
    Object.defineProperty(window, '__nyxPreloadedOfflineModules', {
      value: shared || Object.freeze(loaded), configurable: true,
    });
    document.open();
    document.write(${compatibilityHtmlString(content)});
    document.close();
  };
  const cancel = () => {
    finished = true;
    clearTimeout(deadline);
  };
  const deadline = setTimeout(() => finish(null), ${if (document.messageIndex != null) 3500 else 1500});
  window.addEventListener('pagehide', cancel, {once: true});
  const waitInitialData = async () => {
    try {
      if (window.parent && window.parent !== window) {
        if (window.parent.__nyxSandboxInitialData !== undefined) return;
        if (window.parent.__nyxHostInitialDataReady) {
          await Promise.race([
            window.parent.__nyxHostInitialDataReady,
            new Promise(r => setTimeout(r, 800)),
          ]);
        }
      }
    } catch (_) {}
  };
  const waitFrameReady = async () => {
    const idx = ${document.messageIndex ?: "null"};
    if (idx === null) return;
    try {
      const hook = window.parent && window.parent !== window ? window.parent.__nyxBeforeFrameMount : null;
      if (typeof hook === 'function') {
        await Promise.race([
          Promise.resolve(hook(idx)),
          new Promise(r => setTimeout(r, 2500)),
        ]);
      }
    } catch (_) {}
  };
  const loadLibs = async () => {
    let shared = null;
    try {
      if (window.parent && window.parent !== window) {
        if (window.parent.__nyxHostOfflineModules) {
          shared = window.parent.__nyxHostOfflineModules;
        } else if (window.parent.__nyxHostOfflineModulesReady) {
          shared = await Promise.race([
            window.parent.__nyxHostOfflineModulesReady,
            new Promise(r => setTimeout(() => r(null), 800)),
          ]);
        }
      }
    } catch (_) {}
    // jQuery 依赖当前帧的 window/document，始终在本帧独立加载；其余无状态库复用父页已解析模块。
    const missing = [];
    for (const [name, url] of Object.entries(libraries)) {
      if (name !== '$' && name !== 'jQuery' && shared && shared[name] !== undefined) {
        loaded[name] = shared[name];
      } else {
        missing.push([name, url]);
      }
    }
    if (missing.length > 0) {
      await Promise.race([
        Promise.all(missing.map(async ([name, url]) => {
          try {
            const module = await import(url);
            if (!finished) loaded[name] = module;
          } catch (_) { /* 运行时按实际未加载的库报告失败。 */ }
        })),
        new Promise(r => setTimeout(r, 800)),
      ]);
    }
    return null;
  };
  Promise.all([waitInitialData(), loadLibs(), waitFrameReady()]).then(([, shared]) => {
    if (!finished) setTimeout(() => finish(shared), 0);
  });
})();
""".trimIndent()
    return "<!doctype html><meta charset='utf-8'>" + script(preload)
}

// 用 textContent 安装宿主脚本，避免字符串中的 </script> 被 HTML 解析器截断；不接管作者的脚本类型。
private fun injectedClassicScript(source: String): String {
    if (source.isBlank()) return ""
    return "<script>(()=>{const c=document.currentScript,s=document.createElement('script');" +
        "s.textContent=${compatibilityHtmlString(source)};c.after(s);c.remove();})()</script>"
}

// JSON 字符串嵌入原生生成的 script 元素时，不允许内容影响 HTML tokenizer。
private fun compatibilityHtmlString(value: String) = sandboxQuote(value).replace("<", "\\u003c")

// 后台和消息文档共用同一传输；后台不安装消息布局和表单观察器，也不借用消息帧身份。
internal fun compatibilityScriptPrelude(
    messageIndex: Long?,
    documentUrl: String,
    offlineLibraries: Map<String, String>,
    scope: Map<String, Any>,
    backgroundScriptId: String? = null,
): String {
    val sessionId = scope["sessionId"] as? String ?: throw SandboxRejection("invalid_input")
    val epoch = compatibilityInteger(scope["epoch"], 0)
    val generation = compatibilityInteger(scope["generation"], 1)
    val backgroundScriptLiteral = backgroundScriptId?.let(::sandboxQuote) ?: "null"
    val backgroundEnabled = backgroundScriptId != null
    rejectUnless(SandboxResources.identifier.matches(sessionId))
    return """
(() => {
  'use strict';
  const marker = 'nyx-card-v1';
  // 旧 Android WebView 缺少的常用内建方法，仅在缺失时补齐，不覆盖已有实现。
  const definePolyfill = (target, name, value) => {
    if (typeof target[name] === 'function') return;
    try { Object.defineProperty(target, name, {value, configurable: true, writable: true}); } catch (_) {}
  };
  const relativeIndex = (length, value) => {
    const index = Math.trunc(Number(value)) || 0;
    return index < 0 ? length + index : index;
  };
  definePolyfill(Array.prototype, 'at', function (value) {
    const index = relativeIndex(this.length, value);
    return index >= 0 && index < this.length ? this[index] : undefined;
  });
  definePolyfill(String.prototype, 'at', function (value) {
    const text = String(this), index = relativeIndex(text.length, value);
    return index >= 0 && index < text.length ? text[index] : undefined;
  });
  definePolyfill(Array.prototype, 'findLastIndex', function (predicate, self) {
    for (let index = this.length - 1; index >= 0; index--) if (predicate.call(self, this[index], index, this)) return index;
    return -1;
  });
  definePolyfill(Array.prototype, 'findLast', function (predicate, self) {
    for (let index = this.length - 1; index >= 0; index--) if (predicate.call(self, this[index], index, this)) return this[index];
    return undefined;
  });
  definePolyfill(Array.prototype, 'toSorted', function (compare) { return Array.prototype.slice.call(this).sort(compare); });
  definePolyfill(Array.prototype, 'toReversed', function () { return Array.prototype.slice.call(this).reverse(); });
  // 结构化克隆的轻量替代：覆盖 JSON 类数据、Date、RegExp、Map、Set、类型数组与循环引用；函数与 Symbol 抛错。
  definePolyfill(window, 'structuredClone', function (value) {
    const seen = new Map();
    const copy = item => {
      if (typeof item === 'function' || typeof item === 'symbol') throw new TypeError('DataCloneError');
      if (item === null || typeof item !== 'object') return item;
      if (seen.has(item)) return seen.get(item);
      let result;
      if (item instanceof Date) result = new Date(item.getTime());
      else if (item instanceof RegExp) result = new RegExp(item.source, item.flags);
      else if (ArrayBuffer.isView(item)) result = item.slice();
      else if (item instanceof Map) {
        result = new Map(); seen.set(item, result);
        item.forEach((v, k) => result.set(copy(k), copy(v))); return result;
      } else if (item instanceof Set) {
        result = new Set(); seen.set(item, result);
        item.forEach(v => result.add(copy(v))); return result;
      } else if (Array.isArray(item)) {
        result = []; seen.set(item, result);
        item.forEach((v, i) => { result[i] = copy(v); }); return result;
      } else {
        result = {}; seen.set(item, result);
        for (const key of Object.keys(item)) result[key] = copy(item[key]); return result;
      }
      seen.set(item, result); return result;
    };
    return copy(value);
  });
  const parentWindow = window.parent, send = parentWindow.postMessage.bind(parentWindow);
  const hostOrigin = new URL(${sandboxQuote(documentUrl)}).origin;
  const sessionScope = Object.freeze({sessionId: ${sandboxQuote(sessionId)},
    epoch: $epoch, generation: $generation});
  const background = ${backgroundEnabled};
  let mount = null;
  const mountQueue = [];
  const now = typeof performance === 'object' ? performance.now.bind(performance) : Date.now.bind(Date);
  const timeoutMs = 180000;
  // 定位壳与视口测高上限；流式内容另由 maxInline 约束。
  const maxViewport = 20000;
  const pending = new Map(); let sequence = 0, closed = false, queued = 0, observer;
  let lastHeight = 0, lastViewport = 0, lastSnapshotRevision = -1, lastOverflow = false, lastInteractiveScroll = false;
  let rootScroll = false, layoutObserver, layoutTimer = 0, clickTimer1 = 0, clickTimer2 = 0;
  const error = code => Object.assign(new Error(code), {code});
  const emit = value => {
    if (mount === null) {
      mountQueue.push(value); return;
    }
    send(Object.assign({marker, ...sessionScope, mount}, value), hostOrigin);
  };
  const cleanPending = (requestId, item) => {
    if (!pending.delete(requestId)) return false;
    clearTimeout(item.timer);
    item.removeAbort();
    return true;
  };
  const close = () => {
    if (closed) return; closed = true;
    for (const item of [...pending.values()]) {
      // 卡片脚本在点击回调内同步发起请求后立刻自删 iframe（如 removeOwnIframe()）时，
      // 同步触发的 pagehide/unload 会立刻走到 close()；对已经发出的写操作不再补发 cancel，
      // 让宿主按当前租约完成受理，避免把用户刚点选的动作半路撤回。
      if (!item.sent) item.settleCancelled('closed');
      else cleanPending(item.requestId, item);
    }
    mountQueue.length = 0; mount = null;
    observer && observer.disconnect();
    layoutObserver && layoutObserver.disconnect();
    if (layoutTimer) clearTimeout(layoutTimer);
    if (clickTimer1) clearTimeout(clickTimer1);
    if (clickTimer2) clearTimeout(clickTimer2);
    if (formPersistTimer) clearTimeout(formPersistTimer);
    if (queued) cancelAnimationFrame(queued);
    try { bridge.close?.(); } catch (_) { /* Transport is already closed and drained. */ }
  };
  const bridge = {closeTransport: close, request(method, params = {}, options) {
    if (closed) return Promise.reject(error('unavailable'));
    if (sequence >= Number.MAX_SAFE_INTEGER) return Promise.reject(error('busy'));
    const signal = options?.signal;
    if (signal && (typeof signal.addEventListener !== 'function' ||
        typeof signal.removeEventListener !== 'function')) return Promise.reject(error('invalid'));
    if (signal?.aborted) return Promise.reject(error('cancelled'));
    if (typeof method !== 'string' || !params || typeof params !== 'object' || Array.isArray(params))
      return Promise.reject(error('invalid'));
    let clean;
    try {
      const json = JSON.stringify(params);
      clean = JSON.parse(json);
    } catch (_) { return Promise.reject(error('invalid')); }
    const requestId = ++sequence;
    let cancel;
    const result = new Promise((resolve, reject) => {
      let sent = false;
      const settleCancelled = reason => {
        if (!cleanPending(requestId, item)) return false;
        // 只发送当前文档的私有序号，不暴露原生租约。
        if (sent && mount !== null) try { emit({kind: 'cancel', requestId, reason}); } catch (_) {}
        reject(error(reason === 'closed' ? 'unavailable' : reason));
        return true;
      };
      cancel = () => settleCancelled('cancelled');
      const expiresAt = now() + timeoutMs;
      const timer = setTimeout(() => settleCancelled('timeout'), timeoutMs);
      const removeAbort = () => { try { signal?.removeEventListener('abort', cancel); } catch (_) {} };
      const item = {requestId, sent: false, resolve, reject, timer, expiresAt, settleCancelled, removeAbort};
      pending.set(requestId, item);
      try {
        signal?.addEventListener('abort', cancel, {once: true});
        if (signal?.aborted) { cancel(); return; }
        if (!pending.has(requestId)) return;
        emit({kind: 'request', requestId, method, params: clean});
        sent = true;
        item.sent = true;
      } catch (_) {
        if (cleanPending(requestId, item)) reject(error('unavailable'));
      }
    });
    Object.defineProperty(result, 'cancel', {value: () => cancel()});
    return result;
  }};
  const offlineModules = window.__nyxPreloadedOfflineModules;
  delete window.__nyxPreloadedOfflineModules;
  Object.defineProperties(bridge, {
    offlineLibraries: {value: Object.freeze(JSON.parse(${compatibilityHtmlString(JSONObject(offlineLibraries).toString())}))},
    offlineLibraryModules: {value: offlineModules ?? Object.freeze(Object.create(null))},
  });
  Object.defineProperty(window, '__nyxCompatBridge', {value: bridge, writable: false});
  Object.defineProperty(window, '__nyxCardMessageIndex', {value: ${messageIndex ?: "null"}, writable: false});
  Object.defineProperty(window, '__nyxBackgroundScriptId', {value: ${backgroundScriptLiteral}, writable: false});
  const storageBacking = new Map(), storageCommitted = new Map(), sessionBacking = new Map();
  let storageEpoch = -1, storageRevision = 0, storageReady = false, storageNeedsReset = true, storageFault = null;
  let storageTail = Promise.resolve(), storageQueued = 0, storageResetPromise = null;
  const replaceStorage = (backing, entries) => {
    backing.clear(); for (const [key, value] of entries) backing.set(key, value);
  };
  const storageEntries = entries => {
    if (!entries || typeof entries !== 'object') throw error('invalid');
    const result = Array.isArray(entries) ? entries : Object.entries(entries);
    if (result.some(entry => !Array.isArray(entry) || entry.length !== 2 ||
        typeof entry[0] !== 'string' || !entry[0] || typeof entry[1] !== 'string')) throw error('invalid');
    return result;
  };
  const storageStatus = () => Object.freeze({epoch: storageEpoch, revision: storageRevision, ready: storageReady,
    needsReset: storageNeedsReset, pending: storageQueued, error: storageFault?.code || null});
  const requireStorage = epoch => {
    if (closed) throw error('unavailable');
    if (epoch !== storageEpoch) throw error('stale');
    if (!storageReady || storageNeedsReset) throw error('storage_needs_reset');
  };
  const failStorage = reason => {
    storageNeedsReset = true;
    storageFault ??= reason?.code ? reason : error('host_failure');
    replaceStorage(storageBacking, storageCommitted);
  };
  const applyStorage = (backing, op, key, value) => {
    if (op === 'clear') backing.clear(); else if (op === 'remove') backing.delete(key); else backing.set(key, value);
  };
  const persistStorage = (op, key, value) => {
    const epoch = storageEpoch;
    requireStorage(epoch);
    if (storageResetPromise) throw error('storage_needs_reset');
    if (op !== 'clear' && !key) throw error('invalid');
    if (storageQueued >= 64) throw error('busy');
    applyStorage(storageBacking, op, key, value);
    storageQueued++;
    const work = storageTail.then(async () => {
      requireStorage(epoch);
      const params = Object.assign({expectedEpoch: epoch, expectedRevision: storageRevision},
        op === 'clear' ? {} : op === 'remove' ? {key} : {key, value});
      const ack = await bridge.request('storage.' + op, params);
      requireStorage(epoch);
      if (ack?.ok !== true || ack.revision !== storageRevision + 1) throw error('stale');
      applyStorage(storageCommitted, op, key, value);
      storageRevision = ack.revision;
    });
    // Observe every rejection immediately. The explicit flush/status API and
    // subsequent synchronous writes expose failure until an authoritative reset.
    storageTail = work.then(
      () => { if (epoch === storageEpoch) storageQueued--; },
      reason => { if (epoch === storageEpoch) { storageQueued--; failStorage(reason); } },
    );
  };
  Object.defineProperty(window, '__nyxCardStorage', {value: Object.freeze({
    get status() { return storageStatus(); },
    async flush() {
      const epoch = storageEpoch;
      await (storageResetPromise || storageTail);
      if (epoch !== storageEpoch) throw error('stale');
      if (storageFault) throw storageFault;
      requireStorage(epoch); return storageStatus();
    },
    reset() {
      if (closed) return Promise.reject(error('unavailable'));
      if (storageResetPromise) return storageResetPromise;
      const epoch = storageEpoch;
      const work = storageTail.then(async () => {
        if (closed) throw error('unavailable');
        if (epoch !== storageEpoch) throw error('stale');
        storageNeedsReset = true;
        const ack = await bridge.request('storage.reset', {expectedEpoch: epoch});
        if (closed) throw error('unavailable');
        if (epoch !== storageEpoch) throw error('stale');
        if (!ack || !Number.isSafeInteger(ack.revision) || ack.revision < storageRevision ||
            ack.ready !== true || ack.needsReset !== false) throw error('invalid');
        const entries = storageEntries(ack.entries);
        replaceStorage(storageCommitted, entries); replaceStorage(storageBacking, entries);
        storageRevision = ack.revision; storageReady = true; storageNeedsReset = false; storageFault = null;
        restoreFormSnapshot();
        return storageStatus();
      });
      storageResetPromise = work.then(value => {
        if (epoch === storageEpoch) storageResetPromise = null;
        return value;
      }, reason => {
        if (epoch === storageEpoch) { storageResetPromise = null; failStorage(reason); }
        throw reason;
      });
      return storageResetPromise;
    },
  }), writable: false});
  const makeStorage = (backing, persistent) => {
    const mutate = (op, key, value) => {
      if (persistent) persistStorage(op, key, value); else applyStorage(backing, op, key, value);
    };
    return Object.freeze({
      get length() { return backing.size; },
      key(i) { const idx = Number(i); return Number.isInteger(idx) && idx >= 0 && idx < backing.size ? Array.from(backing.keys())[idx] : null; },
      getItem(k) { const key = String(k); return backing.has(key) ? backing.get(key) : null; },
      setItem(k, v) { mutate('set', String(k), String(v)); },
      removeItem(k) { mutate('remove', String(k)); },
      clear() { mutate('clear'); },
    });
  };
  let formPersistTimer = 0;
  const captureFormSnapshot = () => {
    if (!document.body || typeof document.querySelectorAll !== 'function') return;
    const fields = {};
    for (const el of document.querySelectorAll('input[id], textarea[id], select[id]')) {
      if (el.type === 'password' || el.type === 'file') continue;
      if (el.type === 'checkbox' || el.type === 'radio') fields[el.id] = {c: Boolean(el.checked)};
      else if (typeof el.value === 'string') fields[el.id] = {v: el.value};
    }
    if (Object.keys(fields).length > 0) {
      try { window.localStorage.setItem('__nyx_form_state_v1', JSON.stringify(fields)); } catch (_) {}
    }
  };
  const restoreFormSnapshot = () => {
    if (!document.body || typeof document.getElementById !== 'function') return;
    try {
      const raw = window.localStorage.getItem('__nyx_form_state_v1');
      if (!raw) return;
      const fields = JSON.parse(raw);
      if (!fields || typeof fields !== 'object') return;
      for (const [id, state] of Object.entries(fields)) {
        const el = document.getElementById(id);
        if (!el || !state || typeof state !== 'object') continue;
        if (Object.prototype.hasOwnProperty.call(state, 'c')) el.checked = Boolean(state.c);
        else if (typeof state.v === 'string' && el.value !== state.v) el.value = state.v;
      }
    } catch (_) {}
  };
  Object.defineProperty(window, '__nyxHydrateStorage', {
    value: (entries, state) => {
      const epoch = state?.epoch ?? 0;
      const revision = state?.revision ?? 0;
      if (closed || !Number.isSafeInteger(epoch) || epoch < 0 || epoch < storageEpoch ||
          !Number.isSafeInteger(revision) || revision < 0 ||
          (epoch === storageEpoch && revision < storageRevision)) return;
      const clean = storageEntries(entries);
      if (epoch > storageEpoch) {
        // Pinned frames may survive a host rebind; no queued work from the old
        // epoch may update the next host or its local mirror.
        storageEpoch = epoch; storageRevision = revision; storageReady = false;
        storageNeedsReset = true; storageFault = null;
        storageTail = Promise.resolve(); storageQueued = 0; storageResetPromise = null;
        replaceStorage(storageCommitted, clean); replaceStorage(storageBacking, clean);
      } else if (storageQueued || storageResetPromise || storageFault) return;
      if (state && (state.ready !== true || state.needsReset !== false)) {
        storageReady = state.ready === true; failStorage(error('storage_needs_reset')); return;
      }
      replaceStorage(storageCommitted, clean); replaceStorage(storageBacking, clean);
      storageRevision = revision; storageReady = true; storageNeedsReset = false; storageFault = null;
      if (document.body) restoreFormSnapshot();
    },
    writable: false,
  });
  try {
    Object.defineProperty(window, 'localStorage', {value: makeStorage(storageBacking, true), configurable: true});
    Object.defineProperty(window, 'sessionStorage', {value: makeStorage(sessionBacking, false), configurable: true});
  } catch (_) {}
  for (const key of ['RTCPeerConnection','webkitRTCPeerConnection','RTCIceGatherer','WebTransport',
      'WebSocket','Worker','SharedWorker','open','PaymentRequest','PresentationRequest']) {
    try { Object.defineProperty(window, key, {value: undefined, configurable: false, writable: false}); } catch (_) {}
  }
  const nonBottomFixed = new WeakSet();
  let fixedBottomAnchor = null;
  const repositionOverlays = () => {
    if (!document.body || typeof document.querySelectorAll !== 'function') return;
    const vw = window.innerWidth || document.documentElement.clientWidth || 360;
    const winH = window.innerHeight || 0;
    const vh = Math.max(240, Math.min(maxViewport, lastViewport || winH || 600));
    const effH = winH || vh;
    let hasFixedBottom = false;
    let matchedBottomEl = null;
    let matchedBottom = 0;
    const place = (el, key, value, priority = 'important') => {
      if (el.style.getPropertyValue(key) !== value || el.style.getPropertyPriority?.(key) !== priority) {
        el.style.setProperty(key, value, priority);
      }
    };
    for (const el of document.querySelectorAll('.rvr-bubble-btn, .rvr-bubble-panel')) {
      if (el.classList.contains('rvr-bubble-btn')) {
        if (!el.dataset.nyxPlaced) {
          el.dataset.nyxPlaced = '1';
          el.style.setProperty('position', 'fixed', 'important');
          el.style.setProperty('top', '10px', 'important');
          el.style.setProperty('right', '12px', 'important');
          el.style.setProperty('bottom', 'auto', 'important');
          el.style.setProperty('left', 'auto', 'important');
        }
      } else if (el.classList.contains('rvr-bubble-panel') && el.classList.contains('open')) {
        const maxH = Math.max(260, Math.floor(vh * 0.78));
        place(el, 'max-height', maxH + 'px');
        const w = el.offsetWidth || Math.min(460, vw - 24);
        const h = Math.min(el.offsetHeight || maxH, maxH);
        place(el, 'left', Math.max(8, Math.floor((vw - w) / 2)) + 'px');
        place(el, 'top', Math.max(12, Math.floor((Math.min(winH || vh, vh) - h) / 2)) + 'px');
      }
    }
    // 验证上一轮触发 padding-bottom 的元素是否随视口底边下移；未下移说明它是 top 定位浮层，
    // 永久忽略以避免加减 72px 导致的高度自激振荡。
    if (fixedBottomAnchor) {
      const a = fixedBottomAnchor;
      if (!a.el.isConnected) {
        fixedBottomAnchor = null;
      } else if (effH >= a.winH + 40) {
        const b = a.el.getBoundingClientRect();
        if (b.bottom - a.bottom < 20) {
          nonBottomFixed.add(a.el);
          fixedBottomAnchor = null;
        } else {
          a.bottom = b.bottom;
          a.winH = effH;
        }
      }
    }
    if (document.body.children && typeof window.getComputedStyle === 'function') {
      for (const el of document.body.children) {
        if (nonBottomFixed.has(el)) continue;
        const cs = window.getComputedStyle(el);
        if (cs.position !== 'fixed' || cs.display === 'none' || cs.visibility === 'hidden' ||
            cs.pointerEvents === 'none' || parseFloat(cs.opacity) <= 0.01) continue;
        // 显式按 top 定位且未锚定 bottom 的浮层（如选项提示气泡/toast）不是底部悬浮栏。
        const inlineTop = el.style?.top;
        const inlineBottom = el.style?.bottom;
        if (inlineTop && inlineTop !== 'auto' && (!inlineBottom || inlineBottom === 'auto')) continue;
        const bounds = el.getBoundingClientRect();
        const inset = effH - bounds.bottom;
        if (bounds.height > 0 && bounds.height <= 120 && inset >= -1 && inset <= 120 && bounds.top > inset) {
          hasFixedBottom = true;
          matchedBottomEl = el;
          matchedBottom = bounds.bottom;
          break;
        }
      }
    }
    if (hasFixedBottom) {
      if (!fixedBottomAnchor || fixedBottomAnchor.el !== matchedBottomEl) {
        fixedBottomAnchor = {el: matchedBottomEl, bottom: matchedBottom, winH: effH};
      }
      place(document.body, 'padding-bottom', '72px', '');
    } else {
      fixedBottomAnchor = null;
      if (document.body.style && document.body.style.paddingBottom === '72px') {
        document.body.style.removeProperty('padding-bottom');
      }
    }
  };
  const measure = () => {
    queued = 0; if (closed || !document.body) return;
    repositionOverlays();
    const body = document.body, rect = body.getBoundingClientRect(), style = window.getComputedStyle(body);
    const pixel = value => Math.max(0, parseFloat(value) || 0);
    let inspected = 0;
    const flowBottom = (el, cs, er) => {
      const bottom = er.bottom - rect.top + pixel(cs.marginBottom);
      const reference = Math.max(240, lastViewport || lastHeight || window.innerHeight || 600);
      // 只剥离随帧高度撑开的最小高度壳；固定尺寸的控件、滚动面板及作者 padding 保持原样。
      if (!el.children?.length || pixel(cs.minHeight) < reference * 0.85 ||
          (cs.overflowY && cs.overflowY !== 'visible') || ++inspected > 256) return bottom;
      let end = er.top - rect.top + pixel(cs.paddingTop), found = false;
      for (const child of el.children) {
        if (++inspected > 256) return bottom;
        if (/^(SCRIPT|STYLE|LINK|TEMPLATE)$/.test(child.tagName || '')) continue;
        const computed = window.getComputedStyle(child);
        if (computed.display === 'none' || computed.visibility === 'hidden' || /^(fixed|absolute)$/.test(computed.position)) continue;
        const bounds = child.getBoundingClientRect();
        if (!(bounds.height > 0)) continue;
        found = true;
        end = Math.max(end, flowBottom(child, computed, bounds));
      }
      return found ? Math.min(bottom, end + pixel(cs.paddingBottom) + pixel(cs.borderBottomWidth) + pixel(cs.marginBottom)) : bottom;
    };
    // 优先测量真实流式子节点边界（跳过 fixed/absolute 浮层与隐藏项），避免父容器或历史高度锁出底部大块空白。
    let childMax = 0, visibleFlowCount = 0;
    if (body.children && body.children.length > 0 && typeof window.getComputedStyle === 'function') {
      for (const el of body.children) {
        const tag = (el.tagName || '').toUpperCase();
        if (tag === 'SCRIPT' || tag === 'STYLE' || tag === 'LINK' || tag === 'TEMPLATE') continue;
        const cs = window.getComputedStyle(el);
        if (cs.display === 'none' || cs.visibility === 'hidden' || cs.position === 'fixed' || cs.position === 'absolute') continue;
        const er = el.getBoundingClientRect();
        const h = Math.max(er.height || 0, el.offsetHeight || 0);
        if (h <= 0) continue;
        visibleFlowCount++;
        const bottom = flowBottom(el, cs, er);
        if (bottom > childMax) childMax = bottom;
      }
    }
    // 正文可能是 body 的直接文本（例如远端卡片 document.write 后），不在 children 中。
    if (document.createRange) {
      const range = document.createRange();
      for (const node of body.childNodes) {
        if (node.nodeType !== 3 || !node.nodeValue.trim()) continue;
        range.selectNodeContents(node);
        const bounds = range.getBoundingClientRect();
        if (bounds.height <= 0) continue;
        visibleFlowCount++;
        childMax = Math.max(childMax, bounds.bottom - rect.top);
      }
    }
    // 计入 body 的 padding-bottom（含为底部 fixed 状态栏预留的内边距），避免帧内出现内滚动条。
    const bodyPaddingBottom = pixel(style.paddingBottom);
    const effectiveBox = (visibleFlowCount > 0 && childMax > 0)
      ? (childMax + bodyPaddingBottom)
      : pixel(style.paddingTop) + bodyPaddingBottom;
    const natural = effectiveBox + rect.top + window.scrollY + pixel(style.marginBottom);
    const flowHeight = (visibleFlowCount > 0 && childMax > 0 ? childMax : Math.max(body.offsetHeight, rect.height)) -
      pixel(style.paddingTop) - pixel(style.paddingBottom) - pixel(style.borderTopWidth) - pixel(style.borderBottomWidth);
    let positionedRoot = false;
    if (flowHeight <= 1 && document.createTreeWalker) {
      const walker = document.createTreeWalker(body, 1); let element, visited = 0;
      while ((element = walker.nextNode())) {
        if (++visited > 256) { positionedRoot = true; break; }
        const computed = window.getComputedStyle(element), bounds = element.getBoundingClientRect();
        if (/^(fixed|absolute)$/.test(computed.position) && computed.display !== 'none' &&
            computed.visibility !== 'hidden' && bounds.width > 0 && bounds.height > 0) {
          positionedRoot = true; break;
        }
      }
    }
    if (!Number.isFinite(natural)) return;
    // 仅定位壳或超出单帧安全上限的超长文档才转为帧内滚动，常规卡片按真实内容高度展开避免被截断或虚高。
    const viewport = Math.max(1, Math.min(maxViewport, lastViewport || window.innerHeight || 1));
    const maxInline = 1200;
    const overflowing = !positionedRoot && natural > maxInline;
    const height = positionedRoot ? viewport : overflowing ? maxInline : Math.max(1, Math.ceil(natural));
    const nextRootScroll = positionedRoot || overflowing;
    // 超长内联文档关闭大容器 backdrop-filter 与 fixed 背景，避免 Chromium/SwiftShader 离屏合成层截断下半部分绘制。
    if (!nextRootScroll && height > 1200) {
      if (style.backgroundAttachment === 'fixed') {
        body.style.setProperty('background-attachment', 'scroll', 'important');
      }
      if (document.querySelectorAll) {
        for (const el of document.querySelectorAll('*')) {
          if (el.offsetHeight > 800) {
            const cs = window.getComputedStyle(el);
            if (cs.position !== 'fixed' && (cs.backdropFilter !== 'none' || cs.webkitBackdropFilter !== 'none')) {
              el.style.setProperty('backdrop-filter', 'none', 'important');
              el.style.setProperty('-webkit-backdrop-filter', 'none', 'important');
            }
            if (cs.backgroundAttachment === 'fixed') {
              el.style.setProperty('background-attachment', 'scroll', 'important');
            }
          }
        }
      }
    }
    if (rootScroll !== nextRootScroll || (overflowing !== lastOverflow)) {
      lastOverflow = overflowing;
      rootScroll = nextRootScroll;
      document.documentElement.style.setProperty('height', rootScroll ? '100%' : '0px', 'important');
      document.documentElement.style.setProperty('overflow-y', rootScroll ? 'auto' : 'hidden', 'important');
      body.style.setProperty('overflow', rootScroll ? 'visible' : 'hidden', 'important');
      emit({kind: 'diagnostic', code: overflowing ? 'layout_overflow' : 'layout_fit'});
    }
    let interactiveScroll = nextRootScroll;
    if (!interactiveScroll) {
      for (const element of document.querySelectorAll('*')) {
        const computed = getComputedStyle(element), bounds = element.getBoundingClientRect();
        if (computed.display === 'none' || computed.visibility === 'hidden' || bounds.width <= 0 || bounds.height <= 0) continue;
        // 仅当真正存在可滚动内容时开启内滚，避免动画/重排瞬间的 2~4px 抖动频繁切换 PlatformView 手势识别器。
        if (/(auto|scroll)/.test(computed.overflowY) && element.scrollHeight > element.clientHeight + 8) {
          interactiveScroll = true; break;
        }
      }
    }
    if (height === lastHeight && interactiveScroll === lastInteractiveScroll) return;
    lastHeight = height; lastInteractiveScroll = interactiveScroll;
    emit({kind: 'height', height, interactiveScroll});
  };
  const schedule = () => { if (!background && !queued && !closed) queued = requestAnimationFrame(measure); };
  window.addEventListener('message', event => {
    const data = event.data;
    if (closed || event.source !== parentWindow || event.origin !== hostOrigin ||
        !data || data.marker !== marker ||
        data.sessionId !== sessionScope.sessionId || data.epoch !== sessionScope.epoch ||
        data.generation !== sessionScope.generation) return;
    if (data.kind === 'mount') {
      if (!Number.isSafeInteger(data.mount) || data.mount < 1 ||
          (mount !== null && mount !== data.mount)) return;
      mount = data.mount;
      for (const value of mountQueue.splice(0)) {
        // 启动握手前已取消或到期的请求不进入原生业务队列。
        if (value.kind === 'request') {
          const item = pending.get(value.requestId);
          if (!item) continue;
          if (now() >= item.expiresAt) { item.settleCancelled('timeout'); continue; }
        }
        emit(value);
      }
      return;
    }
    if (mount === null || data.mount !== mount) return;
    if (data.kind === 'revoke') { close(); return; }
    if (data.kind === 'viewport' && Number.isFinite(data.height) && data.height >= 1 && data.height <= maxViewport) {
      if (lastViewport === data.height) return;
      lastViewport = data.height;
      document.documentElement.style.setProperty('--nyx-viewport-unit', (data.height / 100) + 'px');
      document.documentElement.style.setProperty('--nyx-viewport-height', data.height + 'px');
      schedule(); return;
    }
    if (data.kind === 'state' && data.state && Number.isSafeInteger(data.state.revision) &&
        typeof data.state === 'object' && !Array.isArray(data.state)) {
      const bridge = window.__nyxCompatBridge;
      if (!bridge || typeof bridge.syncSnapshot !== 'function' || data.state.revision < lastSnapshotRevision) return;
      const state = Object.assign({}, data.state);
      state.context = Object.assign({}, data.state.context || {});
      const index = window.__nyxCardMessageIndex;
      if (index === null) delete state.context.message_id; else state.context.message_id = index;
      lastSnapshotRevision = data.state.revision;
      Promise.resolve(bridge.syncSnapshot(state)).catch(failed);
      return;
    }
    if (data.kind === 'hostEvent') {
      if (typeof data.eventId !== 'string' || data.eventId.length < 1 || data.eventId.length > 128 ||
          typeof data.event !== 'string' || data.event.length < 1 || data.event.length > 128 ||
          typeof data.listenerId !== 'string' || data.listenerId.length < 1 || data.listenerId.length > 128 ||
          !Array.isArray(data.args) || data.args.length > 64) return;
      const bridge = window.__nyxCompatBridge;
      if (!bridge || typeof bridge.eventDelivery !== 'function') return;
      // 确认回执由运行时自身的 event.ack 原生请求发出，避免transport重复ACK。
      Promise.resolve(bridge.eventDelivery({eventId: data.eventId, event: data.event,
        listenerId: data.listenerId, args: data.args})).catch(failed);
      return;
    }
    if (data.kind !== 'result' || !Number.isSafeInteger(data.requestId) || data.mount !== mount) return;
    const item = pending.get(data.requestId); if (!item) return;
    if (now() >= item.expiresAt) { item.settleCancelled('timeout'); return; }
    if (!cleanPending(data.requestId, item)) return;
    if (data.ok === true) item.resolve(data.value); else item.reject(error(data.error || 'host_failure'));
  });
  let reported = false;
  const failed = () => { if (!reported && !closed) { reported = true; emit({kind: 'diagnostic', code: 'script_failed'}); } };
  if (Object.keys(bridge.offlineLibraries).some(name =>
      !Object.prototype.hasOwnProperty.call(bridge.offlineLibraryModules, name))) failed();
  window.addEventListener('error', event => {
    // 外部模块加载失败只派发到脚本节点，不会冒泡到 window。
    if (event.target === window || event.target?.tagName === 'SCRIPT') failed();
  }, true);
  window.addEventListener('unhandledrejection', failed);
  window.addEventListener('pagehide', event => {
    // 作者自己的 reload 先通知父页退休旧挂载；宿主销毁后的消息会被 WindowProxy/mount 校验丢弃。
    if (!background && event.isTrusted && !closed) try { emit({kind: 'reload'}); } catch (_) {}
    close();
  }, {once: true});
  if (!background) document.addEventListener('DOMContentLoaded', () => {
    document.documentElement.style.setProperty('overflow', 'hidden', 'important');
    // 固定根包含块为零，流式 body 仍按内容增长；百分比最小高度不再继承上一帧高度。
    document.documentElement.style.setProperty('height', '0px', 'important');
    document.documentElement.style.setProperty('min-height', '0', 'important');
    document.documentElement.style.setProperty('background', 'transparent', 'important');
    if (document.body) {
      document.body.style.setProperty('overflow', 'hidden', 'important');
      document.body.style.setProperty('height', 'auto', 'important');
      document.body.style.setProperty('min-height', '0', 'important');
    }
    if (window.ResizeObserver && document.body) { observer = new ResizeObserver(schedule); observer.observe(document.body); }
    if (window.MutationObserver && document.body) {
      layoutObserver = new MutationObserver(() => {
        if (closed || layoutTimer) return;
        layoutTimer = setTimeout(() => { layoutTimer = 0; schedule(); }, 100);
      });
      layoutObserver.observe(document.body, {subtree: true, childList: true, characterData: true,
        attributes: true, attributeFilter: ['class', 'style', 'hidden', 'open', 'width', 'height']});
    }
    (() => {
      let lastY = null, scroller = null, acc = 0, lastSent = 0;
      const findScroller = target => {
        let node = target instanceof Element ? target : target?.parentElement;
        while (node && node !== document.documentElement) {
          const style = getComputedStyle(node);
          if (/(auto|scroll)/.test(style.overflowY) && node.scrollHeight > node.clientHeight + 2) return node;
          node = node.parentElement;
        }
        const root = document.scrollingElement || document.documentElement;
        return root && root.scrollHeight > root.clientHeight + 2 ? root : null;
      };
      const flush = (force) => {
        if (!acc || closed) return;
        const t = performance.now();
        if (!force && t - lastSent < 16) return;
        const delta = Math.round(acc * 10) / 10;
        acc = 0; lastSent = t;
        if (Math.abs(delta) >= 0.5) emit({kind: 'overscroll', deltaY: delta});
      };
      document.addEventListener('touchstart', e => {
        if (e.touches.length !== 1) { lastY = null; scroller = null; acc = 0; return; }
        lastY = e.touches[0].clientY;
        scroller = findScroller(e.target);
        acc = 0;
      }, {passive: true, capture: true});
      document.addEventListener('touchmove', e => {
        if (e.touches.length !== 1 || lastY === null || closed) return;
        const y = e.touches[0].clientY;
        const dy = lastY - y;
        lastY = y;
        if (Math.abs(dy) < 0.5) return;
        const s = scroller;
        const canScroll = s && (dy > 0
          ? s.scrollTop + s.clientHeight < s.scrollHeight - 2
          : s.scrollTop > 2);
        if (canScroll) { acc = 0; return; }
        if ((acc > 0 && dy < 0) || (acc < 0 && dy > 0)) acc = 0;
        acc += dy;
        flush(false);
      }, {passive: true, capture: true});
      const reset = () => { flush(true); lastY = null; scroller = null; acc = 0; };
      document.addEventListener('touchend', reset, {passive: true, capture: true});
      document.addEventListener('touchcancel', reset, {passive: true, capture: true});
    })();
    if (document.addEventListener) {
      document.addEventListener('toggle', schedule, true);
      document.addEventListener('load', schedule, true);
      document.addEventListener('click', () => {
        if (closed) return;
        if (clickTimer1) clearTimeout(clickTimer1);
        if (clickTimer2) clearTimeout(clickTimer2);
        clickTimer1 = setTimeout(() => { clickTimer1 = 0; schedule(); }, 80);
        clickTimer2 = setTimeout(() => { clickTimer2 = 0; schedule(); }, 300);
      }, true);
      const onFormChange = () => {
        if (closed) return;
        if (formPersistTimer) clearTimeout(formPersistTimer);
        formPersistTimer = setTimeout(() => { formPersistTimer = 0; captureFormSnapshot(); }, 250);
      };
      document.addEventListener('input', onFormChange, true);
      document.addEventListener('change', onFormChange, true);
    }
    restoreFormSnapshot();
    if (document.fonts && document.fonts.ready) {
      document.fonts.ready.then(schedule).catch(() => {});
    }
    emit({kind: 'ready'}); schedule();
  }, {once: true});
  Object.defineProperty(window, '__nyxRequestMeasure', {value: schedule, writable: false});
  window.addEventListener('load', schedule); window.addEventListener('resize', schedule);
  send({marker, ...sessionScope, kind: 'mount'}, hostOrigin);
})();
""".trimIndent()
}
