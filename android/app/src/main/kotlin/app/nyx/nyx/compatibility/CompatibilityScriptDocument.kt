// 在作者脚本前安装不透明帧传输与测高；卡片不能访问宿主 DOM 或获得原生对象。
package app.nyx.nyx.compatibility

internal fun compatibilityScriptDocument(
    document: CompatibilityDocument,
    ticket: String,
    bridgeScript: String,
    stylesheet: String?,
    backgroundScripts: List<String> = emptyList(),
): String {
    val prelude = """
(() => {
  'use strict';
  const ticket = ${compatibilityQuote(ticket)}, marker = 'nyx-card-v1';
  const parentWindow = window.parent, send = parentWindow.postMessage.bind(parentWindow);
  const now = typeof performance === 'object' ? performance.now.bind(performance) : Date.now.bind(Date);
  const timeoutMs = 30000;
  const pending = new Map(); let sequence = 0, closed = false, queued = 0, observer;
  let lastHeight = 0, lastViewport = 0, lastSnapshotRevision = -1;
  let rootScroll = false, layoutObserver, layoutTimer = 0;
  const error = code => Object.assign(new Error(code), {code});
  const emit = value => send(Object.assign({marker, ticket}, value), '*');
  const cleanPending = (requestId, item) => {
    if (!pending.delete(requestId)) return false;
    clearTimeout(item.timer);
    item.removeAbort();
    return true;
  };
  const close = () => {
    if (closed) return; closed = true;
    for (const item of [...pending.values()]) item.settleCancelled('closed');
    observer && observer.disconnect();
    layoutObserver && layoutObserver.disconnect();
    if (layoutTimer) clearTimeout(layoutTimer);
    if (queued) cancelAnimationFrame(queued);
    // Transport revocation also retires the public API before pagehide. Both
    // close functions latch first, so bridge.close -> closeTransport cannot recurse.
    try { bridge.close?.(); } catch (_) { /* Transport is already closed and drained. */ }
  };
  const bridge = {closeTransport: close, request(method, params = {}, options) {
    if (closed) return Promise.reject(error('unavailable'));
    if (pending.size >= 16 || sequence >= Number.MAX_SAFE_INTEGER) return Promise.reject(error('busy'));
    const signal = options?.signal;
    if (signal && (typeof signal.addEventListener !== 'function' ||
        typeof signal.removeEventListener !== 'function')) return Promise.reject(error('invalid'));
    if (signal?.aborted) return Promise.reject(error('cancelled'));
    if (typeof method !== 'string' || !params || typeof params !== 'object' || Array.isArray(params))
      return Promise.reject(error('invalid'));
    let clean;
    try {
      const json = JSON.stringify(params);
      if (json.length > 1048576 || new TextEncoder().encode(json).length > 1048576) throw 0;
      clean = JSON.parse(json);
    } catch (_) { return Promise.reject(error('invalid')); }
    const requestId = ++sequence;
    let cancel;
    const result = new Promise((resolve, reject) => {
      let sent = false;
      const settleCancelled = reason => {
        if (!cleanPending(requestId, item)) return false;
        // 只发送当前文档的私有序号，不暴露原生租约。
        if (sent) try { emit({kind: 'cancel', requestId, reason}); } catch (_) {}
        reject(error(reason === 'closed' ? 'unavailable' : reason));
        return true;
      };
      cancel = () => settleCancelled('cancelled');
      const expiresAt = now() + timeoutMs;
      const timer = setTimeout(() => settleCancelled('timeout'), timeoutMs);
      const removeAbort = () => { try { signal?.removeEventListener('abort', cancel); } catch (_) {} };
      const item = {resolve, reject, timer, expiresAt, settleCancelled, removeAbort};
      pending.set(requestId, item);
      try {
        signal?.addEventListener('abort', cancel, {once: true});
        if (signal?.aborted) { cancel(); return; }
        if (!pending.has(requestId)) return;
        emit({kind: 'request', requestId, method, params: clean});
        sent = true;
      } catch (_) {
        if (cleanPending(requestId, item)) reject(error('unavailable'));
      }
    });
    Object.defineProperty(result, 'cancel', {value: () => cancel()});
    return result;
  }};
  Object.defineProperty(window, '__nyxCompatBridge', {value: bridge, writable: false});
  Object.defineProperty(window, '__nyxCardMessageIndex', {value: ${document.messageIndex ?: "null"}, writable: false});
  for (const key of ['RTCPeerConnection','webkitRTCPeerConnection','RTCIceGatherer','WebTransport',
      'WebSocket','Worker','SharedWorker','open','PaymentRequest','PresentationRequest']) {
    try { Object.defineProperty(window, key, {value: undefined, configurable: false, writable: false}); } catch (_) {}
  }
  const measure = () => {
    queued = 0; if (closed || !document.body) return;
    const body = document.body, rect = body.getBoundingClientRect(), style = window.getComputedStyle(body);
    const pixel = value => Math.max(0, parseFloat(value) || 0);
    // 根元素 scrollHeight 至少等于 iframe 视口，会把上次高度永久锁住；只测真实正文范围。
    const natural = Math.max(body.scrollHeight, body.offsetHeight, rect.height) +
      rect.top + window.scrollY + pixel(style.marginBottom);
    const flowHeight = Math.max(body.offsetHeight, rect.height) - pixel(style.paddingTop) -
      pixel(style.paddingBottom) - pixel(style.borderTopWidth) - pixel(style.borderBottomWidth);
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
    // 定位壳由宿主视口定高，不把作者 bottom/vh 随 iframe 改变的值反馈成新高度。
    const viewport = Math.max(1, Math.min(8192, lastViewport || window.innerHeight || 1));
    const height = positionedRoot ? viewport : Math.max(1, Math.min(32768, Math.ceil(natural)));
    const nextRootScroll = positionedRoot || natural > 32768;
    if (rootScroll !== nextRootScroll) {
      rootScroll = nextRootScroll;
      document.documentElement.style.setProperty('overflow-y', rootScroll ? 'auto' : 'hidden', 'important');
      body.style.setProperty('overflow', rootScroll ? 'visible' : 'hidden', 'important');
    }
    if (height === lastHeight) return;
    lastHeight = height; emit({kind: 'height', height});
  };
  const schedule = () => { if (!queued && !closed) queued = requestAnimationFrame(measure); };
  window.addEventListener('message', event => {
    const data = event.data;
    if (event.source !== parentWindow || !data || data.marker !== marker || data.ticket !== ticket) return;
    if (data.kind === 'revoke') { close(); return; }
    if (data.kind === 'viewport' && Number.isFinite(data.height) && data.height >= 1 && data.height <= 8192) {
      if (lastViewport === data.height) return;
      lastViewport = data.height;
      document.documentElement.style.setProperty('--TH-viewport-height', (data.height / 100) + 'px');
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
    if (data.kind !== 'result' || !Number.isSafeInteger(data.requestId)) return;
    const item = pending.get(data.requestId); if (!item) return;
    if (now() >= item.expiresAt) { item.settleCancelled('timeout'); return; }
    if (!cleanPending(data.requestId, item)) return;
    if (data.ok === true) item.resolve(data.value); else item.reject(error(data.error || 'host_failure'));
  });
  let reported = false;
  const failed = () => { if (!reported && !closed) { reported = true; emit({kind: 'diagnostic', code: 'script_failed'}); } };
  window.addEventListener('error', failed);
  window.addEventListener('unhandledrejection', failed);
  window.addEventListener('pagehide', close, {once: true});
  document.addEventListener('DOMContentLoaded', () => {
    document.documentElement.style.setProperty('overflow', 'hidden', 'important');
    if (document.body) document.body.style.setProperty('overflow', 'hidden', 'important');
    if (window.ResizeObserver && document.body) { observer = new ResizeObserver(schedule); observer.observe(document.body); }
    if (window.MutationObserver && document.body) {
      // 只观察布局信号，不读取文本；突发修改合并为至多每 100ms 一次测量。
      layoutObserver = new MutationObserver(() => {
        if (closed || layoutTimer) return;
        layoutTimer = setTimeout(() => { layoutTimer = 0; schedule(); }, 100);
      });
      layoutObserver.observe(document.body, {subtree: true, childList: true, characterData: true,
        attributes: true, attributeFilter: ['class', 'style', 'hidden', 'open', 'width', 'height']});
    }
    emit({kind: 'ready'}); schedule();
  }, {once: true});
  window.addEventListener('load', schedule); window.addEventListener('resize', schedule);
})();
""".trimIndent()
    fun script(source: String, module: Boolean = false) =
        (if (module) "<script type='module'>" else "<script>") +
        source.replace(Regex("</script", RegexOption.IGNORE_CASE)) { "<\\/script" } +
        "</script>"
    val link = stylesheet?.let { "<link rel='stylesheet' href='$it'>" } ?: ""
    val background = backgroundScripts.joinToString("") { script(it, module = true) }
    val prefix = script(prelude) + script(bridgeScript) + background + link
    // 位于整个作者 HTML 之前（doctype 之后），包括带事件属性的 html/head 标签之前。
    val html = document.html.trim()
    val doctype = Regex("^<!doctype\\s+html\\b[^>]*>", RegexOption.IGNORE_CASE).find(html)
    val at = doctype?.range?.last?.plus(1) ?: 0
    return html.substring(0, at) + prefix + html.substring(at)
}
