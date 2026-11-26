// 自写可信宿主控制器：仅装载静态 iframe、同步读取合成镜像并测量受限视口。
package app.nyx.nyx.compatibility

import org.json.JSONObject

internal fun compatibilityQuote(value: String): String = JSONObject.quote(value)
    .replace("\u2028", "\\u2028").replace("\u2029", "\\u2029")

internal fun compatibilityBootstrap(configuration: JSONObject): String = """
(() => {
  'use strict';
  if (window !== window.top) return;
  const config = JSON.parse(${compatibilityQuote(configuration.toString())});
  const slots = new Map(), root = document.getElementById('frames');
  let viewport = Math.max(1, Math.min(8192, window.innerHeight || 1));
  // 此世界只有自写宿主代码。卡片 iframe 同时受 sandbox 与 script-src 'none' 限制。
  for (const key of ['RTCPeerConnection', 'webkitRTCPeerConnection', 'RTCIceGatherer',
                     'WebTransport', 'WebSocket', 'open', 'PaymentRequest', 'PresentationRequest']) {
    Object.defineProperty(window, key, {value: undefined, configurable: false, writable: false});
  }
  const mirror = Object.freeze({
    variables: Object.freeze({mode: 'offline', counter: 1}),
    messages: Object.freeze([Object.freeze({message_id: 0, role: 'system', message: 'Nyx offline prototype'})])
  });
  const helper = Object.freeze({
    getVariables: () => ({...mirror.variables}),
    getChatMessages: () => mirror.messages.map(message => ({...message}))
  });
  const active = id => { const slot = slots.get(id); return slot && slot.frame; };
  const measure = id => {
    const slot = slots.get(id), frame = active(id);
    if (!slot || !frame || !slot.loaded) return null;
    try {
      const doc = frame.contentDocument;
      if (!doc || !doc.documentElement) return null;
      doc.documentElement.style.setProperty('--TH-viewport-height', (viewport / 100) + 'px');
      // 固定起点避免 scrollHeight 将旧 iframe 高度作为下限，只允许宿主纵向滚动。
      frame.style.height = '1px';
      const height = Math.max(1, Math.min(32768,
        Math.ceil(Math.max(doc.documentElement.scrollHeight, doc.body ? doc.body.scrollHeight : 0))));
      frame.style.height = height + 'px';
      return {height, viewportHeight: viewport};
    } catch (_) { return null; }
  };
  const destroy = id => {
    const slot = slots.get(id);
    if (!slot || !slot.frame) return false;
    slot.frame.remove(); slot.frame = null; slot.loaded = false;
    return true;
  };
  const create = (id, url) => {
    const slot = slots.get(id);
    if (!slot) return false;
    destroy(id);
    const frame = document.createElement('iframe');
    // 不授予 allow-scripts、表单、弹窗、下载、顶层导航或文件能力。
    frame.setAttribute('sandbox', 'allow-same-origin');
    frame.setAttribute('referrerpolicy', 'no-referrer');
    frame.setAttribute('scrolling', 'no');
    frame.setAttribute('title', 'Offline message');
    slot.frame = frame; slot.loaded = false;
    frame.addEventListener('load', () => {
      if (slot.frame !== frame) return;
      try {
        if (frame.contentWindow.location.href !== url) return;
        Object.defineProperty(frame.contentWindow, 'TavernHelper', {value: helper, writable: false});
        slot.loaded = true;
        // 不在不可信 DOM 上安装 MutationObserver，避免输入驱动无限回调。
        measure(id);
      } catch (_) { slot.loaded = false; }
    }, {once: true});
    frame.src = url;
    slot.anchor.appendChild(frame);
    return true;
  };
  for (const entry of config.frames) {
    const anchor = document.createElement('section');
    root.appendChild(anchor);
    slots.set(entry.id, {anchor, frame: null, loaded: false});
    create(entry.id, entry.url);
  }
  Object.defineProperty(window, '__nyxCompatibility', {value: Object.freeze({
    dispatch(method, args) {
      if (method === 'destroyFrame') return destroy(args.id);
      if (method === 'rebuildFrame') return create(args.id, args.url);
      if (method === 'measureFrame') return measure(args.id);
      if (method === 'setViewportHeight') {
        if (!Number.isFinite(args.height) || args.height < 1 || args.height > 8192) return false;
        viewport = args.height;
        for (const id of slots.keys()) measure(id);
        return true;
      }
      if (method === 'readFakeMirror') {
        const slot = slots.get(args.id), frame = active(args.id);
        if (!frame || !slot.loaded) return null;
        const api = frame.contentWindow.TavernHelper;
        const variables = api.getVariables(), messages = api.getChatMessages();
        // 探针也证明返回的是副本，调用者无法回写宿主镜像。
        variables.counter = 999; messages[0].message = 'mutated copy';
        return {mode: api.getVariables().mode, counter: api.getVariables().counter,
                messageCount: api.getChatMessages().length};
      }
      return null;
    }
  })});
})();
""".trimIndent()
