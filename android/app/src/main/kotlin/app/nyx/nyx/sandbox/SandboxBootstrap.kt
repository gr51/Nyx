// 自有宿主管理卡片投影与同源父子外壳；默认静态，显式授权后仅允许沙箱内本地脚本。
package app.nyx.nyx.sandbox

import org.json.JSONObject

internal fun sandboxQuote(value: String): String {
    val quoted = JSONObject.quote(value)
    return buildString(quoted.length) {
        for ((index, char) in quoted.withIndex()) {
            val unpaired = when {
                char.isHighSurrogate() -> !quoted[index + 1].isLowSurrogate()
                char.isLowSurrogate() -> !quoted[index - 1].isHighSurrogate()
                else -> false
            }
            // 保留 JSON 的原始 UTF-16 单元，不让 WebView 转码改变孤立代理项。
            if (unpaired || char.code == 0x2028 || char.code == 0x2029) {
                append("\\u").append(char.code.toString(16).padStart(4, '0'))
            } else append(char)
        }
    }
}

internal fun compatibilityBootstrap(configuration: JSONObject): String = """
(() => {
  'use strict';
  if (window !== window.top) return;
  const initial = JSON.parse(${sandboxQuote(configuration.toString())});
  // 父页提前一次性解析 initialData 与离线库，同源子帧直接复用内存对象，避免 N 帧重复解析数 MB 数据与 ESM 模块。
  if (initial.scriptsEnabled && typeof initial.hostInitialDataUrl === 'string') {
    const initialDataReady = new Promise(resolve => {
      const s = document.createElement('script');
      s.src = initial.hostInitialDataUrl;
      s.onload = () => resolve(window.__nyxSandboxInitialData !== undefined);
      s.onerror = () => resolve(false);
      (document.head || document.documentElement).appendChild(s);
    });
    Object.defineProperty(window, '__nyxHostInitialDataReady', {value: initialDataReady, configurable: true});
  }
  if (initial.scriptsEnabled && initial.offlineLibraries && typeof initial.offlineLibraries === 'object') {
    const entries = Object.entries(initial.offlineLibraries).filter(([name]) => name !== '$' && name !== 'jQuery');
    if (entries.length > 0) {
      const libsReady = Promise.all(entries.map(async ([name, url]) => {
        try { return [name, await import(url)]; } catch (_) { return null; }
      })).then(pairs => {
        const loaded = Object.create(null);
        for (const pair of pairs) { if (pair) loaded[pair[0]] = pair[1]; }
        Object.freeze(loaded);
        Object.defineProperty(window, '__nyxHostOfflineModules', {value: loaded, configurable: true});
        return loaded;
      });
      Object.defineProperty(window, '__nyxHostOfflineModulesReady', {value: libsReady, configurable: true});
    }
  }
  const root = document.getElementById('frames'), slots = new Map();
  // 兼容外壳固定 #nyx-root；作者脚本运行期插入顶层的节点在换卡或关闭时按此根清理，不重载宿主页。
  const shellRoot = document.getElementById('nyx-root') || root;
  const topLevelNodes = () => [document.documentElement, document.head, document.body]
    .filter(Boolean).flatMap(parent => [...parent.children]);
  // 宿主页自身的 head/body/样式/宿主脚本在此刻登记，之后出现在顶层且不属于 #nyx-root 的都是运行期插入。
  const shellNodes = new Set(topLevelNodes());
  const sweepSurfaceNodes = () => {
    for (const node of topLevelNodes()) {
      if (shellNodes.has(node) || node === shellRoot || node.contains(shellRoot)) continue;
      try { node.remove(); } catch (_) {}
    }
    floatingDockHeight = 0;
  };
  let stopped = false;
  // 安装结果由可信原生配置给出；对象缺失或发送失败不能降级为第二条通道。
  const nativeBridge = initial.nativeTransport === 'web-message' ? window.NyxSandboxMessages : null;
  // 同源卡帧可读取父页全局；宿主只在闭包内保留桥对象，原生侧仍逐条核对会话、文档、mount 与方法。
  try { delete window.NyxSandboxMessages; } catch (_) {}
  const nativeReplies = new Map();
  const nativeFits = raw => typeof raw === 'string';
  const nativeForget = requestId => nativeReplies.delete(requestId);
  const nativeSend = (method, params, requestId, onReply) => {
    if ((stopped && method !== 'script.cancel') || !nativeBridge ||
        typeof nativeBridge.postMessage !== 'function' ||
        !['host.ready', 'host.layout', 'host.overscroll', 'script.request', 'script.cancel'].includes(method) ||
        typeof requestId !== 'string' || !/^[A-Za-z][A-Za-z0-9_.:-]{0,95}$/.test(requestId) ||
        !params || typeof params !== 'object' || Array.isArray(params) ||
        nativeReplies.has(requestId)) return false;
    let raw;
    try {
      const nested = JSON.stringify(params);
      if (!nativeFits(nested)) return false;
      raw = JSON.stringify({sessionId: initial.sessionId, epoch: initial.epoch,
        generation: initial.generation, requestId, method, params: JSON.parse(nested)});
      if (!nativeFits(raw)) return false;
    } catch (_) { return false; }
    if (typeof onReply === 'function') nativeReplies.set(requestId, onReply);
    try { nativeBridge.postMessage(raw); return true; }
    catch (_) { nativeForget(requestId); return false; }
  };
  const nativeReceive = event => {
    if (stopped) return;
    let reply;
    try {
      if (!event || !nativeFits(event.data)) return;
      reply = JSON.parse(event.data);
    } catch (_) { return; }
    if (!reply || typeof reply !== 'object' || Array.isArray(reply) ||
        reply.sessionId !== initial.sessionId || reply.epoch !== initial.epoch ||
        reply.generation !== initial.generation || typeof reply.requestId !== 'string' ||
        typeof reply.ok !== 'boolean') return;
    const keys = Object.keys(reply), expected = ['sessionId','epoch','generation','requestId','ok', reply.ok ? 'result' : 'error'];
    if (keys.length !== expected.length || expected.some(key => !Object.prototype.hasOwnProperty.call(reply, key)) ||
        (reply.ok ? !reply.result || typeof reply.result !== 'object' || Array.isArray(reply.result) : typeof reply.error !== 'string')) return;
    const callback = nativeReplies.get(reply.requestId);
    if (!callback) return;
    nativeForget(reply.requestId);
    try { callback(reply); } catch (_) { /* 关联已一次性取走，回调失败不能复活请求。 */ }
  };
  if (nativeBridge && typeof nativeBridge.postMessage === 'function') nativeBridge.onmessage = nativeReceive;
  const nativeClose = () => {
    nativeReplies.clear();
    if (nativeBridge) try { nativeBridge.onmessage = null; } catch (_) {}
  };
  let frameOrder = [], mountSequence = 0;
  // 子帧身份按实例校验：真实 WindowProxy、同源页地址、会话代次与顶层签发的 mount；URL 只用于定位文档。
  const surfaceOrigin = location.origin;
  const mountedSlot = event => Array.from(slots.values()).find(slot =>
    slot.frame && slot.frame.isConnected && event.source === slot.frame.contentWindow);
  const mountMessage = event => {
    const data = event.data;
    if (!data || data.marker !== 'nyx-card-v1') return;
    let slot = mountedSlot(event);
    if (!slot && data.kind === 'request' && Number.isSafeInteger(data.mount) && data.mount >= 1) {
      slot = Array.from(slots.values()).find(item =>
        item.frame && !item.frame.isConnected && item.mount === data.mount);
    }
    if (!slot) return;
    if (event.origin !== surfaceOrigin ||
        data.sessionId !== initial.sessionId || data.epoch !== initial.epoch ||
        data.generation !== initial.generation || stopped) {
      event.stopImmediatePropagation(); return;
    }
    if (data.kind === 'mount') {
      event.stopImmediatePropagation();
      if (data.mount !== undefined || !Number.isSafeInteger(slot.mount) || slot.mount < 1) return;
      slot.frame.contentWindow.postMessage({marker: 'nyx-card-v1',
        sessionId: initial.sessionId, epoch: initial.epoch, generation: initial.generation,
        kind: 'mount', mount: slot.mount}, surfaceOrigin);
      return;
    }
    if (!Number.isSafeInteger(slot.mount) || slot.mount < 1 || data.mount !== slot.mount)
      event.stopImmediatePropagation();
  };
  // 先于业务监听器校验 WindowProxy 与 mount，保留现有请求/文档租约分发。
  window.addEventListener('message', mountMessage);
  const assets = new Set(initial.assets), stylesheet = initial.stylesheet;
  // 移动端活跃帧预算：超出预算的文档保留占位高度，不伪造业务事件；点击占位在预算内恢复。
  const maxViewport = 20000, maxActiveFrames = 8, placeholderHeight = 320;
  let revision = initial.revision, viewport = Math.max(1, Math.min(maxViewport, innerHeight || 1)), hasHostViewport = false;
  let queued = 0, dirty = true, following = false;
  // 每次挂载仅唤醒一次原生采样，实际高度仍由 readStatus 统一上报。
  const notifyFirstLayout = slot => {
    if (!nativeBridge || !slot.loaded || slot.height < 40 || slot.layoutNotified === slot.mount) return;
    slot.layoutNotified = slot.mount;
    nativeSend('host.layout', {mount: initial.mount}, 'layout-' + slot.mount);
  };
  for (const key of ['RTCPeerConnection', 'webkitRTCPeerConnection', 'RTCIceGatherer',
                     'WebTransport', 'WebSocket', 'open', 'PaymentRequest', 'PresentationRequest']) {
    Object.defineProperty(window, key, {value: undefined, configurable: false, writable: false});
  }
  const deepFreeze = value => {
    if (value && typeof value === 'object') {
      Object.values(value).forEach(deepFreeze); Object.freeze(value);
    }
    return value;
  };
  const publicJson = value => JSON.stringify(value, (key, child) => key.startsWith('$') ? undefined : child);
  const own = (value, key) => value && Object.prototype.hasOwnProperty.call(value, key);
  const pathParts = raw => {
    const path = raw.trim();
    const name = /(?:\\[\s\S]|[^.\\[\]])+/y, index = /\[(\d+)\]/y;
    const parts = []; let offset = 0;
    while (offset < path.length) {
      name.lastIndex = offset;
      const segment = name.exec(path);
      if (!segment) return null;
      parts.push(segment[0].replace(/\\([\s\S])/g, '$1'));
      offset = name.lastIndex;
      while (path[offset] === '[') {
        index.lastIndex = offset;
        const step = index.exec(path);
        if (!step) return null;
        parts.push(step[1]); offset = index.lastIndex;
      }
      if (offset === path.length) return parts;
      if (path[offset++] !== '.') return null;
    }
    return null;
  };
  const lookup = (tables, scope, path) => {
    let value = tables[scope];
    const parts = pathParts(path);
    if (!parts) return undefined;
    for (const part of parts) {
      if (part.startsWith('$') || !value || typeof value !== 'object') return undefined;
      const key = Array.isArray(value) ? (/^\d+$/.test(part) ? Number(part) : -1) : part;
      if (!own(value, key)) return undefined;
      value = value[key];
    }
    return value;
  };
  const text = value => value == null ? '' : typeof value === 'string' ? value : publicJson(value);
  const issue = (slot, code) => {
    if (!slot.issues.has(code)) { slot.issues.add(code); dirty = true; }
  };
${compatibilityScriptHost}
  const scrollState = () => {
    const top = window.scrollY;
    let anchor = null, offset = 0;
    for (const slot of slots.values()) {
      const rect = slot.anchor.getBoundingClientRect();
      // 按实际 DOM 位置保留可见锚点，重排后仍维持阅读位置。
      if (rect.bottom > 0 && (!anchor || rect.top < offset)) { anchor = slot.anchor; offset = rect.top; }
    }
    return {top, anchor, offset, following};
  };
  const restoreScroll = saved => {
    if (saved.following) window.scrollTo(0, document.documentElement.scrollHeight);
    else if (saved.anchor && saved.anchor.isConnected)
      window.scrollTo(0, saved.top + saved.anchor.getBoundingClientRect().top - saved.offset);
    else window.scrollTo(0, saved.top);
  };
  const onScroll = () => {
    following = document.documentElement.scrollHeight - window.scrollY - innerHeight < 48;
  };
  window.addEventListener('scroll', onScroll, {passive: true});
  // 父 surface 上由作者挂载的模态面板可能拥有独立滚动区；变化后重新报告给 Flutter，
  // 让卡片手势交给 WebView，而不是被外层聊天列表抢走。
  let visibleTop = 0, visibleHeight = viewport, parentScroll = false, floatingDockHeight = 0, overlayOpen = false;
  const overlayFrames = new WeakSet(), floatingControls = new WeakMap();
  const insideOverlay = node => {
    for (let current = node; current && current !== document.body; current = current.parentElement) {
      if (overlayFrames.has(current)) return true;
    }
    return false;
  };
  // 父页小型 fixed 浮动入口统一停靠到消息帧下方的预留带中，不遮挡楼层正文，也不改动全屏弹层。
  const fitFloatingControls = () => {
    const selector = 'button,input,textarea,select,a[href],[role="button"]';
    let contentBottom = 0;
    for (const slot of slots.values()) {
      if (!slot.loaded || !slot.frame || slot.background) continue;
      const box = slot.frame.getBoundingClientRect();
      if (box.bottom > contentBottom) contentBottom = box.bottom;
    }
    const candidates = [], seen = new Set();
    for (const root of topLevelNodes()) {
      if (shellNodes.has(root) || root === shellRoot || root.contains(shellRoot) || overlayFrames.has(root)) continue;
      if (root.matches(selector) && !seen.has(root)) { seen.add(root); candidates.push(root); }
      for (const child of Array.from(root.querySelectorAll(selector)).slice(0, 64)) {
        if (!seen.has(child)) { seen.add(child); candidates.push(child); }
      }
    }
    const dockItems = [];
    for (const node of candidates.slice(0, 64)) {
      if (insideOverlay(node) || node.getAttribute('aria-hidden') === 'true') continue;
      const style = getComputedStyle(node), rect = node.getBoundingClientRect();
      if (style.position !== 'fixed' || style.display === 'none' || style.visibility === 'hidden' ||
          !rect.width || !rect.height || rect.width > innerWidth * 0.6 ||
          rect.height > Math.max(visibleHeight, viewport, 320) * 0.25) continue;
      let saved = floatingControls.get(node);
      // 独立 translate 不覆盖作者的 transform 动画、拖拽 top/left 或 CSS 定位规则。
      if (!saved) {
        if (style.translate && style.translate !== 'none') continue;
        saved = {value: node.style.getPropertyValue('translate'), priority: node.style.getPropertyPriority('translate'), dx: 0, dy: 0, applied: ''};
        floatingControls.set(node, saved);
      } else if ((saved.dx || saved.dy) && node.style.getPropertyValue('translate') !== saved.applied) {
        floatingControls.delete(node); continue; // 作者主动改变了 translate，交还控制权。
      }
      dockItems.push({node, rect, saved});
    }
    const nextDockHeight = dockItems.length
      ? Math.ceil(Math.max(...dockItems.map(item => item.rect.height))) + 16
      : 0;
    let flowDockHeight = 0;
    if (contentBottom <= 0) {
      const measureFlow = node => {
        if (!node || node === root || overlayFrames.has(node) || node.getAttribute?.('aria-hidden') === 'true') return;
        const style = getComputedStyle(node);
        if (style.display === 'none' || style.visibility === 'hidden' || style.position === 'fixed') return;
        if (style.display === 'contents') {
          for (const child of Array.from(node.children || [])) measureFlow(child);
          return;
        }
        const rect = node.getBoundingClientRect();
        const h = Math.max(rect.height, node.scrollHeight || 0);
        if (h > 2) flowDockHeight = Math.max(flowDockHeight, Math.ceil(Math.max(rect.bottom, h)) + 8);
      };
      for (const topNode of topLevelNodes()) {
        if (shellNodes.has(topNode) || topNode === shellRoot || topNode.contains(shellRoot)) continue;
        measureFlow(topNode);
      }
      if (shellRoot && shellRoot !== root) {
        for (const child of Array.from(shellRoot.children || [])) measureFlow(child);
      }
    }
    const combinedDockHeight = Math.max(nextDockHeight, flowDockHeight);
    if (combinedDockHeight !== floatingDockHeight) {
      floatingDockHeight = combinedDockHeight;
      dirty = true;
    }
    if (!nextDockHeight) return;
    const maxH = nextDockHeight - 16;
    const placed = [];
    for (const {node, rect, saved} of dockItems) {
      const base = {
        left: rect.left - saved.dx,
        right: rect.right - saved.dx,
        top: rect.top - saved.dy,
        bottom: rect.bottom - saved.dy,
      };
      const targetTop = contentBottom + 8 + Math.round((maxH - rect.height) / 2);
      const dy = Math.round(targetTop - base.top);
      let dx = 0;
      for (const other of placed) {
        const curLeft = base.left + dx, curRight = base.right + dx;
        if (curLeft < other.right + 8 && curRight > other.left - 8) {
          const shiftRight = other.right + 8 - base.left;
          const shiftLeft = other.left - 8 - base.right;
          if (base.left + shiftRight + rect.width <= innerWidth - 8) dx = Math.round(shiftRight);
          else if (base.left + shiftLeft >= 8) dx = Math.round(shiftLeft);
        }
      }
      if (dx !== saved.dx || dy !== saved.dy) {
        if (dx || dy) node.style.setProperty('translate', dx + 'px ' + dy + 'px', 'important');
        else if (saved.value) node.style.setProperty('translate', saved.value, saved.priority);
        else node.style.removeProperty('translate');
        saved.dx = dx; saved.dy = dy; saved.applied = node.style.getPropertyValue('translate');
      }
      placed.push({left: base.left + dx, right: base.right + dx, top: base.top + dy, bottom: base.bottom + dy});
    }
  };
  const fitSurfaceOverlays = bounds => {
    if (!scriptsEnabled) return;
    const collapsed = !bounds || !Number.isFinite(bounds.width) || bounds.width <= 0 ||
      !Number.isFinite(bounds.top) || !Number.isFinite(bounds.height) || bounds.height <= 0;
    const ratio = !collapsed ? innerWidth / bounds.width : 1;
    const top = !collapsed ? Math.max(0, bounds.top * ratio) : 0;
    const height = !collapsed
      ? Math.max(1, bounds.height * ratio)
      : Math.max(viewport, screen.availHeight || 0, 640);
    if (!collapsed) {
      visibleTop = top; visibleHeight = height;
    }
    const set = (node, name, value) => {
      if (node.style.getPropertyValue(name) !== value)
        node.style.setProperty(name, value, 'important');
    };
    // 作者常用零高度静态容器包住 fixed 面板；只检查父页直属节点会漏掉其标题与关闭按钮。
    // 不进入宿主消息帧，且每次最多测量 256 个作者节点，避免把长正文扫描引入状态轮询。
    const candidates = [], seenOverlay = new Set();
    const roots = topLevelNodes().filter(root => !shellNodes.has(root) && root !== shellRoot && !root.contains(shellRoot));
    for (const root of roots) {
      if (candidates.length >= 256) break;
      seenOverlay.add(root); candidates.push(root);
    }
    for (const root of roots) {
      for (const child of Array.from(root.children || [])) {
        if (candidates.length >= 256) break;
        if (!seenOverlay.has(child)) { seenOverlay.add(child); candidates.push(child); }
      }
      if (candidates.length >= 256) break;
    }
    for (const root of roots) {
      for (const child of root.querySelectorAll('*')) {
        if (candidates.length >= 256) break;
        if (!seenOverlay.has(child)) { seenOverlay.add(child); candidates.push(child); }
      }
      if (candidates.length >= 256) break;
    }
    let nextOverlayOpen = false;
    for (const node of candidates) {
      const style = getComputedStyle(node), rect = node.getBoundingClientRect();
      if (style.display === 'none' || style.visibility === 'hidden' || style.position !== 'fixed' ||
          parseFloat(style.opacity) <= 0.01 || style.pointerEvents === 'none') continue;
      const collapsedOverlay = collapsed && (
        rect.width >= innerWidth * 0.6 ||
        (style.left === '0px' && style.right === '0px') ||
        (style.top === '0px' && style.bottom === '0px')
      );
      if (!collapsedOverlay) {
        if (!rect.width || !rect.height) continue;
        if (!overlayFrames.has(node) && (rect.width < innerWidth * 0.6 || rect.height < height * 0.6)) continue;
      }
      overlayFrames.add(node);
      nextOverlayOpen = true;
      if (collapsed) continue;
      // 平台视图随聊天列表裁剪；作者挂到父页的全屏弹层只使用屏幕上真正可见的片段。
      set(node, 'top', top + 'px'); set(node, 'bottom', 'auto');
      set(node, 'height', height + 'px'); set(node, 'max-height', height + 'px');
      set(node, 'min-height', '0px'); set(node, '--nyx-viewport-unit', (height / 100) + 'px');
      for (const child of [node, ...node.querySelectorAll('[style]')]) {
        for (const name of ['height','max-height','min-height','top','bottom','padding','gap']) {
          const value = child.style.getPropertyValue(name), next = viewportUnits(value);
          if (value !== next) child.style.setProperty(name, next, child.style.getPropertyPriority(name));
        }
      }
    }
    if (nextOverlayOpen !== overlayOpen) {
      overlayOpen = nextOverlayOpen;
      dirty = true;
    }
    fitFloatingControls();
  };
  const interactiveScroll = () => {
    // 跳过 html/body：iframe 刚涨高而 Flutter 容器尚未同步的 600ms 间隙里，根文档会短暂出现
    // scrollHeight > clientHeight，误判为内滚会导致 PlatformView 反复重建手势识别器、丢失 ACTION_UP。
    const elements = Array.from(document.querySelectorAll('*'));
    for (const element of elements) {
      if (element === document.documentElement || element === document.body ||
          element === shellRoot || shellRoot.contains(element)) continue;
      const style = window.getComputedStyle(element), rect = element.getBoundingClientRect();
      if (style.display === 'none' || style.visibility === 'hidden' || rect.height <= 0 ||
          rect.bottom <= visibleTop || rect.top >= visibleTop + visibleHeight) continue;
      // 可见模态层也应截留竖向拖动，避免触摸弹层时把底下的聊天列表拖走。
      if (style.position === 'fixed' && rect.width >= innerWidth * 0.6 && rect.height >= visibleHeight * 0.6) return true;
      if (/(auto|scroll)/.test(style.overflowY) && element.scrollHeight > element.clientHeight + 8) return true;
    }
    return false;
  };
  const surfaceMutationObserver = window.MutationObserver ? new MutationObserver(() => schedule()) : null;
  if (surfaceMutationObserver && document.body) {
    surfaceMutationObserver.observe(document.body, {
      childList: true, subtree: true, attributes: true, attributeFilter: ['class', 'style', 'hidden']
    });
  }
  (() => {
    let lastY = null, scroller = null, acc = 0, lastSent = 0, seq = 0;
    const findScroller = target => {
      let node = target instanceof Element ? target : target?.parentElement;
      while (node && node !== document.documentElement) {
        if (node === shellRoot) return null;
        const style = window.getComputedStyle(node);
        if (/(auto|scroll)/.test(style.overflowY) && node.scrollHeight > node.clientHeight + 2) return node;
        node = node.parentElement;
      }
      const root = document.scrollingElement || document.documentElement;
      return root && root.scrollHeight > root.clientHeight + 2 ? root : null;
    };
    const flush = (force) => {
      if (!acc || stopped) return;
      const t = performance.now();
      if (!force && t - lastSent < 16) return;
      const delta = Math.round(acc * 10) / 10;
      acc = 0; lastSent = t;
      if (Math.abs(delta) >= 0.5) {
        try { nativeSend('host.overscroll', {deltaY: delta}, 'hos-' + (++seq)); } catch (_) {}
      }
    };
    document.addEventListener('touchstart', e => {
      if (e.touches.length !== 1) { lastY = null; scroller = null; acc = 0; return; }
      lastY = e.touches[0].clientY;
      scroller = findScroller(e.target);
      acc = 0;
    }, {passive: true, capture: true});
    document.addEventListener('touchmove', e => {
      if (e.touches.length !== 1 || lastY === null || stopped) return;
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
  const measure = slot => {
    if (!slot.loaded || !slot.frame) return null;
    if (scriptsEnabled) {
      scriptPost(slot, {kind: 'viewport', height: viewport});
      return {height: slot.height, viewportHeight: viewport};
    }
    try {
      const doc = slot.frame.contentDocument, win = slot.frame.contentWindow;
      const html = doc.documentElement, body = doc.body;
      if (!body) return null;
      if (slot.viewport !== viewport) {
        html.style.setProperty('--nyx-viewport-unit', (viewport / 100) + 'px');
        html.style.setProperty('--nyx-viewport-height', viewport + 'px');
        slot.viewport = viewport;
      }
      const rect = body.getBoundingClientRect(), style = win.getComputedStyle(body);
      const pixel = value => Math.max(0, parseFloat(value) || 0);
      const flowBox = Math.max(body.offsetHeight, rect.height);
      const top = rect.top + win.scrollY, margin = pixel(style.marginBottom);
      // Quirks mode can report the old iframe viewport as body.scrollHeight.
      const scrollBox = doc.compatMode === 'BackCompat' && body.scrollHeight <= win.innerHeight
        ? flowBox : body.scrollHeight;
      const natural = Math.ceil(Math.max(scrollBox, flowBox) + top + margin);
      const flowHeight = Math.max(body.offsetHeight, rect.height) - pixel(style.paddingTop) -
        pixel(style.paddingBottom) - pixel(style.borderTopWidth) - pixel(style.borderBottomWidth);
      let positionedRoot = false;
      if (flowHeight <= 1 && doc.createTreeWalker) {
        // 只在正文没有流式高度时检查定位壳；限制访问数，不扫描正文文本。
        const walker = doc.createTreeWalker(body, 1); let element, visited = 0;
        while ((element = walker.nextNode())) {
          if (++visited > 256) { positionedRoot = true; break; }
          const computed = win.getComputedStyle(element), bounds = element.getBoundingClientRect();
          if (/^(fixed|absolute)$/.test(computed.position) && computed.display !== 'none' &&
              computed.visibility !== 'hidden' && bounds.width > 0 && bounds.height > 0) {
            positionedRoot = true; break;
          }
        }
      }
      if (!Number.isFinite(natural)) return null;
      // 定位壳使用稳定的宿主视口，不把它随 iframe 变化的 bottom/vh 再反馈成帧高。
      const maxInline = 1200;
      const height = positionedRoot ? viewport : Math.max(1, Math.min(maxInline, natural));
      const rootScroll = positionedRoot || natural > maxInline;
      if (slot.rootScroll !== rootScroll) {
        html.style.setProperty('height', rootScroll ? '100%' : 'auto', 'important');
        html.style.setProperty('overflow-y', rootScroll ? 'auto' : 'hidden', 'important');
        body.style.setProperty('overflow', rootScroll ? 'visible' : 'hidden', 'important');
        slot.rootScroll = rootScroll;
      }
      if (slot.interactiveScroll !== rootScroll) {
        slot.interactiveScroll = rootScroll;
        dirty = true;
      }
      if (natural > height || html.scrollWidth > slot.frame.clientWidth + 2)
        issue(slot, 'layout_overflow');
      if (height !== slot.height) {
        slot.frame.style.height = height + 'px'; slot.height = height; dirty = true;
        notifyFirstLayout(slot);
      }
      return {height, viewportHeight: viewport};
    } catch (_) { issue(slot, 'load_failed'); return null; }
  };
  const schedule = () => {
    if (queued || stopped) return;
    queued = requestAnimationFrame(() => {
      queued = 0;
      const saved = scrollState();
      for (const slot of slots.values()) measure(slot);
      restoreScroll(saved);
    });
  };
  const characterPrefix = '${SandboxResources.ASSET_ORIGIN}/assets/character/';
  const localAsset = raw => {
    if (!raw) return null;
    const name = raw.trim().replace(/^(?:embed(?:d)?ed:\/\/|__asset:|\.\/|\/)/i, '');
    const url = characterPrefix + name;
    return assets.has(url) ? url : null;
  };
  const localImage = raw => {
    const url = localAsset(raw);
    return url && /\.(png|jpe?g|webp|gif)$/.test(url) ? url : null;
  };
  const mapImage = (element, attr) => {
    const url = localImage(element.getAttribute(attr));
    if (!url) return false;
    if (attr === 'xlink:href') element.setAttributeNS('http://www.w3.org/1999/xlink', attr, url);
    else element.setAttribute(attr, url);
    return true;
  };
  const mapCssAssets = value => value.replace(
    /url\(\s*(['"]?)([^)'"\s]+)\1\s*\)/gi, (original, _, ref) => {
      const url = localAsset(ref);
      return url ? 'url("' + url + '")' : original;
    });
  const resource = (slot, raw, base) => {
    if (!raw || raw.trim().startsWith('#') || localAsset(raw)) return;
    if (initial.externalResourcesEnabled && /^https:\/\//i.test(raw.trim())) return;
    try {
      if (!assets.has(new URL(raw.trim(), base).href)) issue(slot, 'missing_resource');
    } catch (_) { issue(slot, 'missing_resource'); }
  };
  const cssResources = (slot, css, base) => {
    const urls = /url\(\s*(['"]?)([^)'"\s]+)\1\s*\)|@import\s+['"]([^'"]+)['"]/gi;
    let match;
    while ((match = urls.exec(css))) resource(slot, match[2] || match[3], base);
  };
  const viewportUnits = value => value.replace(
    /(-?(?:\d*\.)?\d+)(?:dvh|svh|lvh|vh)\b/gi,
    (_, number) => 'calc(var(--nyx-viewport-unit) * ' + number + ')');
  const styleRules = (slot, rules, base) => {
    for (const rule of Array.from(rules || [])) {
      if (rule.style) {
        for (const name of Array.from(rule.style)) {
          const value = rule.style.getPropertyValue(name);
          const next = /url\(/i.test(value) ? mapCssAssets(value) : viewportUnits(value);
          cssResources(slot, next, base);
          if (next !== value) rule.style.setProperty(name, next, rule.style.getPropertyPriority(name));
        }
      }
      if (rule.href) resource(slot, rule.href, base);
      if (rule.cssRules) styleRules(slot, rule.cssRules, base);
    }
  };
${compatibilityCardActions}
  const prepare = slot => {
    const frame = slot.frame, doc = frame.contentDocument, tables = slot.variables;
    const html = doc.documentElement;
    html.style.setProperty('overflow', 'hidden', 'important');
    html.style.setProperty('width', '100%', 'important');
    html.style.setProperty('--nyx-viewport-unit', (viewport / 100) + 'px');
    if (doc.body) doc.body.style.setProperty('overflow', 'hidden', 'important');
    const elements = doc.querySelectorAll('*');
    for (const element of elements) {
      // 保留作者的内部滚动、textarea 和面板尺寸；只由文档根承担兜底滚动。
      if (element.matches('script:not([type="application/json"]):not([type="application/ld+json"]),iframe,frame,object,embed,form,meta[http-equiv="refresh"]'))
        issue(slot, 'unsupported_document');
      for (const attr of Array.from(element.attributes)) {
        if ((/^on/i.test(attr.name) && !(attr.name === 'onclick' && staticClickHandler(attr.value))) ||
            /^javascript:/i.test(attr.value.trim())) issue(slot, 'unsupported_document');
      }
      let mappedImage = false;
      if (element.matches('img,source,script,video,audio,input[type="image"]')) {
        if (element.matches('img,source,input[type="image"]')) mappedImage = mapImage(element, 'src');
        if (element.matches('video')) mapImage(element, 'poster');
        resource(slot, element.getAttribute('src'), slot.url);
        resource(slot, element.getAttribute('poster'), slot.url);
        const srcset = element.getAttribute('srcset');
        if (srcset) {
          const next = srcset.split(',').map(value => {
            const ref = value.trim().split(/\s+/)[0];
            const url = element.matches('img,source') ? localImage(ref) : null;
            if (url) { mappedImage = true; return value.replace(ref, url); }
            resource(slot, ref, slot.url);
            return value;
          }).join(',');
          if (next !== srcset) element.setAttribute('srcset', next);
        }
      }
      if (element.matches('link[href]')) resource(slot, element.getAttribute('href'), slot.url);
      if (element.matches('svg image')) {
        const attr = element.hasAttribute('href') ? 'href' : 'xlink:href';
        mapImage(element, attr);
        resource(slot, element.getAttribute(attr), slot.url);
      }
      if (element.matches('style')) cssResources(slot, element.textContent, slot.url);
      if (element.hasAttribute('style')) styleRules(slot, [{style: element.style}], slot.url);
      if (!mappedImage && element.matches('img[src]') && element.complete && !element.naturalWidth)
        issue(slot, 'missing_resource');
      if (element.matches('link[rel="stylesheet"]') && !element.sheet)
        issue(slot, 'missing_resource');
    }
    // App stylesheet starts loading only after all author resources were checked.
    if (stylesheet) {
      const link = doc.createElement('link'); link.rel = 'stylesheet'; link.href = stylesheet;
      link.addEventListener('load', schedule, {once: true});
      link.addEventListener('error', () => issue(slot, 'missing_resource'), {once: true});
      (doc.head || html).appendChild(link);
    }
    for (const sheet of Array.from(doc.styleSheets)) {
      try { styleRules(slot, sheet.cssRules, sheet.href || slot.url); }
      catch (_) { /* 跨源离线 CSS 的 URL 由原生精确资源表继续约束。 */ }
    }
    // 原生变量绑定只投影为文本，不改写脚本、样式或输入值。
    const excludedText = 'script,style,textarea';
    for (const element of Array.from(doc.querySelectorAll('[data-nyx-variable]'))) {
      if (element.closest(excludedText)) continue;
      const scope = element.getAttribute('data-nyx-scope') || 'message';
      if (own(tables, scope)) element.textContent = text(lookup(tables, scope, element.getAttribute('data-nyx-variable')));
    }
    // 只观察静态尺寸，不执行卡片 MutationObserver/脚本；卸载时全部断开。
    if (window.ResizeObserver && doc.body) {
      let width = -1, height = -1;
      slot.observer = new ResizeObserver(entries => {
        const rect = entries[0].contentRect;
        if (Math.abs(rect.width - width) < 1 && Math.abs(rect.height - height) < 1) return;
        width = rect.width; height = rect.height; schedule();
      });
      slot.observer.observe(doc.body);
    }
    slot.onChange = schedule;
    slot.onError = event => { if (event.target !== doc) issue(slot, 'missing_resource'); };
    doc.addEventListener('load', slot.onChange, true);
    doc.addEventListener('toggle', slot.onChange, true);
    doc.addEventListener('error', slot.onError, true);
    attachCardActions(slot, doc, frame);
    if (doc.fonts) doc.fonts.ready.then(() => {
      if (slot.frame !== frame) return;
      for (const font of doc.fonts) if (font.status === 'error') issue(slot, 'missing_resource');
      schedule();
    });
  };
  const destroy = id => {
    const slot = slots.get(id);
    if (!slot || !slot.frame) return false;
    if (pendingAction && pendingAction.slot === slot) pendingAction = null;
    if (scriptsEnabled) { scriptReject(slot, 'unavailable'); scriptPost(slot, {kind: 'revoke'}); }
    slot.mount = null;
    slot.observer && slot.observer.disconnect(); slot.observer = null;
    clearTimeout(slot.deadline);
    try {
      const doc = slot.frame.contentDocument;
      doc.removeEventListener('load', slot.onChange, true);
      doc.removeEventListener('toggle', slot.onChange, true);
      doc.removeEventListener('error', slot.onError, true);
      doc.removeEventListener('click', slot.onClick, true);
      doc.removeEventListener('keydown', slot.onKey, true);
    } catch (_) {}
    slot.onClick = slot.onKey = null;
    slot.frame.remove(); slot.frame = null; slot.loaded = false;
    slot.variables = null; dirty = true;
    return true;
  };
  // 占位块只表示"该文档超出活跃预算"；点击恢复会重新申请预算，不携带任何业务状态。
  const showPlaceholder = (slot, entry) => {
    slot.placeholder = true; slot.height = placeholderHeight; slot.frame = null; slot.loaded = false;
    slot.mount = null; slot.anchor.style.minHeight = placeholderHeight + 'px'; dirty = true;
    slot.anchor.onclick = () => {
      if (stopped || !slot.placeholder || slots.get(slot.id) !== slot || activeFrames() >= maxActiveFrames) return;
      slot.anchor.onclick = null;
      const saved = scrollState(); create(entry); restoreScroll(saved);
    };
  };
  const activeFrames = () => {
    let count = 0;
    for (const slot of slots.values()) if (slot.frame && !slot.placeholder) count++;
    return count;
  };
  // 只在创建时把 anchor 插到逻辑后继之前；已挂载 iframe 不移动，DOM 顺序即阅读与焦点顺序。
  // 作者刷新仍走 Dart 的文档退休与原生重签路由；一个挂载只报告一次，并按帧限制刷新频率。
  const reloadTimes = new Map();
  const requestFrameReload = slot => {
    if (!scriptsEnabled || stopped || slot.background || !slot.frame ||
        slots.get(slot.id) !== slot || slot.reloadRequested || !Number.isSafeInteger(slot.mount)) return false;
    const now = performance.now(), recent = (reloadTimes.get(slot.id) || []).filter(time => now - time < 10000);
    if (recent.length >= 4) { issue(slot, 'load_failed'); return false; }
    recent.push(now); reloadTimes.set(slot.id, recent);
    slot.reloadRequested = true; slot.reloadReported = false;
    scriptReject(slot, 'stale'); slot.transportReady = false; slot.loaded = false;
    clearTimeout(slot.deadline);
    slot.height = 1; slot.frame.style.height = '1px'; dirty = true;
    return true;
  };
  const create = (entry, before = null) => {
    let slot = slots.get(entry.id);
    if (!slot) {
      const anchor = document.createElement('section'); root.insertBefore(anchor, before);
      slot = {id: entry.id, anchor, frame: null}; slots.set(entry.id, slot);
    }
    destroy(entry.id);
    slot.url = entry.url; slot.variables = deepFreeze(entry.variables);
    slot.issues = new Set(); slot.height = 1; slot.viewport = null; slot.rootScroll = false;
    slot.interactiveScroll = false;
    slot.placeholder = false; slot.anchor.style.minHeight = ''; slot.anchor.onclick = null;
    // 超预算的文档保持占位；滚动回收与重建都不会伪造渲染或业务事件。
    if (activeFrames() >= maxActiveFrames) { showPlaceholder(slot, entry); return true; }
    // 在创建可导航文档前签发代次；load 和重复握手都不能改变当前授权。
    if (mountSequence >= Number.MAX_SAFE_INTEGER) {
      slot.mount = null; issue(slot, 'unsupported_document'); return false;
    }
    slot.mount = ++mountSequence;
    const frame = document.createElement('iframe');
    // 脚本帧与兼容父页同源（作者可访问 window.parent）；卡片前端普遍用 form 提交驱动业务，放行表单。
    frame.setAttribute('sandbox', scriptsEnabled ? 'allow-scripts allow-same-origin allow-modals allow-forms' : 'allow-same-origin');
    frame.setAttribute('referrerpolicy', 'no-referrer');
    frame.setAttribute('scrolling', 'auto');
    frame.setAttribute('title', '卡片文档');
    frame.style.height = slot.height + 'px';
    slot.frame = frame; slot.loaded = false; slot.transportReady = false;
    slot.reloadRequested = false; slot.reloadReported = false;
    let loadSeen = false, navigationStart = null;
    frame.addEventListener('load', () => {
      if (slot.frame !== frame || stopped) return;
      let nextStart = null;
      try { nextStart = frame.contentWindow.performance.timeOrigin; } catch (_) {}
      const replacedDocument = loadSeen && navigationStart !== nextStart;
      loadSeen = true; navigationStart = nextStart;
      // 离线库预载的 document.open/write 不改变导航时间；只把真正换文档的 load 当作刷新。
      if (scriptsEnabled) {
        if (replacedDocument) requestFrameReload(slot);
        else scriptPost(slot, {kind: 'viewport', height: viewport});
        return;
      }
      clearTimeout(slot.deadline);
      try {
        if (frame.contentWindow.location.href !== entry.url) throw new Error();
        slot.loaded = true; prepare(slot); dirty = true; schedule();
      } catch (_) { issue(slot, 'load_failed'); }
    });
    // 脚本帧的 DOMContentLoaded 会等待作者样式和模块；与脚本请求共用有界加载预算，
    // 不把正常的慢资源提前判作失败。静态文档仍保留原有的十秒截止时间。
    slot.deadline = setTimeout(() => {
      if (slot.frame === frame && !slot.loaded) issue(slot, 'load_failed');
    }, scriptsEnabled ? scriptTimeoutMs : 10000);
    frame.src = entry.url; slot.anchor.appendChild(frame);
    return true;
  };
  const sync = config => {
    const entries = new Map(config.frames.map(entry => [entry.id, entry]));
    if (config.revision !== revision) for (const slot of slots.values()) scriptReject(slot, 'stale');
    const saved = scrollState();
    const drop = (id, slot) => { destroy(id); slot.anchor.remove(); slots.delete(id); reloadTimes.delete(id); };
    for (const [id, slot] of slots) {
      const entry = entries.get(id);
      // 已移除、空 anchor 或换了文档的帧整体卸载，新文档随后获得全新 mount。
      if (!entry || (!slot.frame && !slot.placeholder) || slot.url !== entry.url) drop(id, slot);
    }
    // 原生只为保持相对顺序的文档保留路由；若仍有逆序保留帧，按新文档重建而不移动 iframe。
    let previous = null;
    for (const entry of config.frames) {
      const slot = slots.get(entry.id);
      if (!slot) continue;
      if (previous && !(previous.compareDocumentPosition(slot.anchor) & Node.DOCUMENT_POSITION_FOLLOWING)) {
        drop(entry.id, slot);
      } else previous = slot.anchor;
    }
    const successors = new Array(config.frames.length);
    let successor = null;
    for (let order = config.frames.length - 1; order >= 0; order--) {
      successors[order] = successor;
      const slot = slots.get(config.frames[order].id);
      if (slot) successor = slot.anchor;
    }
    for (let order = 0; order < config.frames.length; order++) {
      const entry = config.frames[order];
      if (!slots.has(entry.id)) create(entry, successors[order]);
    }
    frameOrder = config.frames.map(entry => entry.id);
    // 后台文档可独立于消息帧存活；其父页控件随后台租约退休，不因纯文本投影被清除。
    if (config.frames.length === 0 && backgroundSlots.size === 0) sweepSurfaceNodes();
    revision = config.revision; dirty = true; restoreScroll(saved); schedule();
    return true;
  };
  const resize = () => {
    if (!hasHostViewport) viewport = Math.max(1, Math.min(maxViewport, window.innerHeight || 1));
    schedule();
  };
  window.addEventListener('resize', resize);
  let pendingInitialSync = null, pendingInitialSyncTimer = null;
  const flushPendingInitialSync = () => {
    if (pendingInitialSyncTimer) { clearTimeout(pendingInitialSyncTimer); pendingInitialSyncTimer = null; }
    const next = pendingInitialSync;
    pendingInitialSync = null;
    if (next && !stopped) sync(next);
  };
  const checkPendingInitialSync = () => {
    if (!pendingInitialSync) return;
    for (const slot of backgroundSlots.values()) {
      if (!slot.ready) return;
    }
    flushPendingInitialSync();
  };
  const onBackgroundFramesSet = count => {
    if (!pendingInitialSync) return;
    if (count <= 0) { flushPendingInitialSync(); return; }
    if (pendingInitialSyncTimer) clearTimeout(pendingInitialSyncTimer);
    // 后台核心脚本（如大乾 1MB HUD）需在消息帧之前完成父页挂载，最多等待 8 秒后兜底放行前台帧。
    pendingInitialSyncTimer = setTimeout(flushPendingInitialSync, 8000);
  };
${compatibilityBackgroundHost}
  Object.defineProperty(window, '__nyxSandbox', {value: Object.freeze({
    dispatch(method, args) {
      if (stopped) return null;
      if (method === 'setBackgroundFrames') return setBackgroundFrames(args);
      if (method === 'scriptResult') return scriptResult(args);
      if (method === 'syncScriptState') return syncScriptState(args);
      if (method === 'deliverScriptEvent') {
        if (!scriptsEnabled || !args ||
            args.sessionId !== initial.sessionId || args.epoch !== initial.epoch || args.generation !== initial.generation ||
            typeof args.id !== 'string' ||
            typeof args.documentUrl !== 'string' || typeof args.eventId !== 'string' ||
            typeof args.event !== 'string' || typeof args.listenerId !== 'string' ||
            !Array.isArray(args.args)) return false;
        if (args.eventId.length < 1 || args.eventId.length > 128 ||
            args.event.length < 1 || args.event.length > 128 ||
            args.listenerId.length < 1 || args.listenerId.length > 128) return false;
        const slot = slots.get(args.id) || backgroundSlots.get(args.id);
        if (!slot || args.revision !== (slot.background ? slot.revision : revision) || !slot.frame || !slot.transportReady || !slot.frame.contentWindow ||
            slot.url !== args.documentUrl || !Number.isSafeInteger(args.mount) || args.mount !== slot.mount) return false;
        let encoded;
        try { encoded = JSON.stringify(args.args); } catch (_) { return false; }
        scriptPost(slot, {kind: 'hostEvent', eventId: args.eventId, event: args.event,
          listenerId: args.listenerId, args: JSON.parse(encoded)});
        return true;
      }
      if (method === 'syncProjection') {
        if (pendingInitialSync) {
          pendingInitialSync = args;
          revision = args.revision;
          return true;
        }
        return sync(args);
      }
      if (method === 'requestFrameReload') {
        if (!scriptsEnabled || !args || args.token !== initial.frameReloadToken ||
            args.revision !== revision || typeof args.url !== 'string') return false;
        const slot = Array.from(slots.values()).find(item => item.frame && item.url === args.url);
        return slot ? requestFrameReload(slot) : false;
      }
      if (method === 'destroyFrame') return destroy(args.id);
      if (method === 'rebuildFrame') { const saved = scrollState(); create(args); restoreScroll(saved); return true; }
      if (method === 'measureFrame') {
        const saved = scrollState(), slot = slots.get(args.id);
        const measured = slot ? measure(slot) : null; restoreScroll(saved); return measured;
      }
      if (method === 'setViewportHeight') {
        if (!Number.isFinite(args.height) || args.height < 1 || args.height > maxViewport) return false;
        hasHostViewport = true; viewport = args.height; schedule(); return true;
      }
      if (method === 'readStatus') {
        fitSurfaceOverlays(args.visibleBounds);
        // 作者脚本自删子 iframe（如选项卡点击后 removeOwnIframe）后，及时回收槽位高度，避免残留大片空白。
        for (const slot of slots.values()) {
          if (slot.frame && !slot.frame.isConnected && (slot.height !== 0 || slot.loaded)) {
            slot.height = 0;
            slot.loaded = false;
            slot.interactiveScroll = false;
            dirty = true;
          }
        }
        const nextParentScroll = scriptsEnabled && interactiveScroll();
        if (nextParentScroll !== parentScroll) { parentScroll = nextParentScroll; dirty = true; }
        const action = scriptsEnabled ? null : takeCardAction();
        if (!dirty && !action) return null;
        const orderedSlots = dirty ? frameOrder.map(id => slots.get(id)).filter(Boolean) : [];
        let lastVisibleId = null;
        for (const slot of orderedSlots) {
          if (!slot.background && (slot.loaded || !scriptsEnabled)) lastVisibleId = slot.id;
        }
        const frames = dirty ? orderedSlots.map(slot => ({
          id: slot.id, url: slot.url, issues: Array.from(slot.issues),
          interactiveScroll: parentScroll || slot.interactiveScroll === true,
          ...((slot.loaded || !scriptsEnabled) && slot.height >= 1
            ? {height: slot.height + (slot.id === lastVisibleId ? floatingDockHeight : 0)} : {}),
          ...(slot.reloadRequested && !slot.reloadReported && Number.isSafeInteger(slot.mount)
            ? {reloadMount: slot.mount} : {})
        })) : null;
        for (const slot of slots.values()) if (slot.reloadRequested) slot.reloadReported = true;
        const overlayTargetHeight = Math.min(720, Math.round(Math.max(viewport, screen.availHeight || 0, 640) * 0.72));
        const dockHeight = lastVisibleId == null
          ? (overlayOpen ? Math.max(floatingDockHeight, overlayTargetHeight) : floatingDockHeight)
          : 0;
        dirty = false;
        return {revision, frames, dockHeight, action};
      }
      if (method === 'dispose') {
        stopped = true; if (queued) cancelAnimationFrame(queued);
        if (pendingInitialSyncTimer) { clearTimeout(pendingInitialSyncTimer); pendingInitialSyncTimer = null; }
        pendingInitialSync = null;
        for (const id of slots.keys()) destroy(id);
        slots.clear(); root.replaceChildren(); clearBackground(); sweepSurfaceNodes(); nativeClose();
        window.removeEventListener('message', backgroundMessage);
        window.removeEventListener('resize', resize); window.removeEventListener('scroll', onScroll);
        window.removeEventListener('message', scriptMessage);
        window.removeEventListener('message', mountMessage);
        return true;
      }
      return null;
    }
  })});
  if (scriptsEnabled && initial.hasBackgroundScripts === true && Array.isArray(initial.frames) && initial.frames.length > 0) {
    pendingInitialSync = initial;
    revision = initial.revision;
    pendingInitialSyncTimer = setTimeout(flushPendingInitialSync, 5000);
  } else {
    sync(initial);
  }
  // 现代桥与明确 Unsupported 的旧通道互斥；不等作者 iframe 的资源加载。
  if (initial.nativeTransport === 'web-message' && Number.isSafeInteger(initial.mount) && initial.mount > 0)
    nativeSend('host.ready', {mount: initial.mount}, 'ready-' + initial.mount);
  else if (initial.nativeTransport === 'prompt') window.prompt(initial.hostReadyPrompt, '');
})();
""".trimIndent()
