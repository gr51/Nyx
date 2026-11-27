// 自有宿主脚本管理卡片投影、离线资源、测高和点击提案，不执行卡片脚本。
package app.nyx.nyx.compatibility

import org.json.JSONObject

internal fun compatibilityQuote(value: String): String = JSONObject.quote(value)
    .replace("\u2028", "\\u2028").replace("\u2029", "\\u2029")

internal fun compatibilityBootstrap(configuration: JSONObject): String = """
(() => {
  'use strict';
  if (window !== window.top) return;
  const initial = JSON.parse(${compatibilityQuote(configuration.toString())});
  const root = document.getElementById('frames'), slots = new Map();
  const assets = new Set(initial.assets), stylesheet = initial.stylesheet;
  let revision = initial.revision, viewport = Math.max(1, Math.min(8192, innerHeight || 1));
  let queued = 0, dirty = true, stopped = false, following = true;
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
  const scrollState = () => {
    const top = window.scrollY;
    let anchor = null, offset = 0;
    for (const slot of slots.values()) {
      const rect = slot.anchor.getBoundingClientRect();
      if (rect.bottom > 0) { anchor = slot.anchor; offset = rect.top; break; }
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
    try {
      const doc = slot.frame.contentDocument;
      const html = doc.documentElement, body = doc.body;
      html.style.setProperty('--TH-viewport-height', (viewport / 100) + 'px');
      html.style.setProperty('--nyx-viewport-height', viewport + 'px');
      // 从最小高度量自然内容，避免旧 iframe 高度成为 scrollHeight 的下限。
      slot.frame.style.height = '1px';
      const natural = Math.ceil(Math.max(html.scrollHeight, body ? body.scrollHeight : 0));
      const height = Math.max(1, Math.min(32768, natural));
      slot.frame.style.height = height + 'px';
      if (natural > 32768 || html.scrollWidth > slot.frame.clientWidth + 2)
        issue(slot, 'layout_overflow');
      if (height !== slot.height) { slot.height = height; dirty = true; }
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
    if (stylesheet) {
      const link = doc.createElement('link'); link.rel = 'stylesheet'; link.href = stylesheet;
      link.addEventListener('load', schedule, {once: true});
      link.addEventListener('error', () => issue(slot, 'missing_resource'), {once: true});
      (doc.head || html).appendChild(link);
    }
    const elements = doc.querySelectorAll('*');
    if (elements.length > 12000) { issue(slot, 'unsupported_document'); return; }
    for (const element of elements) {
      const computed = frame.contentWindow.getComputedStyle(element);
      if (element.style && /^(auto|scroll)$/.test(computed.overflowY)) {
        element.style.setProperty('overflow-y', 'visible', 'important');
        element.style.setProperty('height', 'auto', 'important');
        element.style.setProperty('max-height', 'none', 'important');
      }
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
  const create = entry => {
    let slot = slots.get(entry.id);
    if (!slot) {
      const anchor = document.createElement('section'); root.appendChild(anchor);
      slot = {id: entry.id, anchor, frame: null}; slots.set(entry.id, slot);
    }
    destroy(entry.id);
    slot.url = entry.url; slot.variables = deepFreeze(entry.variables);
    slot.issues = new Set(); slot.height = 1;
    const frame = document.createElement('iframe');
    frame.setAttribute('sandbox', 'allow-same-origin');
    frame.setAttribute('referrerpolicy', 'no-referrer');
    frame.setAttribute('scrolling', 'no');
    frame.setAttribute('title', '卡片文档');
    slot.frame = frame; slot.loaded = false;
    frame.addEventListener('load', () => {
      if (slot.frame !== frame || stopped) return;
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
    const saved = scrollState(), ids = new Set(config.frames.map(frame => frame.id));
    for (const [id, slot] of slots) if (!ids.has(id)) {
      destroy(id); slot.anchor.remove(); slots.delete(id);
    }
    for (const entry of config.frames) {
      if (!slots.has(entry.id) || slots.get(entry.id).url !== entry.url || !slots.get(entry.id).frame) create(entry);
      root.appendChild(slots.get(entry.id).anchor);
    }
    revision = config.revision; dirty = true; restoreScroll(saved); schedule();
    return true;
  };
  const resize = () => {
    viewport = Math.max(1, Math.min(8192, window.innerHeight || 1)); schedule();
  };
  window.addEventListener('resize', resize);
  Object.defineProperty(window, '__nyxCompatibility', {value: Object.freeze({
    dispatch(method, args) {
      if (stopped) return null;
      if (method === 'syncProjection') return sync(args);
      if (method === 'destroyFrame') return destroy(args.id);
      if (method === 'rebuildFrame') { const saved = scrollState(); create(args); restoreScroll(saved); return true; }
      if (method === 'measureFrame') {
        const saved = scrollState(), slot = slots.get(args.id);
        const measured = slot ? measure(slot) : null; restoreScroll(saved); return measured;
      }
      if (method === 'setViewportHeight') {
        if (!Number.isFinite(args.height) || args.height < 1 || args.height > 8192) return false;
        viewport = args.height; schedule(); return true;
      }
      if (method === 'readStatus') {
        const action = takeCardAction();
        if (!dirty && !action) return null;
        const frames = dirty ? Array.from(slots.values()).map(slot => ({
          id: slot.id, url: slot.url, issues: Array.from(slot.issues), height: slot.height
        })) : null;
        dirty = false;
        return {revision, frames, action};
      }
      if (method === 'dispose') {
        stopped = true; if (queued) cancelAnimationFrame(queued);
        for (const id of slots.keys()) destroy(id);
        slots.clear(); root.replaceChildren();
        window.removeEventListener('resize', resize); window.removeEventListener('scroll', onScroll);
        return true;
      }
      return null;
    }
  })});
  sync(initial);
})();
""".trimIndent()
