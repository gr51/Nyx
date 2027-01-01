// @nyx-sandbox-bridge-module
// 从真实预载快照安装作者 API，业务映射留在插件内，宿主只执行通用事务与文档传输。
import {createEventScope} from './event-scope.js';
import {createTransferClient} from './transfer.js';
import {createSharedStateClient} from './shared-state.js';
import {createStateApi} from './state-api.js';
import {createLocalApi} from './local-api.js';
import {createScriptApi} from './script-api.js';
import {createGenerationApi} from './generation-api.js';
import {createSlashApi} from './slash.js';
import {createResourceApi} from './resource-client.js';
import {createDocumentRuntime} from './document-runtime.js';
import {createSillyTavernCompat} from './sillytavern-compat.js';

function installRuntime(seed, factories, version) {
  const fail = code => { throw Object.assign(new Error(code), {code}); };
  const transport = window.NyxSandbox;
  if (!transport || typeof transport.request !== 'function') fail('unavailable');
  // 酒馆作者脚本按浏览器全局读取固定库；本地审核模块按全局名安装，已有同名全局不覆盖。
  const compatibility = window.__nyxCompatBridge;
  const libraryModules = compatibility?.offlineLibraryModules ?? {};
  // 酒馆运行时按 ESM 命名空间暴露 z；作者脚本同时使用 z.object 与 z.z.ZodObject。
  const libraryValue = (name, module) => ['_', '$', 'jQuery'].includes(name) ? module?.default : module;
  for (const [name, module] of Object.entries(libraryModules)) {
    const value = libraryValue(name, module);
    if (value === undefined) continue;
    try { Object.defineProperty(window, name, {value, configurable: true, writable: true}); } catch (_) {}
  }
  // 脚本帧按酒馆助手习惯读取 #tavern_helper 中的脚本按钮顺序；后台文档没有界面，补一个隐藏容器。
  if (typeof window.__nyxBackgroundScriptId === 'string') {
    try {
      if (!document.getElementById('tavern_helper')) {
        const root = document.createElement('div'), row = document.createElement('div');
        root.id = 'tavern_helper'; root.style.display = 'none';
        row.setAttribute('data-script-id', window.__nyxBackgroundScriptId);
        root.appendChild(row); (document.body ?? document.documentElement).appendChild(root);
      }
    } catch (_) {}
  }
  // 作者脚本用 toastr 报告失败；沙箱帧没有宿主通知面板，保留控制台回执。
  if (typeof window.toastr === 'undefined') {
    const notice = kind => (message, title) => {
      try { console.warn(`[toastr:${kind}]`, title ?? '', message ?? ''); } catch (_) {}
    };
    try { Object.defineProperty(window, 'toastr', {value: Object.freeze({
      success: notice('success'), info: notice('info'), warning: notice('warning'), error: notice('error'),
    }), configurable: true}); } catch (_) {}
  }
  let closed = false, refreshing = false, timer, refreshFailure, pendingAssistantId = null;
  const check = () => { if (closed) fail('stale_context'); };
  const clone = value => value === undefined ? undefined : JSON.parse(JSON.stringify(value));
  const request = factories.transfer(transport, check, fail), author = factories.events();
  const coordinator = factories.shared({seed, request, check, fail, clone});
  let lastButtonEventSerial = Number(coordinator.seed?.buttonEventSerial ?? 0);
  const dispatchButtonEvents = (nextSerial, entries) => {
    const serial = Number(nextSerial ?? 0);
    if (serial <= lastButtonEventSerial) return;
    const prev = lastButtonEventSerial;
    lastButtonEventSerial = serial;
    if (!Array.isArray(entries)) return;
    for (const entry of entries) {
      if (entry && Number(entry.serial) > prev && typeof entry.event === 'string') {
        author.receiveHost(`btn:${entry.serial}`, entry.event);
      }
    }
  };
  const publish = (previous, next) => {
    if (!previous) return;
    const prevBusy = previous.context?.generation?.busy === true;
    const nextBusy = next.context?.generation?.busy === true;
    const prevSerial = Number(previous.context?.generation?.completedSerial ?? 0);
    const nextSerial = Number(next.context?.generation?.completedSerial ?? 0);
    const prevSessionId = previous.context?.sessionId ?? null;
    const nextSessionId = next.context?.sessionId ?? null;
    const prevChatId = previous.context?.chatId ?? null;
    const nextChatId = next.context?.chatId ?? null;
    const chatChanged = prevSessionId !== nextSessionId || prevChatId !== nextChatId;
    dispatchButtonEvents(next.buttonEventSerial, next.buttonEvents);
    if (!chatChanged && previous.revision === next.revision && prevBusy === nextBusy && prevSerial === nextSerial) return;
    const events = author.api.tavern_events;
    const old = new Map(previous.messages.map((message, index) => [message.id, {message, index}]));
    const sessionId = next.context?.sessionId ?? transport.context?.sessionId ?? '';
    const dedupe = `${sessionId}:${next.revision}`;
    if (chatChanged) {
      author.receiveHost(`${dedupe}:chat-changed:${nextChatId ?? ''}`, events.CHAT_CHANGED, nextChatId ?? '');
    }
    if (!prevBusy && nextBusy) {
      author.receiveHost(`${dedupe}:gen-start:${nextSerial}`, events.GENERATION_STARTED);
    }
    const emittedReceived = new Set();
    for (const [index, message] of next.messages.entries()) {
      const before = old.get(message.id);
      if (!before) {
        if (message.role === 'user') {
          author.receiveHost(`${dedupe}:${message.id}:sent`, events.MESSAGE_SENT, index);
          author.receiveHost(`${dedupe}:${message.id}:rendered`, events.USER_MESSAGE_RENDERED, index);
        } else if (nextBusy) {
          // 流式/生成中先记下待完成消息，等生成结束后再按酒馆时序派发 MESSAGE_RECEIVED。
          pendingAssistantId = message.id;
        } else {
          emittedReceived.add(message.id);
          author.receiveHost(`${dedupe}:${message.id}:received`, events.MESSAGE_RECEIVED, index);
          author.receiveHost(`${dedupe}:${message.id}:rendered`, events.CHARACTER_MESSAGE_RENDERED, index);
        }
      } else {
        if (message.swipeIndex !== before.message.swipeIndex) {
          author.receiveHost(`${dedupe}:${message.id}:swiped`, events.MESSAGE_SWIPED, index);
          if (message.role !== 'user') {
            author.receiveHost(`${dedupe}:${message.id}:rendered`, events.CHARACTER_MESSAGE_RENDERED, index);
          }
        }
        if (!nextBusy && message.id !== pendingAssistantId &&
            JSON.stringify(message) !== JSON.stringify(before.message)) {
          author.receiveHost(`${dedupe}:${message.id}:updated`, events.MESSAGE_UPDATED, index);
          if (message.text !== before.message.text && message.swipeIndex === before.message.swipeIndex) {
            author.receiveHost(`${dedupe}:${message.id}:edited`, events.MESSAGE_EDITED, index);
          }
        }
      }
      old.delete(message.id);
    }
    for (const [id, entry] of old) {
      if (id === pendingAssistantId) pendingAssistantId = null;
      author.receiveHost(`${dedupe}:${id}:deleted`, events.MESSAGE_DELETED, entry.index);
    }
    if (nextSerial > prevSerial) {
      let completedIndex = pendingAssistantId == null
        ? -1
        : next.messages.findIndex(message => message.id === pendingAssistantId);
      if (completedIndex < 0) {
        for (let i = next.messages.length - 1; i >= 0; i--) {
          if (next.messages[i].role !== 'user') { completedIndex = i; break; }
        }
      }
      pendingAssistantId = null;
      if (completedIndex >= 0) {
        const completed = next.messages[completedIndex];
        if (!emittedReceived.has(completed.id)) {
          author.receiveHost(`${sessionId}:completed:${nextSerial}:${completed.id}:received`, events.MESSAGE_RECEIVED, completedIndex);
          author.receiveHost(`${sessionId}:completed:${nextSerial}:${completed.id}:rendered`, events.CHARACTER_MESSAGE_RENDERED, completedIndex);
        }
      }
      author.receiveHost(`${sessionId}:completed:${nextSerial}:ended`, events.GENERATION_ENDED, next.messages.length);
    } else if (prevBusy && !nextBusy) {
      pendingAssistantId = null;
      author.receiveHost(`${dedupe}:gen-stop:${nextSerial}`, events.GENERATION_STOPPED);
    }
  };
  const pollKey = Symbol.for('nyx.helper.poll.v1');
  const pollHost = (() => {
    try { return window.parent?.document ? window.parent : window; } catch (_) { return window; }
  })();
  const pollHub = (() => {
    try {
      if (!pollHost[pollKey]) {
        Object.defineProperty(pollHost, pollKey, {value: {leader: null, listeners: new Set()}, configurable: true});
      }
      return pollHost[pollKey];
    } catch (_) {
      return {leader: null, listeners: new Set()};
    }
  })();
  const refreshFrames = (mode, indices = []) => {
    const targetSet = mode === 'affected' ? new Set(indices) : null;
    for (const listener of Array.from(pollHub.listeners)) {
      if (typeof listener.reloadIfMatched !== 'function') continue;
      if (mode === 'all' || targetSet?.has(listener.messageIndex)) {
        try { listener.reloadIfMatched(); } catch (_) {}
      }
    }
  };
  const state = factories.state({seed: coordinator.seed, request: coordinator.request, check, fail, clone, publish, refreshFrames});
  coordinator.bind(state.updateSnapshot);
  // 宿主在会话变更时推送精简修订通知时，由主节点立刻拉取一次最新快照并广播；
  // 若正在刷新中则合并为一次紧随其后的重拉，避免丢事件或高频空闲轮询。
  let pushScheduled = false;
  let refreshPending = false;
  let failureStreak = 0;
  if (compatibility && typeof compatibility === 'object') {
    compatibility.syncSnapshot = incoming => {
      if (closed || !incoming || typeof incoming !== 'object') return;
      if (refreshing) {
        refreshPending = true;
        return;
      }
      if (pushScheduled) return;
      pushScheduled = true;
      setTimeout(() => {
        pushScheduled = false;
        if (closed) return;
        if (refreshing) {
          refreshPending = true;
          return;
        }
        clearTimeout(timer);
        void refresh({fromHostPush: true});
      }, 0);
    };
  }
  let apiRef = null;
  // 作者脚本按原生酒馆习惯读取 SillyTavern.getContext() 或调用 swipe 原语；门面装在脚本帧与兼容父页。
  const stCompat = factories.st({readSnapshot: state.readSnapshot, request, check, fail, getApi: () => apiRef});
  stCompat.install();
  const documentRuntime = factories.document({readSnapshot: state.readSnapshot});
  const scripts = factories.scripts({check, fail, clone, request, readSnapshot: state.readSnapshot, mergeSnapshot: state.mergeSnapshot});
  const resources = factories.resources({check, fail, clone, request, readSnapshot: state.readSnapshot,
    updateSnapshot: value => state.mergeSnapshot(value), commitSettings: state.commitSettings,
    onError: error => {
      console.error('[TavernHelper resources]', error);
      // 切会话或上下文撤销导致的 stale_context / closed 属于正常竞态，不弹错误提示。
      if (error?.code === 'stale_context' || error?.code === 'closed') return;
      request('ui.notice', {kind: 'error', message: `资源更新失败（${error?.code ?? 'failed'}）`}).catch(() => {});
    }});
  const local = factories.local({check, fail, clone, request, readSnapshot: state.readSnapshot, updateSnapshot: state.mergeSnapshot, author,
    flushResources: async () => { await resources.flush?.(); check(); },
    refreshResources: async () => {
      const snapshot = state.readSnapshot(), resource = snapshot.resources;
      const next = await request('resource.snapshot', resource?.revisionToken == null ? {} : {revisionToken: resource.revisionToken}); check();
      if (!next || typeof next !== 'object' || Array.isArray(next)) fail('invalid_response');
      if (!next.unchanged) state.mergeSnapshot({resources: next});
    }});
  state.attachSchemaConsumer(local.schemaConsumer);
  const flush = async () => {
    for (const [name, run] of [['state', () => state.flush()], ['shared', () => coordinator.flush()],
      ['scripts', () => scripts.flush()], ['local', () => local.flush()], ['resources', () => resources.flush?.()]]) {
      try { await run(); } catch (error) {
        console.error('[TavernHelper flush] ' + name + ' code=' + (error?.code ?? '') +
          ' message=' + (error?.message ?? String(error)));
        throw error;
      }
    }
    check();
  };
  const api = {...author.api, ...state.api, ...resources.api, ...scripts.api, ...local.api};
  const generation = factories.generation({check, fail, clone, request, readSnapshot: state.readSnapshot, flush, api, author});
  Object.assign(api, generation.api);
  Object.assign(api, factories.slash({
    api,
    fail,
    sendMessage: async text => {
      check();
      await request('chat.sendMessage', {text: String(text ?? '')});
    },
    setDraft: async text => {
      check();
      await request('draft.set', {text: String(text ?? '')});
    },
    showPopup: async message => {
      check();
      const result = await request('ui.popup', {kind: 'text', message: String(message ?? '')});
      return result?.code ?? null;
    },
  }));
  const messageId = () => {
    check(); const index = window.__nyxCardMessageIndex;
    if (!Number.isSafeInteger(index) || index < 0) fail('not_found');
    return index;
  };
  const needsInitialSync = (() => {
    const index = window.__nyxCardMessageIndex;
    const snap = state.readSnapshot();
    if (!Number.isSafeInteger(index) || index < 0) return false;
    if (index >= snap.messages.length) return true;
    return snap.context?.generation?.busy === true &&
      snap.context?.generation?.generatingMessageIndex === index;
  })();
  const isMessageSynced = index => {
    const snap = state.readSnapshot();
    if (!Number.isSafeInteger(index) || index < 0 || index >= snap.messages.length) return false;
    if (snap.context?.generation?.busy === true &&
        snap.context?.generation?.generatingMessageIndex === index) return false;
    return true;
  };
  // 新消息帧挂入已存在父页时，若前序 __nyxBeforeFrameMount 尚未注册（例如无后台脚本的首帧替换），
  // 仍保留快照拉取与渲染事件补发，避免卡在旧快照。
  const primeSnapshot = async () => {
    if (closed || !needsInitialSync) return;
    let recovered = false;
    for (let attempt = 0; attempt < 8 && !closed; attempt++) {
      try {
        const snapshot = await request('state.read', {buttonEventSerial: lastButtonEventSerial});
        check();
        if (snapshot && !snapshot.unchanged) {
          for (const listener of Array.from(pollHub.listeners)) {
            try { listener.onSnapshot(snapshot); } catch (_) {}
          }
        }
        const index = window.__nyxCardMessageIndex;
        if (isMessageSynced(index)) {
          recovered = true;
          break;
        }
      } catch (_) {}
      await new Promise(resolve => setTimeout(resolve, 150 + 150 * attempt));
    }
    if (!recovered || closed) return;
    setTimeout(() => {
      if (closed) return;
      try {
        const idx = window.__nyxCardMessageIndex;
        const msg = Number.isSafeInteger(idx) ? state.readSnapshot().messages[idx] : null;
        if (msg) {
          const events = author.api.tavern_events;
          author.receiveHost(`prime:${idx}:${state.readSnapshot().revision}:rendered`, events.CHARACTER_MESSAGE_RENDERED, idx);
        }
      } catch (_) {}
      setTimeout(() => {
        if (closed) return;
        try {
          const idx = window.__nyxCardMessageIndex;
          const reloadKey = Symbol.for('nyx.helper.primedReload.v1');
          const host = pollHost;
          if (host[reloadKey] === idx) return;
          const bodyText = document.body?.innerText ?? '';
          if (bodyText.includes('加载中') || bodyText.includes('加载选项中') || bodyText.includes('Loading')) {
            host[reloadKey] = idx;
            window.location.reload();
          }
        } catch (_) {}
      }, 250);
    }, 50);
  };
  Object.assign(api, {
    getTavernHelperVersion() { check(); return version; },
    getTavernHelperExtensionId() { check(); return 'nyx-tavern-helper'; },
    getCurrentMessageId: messageId,
    getIframeName() {
      check(); return typeof window.__nyxBackgroundScriptId === 'string'
        ? `TH-script--${api.getScriptId()}` : `TH-message--${messageId()}--0`;
    },
    getMessageId(name) {
      check(); const match = /^TH-message--(\d+)--\d+$/.exec(name);
      if (!match || !Number.isSafeInteger(Number(match[1]))) fail('invalid'); return Number(match[1]);
    },
    reloadIframe() { check(); window.location.reload(); },
    errorCatched(callback) {
      check(); if (typeof callback !== 'function') fail('invalid');
      return (...args) => {
        check();
        try { return Promise.resolve(callback(...args)).catch(error => console.error('[TavernHelper script]', error)); }
        catch (error) { console.error('[TavernHelper script]', error); }
      };
    },
    retrieveDisplayedMessage(index) { check(); return request('display.message', {index}); },
    getModelList(custom) {
      check(); if (!custom || typeof custom !== 'object') fail('invalid');
      return request('models.list', {apiurl: custom.apiurl, key: custom.key ?? ''});
    },
    async getTavernFile(path) {
      const file = await request('file.read', {path});
      return file == null ? null : new File([new Uint8Array(file.bytes)], path, {type: file.mimeType});
    },
    async uploadTavernFile(path, value) {
      check();
      if (typeof path !== 'string' || !(value instanceof Blob)) fail('invalid');
      const bytes = Array.from(new Uint8Array(await value.arrayBuffer()));
      await request('file.write', {path, bytes, mimeType: value.type || 'application/octet-stream'});
    },
    deleteTavernFile(path) { return request('file.delete', {path}); },
  });
  const missingContracts = resources.missingContracts ?? {};
  const capabilityDetails = Object.freeze(Object.assign(
    Object.fromEntries(Object.keys(api).map(name => [name, Object.freeze({
      available: true, transport: 'public-sdk', ...(name.startsWith('audio') || name.includes('Audio') ? {scope: 'document'} : {}),
    })])),
    Object.fromEntries(Object.entries(missingContracts).map(([name, detail]) => [name, Object.freeze({
      available: false, transport: 'public-sdk', reason: detail.reason, ...(detail.required ? {required: detail.required} : {}),
    })])),
  ));
  api.getNyxCapabilities = () => { check(); return Object.freeze(Object.fromEntries(Object.entries(capabilityDetails).map(([name, detail]) => [name, detail.available ? 'implemented' : 'unsupported']))); };
  api.getNyxCapabilityDetails = () => { check(); return capabilityDetails; };
  api.getNyxBridgeState = () => { check(); return {lifecycle: state.fault ? 'faulted' : 'ready', revision: state.readSnapshot().revision,
    capabilities: api.getNyxCapabilities()}; };
  const close = () => {
    if (closed) return;
    clearTimeout(timer);
    if (parentHelperRegistry) {
      const idx = parentHelperRegistry.indexOf(parentHelperEntry);
      if (idx >= 0) parentHelperRegistry.splice(idx, 1);
    }
    pollHub.listeners.delete(pollEntry);
    if (pollHub.leader === pollEntry) pollHub.leader = null;
    if (pollHub.listeners.size === 0) {
      try { delete pollHost.__nyxBeforeFrameMount; } catch (_) {}
    }
    documentRuntime.dispose();
    generation.dispose(); resources.dispose?.(); local.dispose(); state.dispose(); coordinator.dispose(); author.dispose();
    closed = true;
    window.removeEventListener('pagehide', close); window.removeEventListener('unload', close);
  };
  const stateSignature = value => value == null ? null : [
    value.revision,
    value.eventCursor,
    value.presetCatalogRevision,
    value.context?.sessionId,
    value.context?.characterId,
    value.context?.composer?.draftRevision,
    value.context?.generation?.busy,
    value.context?.generation?.completedSerial,
  ].join(':');
  let refreshCount = 0;
  const onPollSnapshot = snapshot => {
    if (closed) return;
    if (snapshot?.unchanged) {
      dispatchButtonEvents(snapshot.buttonEventSerial, snapshot.buttonEvents);
    } else {
      coordinator.update(snapshot);
      stCompat.syncComposerDraft(snapshot?.context?.composer?.text);
      stCompat.syncChatDom(snapshot?.messages);
    }
  };
  const onPollResource = resource => {
    if (closed || !resource || resource.unchanged) return;
    state.mergeSnapshot({resources: resource});
  };
  // 新消息帧在 preload 写文档前调用此钩子：目标楼层尚未同步进共享快照（或仍在旧流式快照中）时，
  // 由当前活跃帧复用单次 state.read 拉齐快照并广播，确保作者脚本首帧执行即看到最新消息与事件。
  const ensureMessageReady = async index => {
    if (closed || !Number.isSafeInteger(index) || index < 0 || isMessageSynced(index)) return;
    if (pollHub.waitPromise) {
      try { await pollHub.waitPromise; } catch (_) {}
      if (closed || isMessageSynced(index)) return;
    }
    const run = (async () => {
      for (let attempt = 0; attempt < 10 && !closed; attempt++) {
        try {
          const snapshot = await request('state.read', {buttonEventSerial: lastButtonEventSerial});
          if (closed) return;
          if (snapshot && !snapshot.unchanged) {
            for (const listener of Array.from(pollHub.listeners)) {
              try { listener.onSnapshot(snapshot); } catch (_) {}
            }
          }
          if (isMessageSynced(index)) return;
        } catch (_) {}
        await new Promise(resolve => setTimeout(resolve, 100 + attempt * 80));
      }
    })();
    pollHub.waitPromise = run;
    try { await run; } finally { if (pollHub.waitPromise === run) pollHub.waitPromise = null; }
  };
  const frameMessageIndex = typeof window.__nyxBackgroundScriptId !== 'string' &&
    Number.isSafeInteger(window.__nyxCardMessageIndex) && window.__nyxCardMessageIndex >= 0
    ? window.__nyxCardMessageIndex
    : null;
  const pollEntry = {
    onSnapshot: onPollSnapshot,
    onResource: onPollResource,
    ensureMessageReady,
    messageIndex: frameMessageIndex,
    reloadIfMatched: frameMessageIndex == null ? null : () => {
      if (!closed) window.location.reload();
    },
  };
  pollHub.listeners.add(pollEntry);
  try {
    pollHost.__nyxBeforeFrameMount = async index => {
      if (!Number.isSafeInteger(index) || index < 0) return;
      const active = pollHub.leader && pollHub.listeners.has(pollHub.leader)
        ? pollHub.leader
        : Array.from(pollHub.listeners)[0];
      if (!active || typeof active.ensureMessageReady !== 'function') return;
      await active.ensureMessageReady(index);
    };
  } catch (_) {}
  const electLeader = () => {
    if (!pollHub.leader || !pollHub.listeners.has(pollHub.leader)) {
      pollHub.leader = pollEntry;
    }
    return pollHub.leader === pollEntry;
  };
  async function refresh({fromHostPush = false} = {}) {
    if (closed || refreshing) return;
    if (!electLeader()) {
      timer = setTimeout(refresh, 15000);
      return;
    }
    refreshing = true;
    let stage = 'state.read';
    try {
      // 同父页多帧共享一个同步主节点，优先由宿主推送驱动，空闲仅保留低频兜底。
      const sig = stateSignature(state.readSnapshot());
      const params = sig ? {signature: sig, buttonEventSerial: lastButtonEventSerial} : {buttonEventSerial: lastButtonEventSerial};
      const snapshot = await request('state.read', params); check();
      refreshFailure = undefined;
      failureStreak = 0;
      for (const listener of Array.from(pollHub.listeners)) {
        try { listener.onSnapshot(snapshot); } catch (_) {}
      }
      const shouldSyncResources = refreshCount === 0 || !snapshot?.unchanged || fromHostPush;
      refreshCount += 1;
      if (shouldSyncResources) {
        stage = 'resource.snapshot';
        const resource = await request('resource.snapshot', {revisionToken: state.readSnapshot().resources?.revisionToken});
        check();
        if (!resource?.unchanged) {
          for (const listener of Array.from(pollHub.listeners)) {
            try { listener.onResource(resource); } catch (_) {}
          }
        }
      }
    } catch (error) {
      // 文档首次挂载时宿主注册存在短暂窗口，失败的快照读取按退避周期重试。
      failureStreak = Math.min(failureStreak + 1, 5);
      if (!closed && error?.code !== refreshFailure) {
        refreshFailure = error?.code;
        console.error('[TavernHelper refresh]', window.__nyxCardMessageIndex ?? 'bg', stage, error?.code, error?.message);
      }
    } finally {
      refreshing = false;
      if (!closed) {
        if (refreshPending) {
          refreshPending = false;
          timer = setTimeout(() => void refresh({fromHostPush: true}), 50);
        } else if (failureStreak > 0) {
          timer = setTimeout(refresh, Math.min(1500 * failureStreak, 10000));
        } else {
          timer = setTimeout(refresh, 20000);
        }
      }
    }
  }
  apiRef = api;
  Object.assign(window, api); window.TavernHelper = Object.assign(window.TavernHelper ?? {}, api);
  let parentHelperRegistry = null;
  const parentHelperEntry = {api, live: () => !closed};
  try {
    if (window.parent && window.parent !== window && window.parent.document) {
      const parentWin = window.parent;
      const helperRegKey = Symbol.for('nyx.helper.parentTavernHelper.v1');
      if (!Array.isArray(parentWin[helperRegKey])) {
        Object.defineProperty(parentWin, helperRegKey, {value: [], configurable: true});
      }
      parentHelperRegistry = parentWin[helperRegKey];
      parentHelperRegistry.push(parentHelperEntry);
      if (!parentWin.TavernHelper || !parentWin.TavernHelper.__nyxParentProxy) {
        const activeHelper = () => {
          const list = parentWin[helperRegKey];
          if (!Array.isArray(list)) return null;
          for (let i = list.length - 1; i >= 0; i--) {
            if (list[i]?.live()) return list[i].api;
          }
          return null;
        };
        const extraProps = {};
        const proxy = new Proxy(extraProps, {
          get(target, prop, receiver) {
            if (prop === '__nyxParentProxy') return true;
            const current = activeHelper();
            if (current && prop in current) return current[prop];
            return Reflect.get(target, prop, receiver);
          },
          set(target, prop, value) {
            target[prop] = value;
            return true;
          },
          has(target, prop) {
            const current = activeHelper();
            return (current != null && prop in current) || prop in target;
          },
          ownKeys(target) {
            const current = activeHelper();
            const keys = new Set(Reflect.ownKeys(target));
            if (current) for (const key of Reflect.ownKeys(current)) keys.add(key);
            return Array.from(keys);
          },
          getOwnPropertyDescriptor(target, prop) {
            const current = activeHelper();
            if (current && Object.prototype.hasOwnProperty.call(current, prop)) {
              return {value: current[prop], writable: true, enumerable: true, configurable: true};
            }
            return Reflect.getOwnPropertyDescriptor(target, prop);
          },
        });
        Object.defineProperty(parentWin, 'TavernHelper', {value: proxy, configurable: true, writable: true, enumerable: true});
      }
    }
  } catch (_) {}
  window.Nyx = Object.freeze({apiVersion: '1.0.0', call: request, flush, supports: method => !closed &&
    ['state.read', 'state.commit', 'resource.snapshot', 'resources.replaceCollection', 'scripts.snapshot', 'display.message', 'display.refresh',
      'regex.format', 'imports.raw', 'models.list', 'chat.turn', 'chat.selectSwipe', 'chat.sendMessage', 'draft.set', 'ui.popup', 'ui.notice', 'ui.clear', 'file.read', 'file.write', 'file.delete'].includes(method)});
  window.addEventListener('pagehide', close, {once: true}); window.addEventListener('unload', close, {once: true});
  if (needsInitialSync) void primeSnapshot();
  timer = setTimeout(refresh, 800);
}

export function buildHelperBridge(version = '4.0.15') {
  const factories = `{events:${createEventScope.toString()},transfer:${createTransferClient.toString()},shared:${createSharedStateClient.toString()},
state:${createStateApi.toString()},local:${createLocalApi.toString()},scripts:${createScriptApi.toString()},generation:${createGenerationApi.toString()},slash:${createSlashApi.toString()},
resources:${createResourceApi.toString()},document:${createDocumentRuntime.toString()},st:${createSillyTavernCompat.toString()}}`;
  const source = `;(${installRuntime.toString()})(window.NyxSandbox.initialData,${factories},${JSON.stringify(version)});`;
  return source;
}
