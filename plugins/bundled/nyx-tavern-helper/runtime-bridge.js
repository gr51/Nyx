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
    dispatchButtonEvents(next.buttonEventSerial, next.buttonEvents);
    if (previous.revision === next.revision && prevBusy === nextBusy && prevSerial === nextSerial) return;
    const events = author.api.tavern_events;
    const old = new Map(previous.messages.map((message, index) => [message.id, {message, index}]));
    const sessionId = next.context?.sessionId ?? transport.context?.sessionId ?? '';
    const dedupe = `${sessionId}:${next.revision}`;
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
  const state = factories.state({seed: coordinator.seed, request: coordinator.request, check, fail, clone, publish});
  coordinator.bind(state.updateSnapshot);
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
  Object.assign(api, factories.slash({api, fail}));
  const messageId = () => {
    check(); const index = window.__nyxCardMessageIndex;
    if (!Number.isSafeInteger(index) || index < 0 || index >= state.readSnapshot().messages.length) fail('not_found');
    return index;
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
    pollHub.listeners.delete(pollEntry);
    if (pollHub.leader === pollEntry) pollHub.leader = null;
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
  const pollEntry = {onSnapshot: onPollSnapshot, onResource: onPollResource};
  pollHub.listeners.add(pollEntry);
  const electLeader = () => {
    if (!pollHub.leader || !pollHub.listeners.has(pollHub.leader)) {
      pollHub.leader = pollEntry;
    }
    return pollHub.leader === pollEntry;
  };
  async function refresh() {
    if (closed || refreshing) return;
    if (!electLeader()) {
      timer = setTimeout(refresh, 1200);
      return;
    }
    refreshing = true;
    let stage = 'state.read';
    try {
      // 同父页多帧共享一个轮询主节点，收到状态或资源更新后统一广播，避免 N 帧重复发 IPC。
      const sig = stateSignature(state.readSnapshot());
      const params = sig ? {signature: sig, buttonEventSerial: lastButtonEventSerial} : {buttonEventSerial: lastButtonEventSerial};
      const snapshot = await request('state.read', params); check();
      for (const listener of Array.from(pollHub.listeners)) {
        try { listener.onSnapshot(snapshot); } catch (_) {}
      }
      refreshCount += 1;
      if (refreshCount % 5 === 0) {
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
      // 文档首次挂载时宿主注册存在短暂窗口，失败的快照读取按周期重试即可。
      if (!closed && error?.code !== refreshFailure) {
        refreshFailure = error?.code;
        console.error('[TavernHelper refresh]', window.__nyxCardMessageIndex ?? 'bg', stage, error?.code, error?.message);
      }
    } finally { refreshing = false; if (!closed) timer = setTimeout(refresh, 600); }
  }
  apiRef = api;
  Object.assign(window, api); window.TavernHelper = Object.assign(window.TavernHelper ?? {}, api);
  try {
    if (window.parent && window.parent !== window && window.parent.document) {
      window.parent.TavernHelper = Object.assign(window.parent.TavernHelper ?? {}, api);
    }
  } catch (_) {}
  window.Nyx = Object.freeze({apiVersion: '1.0.0', call: request, flush, supports: method => !closed &&
    ['state.read', 'state.commit', 'resource.snapshot', 'resources.replaceCollection', 'scripts.snapshot', 'display.message', 'display.refresh',
      'regex.format', 'imports.raw', 'models.list', 'chat.turn', 'chat.selectSwipe', 'draft.set', 'ui.popup', 'ui.notice', 'ui.clear', 'file.read', 'file.write', 'file.delete'].includes(method)});
  window.addEventListener('pagehide', close, {once: true}); window.addEventListener('unload', close, {once: true});
  timer = setTimeout(refresh, 800);
}

export function buildHelperBridge(version = '1.0.0') {
  const factories = `{events:${createEventScope.toString()},transfer:${createTransferClient.toString()},shared:${createSharedStateClient.toString()},
state:${createStateApi.toString()},local:${createLocalApi.toString()},scripts:${createScriptApi.toString()},generation:${createGenerationApi.toString()},slash:${createSlashApi.toString()},
resources:${createResourceApi.toString()},document:${createDocumentRuntime.toString()},st:${createSillyTavernCompat.toString()}}`;
  const source = `;(${installRuntime.toString()})(window.NyxSandbox.initialData,${factories},${JSON.stringify(version)});`;
  return source;
}
