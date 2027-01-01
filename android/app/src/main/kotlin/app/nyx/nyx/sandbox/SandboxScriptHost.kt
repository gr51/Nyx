// 宿主只按真实 WindowProxy、同源页地址、会话代次与 mount 识别帧并转交白名单请求，响应绑定文档实例及投影版本。
package app.nyx.nyx.sandbox

internal val compatibilityScriptHost = """
  const scriptsEnabled = initial.scriptsEnabled === true, scriptPending = new Map();
  const scriptKnownMethods = new Set(${SandboxMethodCatalog.methods.joinToString(prefix = "[", postfix = "]") { "'$it'" }});
  // 初始方法表由原生宿主提供，作者消息只能请求表内的方法。
  const scriptMethods = new Set(Array.isArray(initial.enabledMethods) && initial.enabledMethods.length <= scriptKnownMethods.size ?
    initial.enabledMethods.filter(method => scriptKnownMethods.has(method)) : []);
  const scriptChildHighWater = new WeakMap();
  const scriptNow = typeof performance === 'object' ? performance.now.bind(performance) : Date.now.bind(Date);
  const scriptTimeoutMs = 180000;
  let scriptSequence = 0;
  let scriptState = null, scriptStateRevision = -1;
  const scriptPost = (slot, value) => {
    const target = slot.frame && slot.frame.isConnected ? slot.frame.contentWindow : null;
    if (target && Number.isSafeInteger(slot.mount))
      target.postMessage(Object.assign({marker: 'nyx-card-v1',
        sessionId: initial.sessionId, epoch: initial.epoch, generation: initial.generation,
        mount: slot.mount}, value), surfaceOrigin);
  };
  const scriptCancel = (item, reason) => {
    // 撤销只使用接收请求时保存的身份；现代桥与旧 prompt 不双发，也不在失败时重放。
    const body = {kind: 'cancel', sessionId: initial.sessionId, epoch: initial.epoch,
      generation: initial.generation, id: item.id, documentUrl: item.documentUrl,
      revision: item.revision, mount: item.mount, requestId: item.requestId, reason};
    try {
      nativeForget('script-' + item.requestId);
      if (initial.nativeTransport === 'web-message')
        nativeSend('script.cancel', body, 'cancel-' + item.requestId);
      else if (initial.nativeTransport === 'prompt')
        window.prompt(initial.promptPrefix + JSON.stringify(body), '');
    } catch (_) { /* 撤销发送失败不延长业务截止时间。 */ }
  };
  const scriptReply = (item, value) => {
    if (item.slot.frame !== item.frame || item.slot.url !== item.documentUrl || item.slot.mount !== item.mount) return;
    scriptPost(item.slot, {kind: 'result', requestId: item.childId, ...value});
  };
  const scriptRevoke = (item, reason) => {
    if (!scriptPending.delete(item.requestId)) return false;
    clearTimeout(item.timer);
    scriptCancel(item, reason);
    scriptReply(item, {ok: false, error: reason});
    return true;
  };
  const scriptReject = (slot, code) => {
    const reason = ['cancelled','timeout','stale','unavailable','closed'].includes(code) ? code : 'unavailable';
    for (const item of [...scriptPending.values()]) if (!slot || item.slot === slot) scriptRevoke(item, reason);
  };
  const syncScriptState = args => {
    if (!scriptsEnabled || stopped || !args || !args.state || typeof args.state !== 'object' || Array.isArray(args.state)) return false;
    const nextRevision = args.state.revision;
    if (!Number.isSafeInteger(nextRevision) || nextRevision < 0 ||
        (args.allowRevisionRollback !== true && nextRevision < scriptStateRevision)) return false;
    let next;
    try {
      const encoded = JSON.stringify(args.state);
      next = JSON.parse(encoded);
    } catch (_) { return false; }
    scriptState = next; scriptStateRevision = nextRevision;
    for (const slot of [...slots.values(), ...backgroundSlots.values()]) {
      if (slot.frame && slot.transportReady && slot.url && slot.frame.contentWindow) {
        scriptPost(slot, {kind: 'state', state: scriptState});
      }
    }
    return true;
  };
  const scriptResult = args => {
    if (!args || typeof args !== 'object' || Array.isArray(args)) return false;
    const item = scriptPending.get(args.requestId);
    if (!item || item.revision !== args.revision || item.slot.id !== args.id || item.documentUrl !== args.documentUrl ||
        item.mount !== args.mount || args.sessionId !== initial.sessionId ||
        args.epoch !== initial.epoch || args.generation !== initial.generation) return false;
    if (scriptNow() >= item.expiresAt) { scriptRevoke(item, 'timeout'); return false; }
    clearTimeout(item.timer); scriptPending.delete(args.requestId);
    nativeForget('script-' + item.requestId);
    if (stopped || (!item.slot.background && revision !== item.revision) || item.slot.frame !== item.frame ||
        item.slot.url !== item.documentUrl || item.slot.mount !== item.mount) return false;
    scriptPost(item.slot, {kind: 'result', requestId: item.childId, ok: args.ok === true,
      value: args.value, error: args.error});
    return true;
  };
  const scriptMessage = event => {
    if (!scriptsEnabled || stopped) return;
    // 不信任消息体的 id；跨帧伪造只能命中真正的发送者，旧 WindowProxy 永不复用。
    // 允许刚被作者脚本同步自删的同源帧（如选项卡点击后立即调用 frame.remove()）
    // 完成同一事件循环内发出的请求投递，但仍严格校验 origin、sessionId、epoch、generation 与 mount。
    const data = event.data;
    if (!data || data.marker !== 'nyx-card-v1' || event.origin !== surfaceOrigin ||
        data.sessionId !== initial.sessionId || data.epoch !== initial.epoch ||
        data.generation !== initial.generation) return;
    const allSlots = [...slots.values(), ...backgroundSlots.values()];
    let slot = allSlots.find(item =>
      item.frame && item.frame.isConnected && event.source === item.frame.contentWindow);
    if (!slot && data.kind === 'request' && Number.isSafeInteger(data.mount) && data.mount >= 1) {
      slot = allSlots.find(item =>
        item.frame && !item.frame.isConnected && item.mount === data.mount);
    }
    if (!slot) return;
    if (data.kind === 'mount') {
      if (data.mount !== undefined || !Number.isSafeInteger(slot.mount) || slot.mount < 1) return;
      scriptPost(slot, {kind: 'mount'});
      return;
    }
    if (!Number.isSafeInteger(slot.mount) || data.mount !== slot.mount) return;
    if (!slot.background && slot.reloadRequested) return;
    if (!slot.background && data.kind === 'reload') { requestFrameReload(slot); return; }
    if (slot.background && ['height', 'ready', 'diagnostic'].includes(data.kind)) return;
    if (data.kind === 'height') {
      if (!Number.isFinite(data.height) || data.height < 1) return;
      const height = Math.ceil(data.height);
      const interactive = data.interactiveScroll === true;
      if (slot.interactiveScroll !== interactive) { slot.interactiveScroll = interactive; dirty = true; }
      if (slot.height === height) return;
      const saved = scrollState();
      slot.frame.style.height = height + 'px';
      slot.height = height; dirty = true;
      notifyFirstLayout(slot);
      restoreScroll(saved); return;
    }
    if (data.kind === 'ready') {
      slot.loaded = true; slot.transportReady = true; clearTimeout(slot.deadline);
      slot.issues.delete('load_failed'); dirty = true;
      notifyFirstLayout(slot);
      scriptPost(slot, {kind: 'viewport', height: viewport});
      if (scriptState) scriptPost(slot, {kind: 'state', state: scriptState});
      return;
    }
    if (data.kind === 'overscroll') {
      const deltaY = Number(data.deltaY);
      if (Number.isFinite(deltaY) && Math.abs(deltaY) >= 0.5 && Math.abs(deltaY) <= 4096) {
        if (typeof nativeSend === 'function') {
          try { nativeSend('host.overscroll', {deltaY}, 'os-' + (++scriptSequence)); } catch (_) {}
        }
      }
      return;
    }
    if (data.kind === 'diagnostic') {
      if (data.code === 'layout_overflow') issue(slot, 'layout_overflow');
      else if (data.code === 'layout_fit') { if (slot.issues.delete('layout_overflow')) dirty = true; }
      else issue(slot, 'script_failed');
      return;
    }
    if (data.kind === 'cancel') {
      if (!Number.isSafeInteger(data.requestId) || !['cancelled','timeout','closed'].includes(data.reason)) return;
      const item = Array.from(scriptPending.values()).find(item => item.slot === slot &&
        item.frame === slot.frame && item.documentUrl === slot.url && item.mount === data.mount &&
        item.childId === data.requestId);
      if (item) scriptRevoke(item, data.reason);
      return;
    }
    if (data.kind !== 'request' || !Number.isSafeInteger(data.requestId) || data.requestId < 1) return;
    const reject = code => scriptPost(slot, {kind: 'result', requestId: data.requestId, ok: false, error: code});
    if (!scriptMethods.has(data.method)) { reject('unavailable'); return; }
    if (!data.params || typeof data.params !== 'object' || Array.isArray(data.params)) { reject('invalid'); return; }
    if (Array.from(scriptPending.values()).some(item => item.slot === slot && item.childId === data.requestId)) return;
    const highWaterKey = event.source || slot;
    if (data.requestId <= (scriptChildHighWater.get(highWaterKey) || 0)) { reject('stale'); return; }
    scriptChildHighWater.set(highWaterKey, data.requestId);
    const now = scriptNow();
    if (scriptSequence >= Number.MAX_SAFE_INTEGER) { reject('busy'); return; }
    const requestId = ++scriptSequence;
    let encoded;
    try {
      encoded = JSON.stringify({sessionId: initial.sessionId, epoch: initial.epoch, generation: initial.generation,
        id: slot.id, documentUrl: slot.url, revision: slot.background ? slot.revision : revision,
        mount: slot.mount, requestId, method: data.method, params: data.params});
    } catch (_) { reject('invalid'); return; }
    const expiresAt = now + scriptTimeoutMs;
    const timer = setTimeout(() => {
      const item = scriptPending.get(requestId);
      if (item) scriptRevoke(item, 'timeout');
    }, Math.max(0, expiresAt - scriptNow()));
    scriptPending.set(requestId, {requestId, id: slot.id, slot, frame: slot.frame,
      documentUrl: slot.url, revision: slot.background ? slot.revision : revision,
      mount: slot.mount, childId: data.requestId, timer, expiresAt});
    try {
      if (initial.nativeTransport === 'web-message') {
        const sent = nativeSend('script.request', JSON.parse(encoded), 'script-' + requestId, reply => {
          const item = scriptPending.get(requestId);
          if (!item) return;
          if (reply.ok) {
            if (!scriptResult(reply.result)) scriptRevoke(item, 'stale');
          } else {
            const error = ['invalid','invalid_input','unavailable','busy','stale','limit','input_too_large',
              'timeout','cancelled','host_failure','failed','denied','forbidden','response_too_large','not_found'].includes(reply.error) ?
              reply.error : 'unavailable';
            // 传输拒绝保留固定错误码，按原业务身份结束；不尝试第二通道或重发副作用。
            scriptResult({sessionId: initial.sessionId, epoch: initial.epoch, generation: initial.generation,
              id: item.id, documentUrl: item.documentUrl, revision: item.revision, mount: item.mount,
              requestId: item.requestId, ok: false, value: null, error});
          }
        });
        if (!sent) throw 0;
      } else if (initial.nativeTransport !== 'prompt' ||
          window.prompt(initial.promptPrefix + encoded, '') !== 'accepted') throw 0;
      // 注册可在模块尚未完成、DOMContentLoaded 前发生，不能用布局握手阻断后续事件投递。
      if (!slot.transportReady) {
        slot.transportReady = true;
        if (scriptState) scriptPost(slot, {kind: 'state', state: scriptState});
      }
    } catch (_) {
      scriptPending.delete(requestId); clearTimeout(timer); reject('unavailable');
    }
  };
  window.addEventListener('message', scriptMessage);
""".trimIndent()
