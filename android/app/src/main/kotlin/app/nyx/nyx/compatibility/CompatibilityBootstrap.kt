// 自有宿主管理卡片投影；默认静态，显式授权后仅允许不透明沙箱内本地脚本。
package app.nyx.nyx.compatibility

import org.json.JSONObject

internal fun compatibilityQuote(value: String): String {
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
  const initial = JSON.parse(${compatibilityQuote(configuration.toString())});
  const root = document.getElementById('frames'), slots = new Map();
  let stopped = false;
  // 安装结果由可信原生配置给出；对象缺失或发送失败不能降级为第二条通道。
  const nativeBridge = initial.nativeTransport === 'web-message' ? window.NyxCompatibilityMessages : null;
  const nativeReplies = new Map(), nativeMaxBytes = 262144;
  const nativeFits = raw => typeof raw === 'string' && raw.length <= nativeMaxBytes &&
    new TextEncoder().encode(raw).length <= nativeMaxBytes;
  const nativeForget = requestId => nativeReplies.delete(requestId);
  const nativeSend = (method, params, requestId, onReply) => {
    if ((stopped && method !== 'script.cancel') || !nativeBridge ||
        typeof nativeBridge.postMessage !== 'function' ||
        !['host.ready', 'script.request', 'script.cancel'].includes(method) ||
        typeof requestId !== 'string' || !/^[A-Za-z][A-Za-z0-9_.:-]{0,95}$/.test(requestId) ||
        !params || typeof params !== 'object' || Array.isArray(params) ||
        nativeReplies.has(requestId) || (typeof onReply === 'function' && nativeReplies.size >= 32)) return false;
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
  // 代次由可信顶层签发，URL 仅定位当前文档；子帧不能自行延长旧 mount。
  const mountedSlot = event => Array.from(slots.values()).find(slot =>
    slot.frame && slot.frame.isConnected && event.source === slot.frame.contentWindow);
  const mountMessage = event => {
    const slot = mountedSlot(event), data = event.data;
    if (!slot || !data || data.marker !== 'nyx-card-v1') return;
    if (event.origin !== 'null' || data.ticket !== slot.url ||
        data.sessionId !== initial.sessionId || data.epoch !== initial.epoch ||
        data.generation !== initial.generation || stopped) {
      event.stopImmediatePropagation(); return;
    }
    if (data.kind === 'mount') {
      event.stopImmediatePropagation();
      if (data.mount !== undefined || !Number.isSafeInteger(slot.mount) || slot.mount < 1) return;
      slot.frame.contentWindow.postMessage({marker: 'nyx-card-v1', ticket: slot.url,
        sessionId: initial.sessionId, epoch: initial.epoch, generation: initial.generation,
        kind: 'mount', mount: slot.mount}, '*');
      return;
    }
    if (!Number.isSafeInteger(slot.mount) || slot.mount < 1 || data.mount !== slot.mount)
      event.stopImmediatePropagation();
  };
  // 先于业务监听器校验 WindowProxy 与 mount，保留现有请求/文档租约分发。
  window.addEventListener('message', mountMessage);
  const assets = new Set(initial.assets), stylesheet = initial.stylesheet;
  let revision = initial.revision, viewport = Math.max(1, Math.min(8192, innerHeight || 1)), hasHostViewport = false;
  let queued = 0, dirty = true, following = false;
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
  const clone = value => JSON.parse(publicJson(value));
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
        html.style.setProperty('--TH-viewport-height', (viewport / 100) + 'px');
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
      const height = positionedRoot ? viewport : Math.max(1, Math.min(32768, natural));
      const rootScroll = positionedRoot || natural > 32768;
      if (slot.rootScroll !== rootScroll) {
        html.style.setProperty('overflow-y', rootScroll ? 'auto' : 'hidden', 'important');
        body.style.setProperty('overflow', rootScroll ? 'visible' : 'hidden', 'important');
        slot.rootScroll = rootScroll;
      }
      if (natural > height || html.scrollWidth > slot.frame.clientWidth + 2)
        issue(slot, 'layout_overflow');
      if (height !== slot.height) {
        slot.frame.style.height = height + 'px'; slot.height = height; dirty = true;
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
  const characterPrefix = '${CompatibilityResources.ASSET_ORIGIN}/assets/character/';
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
    (_, number) => 'calc(var(--TH-viewport-height) * ' + number + ')');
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
    // 只读镜像由真实投影提供，不再向卡片制造 prototype/fake 会话或变量。
    const helper = Object.freeze({getVariables: options => {
      const scope = options && options.type || 'message';
      return own(tables, scope) ? clone(tables[scope]) : null;
    }});
    Object.defineProperty(frame.contentWindow, 'TavernHelper', {value: helper, writable: false});
    html.style.setProperty('overflow', 'hidden', 'important');
    html.style.setProperty('width', '100%', 'important');
    html.style.setProperty('--TH-viewport-height', (viewport / 100) + 'px');
    if (doc.body) doc.body.style.setProperty('overflow', 'hidden', 'important');
    const elements = doc.querySelectorAll('*');
    if (elements.length > 12000) { issue(slot, 'unsupported_document'); return; }
    for (const element of elements) {
      // 保留作者的内部滚动、textarea 和面板尺寸；只由文档根承担兜底滚动。
      if (element.matches('script:not([type="application/json"]):not([type="application/ld+json"]),iframe,frame,object,embed,form,meta[http-equiv="refresh"]'))
        issue(slot, 'unsupported_document');
      for (const attr of Array.from(element.attributes)) {
        if ((/^on/i.test(attr.name) && !(attr.name === 'onclick' && legacyReply(attr.value) !== null)) ||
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
    // 仅文本投影；宏和显式绑定都不写入脚本、样式或输入值。
    const excludedText = 'script,style,textarea';
    const walker = doc.createTreeWalker(doc.body || html, NodeFilter.SHOW_TEXT);
    const nodes = []; let node;
    while ((node = walker.nextNode())) {
      if (nodes.length >= 12000) { issue(slot, 'unsupported_document'); break; }
      if (!node.parentElement || node.parentElement.closest(excludedText)) continue;
      nodes.push(node);
    }
    const variableScopes = {
      getvar: 'chat', getglobalvar: 'global', get_chat_variable: 'chat',
      get_global_variable: 'global', get_character_variable: 'character',
      get_message_variable: 'message'
    };
    for (const node of nodes) node.nodeValue = node.nodeValue.replace(
      /\{\{\s*(getvar|getglobalvar|get_(?:chat|global|character|message)_variable)::([^{}]+)\}\}/gi,
      (original, macro, path) => {
        const scope = variableScopes[macro.toLowerCase()];
        if (!own(tables, scope)) return original;
        return text(lookup(tables, scope, path));
      });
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
  const create = (entry, before = null) => {
    let slot = slots.get(entry.id);
    if (!slot) {
      const anchor = document.createElement('section'); root.insertBefore(anchor, before);
      slot = {id: entry.id, anchor, frame: null}; slots.set(entry.id, slot);
    }
    destroy(entry.id);
    slot.url = entry.url; slot.variables = deepFreeze(entry.variables);
    slot.issues = new Set(); slot.height = 1; slot.viewport = null; slot.rootScroll = false;
    // 在创建可导航文档前签发代次；load 和重复握手都不能改变当前授权。
    if (mountSequence >= Number.MAX_SAFE_INTEGER) {
      slot.mount = null; issue(slot, 'unsupported_document'); return false;
    }
    slot.mount = ++mountSequence;
    const frame = document.createElement('iframe');
    frame.setAttribute('sandbox', scriptsEnabled ? 'allow-scripts' : 'allow-same-origin');
    frame.setAttribute('referrerpolicy', 'no-referrer');
    frame.setAttribute('scrolling', 'auto');
    frame.setAttribute('title', '卡片文档');
    frame.style.height = slot.height + 'px';
    slot.frame = frame; slot.loaded = false; slot.transportReady = false;
    frame.addEventListener('load', () => {
      if (slot.frame !== frame || stopped) return;
      // 脚本帧的 load 也可能是浏览器错误页；只由子帧的 ready 握手解除期限。
      if (scriptsEnabled) { scriptPost(slot, {kind: 'viewport', height: viewport}); return; }
      clearTimeout(slot.deadline);
      try {
        if (frame.contentWindow.location.href !== entry.url) throw new Error();
        slot.loaded = true; prepare(slot); dirty = true; schedule();
      } catch (_) { issue(slot, 'load_failed'); }
    }, {once: true});
    slot.deadline = setTimeout(() => {
      if (slot.frame === frame && !slot.loaded) issue(slot, 'load_failed');
    }, 10000);
    frame.src = entry.url; slot.anchor.appendChild(frame);
    return true;
  };
  const sync = config => {
    const entries = new Map(config.frames.map(entry => [entry.id, entry]));
    const retained = config.frames.filter(entry => {
      const slot = slots.get(entry.id);
      return slot && slot.frame && slot.url === entry.url;
    });
    const retainedSlots = new Set(retained.map(entry => slots.get(entry.id)));
    const actual = Array.from(root.children).map(anchor =>
      Array.from(retainedSlots).find(slot => slot.anchor === anchor)).filter(Boolean);
    const needsMove = retained.some((entry, index) => actual[index] !== slots.get(entry.id));
    // insertBefore 会卸载已有 iframe 的文档；旧 WebView 不得以重载旧票据假装保留 realm。
    if (needsMove && typeof root.moveBefore !== 'function') {
      for (const slot of retainedSlots) issue(slot, 'unsupported_document');
      return false;
    }
    if (config.revision !== revision) scriptReject(null, 'stale');
    const saved = scrollState();
    for (const [id, slot] of slots) {
      const entry = entries.get(id);
      if (!entry) {
        destroy(id); slot.anchor.remove(); slots.delete(id);
      } else if (!slot.frame || slot.url !== entry.url) {
        // 仅空 anchor 可以用普通 DOM 插入；新文档随后获得全新 mount。
        destroy(id); slot.anchor.remove();
      }
    }
    for (let order = 0; order < config.frames.length; order++) {
      const entry = config.frames[order], next = root.children[order] || null;
      let slot = slots.get(entry.id);
      if (!slot) {
        create(entry, next);
        continue;
      }
      if (next !== slot.anchor) {
        if (slot.frame) {
          try { root.moveBefore(slot.anchor, next); }
          catch (_) { issue(slot, 'unsupported_document'); return false; }
        } else root.insertBefore(slot.anchor, next);
      }
      if (!slot.frame) create(entry);
    }
    frameOrder = config.frames.map(entry => entry.id);
    revision = config.revision; dirty = true; restoreScroll(saved); schedule();
    return true;
  };
  const resize = () => {
    if (!hasHostViewport) viewport = Math.max(1, Math.min(8192, window.innerHeight || 1));
    schedule();
  };
  window.addEventListener('resize', resize);
${compatibilityBackgroundHost}
  Object.defineProperty(window, '__nyxCompatibility', {value: Object.freeze({
    dispatch(method, args) {
      if (stopped) return null;
      if (method === 'setBackgroundFrames') return setBackgroundFrames(args);
      if (method === 'scriptResult') return scriptResult(args);
      if (method === 'syncScriptState') return syncScriptState(args);
      if (method === 'deliverScriptEvent') {
        if (!scriptsEnabled || !args || args.revision !== revision ||
            args.sessionId !== initial.sessionId || args.epoch !== initial.epoch || args.generation !== initial.generation ||
            typeof args.id !== 'string' ||
            typeof args.documentUrl !== 'string' || typeof args.eventId !== 'string' ||
            typeof args.event !== 'string' || typeof args.listenerId !== 'string' ||
            !Array.isArray(args.args) || args.args.length > 64) return false;
        if (args.eventId.length < 1 || args.eventId.length > 128 ||
            args.event.length < 1 || args.event.length > 128 ||
            args.listenerId.length < 1 || args.listenerId.length > 128) return false;
        const slot = slots.get(args.id);
        if (!slot || !slot.frame || !slot.transportReady || !slot.frame.contentWindow ||
            slot.url !== args.documentUrl || !Number.isSafeInteger(args.mount) || args.mount !== slot.mount) return false;
        let encoded;
        try { encoded = JSON.stringify(args.args); } catch (_) { return false; }
        if (new TextEncoder().encode(encoded).length > 65536) return false;
        scriptPost(slot, {kind: 'hostEvent', eventId: args.eventId, event: args.event,
          listenerId: args.listenerId, args: JSON.parse(encoded)});
        return true;
      }
      if (method === 'syncProjection') return sync(args);
      if (method === 'destroyFrame') return destroy(args.id);
      if (method === 'rebuildFrame') { const saved = scrollState(); create(args); restoreScroll(saved); return true; }
      if (method === 'measureFrame') {
        const saved = scrollState(), slot = slots.get(args.id);
        const measured = slot ? measure(slot) : null; restoreScroll(saved); return measured;
      }
      if (method === 'setViewportHeight') {
        if (!Number.isFinite(args.height) || args.height < 1 || args.height > 8192) return false;
        hasHostViewport = true; viewport = args.height; schedule(); return true;
      }
      if (method === 'readStatus') {
        const action = scriptsEnabled ? null : takeCardAction();
        if (!dirty && !action) return null;
        const frames = dirty ? frameOrder.map(id => slots.get(id)).filter(Boolean).map(slot => ({
          id: slot.id, url: slot.url, issues: Array.from(slot.issues),
          ...(slot.loaded || !scriptsEnabled ? {height: slot.height} : {})
        })) : null;
        dirty = false;
        return {revision, frames, action};
      }
      if (method === 'dispose') {
        stopped = true; if (queued) cancelAnimationFrame(queued);
        for (const id of slots.keys()) destroy(id);
        slots.clear(); root.replaceChildren(); clearBackground(); nativeClose();
        window.removeEventListener('message', backgroundMessage);
        window.removeEventListener('resize', resize); window.removeEventListener('scroll', onScroll);
        window.removeEventListener('message', scriptMessage);
        window.removeEventListener('message', mountMessage);
        return true;
      }
      return null;
    }
  })});
  sync(initial);
  // 现代桥与明确 Unsupported 的旧通道互斥；不等作者 iframe 的资源加载。
  if (initial.nativeTransport === 'web-message' && Number.isSafeInteger(initial.mount) && initial.mount > 0)
    nativeSend('host.ready', {mount: initial.mount}, 'ready-' + initial.mount);
  else if (initial.nativeTransport === 'prompt') window.prompt(initial.hostReadyPrompt, '');
})();
""".trimIndent()
