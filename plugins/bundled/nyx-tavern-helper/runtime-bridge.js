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

function installRuntime(seed, factories, version) {
  const fail = code => { throw Object.assign(new Error(code), {code}); };
  const transport = window.NyxSandbox;
  if (!transport || typeof transport.request !== 'function') fail('unavailable');
  let closed = false, refreshing = false, timer;
  const check = () => { if (closed) fail('stale_context'); };
  const clone = value => value === undefined ? undefined : JSON.parse(JSON.stringify(value));
  const request = factories.transfer(transport, check, fail), author = factories.events();
  const coordinator = factories.shared({seed, request, check, fail, clone});
  const publish = (previous, next) => {
    if (!previous || previous.revision === next.revision) return;
    const events = author.api.tavern_events;
    const old = new Map(previous.messages.map((message, index) => [message.id, {message, index}]));
    const dedupe = `${next.context?.sessionId ?? transport.context?.sessionId}:${next.revision}`;
    for (const [index, message] of next.messages.entries()) {
      const before = old.get(message.id);
      if (!before) author.receiveHost(`${dedupe}:${message.id}`, message.role === 'user' ? events.MESSAGE_SENT : events.MESSAGE_RECEIVED, index);
      else {
        if (message.swipeIndex !== before.message.swipeIndex) author.receiveHost(`${dedupe}:${message.id}`, events.MESSAGE_SWIPED, index);
        if (JSON.stringify(message) !== JSON.stringify(before.message)) author.receiveHost(`${dedupe}:${message.id}`, events.MESSAGE_UPDATED, index);
      }
      old.delete(message.id);
    }
    for (const [id, entry] of old) author.receiveHost(`${dedupe}:${id}`, events.MESSAGE_DELETED, entry.index);
  };
  const state = factories.state({seed: coordinator.seed, request: coordinator.request, check, fail, clone, publish});
  coordinator.bind(state.updateSnapshot);
  const documentRuntime = factories.document({readSnapshot: state.readSnapshot});
  const scripts = factories.scripts({check, fail, clone, request, readSnapshot: state.readSnapshot, mergeSnapshot: state.mergeSnapshot});
  const resources = factories.resources({check, fail, clone, request, readSnapshot: state.readSnapshot,
    updateSnapshot: value => state.mergeSnapshot(value), commitSettings: state.commitSettings,
    onError: error => {
      console.error('[TavernHelper resources]', error);
      request('ui.notice', {kind: 'error', message: `Resource update failed: ${error?.code ?? 'failed'}`}).catch(() => {});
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
    await state.flush(); await coordinator.flush(); await scripts.flush(); await local.flush(); await resources.flush?.(); check();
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
      if (typeof path !== 'string' || !(value instanceof Blob) || value.size > 16 * 1024 * 1024) fail('invalid');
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
    documentRuntime.dispose();
    generation.dispose(); resources.dispose?.(); local.dispose(); state.dispose(); coordinator.dispose(); author.dispose();
    closed = true;
    window.removeEventListener('pagehide', close); window.removeEventListener('unload', close);
  };
  async function refresh() {
    if (closed || refreshing) return;
    refreshing = true;
    try {
      const snapshot = await request('state.read'); check(); coordinator.update(snapshot);
      const resource = await request('resource.snapshot', {revisionToken: state.readSnapshot().resources?.revisionToken});
      check(); if (!resource?.unchanged) state.mergeSnapshot({resources: resource});
      const script = await request('scripts.snapshot'); check(); state.mergeSnapshot(script);
    } catch (error) {
      if (!closed) console.error('[TavernHelper refresh]', error);
      if (['stale_context', 'closed', 'unavailable'].includes(error?.code)) close();
    } finally { refreshing = false; if (!closed) timer = setTimeout(refresh, 1500); }
  }
  Object.assign(window, api); window.TavernHelper = Object.assign(window.TavernHelper ?? {}, api);
  window.Nyx = Object.freeze({apiVersion: '1.0.0', call: request, flush, supports: method => !closed &&
    ['state.read', 'state.commit', 'resource.snapshot', 'resources.replaceCollection', 'scripts.snapshot', 'display.message', 'display.refresh',
      'regex.format', 'imports.raw', 'models.list', 'chat.turn', 'draft.set', 'ui.popup', 'ui.notice', 'ui.clear', 'file.read', 'file.write', 'file.delete'].includes(method)});
  window.addEventListener('pagehide', close, {once: true}); window.addEventListener('unload', close, {once: true});
  timer = setTimeout(refresh, 1500);
}

export function buildHelperBridge(seed, version = '1.0.0') {
  const json = JSON.stringify(seed).replace(/</g, '\\u003c').split(String.fromCharCode(0x2028)).join('\\u2028')
    .split(String.fromCharCode(0x2029)).join('\\u2029');
  const factories = `{events:${createEventScope.toString()},transfer:${createTransferClient.toString()},shared:${createSharedStateClient.toString()},
state:${createStateApi.toString()},local:${createLocalApi.toString()},scripts:${createScriptApi.toString()},generation:${createGenerationApi.toString()},slash:${createSlashApi.toString()},
resources:${createResourceApi.toString()},document:${createDocumentRuntime.toString()}}`;
  const source = `;(${installRuntime.toString()})(${json},${factories},${JSON.stringify(version)});`;
  if (new TextEncoder().encode(source).length > 2 * 1024 * 1024) throw Object.assign(new Error('limit'), {code: 'limit'});
  return source;
}
