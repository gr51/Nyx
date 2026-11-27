// 生成酒馆助手兼容入口，维护同步消息变量镜像并向 Nyx 宿主异步写穿。
import 'dart:convert';

/// 消息采用 TH include_swipes 形态，message 变量只存于 swipes_data。
/// 其他变量键为 global/character/preset/chat、script:<id>、extension:<id>。
/// 宿主须验证 expectedRevision、按 opId 幂等提交并返回递增 revision。
final class JsrCompatBridgeScript {
  const JsrCompatBridgeScript({this.version = '4.12.2'});

  final String version;
  static const protocolVersion = 1;

  String generate({Map<String, Object?> initialState = const {}}) {
    if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
      throw ArgumentError.value(version, 'version');
    }
    final config =
        jsonEncode({
              'abi': protocolVersion,
              'version': '$version+nyx.compat.1',
              'state': initialState,
            })
            .replaceAll('<', r'\u003c')
            .replaceAll('\u2028', r'\u2028')
            .replaceAll('\u2029', r'\u2029');
    return '(function(config){"use strict";\n$_runtime\n})($config);';
  }

  static const _runtime = r'''
const bridge = window.__nyxCompatBridge;
if (!bridge || typeof bridge.request !== 'function') throw Error('Nyx transport unavailable');
if (bridge.abi === config.abi) {
  Object.assign(window, bridge.api);
  window.TavernHelper = Object.assign(window.TavernHelper ?? {}, bridge.api);
  return;
}
const clone = value => JSON.parse(JSON.stringify(value));
const fail = code => { const error = Error(code); error.code = code; throw error; };
const own = (value, key) => Object.prototype.hasOwnProperty.call(value, key);
function safe(value) {
  if (!value || typeof value !== 'object') return;
  for (const key of Object.keys(value)) {
    if (['__proto__','prototype','constructor'].includes(key)) fail('invalid');
    safe(value[key]);
  }
}
function record(value) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) fail('invalid');
  const copy = clone(value); safe(copy); return copy;
}
const integer = value => { if (!Number.isSafeInteger(value)) fail('invalid'); return value; };
function message(value) {
  const input = record(value);
  if (!['system','assistant','user'].includes(input.role)) fail('invalid');
  const swipes = input.swipes ?? [input.message ?? ''];
  if (!Array.isArray(swipes) || !swipes.length || swipes.length > 128 ||
      swipes.some(text => typeof text !== 'string')) fail('invalid');
  const selected = integer(input.swipe_id ?? 0);
  if (selected < 0 || selected >= swipes.length ||
      (input.name !== undefined && typeof input.name !== 'string') ||
      (input.is_hidden !== undefined && typeof input.is_hidden !== 'boolean')) fail('invalid');
  return { name: input.name ?? '', role: input.role, is_hidden: input.is_hidden ?? false,
    swipe_id: selected, swipes,
    swipes_data: swipes.map((_, i) => record(input.swipes_data?.[i] ?? (i === selected ? input.data : null) ?? {})),
    swipes_info: swipes.map((_, i) => record(input.swipes_info?.[i] ?? (i === selected ? input.extra : null) ?? {})) };
}
function snapshot(value) {
  const revision = integer(value.revision ?? 0);
  if (revision < 0 || !Array.isArray(value.messages ?? [])) fail('invalid');
  return { revision, messages: (value.messages ?? []).map(message), variables: record(value.variables ?? {}),
    context: record(value.context ?? {}) };
}
let state = snapshot(config.state), committed = clone(state), sequence = 0, mutation = 0;
let tail = Promise.resolve(), fault = null, closed = false, outstanding = 0;
const listeners = new Map(), generations = new Map(), prompts = new Map(), reservations = new Map();
const requireLive = () => { if (closed) fail('unavailable'); if (fault) throw fault; };
const request = (method, params = {}) => { requireLive(); return Promise.resolve(bridge.request(method, clone(params))); };
function write(method, params, apply) {
  requireLive();
  if (outstanding >= 128) fail('limit');
  const next = clone(state); apply(next);
  const encoded = clone(params), after = snapshot(next);
  state = after; mutation++; outstanding++;
  const opId = String(++sequence);
  const pending = tail.then(async () => {
    requireLive();
    const ack = await request(method, { ...encoded, opId, expectedRevision: committed.revision });
    requireLive();
    if (!ack || !Number.isSafeInteger(ack.revision) || ack.revision <= committed.revision) fail('stale');
    committed = { ...after, revision: ack.revision };
    state.revision = ack.revision;
  }).catch(error => {
    fault = error instanceof Error ? error : Error('host_failure');
    state = clone(committed); mutation++;
    throw fault;
  }).finally(() => { outstanding--; });
  // void API 的持久化错误由 flush、后续调用和诊断统一暴露。
  tail = pending.catch(() => {});
  return pending;
}
async function flush() {
  let pending;
  do { pending = tail; await pending; requireLive(); } while (pending !== tail);
  await request('state.flush', { revision: committed.revision });
}
function index(value, length = state.messages.length, boundary = false) {
  let result = integer(value);
  if (result < 0) result += length;
  if (result < 0 || result >= length + (boundary ? 1 : 0)) fail('invalid');
  return result;
}
function range(value) {
  const text = String(value).replace(/\{\{lastMessageId\}\}/gi, String(state.messages.length - 1));
  const parts = text.match(/^\s*(-?\d+)(?:\s*-\s*(-?\d+))?\s*$/);
  if (!parts) fail('invalid');
  const normalize = n => { const number = integer(Number(n)); return number < 0 ? state.messages.length + number : number; };
  return [normalize(parts[1]), normalize(parts[2] ?? parts[1])];
}
function getChatMessages(value, options = {}) {
  requireLive();
  const [begin, end] = range(value);
  if (!['all','system','assistant','user'].includes(options.role ?? 'all') ||
      !['all','hidden','unhidden'].includes(options.hide_state ?? 'all')) fail('invalid');
  return state.messages.flatMap((entry, id) => {
    if (id < begin || id > end || (options.role && options.role !== 'all' && options.role !== entry.role) ||
        (options.hide_state === 'hidden' && !entry.is_hidden) ||
        (options.hide_state === 'unhidden' && entry.is_hidden)) return [];
    const common = { message_id: id, name: entry.name, role: entry.role, is_hidden: entry.is_hidden };
    return [options.include_swipes ? clone({ ...common, swipe_id: entry.swipe_id, swipes: entry.swipes,
      swipes_data: entry.swipes_data, swipes_info: entry.swipes_info }) :
      clone({ ...common, message: entry.swipes[entry.swipe_id], data: entry.swipes_data[entry.swipe_id],
        extra: entry.swipes_info[entry.swipe_id] })];
  });
}
function refreshOption(options) {
  if (!['none','affected','all'].includes(options.refresh ?? 'affected')) fail('invalid');
  return { ...options, refresh: options.refresh ?? 'affected' };
}
function setChatMessages(changes, options = {}) {
  if (!Array.isArray(changes)) fail('invalid');
  const patches = changes.map(value => ({ ...record(value), message_id: index(value.message_id) }));
  return write('chat.set', { messages: patches, options: refreshOption(options) }, next => {
    patches.forEach(patch => {
      const old = next.messages[patch.message_id], combined = { ...old, ...patch };
      if (patch.swipes) {
        combined.swipes_data = patch.swipes.map((_, i) => patch.swipes_data?.[i] ?? old.swipes_data[i] ?? {});
        combined.swipes_info = patch.swipes.map((_, i) => patch.swipes_info?.[i] ?? old.swipes_info[i] ?? {});
        if (!own(patch, 'swipe_id')) combined.swipe_id = Math.min(old.swipe_id, patch.swipes.length - 1);
      }
      const updated = message(combined), selected = updated.swipe_id;
      if (own(patch, 'message')) {
        if (typeof patch.message !== 'string') fail('invalid');
        updated.swipes[selected] = patch.message;
      }
      if (own(patch, 'data')) updated.swipes_data[selected] = record(patch.data);
      if (own(patch, 'extra')) updated.swipes_info[selected] = record(patch.extra);
      next.messages[patch.message_id] = updated;
    });
  });
}
function createChatMessages(values, options = {}) {
  if (!Array.isArray(values)) fail('invalid');
  const items = values.map(value => {
    if (typeof value.message !== 'string') fail('invalid');
    return message({ ...value, name: value.name ??
      (value.role === 'user' ? state.context.userName : state.context.characterName) ?? '' });
  });
  const before = options.insert_before ?? options.insert_at ?? 'end';
  const at = before === 'end' ? state.messages.length : index(before, state.messages.length, true);
  return write('chat.create', { messages: items, options: refreshOption({ ...options, insert_before: at }) },
    next => { next.messages.splice(at, 0, ...items); });
}
function deleteChatMessages(ids, options = {}) {
  if (!Array.isArray(ids)) fail('invalid');
  const normalized = [...new Set(ids.map(value => index(value)))].sort((a,b) => b-a);
  return write('chat.delete', { message_ids: normalized, options: refreshOption(options) },
    next => { normalized.forEach(id => next.messages.splice(id, 1)); });
}
function rotateChatMessages(begin, middle, end, options = {}) {
  const n = state.messages.length;
  begin = index(begin,n,true); middle = index(middle,n,true); end = index(end,n,true);
  if (begin > middle || middle > end) fail('invalid');
  return write('chat.rotate', { begin, middle, end, options: refreshOption(options) }, next => {
    next.messages.splice(begin, end-begin, ...next.messages.slice(middle,end), ...next.messages.slice(begin,middle));
  });
}
function target(option = { type: 'chat' }, reading = false) {
  option = record(option);
  const type = option.type;
  if (!['global','character','preset','chat','message','script','extension'].includes(type)) fail('invalid');
  if (type === 'message') {
    const latest = option.message_id === undefined || option.message_id === 'latest';
    // TH 的 latest 读取跳过隐藏消息；显式 -1 与写入则定位末楼。
    let last = -1;
    if (reading && latest) {
      for (let n = state.messages.length-1; n >= 0; n--) {
        if (!state.messages[n].is_hidden) { last = n; break; }
      }
    }
    if (reading && latest && last < 0) { index(-1); return { type, message_id: null }; }
    const id = index(latest ? (reading ? last : -1) : option.message_id);
    const swipe = index(option.swipe_id ?? state.messages[id].swipe_id, state.messages[id].swipes.length);
    return { type, message_id: id, swipe_id: swipe };
  }
  if (type === 'script' || type === 'extension') {
    const key = type + '_id', id = option[key] ?? state.context[key];
    if (typeof id !== 'string' || !id || id.length > 256) fail('invalid');
    return { type, [key]: id };
  }
  return { type };
}
function variableKey(t) { return t.type === 'script' || t.type === 'extension' ? t.type + ':' + t[t.type + '_id'] : t.type; }
function readVariables(t) { return t.type === 'message' ? (t.message_id === null ? {} : state.messages[t.message_id].swipes_data[t.swipe_id]) : state.variables[variableKey(t)] ?? {}; }
function getVariables(option) { requireLive(); return clone(readVariables(target(option, true))); }
function replaceAt(variables, t) {
  const value = record(variables);
  write('vars.set', { target: t, variables: value }, next => {
    if (t.type === 'message') next.messages[t.message_id].swipes_data[t.swipe_id] = value;
    else next.variables[variableKey(t)] = value;
  });
}
function replaceVariables(variables, option) { replaceAt(variables, target(option)); }
function updateVariablesWith(updater, option) {
  requireLive();
  if (typeof updater !== 'function') fail('invalid');
  const t = target(option), before = mutation, updated = updater(getVariables(option));
  const publish = value => {
    requireLive(); if (before !== mutation) fail('stale');
    replaceAt(value, t); return clone(value);
  };
  return updated && typeof updated.then === 'function' ? Promise.resolve(updated).then(publish) : publish(updated);
}
function merge(lhs, rhs) {
  Object.keys(rhs).forEach(key => {
    const value = rhs[key];
    lhs[key] = value && typeof value === 'object' && !Array.isArray(value) ?
      merge(lhs[key] && typeof lhs[key] === 'object' && !Array.isArray(lhs[key]) ? lhs[key] : {}, value) : clone(value);
  });
  return lhs;
}
function insertOrAssignVariables(variables, option) {
  const value = record(variables);
  return updateVariablesWith(old => merge(old, value), option);
}
function deleteVariable(path, option) {
  if (typeof path !== 'string' || !path) fail('invalid');
  const parts = path.replace(/\[(?:(\d+)|["']([^"']+)["'])\]/g, (_, n, key) => '.' + (n ?? key)).split('.');
  if (parts.some(key => !key || ['__proto__','prototype','constructor'].includes(key))) fail('invalid');
  let occurred = false;
  const variables = updateVariablesWith(value => {
    let parent = value;
    for (const part of parts.slice(0,-1)) {
      if (!parent || typeof parent !== 'object' || !own(parent,part)) return value;
      parent = parent[part];
    }
    const key = parts[parts.length-1];
    if (parent && typeof parent === 'object' && own(parent,key)) { delete parent[key]; occurred = true; }
    return value;
  }, option);
  return { variables, delete_occurred: occurred };
}
function eventOn(type, listener, once = false) {
  requireLive();
  if (typeof type !== 'string' || !type || typeof listener !== 'function') fail('invalid');
  const entries = listeners.get(type) ?? [];
  if (!entries.some(entry => entry.listener === listener)) entries.push({ listener, once });
  listeners.set(type, entries);
  return { stop: () => eventRemoveListener(type, listener) };
}
function eventOnce(type, listener) { return eventOn(type, listener, true); }
function eventRemoveListener(type, listener) {
  const entries = (listeners.get(type) ?? []).filter(entry => entry.listener !== listener);
  if (entries.length) listeners.set(type, entries); else listeners.delete(type);
}
async function dispatch(type, args, wait) {
  if (type === 'chat_id_changed') { prompts.clear(); reservations.clear(); }
  for (const entry of [...(listeners.get(type) ?? [])]) {
    if (!(listeners.get(type) ?? []).includes(entry)) continue;
    if (entry.once) eventRemoveListener(type, entry.listener);
    try {
      const result = entry.listener(...args);
      if (wait) await result; else Promise.resolve(result).catch(() => {});
    } catch (_) { /* 异常不终止其他监听器。 */ }
  }
}
async function eventEmit(type, ...args) {
  requireLive();
  await dispatch(type, args, true);
  await request('events.emit', { event: type, args, awaitListeners: true });
}
// 上游名称中的 AndWait 实际同步启动监听器；异步等待由 eventEmit 提供。
function eventEmitAndWait(type, ...args) {
  requireLive();
  void dispatch(type, args, false);
  request('events.emit', { event: type, args, awaitListeners: false }).catch(() => {});
}
const tavernNames = `APP_READY EXTRAS_CONNECTED MESSAGE_SWIPED MESSAGE_SENT MESSAGE_RECEIVED MESSAGE_EDITED
MESSAGE_DELETED MESSAGE_UPDATED MESSAGE_FILE_EMBEDDED MESSAGE_REASONING_EDITED MESSAGE_REASONING_DELETED
MESSAGE_SWIPE_DELETED MORE_MESSAGES_LOADED IMPERSONATE_READY CHAT_CHANGED GENERATION_AFTER_COMMANDS
GENERATION_STARTED GENERATION_STOPPED GENERATION_ENDED SD_PROMPT_PROCESSING EXTENSIONS_FIRST_LOAD
EXTENSION_SETTINGS_LOADED SETTINGS_LOADED SETTINGS_UPDATED MOVABLE_PANELS_RESET SETTINGS_LOADED_BEFORE
SETTINGS_LOADED_AFTER CHATCOMPLETION_SOURCE_CHANGED CHATCOMPLETION_MODEL_CHANGED OAI_PRESET_CHANGED_BEFORE
OAI_PRESET_CHANGED_AFTER OAI_PRESET_EXPORT_READY OAI_PRESET_IMPORT_READY WORLDINFO_SETTINGS_UPDATED WORLDINFO_UPDATED
CHARACTER_EDITOR_OPENED CHARACTER_EDITED CHARACTER_PAGE_LOADED USER_MESSAGE_RENDERED CHARACTER_MESSAGE_RENDERED
FORCE_SET_BACKGROUND CHAT_DELETED CHAT_CREATED GENERATE_BEFORE_COMBINE_PROMPTS GENERATE_AFTER_COMBINE_PROMPTS
GENERATE_AFTER_DATA WORLD_INFO_ACTIVATED TEXT_COMPLETION_SETTINGS_READY CHAT_COMPLETION_SETTINGS_READY
CHAT_COMPLETION_PROMPT_READY CHARACTER_FIRST_MESSAGE_SELECTED CHARACTER_DELETED CHARACTER_DUPLICATED
CHARACTER_RENAMED CHARACTER_RENAMED_IN_PAST_CHAT SMOOTH_STREAM_TOKEN_RECEIVED STREAM_TOKEN_RECEIVED
STREAM_REASONING_DONE FILE_ATTACHMENT_DELETED WORLDINFO_FORCE_ACTIVATE OPEN_CHARACTER_LIBRARY ONLINE_STATUS_CHANGED
IMAGE_SWIPED CONNECTION_PROFILE_LOADED CONNECTION_PROFILE_CREATED CONNECTION_PROFILE_DELETED CONNECTION_PROFILE_UPDATED
TOOL_CALLS_PERFORMED TOOL_CALLS_RENDERED CHARACTER_MANAGEMENT_DROPDOWN SECRET_WRITTEN SECRET_DELETED SECRET_ROTATED
SECRET_EDITED PRESET_CHANGED PRESET_DELETED PRESET_RENAMED PRESET_RENAMED_BEFORE MAIN_API_CHANGED
WORLDINFO_ENTRIES_LOADED WORLDINFO_SCAN_DONE MEDIA_ATTACHMENT_DELETED`.split(/\s+/);
const tavern_events = Object.freeze(Object.assign(Object.fromEntries(tavernNames.map(name => [name,name.toLowerCase()])), {
  CHAT_CHANGED: 'chat_id_changed', GENERATION_AFTER_COMMANDS: 'GENERATION_AFTER_COMMANDS',
  CHARACTER_DELETED: 'characterDeleted', CHARACTER_MANAGEMENT_DROPDOWN: 'charManagementDropdown',
  SMOOTH_STREAM_TOKEN_RECEIVED: 'stream_token_received',
}));
const iframe_events = Object.freeze({
  MESSAGE_IFRAME_RENDER_STARTED: 'message_iframe_render_started', MESSAGE_IFRAME_RENDER_ENDED: 'message_iframe_render_ended',
  GENERATION_REQUESTED: 'js_generation_requested', GENERATION_STARTED: 'js_generation_started',
  STREAM_TOKEN_RECEIVED_FULLY: 'js_stream_token_received_fully',
  STREAM_TOKEN_RECEIVED_INCREMENTALLY: 'js_stream_token_received_incrementally', GENERATION_ENDED: 'js_generation_ended',
});
function injectPrompts(values, options = {}) {
  requireLive();
  if (!Array.isArray(values)) fail('invalid');
  const entries = values.map(value => {
    const { filter, ...serializable } = value;
    const entry = record(serializable);
    if (typeof entry.id !== 'string' || !entry.id || typeof entry.content !== 'string' ||
        !['in_chat','none'].includes(entry.position) || !['system','user','assistant'].includes(entry.role) ||
        !Number.isSafeInteger(entry.depth) || entry.depth < 0 || (filter !== undefined && typeof filter !== 'function')) fail('invalid');
    return { ...entry, filter, once: options.once === true };
  });
  entries.forEach(entry => prompts.set(entry.id, entry));
  return { uninject: () => uninjectPrompts(entries.map(entry => entry.id)) };
}
function uninjectPrompts(ids) {
  requireLive();
  if (!Array.isArray(ids) || ids.some(id => typeof id !== 'string')) fail('invalid');
  ids.forEach(id => { prompts.delete(id); reservations.delete(id); });
}
async function generateUsing(method, input = {}) {
  requireLive();
  const config = record(input), id = config.generation_id ?? ('nyx-' + (++sequence));
  if (typeof id !== 'string' || !id || generations.has(id)) fail('invalid');
  config.generation_id = id;
  let rejectCancellation;
  const cancellation = new Promise((_, reject) => { rejectCancellation = reject; });
  const token = { cancelled: false, cancel: () => rejectCancellation(Error('cancelled')) };
  generations.set(id, token);
  const run = async () => {
    // 与 TH 一样，生成请求事件可直接修改本次配置。
    await dispatch(iframe_events.GENERATION_REQUESTED, [id, method === 'generate.raw' ? 'generateRaw' : 'generate', config], true);
    config.generation_id = id;
    const injected = [], consumed = [];
    for (const entry of [...prompts.values()]) {
      if (token.cancelled) fail('cancelled');
      if (prompts.get(entry.id) !== entry || reservations.has(entry.id)) continue;
      // 在异步 filter 前预留 once，防止两个并发生成消费同一条提示词。
      if (entry.once) reservations.set(entry.id, token);
      if (!entry.filter || await entry.filter()) {
        if (token.cancelled) fail('cancelled');
        if (prompts.get(entry.id) !== entry) continue;
        const { filter, once, ...prompt } = entry;
        injected.push(prompt);
        if (once) consumed.push(entry);
      } else if (reservations.get(entry.id) === token) reservations.delete(entry.id);
    }
    if (token.cancelled) fail('cancelled');
    await flush();
    if (token.cancelled) fail('cancelled');
    await dispatch(iframe_events.GENERATION_STARTED, [id], true);
    if (token.cancelled) fail('cancelled');
    consumed.forEach(entry => { if (prompts.get(entry.id) === entry) prompts.delete(entry.id); });
    const result = await request(method, { config, injectedPrompts: injected });
    if (token.cancelled) fail('cancelled');
    const text = typeof result === 'string' ? result : result?.content ?? '';
    await dispatch(iframe_events.GENERATION_ENDED, [text,id], true);
    return result;
  };
  try {
    return await Promise.race([run(), cancellation]);
  } finally {
    generations.delete(id);
    reservations.forEach((owner, key) => { if (owner === token) reservations.delete(key); });
  }
}
function stopGenerationById(id) {
  requireLive();
  const token = generations.get(id);
  if (!token || token.cancelled) return false;
  token.cancelled = true; token.cancel();
  request('generate.cancel', { generation_id: id }).catch(() => {});
  return true;
}
function substitudeMacros(text) {
  requireLive();
  if (typeof text !== 'string') fail('invalid');
  const vars = Object.assign({}, state.variables.global, state.variables.character, state.variables.chat);
  const known = { user: state.context.userName ?? '', char: state.context.characterName ?? '',
    lastMessageId: String(state.messages.length-1), ...(state.context.macros ?? {}) };
  return text.replace(/\{\{(getvar|getglobalvar)::([^{}]+)\}\}|\{\{([^{}]+)\}\}/gi, (whole, kind, path, name) => {
    if (kind) {
      let value = kind.toLowerCase() === 'getglobalvar' ? state.variables.global : vars;
      for (const key of path.trim().split('.')) value = value && own(value,key) ? value[key] : undefined;
      return value === undefined ? '' : typeof value === 'object' ? JSON.stringify(value) : String(value);
    }
    const key = Object.keys(known).find(key => key.toLowerCase() === name.trim().toLowerCase());
    return key === undefined ? whole : String(known[key]);
  });
}
const api = {
  getTavernHelperVersion: () => config.version,
  getChatMessages, setChatMessages, createChatMessages, deleteChatMessages, rotateChatMessages,
  getVariables, replaceVariables, insertOrAssignVariables, updateVariablesWith, deleteVariable,
  eventOn, eventOnce, eventEmit, eventEmitAndWait, eventRemoveListener, tavern_events, iframe_events,
  generate: input => generateUsing('generate.start',input), generateRaw: input => generateUsing('generate.raw',input),
  stopGenerationById, injectPrompts, uninjectPrompts, substitudeMacros,
  triggerSlash: async command => { await flush(); return request('slash.trigger',{ command }); },
  getLorebookEntries: (name, options = {}) => request('worldbook.entries',{ name, options }),
  getLorebookSettings: () => request('worldbook.settings'),
  getCharLorebooks: (options = {}) => request('worldbook.character',{ options }),
  getLastMessageId: () => state.messages.length-1,
  getCurrentMessageId: () => state.context.message_id ?? fail('unavailable'),
  getScriptId: () => state.context.script_id ?? fail('unavailable'),
};
Object.assign(window, api);
window.TavernHelper = Object.assign(window.TavernHelper ?? {}, api);
const attachedFrames = new WeakSet();
function attachFrame(frame) {
  if (attachedFrames.has(frame.document)) return;
  attachedFrames.add(frame.document);
  const owned = new Map();
  const frameName = () => frame.frameElement?.id || frame.name || '';
  const scriptId = () => {
    const parts = frameName().split('--');
    return parts[0] === 'TH-script' && parts.length >= 3 ? parts[parts.length-1] : api.getScriptId();
  };
  const option = value => value?.type === 'script' && !value.script_id ? { ...value, script_id: scriptId() } : value;
  const stop = (type, listener) => {
    const entries = owned.get(type), wrapped = entries?.get(listener);
    if (wrapped) { eventRemoveListener(type,wrapped); entries.delete(listener); }
  };
  const listen = (type, listener, once) => {
    if (typeof listener !== 'function') fail('invalid');
    let entries = owned.get(type);
    if (!entries) { entries = new Map(); owned.set(type,entries); }
    if (!entries.has(listener)) {
      const wrapped = (...args) => { if (once) stop(type,listener); return listener(...args); };
      entries.set(listener,wrapped); eventOn(type,wrapped,once);
    }
    return { stop: () => stop(type,listener) };
  };
  const scoped = { ...api,
    eventOn: (type,listener) => listen(type,listener,false),
    eventOnce: (type,listener) => listen(type,listener,true),
    eventRemoveListener: stop,
    getScriptId: scriptId,
    getCurrentMessageId: () => {
      const parts = frameName().split('--'), id = Number(parts[1]);
      return parts[0] === 'TH-message' && parts[1] && Number.isSafeInteger(id) && id >= 0 ? id : api.getCurrentMessageId();
    },
    getVariables: value => getVariables(option(value)),
    replaceVariables: (value,where) => replaceVariables(value,option(where)),
    insertOrAssignVariables: (value,where) => insertOrAssignVariables(value,option(where)),
    updateVariablesWith: (updater,where) => updateVariablesWith(updater,option(where)),
    deleteVariable: (path,where) => deleteVariable(path,option(where)),
  };
  Object.assign(frame,scoped); frame.TavernHelper = Object.assign(frame.TavernHelper ?? {},scoped);
  frame.__nyxCompatBridge = bridge;
  frame.addEventListener('pagehide', () => {
    owned.forEach((entries,type) => entries.forEach((_,listener) => stop(type,listener)));
    owned.clear();
  }, { once:true });
}
Object.assign(bridge, {
  abi: config.abi, compatibility: 'nyx', api, flush, attachFrame,
  getSnapshot: () => clone(state),
  // 写入尚未确认时不可用外部快照覆盖乐观操作；宿主应稍后重试。
  reset: value => {
    if (closed || outstanding) fail('busy');
    const next = snapshot(value);
    if (next.revision < committed.revision) fail('stale');
    state = next; committed = clone(next); fault = null; mutation++;
  },
  dispatch: (type,args,wait = true) => dispatch(type,args,wait),
  close: () => {
    closed = true; listeners.clear(); prompts.clear(); reservations.clear();
    generations.forEach(token => { token.cancelled = true; token.cancel(); });
    bridge.closeTransport?.();
  },
});
window.addEventListener('pagehide', () => bridge.close(), { once: true });
''';
}
