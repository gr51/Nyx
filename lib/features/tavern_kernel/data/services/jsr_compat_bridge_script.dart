// 生成酒馆助手兼容入口，维护同步消息变量镜像并向 Nyx 宿主异步写穿。
import 'dart:convert';

/// 消息采用 TH include_swipes 形态，message 变量只存于 swipes_data。
/// 其他变量键为 global/character/preset/chat、`script:<id>`、`extension:<id>`。
/// 宿主须验证 expectedRevision、按 opId 幂等提交并返回递增 revision。
final class JsrCompatBridgeScript {
  const JsrCompatBridgeScript({this.version = '4.12.2'});

  final String version;
  static const protocolVersion = 1;

  /// Current card wiring only; these are availability hints, never authorization.
  /// chat.set still validates fields and source-candidate ownership in the host.
  /// Message-variable writes are limited to the source message's active swipe.
  static const cardHostCapabilities = <String, Object>{
    'state.flush': true,
    'chat.set': 'partial',
    'chat.create': false,
    'chat.delete': false,
    'chat.rotate': false,
    'vars.set': 'partial',
    'vars.read.global': false,
    'vars.read.character': true,
    'vars.read.preset': false,
    'vars.read.chat': true,
    'vars.read.message': true,
    'vars.read.script': false,
    'vars.read.extension': false,
    'vars.write.global': false,
    'vars.write.character': false,
    'vars.write.preset': false,
    'vars.write.chat': true,
    'vars.write.message': 'partial',
    'vars.write.script': false,
    'vars.write.extension': false,
    'events.emit': false,
    'generate.start': false,
    'generate.raw': false,
    'generate.cancel': false,
    'prompt.inject': false,
    'slash.trigger': false,
    'worldbook.entries': 'partial',
    'worldbook.settings': 'partial',
    'worldbook.character': 'partial',
    'worldbook.get': 'partial',
    'worldbook.names': 'partial',
    'worldbook.characterNames': 'partial',
    'worldbook.chatName': 'partial',
  };

  /// Omitted capabilities remain unknown for existing generic transports.
  /// A caller must explicitly declare its actual dispatch wiring to claim support.
  /// Values are true (available), false (unavailable), or 'partial' (a subset).
  String generate({
    Map<String, Object?> initialState = const {},
    Map<String, Object> hostCapabilities = const {},
  }) {
    if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
      throw ArgumentError.value(version, 'version');
    }
    final config =
        jsonEncode({
              'abi': protocolVersion,
              'version': '$version+nyx.compat.1',
              'state': initialState,
              'hostCapabilities': hostCapabilities,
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
const sameJson = (a, b) => a === b || (a !== null && b !== null &&
  typeof a === 'object' && typeof b === 'object' && Array.isArray(a) === Array.isArray(b) &&
  Object.keys(a).length === Object.keys(b).length && Object.keys(a).every(key => own(b,key) && sameJson(a[key],b[key])));
function hostError(value) {
  if (value instanceof Error) return value;
  const error = Error(typeof value?.message === 'string' ? value.message : 'host_failure');
  error.code = typeof value?.code === 'string' ? value.code : 'host_failure';
  return error;
}
const capabilityNames = [
  'state.flush','chat.set','chat.create','chat.delete','chat.rotate','vars.set','events.emit',
  'generate.start','generate.raw','generate.cancel','prompt.inject','slash.trigger',
  'worldbook.entries','worldbook.settings','worldbook.character',
  'worldbook.get','worldbook.names','worldbook.characterNames','worldbook.chatName',
  ...['global','character','preset','chat','message','script','extension'].flatMap(scope =>
    ['vars.read.' + scope,'vars.write.' + scope]),
];
const declaredCapabilities = Object.freeze({ ...(config.hostCapabilities ?? {}) });
if (Object.keys(declaredCapabilities).some(key =>
    !capabilityNames.includes(key) || ![true,false,'partial'].includes(declaredCapabilities[key]))) fail('invalid');
const capabilities = Object.freeze(Object.fromEntries(capabilityNames.map(key =>
  [key, !own(declaredCapabilities,key) ? 'unknown' : declaredCapabilities[key] === 'partial' ? 'partial' :
    declaredCapabilities[key] ? 'supported' : 'unsupported'])));
const partialNotes = {
  'chat.set': 'Host-validated field subset; data/extra only for the source active candidate; role changes are unavailable.',
  'vars.set': 'Only chat and source active-message variables may be written.',
  'vars.write.message': 'Only the source message and its active swipe may be written.',
  'worldbook.entries': 'Selected session books only; mapped field subset and equality filters; outlet entries unavailable.',
  'worldbook.settings': 'Session settings subset; no global selections or token-budget equivalence.',
  'worldbook.character': 'Current character and selected session books only.',
  'worldbook.get': 'Read-only paged partial DTO for a uniquely named selected session book; complete results limited to 1000 entries/8 MiB/256 pages; no global access or writes.',
  'worldbook.names': 'Prepared names of selected current-session books only, not a global catalog; no writes.',
  'worldbook.characterNames': 'Prepared current-character primary/additional selections only; no global access or writes.',
  'worldbook.chatName': 'Prepared current-chat selection only when explicitly available; no global access or writes.',
};
const capabilityDetails = Object.freeze(Object.fromEntries(Object.keys(partialNotes)
  .filter(key => capabilities[key] === 'partial').map(key => [key,partialNotes[key]])));
function requireCapability(name) {
  requireLive();
  if (capabilities[name] === 'unsupported') fail('unsupported');
}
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
  const context = record(value.context ?? {});
  // A native frame has its canonical index before the first author script runs.
  // Seed it before revision comparison, not through a same-revision reset.
  if (own(window, '__nyxCardMessageIndex')) {
    const floor = window.__nyxCardMessageIndex;
    if (Number.isSafeInteger(floor) && floor >= 0) context.message_id = floor;
    else delete context.message_id;
  }
  return { revision, messages: (value.messages ?? []).map(message), variables: record(value.variables ?? {}), context };
}
let state = snapshot(config.state), committed = clone(state), sequence = 0, mutation = 0;
let tail = Promise.resolve(), fault = null, closed = false, outstanding = 0, pendingSnapshot = null;
const listeners = new Map(), generations = new Map(), prompts = new Map(), reservations = new Map();
const requests = new Set();
const requireLive = () => { if (closed) fail('unavailable'); if (fault) throw fault; };
// signal 属于可选 transport 参数，不序列化到 RPC；真正取消和租约验证仍由宿主负责。
async function request(method, params = {}, {signal} = {}) {
  requireCapability(method);
  if (signal?.aborted) fail('cancelled');
  const controller = typeof AbortController === 'function' ? new AbortController() : null;
  const abort = () => controller?.abort();
  if (controller) requests.add(controller);
  signal?.addEventListener('abort', abort, {once: true});
  try {
    const result = await bridge.request(method, clone(params), {signal: controller?.signal ?? signal});
    requireLive();
    if (signal?.aborted) fail('cancelled');
    return result;
  } catch (error) {
    requireLive();
    if (signal?.aborted) fail('cancelled');
    throw hostError(error);
  } finally {
    signal?.removeEventListener('abort', abort);
    if (controller) requests.delete(controller);
  }
}
function write(method, params, apply) {
  requireCapability(method);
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
    fault = fault ?? hostError(error);
    state = clone(committed); mutation++;
    throw fault;
  }).finally(() => { outstanding--; applyPendingSnapshot(); });
  // void API 的持久化错误由 flush、后续调用和诊断统一暴露。
  tail = pending.catch(() => {});
  return pending;
}
async function flush({signal} = {}) {
  for (;;) {
    requireLive();
    if (signal?.aborted) fail('cancelled');
    const pending = tail;
    await pending; requireLive();
    if (pending !== tail) continue;
    await request('state.flush', { revision: committed.revision }, {signal});
    if (pending === tail) return;
  }
}
function index(value, length = state.messages.length, boundary = false) {
  let result = integer(value);
  if (result < 0) result += length;
  if (result < 0 || result >= length + (boundary ? 1 : 0)) fail('invalid');
  return result;
}
function range(value) {
  if (typeof value !== 'string' && typeof value !== 'number') fail('invalid');
  const text = String(value).replace(/\{\{lastMessageId\}\}/gi, String(state.messages.length - 1));
  const parts = text.match(/^\s*(-?\d+)(?:\s*-\s*(-?\d+))?\s*$/);
  if (!parts) fail('invalid');
  const normalize = n => { const number = integer(Number(n)); return number < 0 ? state.messages.length + number : number; };
  return [normalize(parts[1]), normalize(parts[2] ?? parts[1])];
}
function getChatMessages(value, options = {}) {
  requireLive();
  options = record(options);
  const [begin, end] = range(value);
  if (!['all','system','assistant','user'].includes(options.role ?? 'all') ||
      !['all','hidden','unhidden'].includes(options.hide_state ?? 'all') ||
      (options.include_swipes !== undefined && typeof options.include_swipes !== 'boolean')) fail('invalid');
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
function getVariables(option) {
  requireLive();
  const t = target(option, true);
  requireCapability('vars.read.' + t.type);
  return clone(readVariables(t));
}
function replaceAt(variables, t) {
  requireCapability('vars.write.' + t.type);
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
  const t = target(option);
  requireCapability('vars.read.' + t.type);
  requireCapability('vars.write.' + t.type);
  requireCapability('vars.set');
  // latest 的读取可跳过隐藏楼层，但读改写必须固定为同一个写入目标。
  const before = mutation, updated = updater(clone(readVariables(t)));
  const publish = value => {
    requireLive(); if (before !== mutation) fail('stale');
    replaceAt(value, t); return clone(value);
  };
  return updated && typeof updated.then === 'function' ? Promise.resolve(updated).then(publish) : publish(updated);
}
function merge(lhs, rhs, defaults = false) {
  Object.keys(rhs).forEach(key => {
    const value = rhs[key];
    if (value && typeof value === 'object') {
      const compatible = lhs[key] && typeof lhs[key] === 'object' && Array.isArray(lhs[key]) === Array.isArray(value);
      if (compatible || !defaults || !own(lhs,key))
        lhs[key] = merge(compatible ? lhs[key] : Array.isArray(value) ? [] : {}, value, defaults);
    } else if (!defaults || !own(lhs,key)) lhs[key] = clone(value);
  });
  return lhs;
}
function insertOrAssignVariables(variables, option) {
  const value = record(variables);
  return updateVariablesWith(old => merge(old, value), option);
}
function insertVariables(variables, option) {
  const value = record(variables);
  return updateVariablesWith(old => merge(old, value, true), option);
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
function reorderListener(type, listener, first) {
  const result = eventOn(type,listener), entries = listeners.get(type);
  const at = entries.findIndex(entry => entry.listener === listener);
  const [entry] = entries.splice(at,1);
  if (first) entries.unshift(entry); else entries.push(entry);
  return result;
}
function eventMakeFirst(type, listener) { return reorderListener(type,listener,true); }
function eventMakeLast(type, listener) { return reorderListener(type,listener,false); }
function eventRemoveListener(type, listener) {
  const entries = (listeners.get(type) ?? []).filter(entry => entry.listener !== listener);
  if (entries.length) listeners.set(type, entries); else listeners.delete(type);
}
function eventClearAll() { listeners.clear(); }
function eventClearEvent(type) { listeners.delete(type); }
function eventClearListener(listener) {
  for (const type of listeners.keys()) eventRemoveListener(type,listener);
}
async function dispatch(type, args, wait) {
  if (closed) return;
  if (type === 'chat_id_changed') { prompts.clear(); reservations.clear(); }
  for (const entry of [...(listeners.get(type) ?? [])]) {
    if (closed) return;
    if (!(listeners.get(type) ?? []).includes(entry)) continue;
    if (entry.once) eventRemoveListener(type, entry.listener);
    try {
      const result = entry.listener(...args);
      if (wait) await result; else Promise.resolve(result).catch(() => {});
    } catch (_) { /* 异常不终止其他监听器。 */ }
  }
}
async function eventEmit(type, ...args) {
  requireAuthorEvent(type);
  await dispatch(type, args, true);
  await request('events.emit', { event: type, args, awaitListeners: true });
}
// 上游名称中的 AndWait 实际同步启动监听器；异步等待由 eventEmit 提供。
function eventEmitAndWait(type, ...args) {
  requireAuthorEvent(type);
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
const hostEventNames = new Set([...Object.values(tavern_events), ...Object.values(iframe_events)]);
function requireAuthorEvent(type) {
  requireCapability('events.emit');
  if (typeof type !== 'string' || !type) fail('invalid');
  // Event declarations are listener names, never authority to manufacture host
  // lifecycle. Only lexical dispatch from the real bridge state may deliver them.
  if (hostEventNames.has(type) || type.startsWith('js_generation_')) fail('unsupported');
}
function dispatchAuthorEvent(type, args, wait = true) {
  requireAuthorEvent(type);
  if (!Array.isArray(args) || typeof wait !== 'boolean') fail('invalid');
  return dispatch(type, args, wait);
}
function injectPrompts(values, options = {}) {
  requireCapability('prompt.inject');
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
  requireCapability('prompt.inject');
  if (!Array.isArray(ids) || ids.some(id => typeof id !== 'string')) fail('invalid');
  ids.forEach(id => { prompts.delete(id); reservations.delete(id); });
}
async function generateUsing(method, input = {}) {
  requireCapability(method);
  const config = record(input), id = config.generation_id ?? ('nyx-' + (++sequence));
  if (typeof id !== 'string' || !id || generations.has(id)) fail('invalid');
  config.generation_id = id;
  let rejectCancellation;
  const cancellation = new Promise((_, reject) => { rejectCancellation = reject; });
  const controller = typeof AbortController === 'function' ? new AbortController() : null;
  const token = { cancelled: false, cancel: () => {
    controller?.abort(); rejectCancellation(Object.assign(Error('cancelled'), {code: 'cancelled'}));
  } };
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
    await flush({signal: controller?.signal});
    if (token.cancelled) fail('cancelled');
    consumed.forEach(entry => { if (prompts.get(entry.id) === entry) prompts.delete(entry.id); });
    // STARTED/ENDED 只能由真实宿主生命周期推送，发出请求不等于已开始生成。
    const result = await request(method, { config, injectedPrompts: injected }, {signal: controller?.signal});
    if (token.cancelled) fail('cancelled');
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
  requireCapability('generate.cancel');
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
function validWorldbookName(name) {
  return typeof name === 'string' && name.trim().length > 0 && name.length <= 4096 && !name.includes('\u0000');
}
function selectedWorldbooks(capability) {
  requireCapability(capability);
  const books = state.context.worldbooks;
  if (!books || books.status !== 'ready' || !Array.isArray(books.names) ||
      books.names.some(name => !validWorldbookName(name)) ||
      new Set(books.names).size !== books.names.length) fail('unavailable');
  return books;
}
function requireCurrentWorldbookScope(scope) {
  requireLive();
  if (scope !== 'current') fail('unavailable');
}
function getWorldbookNames() {
  return clone(selectedWorldbooks('worldbook.names').names);
}
function getCharWorldbookNames(scope = 'current') {
  requireCurrentWorldbookScope(scope);
  const books = selectedWorldbooks('worldbook.characterNames'), character = books.character;
  if (!character || typeof character !== 'object' || Array.isArray(character) ||
      !(character.primary === null || validWorldbookName(character.primary)) ||
      !Array.isArray(character.additional) || character.additional.some(name => !validWorldbookName(name))) fail('unavailable');
  const selected = [...(character.primary === null ? [] : [character.primary]), ...character.additional];
  if (new Set(selected).size !== selected.length || selected.some(name => !books.names.includes(name))) fail('unavailable');
  return clone({primary: character.primary, additional: character.additional});
}
function getChatWorldbookName(scope = 'current') {
  requireCurrentWorldbookScope(scope);
  const books = selectedWorldbooks('worldbook.chatName'), chat = books.chat;
  if (!chat || chat.status !== 'ready' || !(chat.name === null ||
      (validWorldbookName(chat.name) && books.names.includes(chat.name)))) fail('unavailable');
  return chat.name;
}
// Bound even a misbehaving transport before retaining a page. Do not execute
// accessors/toJSON or accept cyclic/non-JSON values from a custom generic host.
function worldbookPage(input) {
  const pageBytes = 256 * 1024, encoder = new TextEncoder(), ancestors = new Set();
  let nodes = 0, usedBytes = 0;
  const charge = value => {
    usedBytes += encoder.encode(JSON.stringify(value)).length;
    if (usedBytes > pageBytes) fail('limit');
  };
  function copy(value, depth) {
    if (++nodes > 16384 || depth > 24) fail('limit');
    if (value === null || typeof value === 'boolean') { charge(value); return value; }
    if (typeof value === 'string') {
      if (value.length > pageBytes) fail('limit');
      charge(value); return value;
    }
    if (typeof value === 'number' && Number.isFinite(value)) { charge(value); return value; }
    if (!value || typeof value !== 'object' || ancestors.has(value)) fail('invalid');
    ancestors.add(value);
    const array = Array.isArray(value), result = array ? [] : {};
    const keys = Reflect.ownKeys(value);
    if (array && (value.length > 16384 || keys.length !== value.length + 1 ||
        Array.from({length: value.length}, (_, index) => String(index)).some(key => !own(value,key)))) fail('invalid');
    usedBytes += 2;
    for (const key of keys) {
      if (array && key === 'length') continue;
      const descriptor = Object.getOwnPropertyDescriptor(value,key);
      if (typeof key !== 'string' || ['__proto__','prototype','constructor'].includes(key) ||
          !descriptor.enumerable || !own(descriptor,'value')) fail('invalid');
      if (!array) charge(key);
      result[key] = copy(descriptor.value, depth + 1);
    }
    ancestors.delete(value);
    return result;
  }
  const page = copy(input, 0);
  if (!page || typeof page !== 'object' || Array.isArray(page) || Object.keys(page).length !== 4 ||
      !['entries','nextOffset','total','revision'].every(key => own(page,key))) fail('invalid');
  if (encoder.encode(JSON.stringify(page)).length > pageBytes) fail('limit');
  return page;
}
async function getWorldbook(name) {
  requireCapability('worldbook.get');
  if (!validWorldbookName(name)) fail('invalid');
  const before = clone(selectedWorldbooks('worldbook.get'));
  if (!before.names.includes(name)) fail('unavailable');
  const entries = [], uids = new Set(), encoder = new TextEncoder();
  let offset = 0, revision, total, bytes = 2;
  const checkSelection = () => {
    if (!sameJson(before, selectedWorldbooks('worldbook.get'))) fail('stale');
  };
  for (let count = 0; count < 256; count++) {
    checkSelection();
    const page = worldbookPage(await request('worldbook.get', {
      name, offset, ...(revision === undefined ? {} : {revision}),
    }));
    checkSelection();
    if (!Array.isArray(page.entries) || page.entries.length > 64 ||
        !Number.isSafeInteger(page.total) || page.total < 0 ||
        typeof page.revision !== 'string' || !page.revision.length ||
        page.revision.length > 256 || page.revision.includes('\u0000')) fail('invalid');
    if (page.total > 1000) fail('limit');
    if (revision === undefined) { revision = page.revision; total = page.total; }
    else if (revision !== page.revision || total !== page.total) fail('stale');
    const end = offset + page.entries.length;
    if (end > total || (page.nextOffset === null ? end !== total :
        !Number.isSafeInteger(page.nextOffset) || page.nextOffset !== end || end >= total || end === offset)) fail('invalid');
    for (const entry of page.entries) {
      if (!entry || typeof entry !== 'object' || Array.isArray(entry) ||
          !Number.isSafeInteger(entry.uid) || entry.uid < 0 || uids.has(entry.uid)) fail('invalid');
      bytes += encoder.encode(JSON.stringify(entry)).length + (entries.length ? 1 : 0);
      if (bytes > 8 * 1024 * 1024 || entries.length >= 1000) fail('limit');
      uids.add(entry.uid); entries.push(entry);
    }
    if (page.nextOffset === null) return entries;
    offset = page.nextOffset;
  }
  fail('limit');
}
function unsupportedWorldbookOperation() {
  requireLive();
  fail('unsupported');
}
const api = {
  getTavernHelperVersion: () => config.version,
  getNyxCapabilities: () => capabilities,
  getNyxCapabilityDetails: () => capabilityDetails,
  getNyxBridgeState: () => Object.freeze({
    lifecycle: closed ? 'closed' : fault ? 'failed' : 'ready', capabilities, capabilityDetails,
  }),
  getChatMessages, setChatMessages, createChatMessages, deleteChatMessages, rotateChatMessages,
  getVariables, replaceVariables, insertOrAssignVariables, insertVariables, updateVariablesWith, deleteVariable,
  eventOn, eventOnce, eventMakeFirst, eventMakeLast, eventEmit, eventEmitAndWait,
  eventRemoveListener, eventClearEvent, eventClearListener, eventClearAll, tavern_events, iframe_events,
  generate: input => generateUsing('generate.start',input), generateRaw: input => generateUsing('generate.raw',input),
  stopGenerationById, injectPrompts, uninjectPrompts, substitudeMacros,
  triggerSlash: async command => { requireCapability('slash.trigger'); await flush(); return request('slash.trigger',{ command }); },
  getLorebookEntries: (name, options = {}) => request('worldbook.entries',{ name, options }),
  getLorebookSettings: () => request('worldbook.settings'),
  getCharLorebooks: (options = {}) => request('worldbook.character',{ options }),
  getWorldbookNames, getCharWorldbookNames, getChatWorldbookName, getWorldbook,
  getGlobalWorldbookNames: unsupportedWorldbookOperation,
  replaceWorldbook: async () => unsupportedWorldbookOperation(),
  updateWorldbookWith: async () => unsupportedWorldbookOperation(),
  getLastMessageId: () => state.messages.length-1,
  getCurrentMessageId: () => state.context.message_id ?? fail('unavailable'),
  getScriptId: () => state.context.script_id ?? fail('unavailable'),
};
Object.assign(window, api);
window.TavernHelper = Object.assign(window.TavernHelper ?? {}, api);
const attachedFrames = new WeakSet();
function attachFrame(frame) {
  if (frame === window || attachedFrames.has(frame.document)) return;
  attachedFrames.add(frame.document);
  const owned = new Map();
  const cachedId = frame.frameElement?.id || frame.__TH_IFRAME_ID || frame.name || '';
  if (cachedId) {
    frame.__TH_IFRAME_ID = cachedId;
    if (!frame.name) frame.name = cachedId;
  }
  frame.__VUE_PROD_DEVTOOLS__ = true;
  frame.__VUE_OPTIONS_API__ = true;
  frame.__VUE_PROD_HYDRATION_MISMATCH_DETAILS__ = false;
  const mvuDescriptor = Object.getOwnPropertyDescriptor(frame,'Mvu');
  if (!mvuDescriptor || mvuDescriptor.configurable) {
    Object.defineProperty(frame,'Mvu', {
      configurable: true,
      get: () => { try { return window.Mvu; } catch (_) { return undefined; } },
      set: () => {},
    });
  }
  const frameName = () => frame.frameElement?.id || frame.__TH_IFRAME_ID || frame.name || '';
  const scriptId = () => {
    const parts = frameName().split('--');
    return parts[0] === 'TH-script' && parts.length >= 3 ? parts[parts.length-1] : api.getScriptId();
  };
  const option = value => value?.type === 'script' && !value.script_id ? { ...value, script_id: scriptId() } : value;
  const stop = (type, listener) => {
    const entries = owned.get(type), wrapped = entries?.get(listener);
    if (wrapped) { eventRemoveListener(type,wrapped); entries.delete(listener); }
  };
  const listen = (type, listener, once, order) => {
    if (typeof listener !== 'function') fail('invalid');
    let entries = owned.get(type);
    if (!entries) { entries = new Map(); owned.set(type,entries); }
    if (!entries.has(listener)) {
      const wrapped = (...args) => { if (once) stop(type,listener); return listener(...args); };
      eventOn(type,wrapped,once); entries.set(listener,wrapped);
    }
    if (order) reorderListener(type,entries.get(listener),order === 'first');
    return { stop: () => stop(type,listener) };
  };
  const clearOwned = () => {
    owned.forEach((entries,type) => entries.forEach((_,listener) => stop(type,listener)));
    owned.clear();
  };
  const scoped = { ...api,
    eventOn: (type,listener) => listen(type,listener,false),
    eventOnce: (type,listener) => listen(type,listener,true),
    eventMakeFirst: (type,listener) => listen(type,listener,false,'first'),
    eventMakeLast: (type,listener) => listen(type,listener,false,'last'),
    eventRemoveListener: stop,
    eventClearEvent: type => { owned.get(type)?.forEach((_,listener) => stop(type,listener)); owned.delete(type); },
    eventClearListener: listener => { owned.forEach((_,type) => stop(type,listener)); },
    eventClearAll: clearOwned,
    getScriptId: scriptId,
    getCurrentMessageId: () => {
      const parts = frameName().split('--'), id = Number(parts[1]);
      return parts[0] === 'TH-message' && parts[1] && Number.isSafeInteger(id) && id >= 0 ? id : api.getCurrentMessageId();
    },
    getVariables: value => getVariables(option(value)),
    replaceVariables: (value,where) => replaceVariables(value,option(where)),
    insertOrAssignVariables: (value,where) => insertOrAssignVariables(value,option(where)),
    insertVariables: (value,where) => insertVariables(value,option(where)),
    updateVariablesWith: (updater,where) => updateVariablesWith(updater,option(where)),
    deleteVariable: (path,where) => deleteVariable(path,option(where)),
  };
  Object.assign(frame,scoped); frame.TavernHelper = Object.assign(frame.TavernHelper ?? {},scoped);
  frame.__nyxCompatBridge = bridge;
  const doc = frame.document;
  let observer = null, scheduled = null, hidden = false, lastHeight = -1;
  const measure = () => {
    scheduled = null;
    if (hidden || !doc.body) return;
    const height = Math.ceil(doc.body.scrollHeight);
    if (!Number.isFinite(height) || height <= 0 || height === lastHeight) return;
    const element = frame.frameElement;
    if (!element) return;
    lastHeight = height;
    element.style.height = height + 'px';
  };
  const schedule = () => {
    if (hidden || scheduled !== null) return;
    scheduled = typeof frame.requestAnimationFrame === 'function' ?
      frame.requestAnimationFrame(measure) : frame.setTimeout(measure,16);
  };
  const observe = () => {
    if (hidden || !doc.body) return;
    if (typeof frame.ResizeObserver === 'function') {
      observer = new frame.ResizeObserver(schedule);
      observer.observe(doc.body);
    }
    schedule();
  };
  if (doc.readyState === 'loading') doc.addEventListener('DOMContentLoaded',observe,{once:true});
  else observe();
  frame.addEventListener('load',schedule);
  frame.addEventListener('resize',schedule);
  frame.addEventListener('pagehide', () => {
    scoped.eventClearAll();
    hidden = true;
    observer?.disconnect();
    if (scheduled !== null) {
      if (typeof frame.cancelAnimationFrame === 'function') frame.cancelAnimationFrame(scheduled);
      else frame.clearTimeout(scheduled);
    }
    doc.removeEventListener('DOMContentLoaded',observe);
    frame.removeEventListener('load',schedule);
    frame.removeEventListener('resize',schedule);
  }, { once:true });
}
// srcdoc 不经过 WebView 资源拦截，须在卡片首段脚本之前建立帧作用域。
function iframePredefineScript() {
  return '<script data-nyx-predefine>try{parent.__nyxCompatBridge.attachFrame(window);}catch(_){}<' + '/script>';
}
const srcdocDescriptor = Object.getOwnPropertyDescriptor(window.HTMLIFrameElement?.prototype ?? {},'srcdoc');
const nativeSetAttribute = window.Element?.prototype.setAttribute;
const withPredefine = value => {
  const html = String(value), predefine = iframePredefineScript();
  const head = /<head(?:\s[^>]*)?>/i.exec(html);
  const doctype = /^\s*<!doctype[^>]*>/i.exec(html);
  const at = head ? head.index + head[0].length : doctype ? doctype[0].length : 0;
  return html.slice(0,at) + predefine + html.slice(at);
};
if (srcdocDescriptor?.set && srcdocDescriptor.configurable && nativeSetAttribute) {
  Object.defineProperty(window.HTMLIFrameElement.prototype,'srcdoc', {
    ...srcdocDescriptor,
    set(value) { srcdocDescriptor.set.call(this,withPredefine(value)); },
  });
  window.Element.prototype.setAttribute = function(name,value) {
    if (this instanceof window.HTMLIFrameElement && String(name).toLowerCase() === 'srcdoc')
      return nativeSetAttribute.call(this,name,withPredefine(value));
    return nativeSetAttribute.apply(this,arguments);
  };
}
// 共享宿主只推送权威快照；等待本帧写回确认，不能覆盖仍在排队的乐观操作。
function applyPendingSnapshot() {
  if (closed || outstanding || !pendingSnapshot) return;
  const next = pendingSnapshot; pendingSnapshot = null;
  if (next.revision <= committed.revision) return;
  const previous = committed;
  state = next; committed = clone(next); mutation++;
  for (let i = 0; i < next.messages.length; i++) {
    const before = previous.messages[i], after = next.messages[i];
    if (!before) {
      void dispatch(after.role === 'user' ? 'message_sent' : 'message_received', [i], false);
    } else if (!sameJson(before,after)) {
      if (before.swipe_id !== after.swipe_id) void dispatch('message_swiped', [i], false);
      void dispatch('message_updated', [i], false);
    }
  }
  if (previous.messages.length > next.messages.length)
    void dispatch('message_deleted', [next.messages.length], false);
}
function syncSnapshot(value) {
  if (closed) return false;
  const next = snapshot(value);
  if (next.revision < committed.revision ||
      (pendingSnapshot && next.revision < pendingSnapshot.revision)) return false;
  if (next.revision === committed.revision) return sameJson(next,committed);
  if (pendingSnapshot && next.revision === pendingSnapshot.revision) return sameJson(next,pendingSnapshot);
  pendingSnapshot = next;
  applyPendingSnapshot();
  return true;
}
Object.assign(bridge, {
  abi: config.abi, compatibility: 'nyx', capabilities, capabilityDetails, api, flush, attachFrame, syncSnapshot,
  getSnapshot: () => clone(state),
  // 写入尚未确认时不可用外部快照覆盖乐观操作；宿主应稍后重试。
  reset: value => {
    if (closed || outstanding) fail('busy');
    const next = snapshot(value);
    if (next.revision < committed.revision ||
        (next.revision === committed.revision && !sameJson(next,committed))) fail('stale');
    pendingSnapshot = null;
    state = next; committed = clone(next); fault = null; mutation++;
  },
  // Backward-compatible local author event delivery, not a trusted host port.
  dispatch: dispatchAuthorEvent,
  close: () => {
    if (closed) return;
    closed = true; pendingSnapshot = null; eventClearAll(); prompts.clear(); reservations.clear();
    generations.forEach(token => { token.cancelled = true; token.cancel(); });
    generations.clear();
    requests.forEach(controller => controller.abort());
    requests.clear();
    bridge.closeTransport?.();
  },
});
// Native revoke must not be redirected by later author assignments.
Object.defineProperty(bridge, 'close', {value: bridge.close, writable: false, configurable: false});
window.addEventListener('pagehide', () => bridge.close(), { once: true });
''';
}
