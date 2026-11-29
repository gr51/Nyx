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
    'slash.trigger': 'partial',
    'worldbook.entries': 'partial',
    'worldbook.settings': 'partial',
    'worldbook.character': 'partial',
    'worldbook.get': 'partial',
    'worldbook.replace': false,
    'worldbook.names': 'partial',
    'worldbook.characterNames': 'partial',
    'worldbook.chatName': 'partial',
  };

  /// 与 [cardHostCapabilities] 相同，但本应用已接通的会话世界书写入声明为可用。
  /// 卡片只能改写当前会话选中的书；共享目录与全局默认仍被宿主拒绝。
  static final cardHostCapabilitiesWithWorldbookWrites = <String, Object>{
    ...cardHostCapabilities,
    'worldbook.replace': 'partial',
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
    final storage = initialState['localStorage'];
    // Parsed as a JS literal on first boot: tuple keys retain "__proto__".
    final state = storage is Map<String, String>
        ? {
            ...initialState,
            'localStorage': [
              for (final entry in storage.entries) [entry.key, entry.value],
            ],
          }
        : initialState;
    final config =
        jsonEncode({
              'abi': protocolVersion,
              'version': '$version+nyx.compat.1',
              'state': state,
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
  'worldbook.get','worldbook.replace','worldbook.names','worldbook.characterNames','worldbook.chatName',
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
  const next = { revision, messages: (value.messages ?? []).map(message), variables: record(value.variables ?? {}), context };
  // Storage keys are opaque strings; the transport validates their values and
  // copies them into a Map, so keys such as "constructor" remain literal data.
  if (value.localStorage != null && typeof window.__nyxHydrateStorage === 'function') {
    window.__nyxHydrateStorage(value.localStorage, value.localStorageState);
  }
  return next;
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
function normalizeWorldbookPosition(pos) {
  if (typeof pos === 'string') {
    if (pos.startsWith('at_depth_as_')) {
      const role = pos.slice('at_depth_as_'.length) || 'system';
      return { type: 'at_depth', role };
    }
    return { type: pos };
  }
  return pos;
}
function compactWorldbookEntry(entry) {
  if (!entry || typeof entry !== 'object') return entry;
  const out = {};
  if (entry.uid !== undefined) out.uid = entry.uid;
  if (entry.name !== undefined) out.name = entry.name;
  if (entry.comment !== undefined) out.comment = entry.comment;
  if (entry.content !== undefined) out.content = entry.content;
  if (entry.enabled !== undefined) out.enabled = Boolean(entry.enabled);
  const keys = entry.keys ?? entry.key ?? entry.strategy?.keys;
  if (Array.isArray(keys)) out.keys = clone(keys);
  const type = entry.type ?? entry.strategy?.type;
  if (typeof type === 'string') out.type = type;
  if (entry.constant !== undefined) out.constant = Boolean(entry.constant);
  if (entry.position !== undefined) out.position = normalizeWorldbookPosition(entry.position);
  if (entry.depth !== undefined) out.depth = entry.depth;
  if (entry.order !== undefined) out.order = entry.order;
  return out;
}
async function replaceWorldbook(name, entries) {
  requireCapability('worldbook.replace');
  if (!validWorldbookName(name) || !Array.isArray(entries)) fail('invalid');
  return request('worldbook.replace', { name, entries: entries.map(compactWorldbookEntry) });
}
async function updateWorldbookWith(name, updater, options) {
  requireCapability('worldbook.replace');
  if (typeof updater !== 'function') fail('invalid');
  const current = await getWorldbook(name);
  const updated = await updater(clone(current));
  if (!Array.isArray(updated)) fail('invalid');
  await replaceWorldbook(name, updated);
  return updated;
}
function getCurrentCharPrimaryLorebook() {
  try { return getCharWorldbookNames('current').primary ?? null; } catch (_) { return null; }
}
async function setLorebookEntries(name, patches) {
  if (!validWorldbookName(name) || !Array.isArray(patches)) fail('invalid');
  const current = await getWorldbook(name);
  const byUid = new Map();
  for (const patch of patches) {
    if (patch && typeof patch === 'object' && patch.uid !== undefined) byUid.set(patch.uid, patch);
  }
  const next = current.map(entry => {
    const patch = byUid.get(entry.uid);
    if (!patch) return entry;
    const merged = { ...entry };
    if (patch.comment !== undefined) merged.name = patch.comment;
    if (patch.name !== undefined) merged.name = patch.name;
    if (patch.content !== undefined) merged.content = patch.content;
    if (patch.enabled !== undefined) merged.enabled = Boolean(patch.enabled);
    if (patch.keys !== undefined || patch.key !== undefined) merged.keys = clone(patch.keys ?? patch.key);
    if (patch.type !== undefined) merged.type = patch.type;
    if (patch.position !== undefined) merged.position = normalizeWorldbookPosition(patch.position);
    if (patch.depth !== undefined) merged.depth = patch.depth;
    if (patch.order !== undefined) merged.order = patch.order;
    return merged;
  });
  await replaceWorldbook(name, next);
  return next;
}
async function createLorebookEntries(name, newEntries) {
  if (!validWorldbookName(name) || !Array.isArray(newEntries)) fail('invalid');
  const current = await getWorldbook(name);
  let maxUid = current.reduce((acc, item) => Math.max(acc, Number.isSafeInteger(item?.uid) ? item.uid : -1), -1);
  const createdUids = [];
  const next = [...current];
  for (const raw of newEntries) {
    if (!raw || typeof raw !== 'object') continue;
    const uid = ++maxUid;
    createdUids.push(uid);
    next.push({
      uid,
      name: String(raw.name ?? raw.comment ?? ''),
      comment: String(raw.comment ?? raw.name ?? ''),
      content: String(raw.content ?? ''),
      enabled: raw.enabled !== false,
      keys: Array.isArray(raw.keys ?? raw.key) ? clone(raw.keys ?? raw.key) : [],
      type: raw.type ?? (raw.constant ? 'constant' : 'selective'),
      position: normalizeWorldbookPosition(raw.position),
      depth: raw.depth,
      order: raw.order,
    });
  }
  await replaceWorldbook(name, next);
  return { entries: next, new_uids: createdUids };
}
async function createLorebookEntry(name, fieldValues) {
  const result = await createLorebookEntries(name, [fieldValues ?? {}]);
  return result.new_uids[0] ?? 0;
}
async function deleteLorebookEntries(name, uids) {
  if (!validWorldbookName(name) || !Array.isArray(uids)) fail('invalid');
  const targets = new Set(uids);
  const current = await getWorldbook(name);
  const next = current.filter(entry => !targets.has(entry.uid));
  const deleted = next.length !== current.length;
  if (deleted) await replaceWorldbook(name, next);
  return { entries: next, delete_occurred: deleted };
}
async function deleteLorebookEntry(name, uid) {
  const result = await deleteLorebookEntries(name, [uid]);
  return result.delete_occurred;
}
async function replaceLorebookEntries(name, entries) {
  await replaceWorldbook(name, entries);
}
async function updateLorebookEntriesWith(name, updater) {
  return updateWorldbookWith(name, updater);
}
async function createWorldbookEntries(name, newEntries) {
  const result = await createLorebookEntries(name, newEntries);
  const createdSet = new Set(result.new_uids);
  return { worldbook: result.entries, new_entries: result.entries.filter(e => createdSet.has(e.uid)) };
}
async function deleteWorldbookEntries(name, predicate) {
  if (typeof predicate !== 'function') fail('invalid');
  const current = await getWorldbook(name);
  const deleted = [], kept = [];
  for (const entry of current) {
    if (predicate(clone(entry))) deleted.push(entry); else kept.push(entry);
  }
  if (deleted.length) await replaceWorldbook(name, kept);
  return { worldbook: kept, deleted_entries: deleted };
}
const sharedGlobals = new Map();
function initializeGlobal(name, value) {
  if (typeof name !== 'string' || !name) fail('invalid');
  sharedGlobals.set(name, value);
  try { window[name] = value; } catch (_) {}
  void dispatch('global_' + name + '_initialized', [value], false);
  return value;
}
function waitGlobalInitialized(name, timeoutMs = 8000) {
  if (typeof name !== 'string' || !name) return Promise.reject(Object.assign(Error('invalid'), {code: 'invalid'}));
  if (sharedGlobals.has(name) || window[name] !== undefined) {
    return Promise.resolve(sharedGlobals.has(name) ? sharedGlobals.get(name) : window[name]);
  }
  return new Promise(resolve => {
    let settled = false;
    const finish = val => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      stop?.stop();
      resolve(val);
    };
    const stop = eventOn('global_' + name + '_initialized', val => finish(val ?? window[name]));
    const timer = setTimeout(() => finish(window[name]), Math.max(50, Number(timeoutMs) || 8000));
  });
}
const getAllVariables = () => {
  requireLive();
  const merged = {};
  for (const scope of ['global', 'character', 'chat']) {
    if (state.variables[scope]) merge(merged, clone(state.variables[scope]));
  }
  const lastMsg = state.messages.length ? state.messages[state.messages.length - 1] : null;
  if (lastMsg) merge(merged, clone(lastMsg.swipes_data[lastMsg.swipe_id] ?? {}));
  return merged;
};
// 角色查询只使用当前快照，不读取角色库或编造未提供的卡片内容。
const getCurrentCharacterName = () => { requireLive(); return state.context.characterName || null; };
const getCurrentCharacterId = () => { requireLive(); return state.context.characterId ?? null; };
function getCharData(name = 'current') {
  requireLive();
  if (name !== 'current' && name !== state.context.characterName && name !== state.context.characterId) return null;
  const data = state.context.characterData;
  if (data && typeof data === 'object') return clone(data);
  const current = getCurrentCharacterName();
  return current ? {name: current, data: {name: current, extensions: {world: getCurrentCharPrimaryLorebook()}}} : null;
}
const api = {
  getTavernHelperVersion: () => config.version,
  getFrontendVersion: () => config.version,
  getTavernVersion: () => '1.12.11+nyx',
  getNyxCapabilities: () => capabilities,
  getNyxCapabilityDetails: () => capabilityDetails,
  getNyxBridgeState: () => Object.freeze({
    lifecycle: closed ? 'closed' : fault ? 'failed' : 'ready', capabilities, capabilityDetails,
  }),
  getChatMessages, setChatMessages, createChatMessages, deleteChatMessages, rotateChatMessages,
  getVariables, getAllVariables, replaceVariables, insertOrAssignVariables, insertVariables, updateVariablesWith, deleteVariable,
  getCharData, getCurrentCharacterName, getCurrentCharacterId,
  eventOn, eventOnce, eventMakeFirst, eventMakeLast, eventEmit, eventEmitAndWait,
  eventRemoveListener, eventClearEvent, eventClearListener, eventClearAll, tavern_events, iframe_events,
  initializeGlobal, waitGlobalInitialized,
  generate: input => generateUsing('generate.start',input), generateRaw: input => generateUsing('generate.raw',input),
  stopGenerationById, stopAllGeneration: () => { for (const id of [...generations.keys()]) stopGenerationById(id); return true; },
  injectPrompts, uninjectPrompts, substitudeMacros, substituteMacros: substitudeMacros,
  triggerSlash: async command => { requireCapability('slash.trigger'); await flush(); return request('slash.trigger',{ command: String(command ?? '') }); },
  triggerSlashWithResult: async command => { requireCapability('slash.trigger'); await flush(); return request('slash.trigger',{ command: String(command ?? '') }); },
  getLorebookEntries: (name, options = {}) => request('worldbook.entries',{ name, options }),
  getLorebookSettings: () => request('worldbook.settings'),
  getCharLorebooks: (options = {}) => request('worldbook.character',{ options }),
  getLorebooks: getWorldbookNames,
  getCurrentCharPrimaryLorebook,
  getChatLorebook: () => getChatWorldbookName('current'),
  setLorebookEntries, createLorebookEntries, createLorebookEntry,
  deleteLorebookEntries, deleteLorebookEntry, replaceLorebookEntries,
  updateLorebookEntriesWith, updatelorebookEntriesWith: updateLorebookEntriesWith,
  getWorldbookNames, getCharWorldbookNames, getChatWorldbookName, getWorldbook,
  getGlobalWorldbookNames: unsupportedWorldbookOperation,
  replaceWorldbook, updateWorldbookWith, createWorldbookEntries, deleteWorldbookEntries,
  getLastMessageId: () => state.messages.length-1,
  getCurrentMessageId: () => state.context.message_id ?? fail('unavailable'),
  getIframeName: () => 'TH-message--' + (state.context.message_id ?? Math.max(0, state.messages.length - 1)) + '--0',
  getMessageId: name => {
    const parts = String(name ?? '').split('--');
    const id = Number(parts[1]);
    return Number.isSafeInteger(id) && id >= 0 ? id : Math.max(0, state.messages.length - 1);
  },
  getScriptId: () => state.context.script_id ?? fail('unavailable'),
  errorCatched: fn => (...args) => { try { return fn(...args); } catch (e) { console.error(e); } },
};
Object.assign(window, api);
window.TavernHelper = Object.assign(window.TavernHelper ?? {}, api);
if (!window.toastr) {
  const logToast = () => {};
  window.toastr = { info: logToast, success: logToast, warning: logToast, error: logToast, clear: logToast, remove: logToast };
}
let fallbackVue, fallbackLodash, fallbackZod;
if (!window.Vue) {
  const makeRef = v => ({ __v_isRef: true, value: v });
  const noop = () => {};
  const makeApp = () => {
    const app = {
      use() { return app; },
      component() { return app; },
      directive() { return app; },
      provide() { return app; },
      mount() { return {}; },
      unmount: noop,
      config: { globalProperties: {}, errorHandler: null },
    };
    return app;
  };
  window.Vue = {
    version: '3.4.0-nyx-stub',
    ref: makeRef,
    shallowRef: makeRef,
    reactive: v => v && typeof v === 'object' ? v : {},
    shallowReactive: v => v && typeof v === 'object' ? v : {},
    readonly: v => v,
    toRef: (obj, key) => makeRef(obj?.[key]),
    toRefs: obj => Object.fromEntries(Object.keys(obj ?? {}).map(k => [k, makeRef(obj[k])])),
    unref: v => (v && v.__v_isRef) ? v.value : v,
    isRef: v => Boolean(v && v.__v_isRef),
    computed: fn => ({ __v_isRef: true, get value() { return typeof fn === 'function' ? fn() : fn?.get?.(); } }),
    watch: () => noop,
    watchEffect: () => noop,
    nextTick: fn => Promise.resolve().then(() => typeof fn === 'function' ? fn() : undefined),
    defineComponent: opts => opts,
    createApp: makeApp,
    h: () => null,
    onMounted: noop,
    onUnmounted: noop,
    onBeforeUnmount: noop,
    onUpdated: noop,
    provide: noop,
    inject: (_, d) => d,
  };
  fallbackVue = window.Vue;
}
if (!window._) {
  const toPath = p => Array.isArray(p) ? p.map(String) : String(p ?? '').replace(/\[(?:(\d+)|["']([^"']+)["'])\]/g, (_, n, k) => '.' + (n ?? k)).split('.').filter(Boolean);
  const wrapChain = val => ({
    entries: () => wrapChain(val && typeof val === 'object' ? Object.entries(val) : []),
    keys: () => wrapChain(val && typeof val === 'object' ? Object.keys(val) : []),
    values: () => wrapChain(val && typeof val === 'object' ? Object.values(val) : []),
    take: n => wrapChain(Array.isArray(val) ? val.slice(0, Math.max(0, Number(n) || 0)) : []),
    slice: (a, b) => wrapChain(Array.isArray(val) ? val.slice(a, b) : []),
    map: fn => wrapChain(Array.isArray(val) ? val.map(fn) : []),
    filter: fn => wrapChain(Array.isArray(val) ? val.filter(fn) : []),
    sortBy: fn => wrapChain(Array.isArray(val) ? [...val].sort((a, b) => {
      const va = typeof fn === 'function' ? fn(a) : a?.[fn];
      const vb = typeof fn === 'function' ? fn(b) : b?.[fn];
      return va < vb ? -1 : va > vb ? 1 : 0;
    }) : []),
    fromPairs: () => wrapChain(Array.isArray(val) ? Object.fromEntries(val) : {}),
    value: () => val,
  });
  const lodash = value => wrapChain(value);
  Object.assign(lodash, {
    get(obj, path, dflt) {
      let cur = obj;
      for (const k of toPath(path)) { if (cur == null || typeof cur !== 'object' || !own(cur, k)) return dflt; cur = cur[k]; }
      return cur === undefined ? dflt : cur;
    },
    set(obj, path, val) {
      if (!obj || typeof obj !== 'object') return obj;
      const parts = toPath(path);
      let cur = obj;
      for (let i = 0; i < parts.length - 1; i++) {
        const k = parts[i];
        if (['__proto__','prototype','constructor'].includes(k)) return obj;
        if (!cur[k] || typeof cur[k] !== 'object') cur[k] = /^\d+$/.test(parts[i + 1]) ? [] : {};
        cur = cur[k];
      }
      const last = parts[parts.length - 1];
      if (last && !['__proto__','prototype','constructor'].includes(last)) cur[last] = val;
      return obj;
    },
    has(obj, path) {
      let cur = obj;
      for (const k of toPath(path)) { if (cur == null || typeof cur !== 'object' || !own(cur, k)) return false; cur = cur[k]; }
      return true;
    },
    unset(obj, path) {
      const parts = toPath(path);
      if (!parts.length) return true;
      let cur = obj;
      for (let i = 0; i < parts.length - 1; i++) { if (!cur || typeof cur !== 'object') return true; cur = cur[parts[i]]; }
      const last = parts[parts.length - 1];
      if (cur && typeof cur === 'object' && own(cur, last)) { delete cur[last]; return true; }
      return false;
    },
    clamp(n, lower, upper) {
      const num = Number(n);
      if (upper === undefined) return Math.min(num, Number(lower));
      return Math.min(Math.max(num, Number(lower)), Number(upper));
    },
    entries: v => (v && typeof v === 'object' ? Object.entries(v) : []),
    keys: v => (v && typeof v === 'object' ? Object.keys(v) : []),
    values: v => (v && typeof v === 'object' ? Object.values(v) : []),
    take: (arr, n = 1) => (Array.isArray(arr) ? arr.slice(0, Math.max(0, Number(n) || 0)) : []),
    cloneDeep: value => value === undefined ? undefined : clone(value),
    merge: (target, ...sources) => { for (const src of sources) if (src && typeof src === 'object') merge(target, src); return target; },
    isEqual: sameJson,
    isPlainObject: v => Boolean(v) && typeof v === 'object' && !Array.isArray(v),
    isArray: Array.isArray,
    isEmpty: v => v == null || (typeof v === 'string' || Array.isArray(v) ? v.length === 0 : typeof v === 'object' ? Object.keys(v).length === 0 : false),
    debounce(fn, wait = 0) { let t; return function(...a) { clearTimeout(t); t = setTimeout(() => fn.apply(this, a), wait); }; },
  });
  window._ = lodash;
  fallbackLodash = lodash;
}
if (!window.z) {
  const ok = data => ({ success: true, data });
  const err = message => ({ success: false, error: new Error(message || 'validation failed') });
  const makeSchema = check => {
    const run = typeof check === 'function' ? check : v => ok(v);
    const schema = {
      safeParse(v) {
        try { return run(v); } catch (e) { return { success: false, error: e }; }
      },
      parse(v) {
        const res = schema.safeParse(v);
        if (!res.success) throw res.error;
        return res.data;
      },
      optional: () => makeSchema(v => v === undefined ? ok(undefined) : run(v)),
      nullable: () => makeSchema(v => v === null ? ok(null) : run(v)),
      default: d => makeSchema(v => v === undefined ? ok(typeof d === 'function' ? d() : clone(d)) : run(v)),
      prefault: d => makeSchema(v => v === undefined ? run(typeof d === 'function' ? d() : clone(d)) : run(v)),
      transform: fn => makeSchema(v => {
        const res = run(v);
        if (!res.success) return res;
        try { return ok(fn(res.data)); } catch (e) { return { success: false, error: e }; }
      }),
      refine: (fn, msg) => makeSchema(v => {
        const res = run(v);
        if (!res.success) return res;
        return fn(res.data) ? res : err(typeof msg === 'string' ? msg : 'refine failed');
      }),
      describe: () => schema,
      strict: () => schema,
      passthrough: () => schema,
      catchall: () => schema,
      min: () => schema,
      max: () => schema,
      int: () => schema,
      nonempty: () => schema,
      extend: () => schema,
      partial: () => makeSchema(v => v && typeof v === 'object' && !Array.isArray(v) ? ok(v) : err('expected object')),
      pick: () => schema,
      omit: () => schema,
      catch: d => makeSchema(v => { const r = run(v); return r.success ? r : ok(typeof d === 'function' ? d() : d); }),
    };
    return schema;
  };
  function ZodType() {}
  const zObj = {
    ZodType, ZodObject: ZodType, ZodString: ZodType, ZodNumber: ZodType,
    ZodBoolean: ZodType, ZodArray: ZodType, ZodRecord: ZodType, ZodEnum: ZodType,
    ZodOptional: ZodType, ZodDefault: ZodType, ZodNullable: ZodType,
    string: () => makeSchema(v => typeof v === 'string' ? ok(v) : err('expected string')),
    number: () => makeSchema(v => typeof v === 'number' && Number.isFinite(v) ? ok(v) : err('expected number')),
    boolean: () => makeSchema(v => typeof v === 'boolean' ? ok(v) : err('expected boolean')),
    object: shape => makeSchema(v => {
      if (!v || typeof v !== 'object' || Array.isArray(v)) return err('expected object');
      if (!shape || typeof shape !== 'object') return ok(v);
      const out = { ...v };
      for (const [k, sub] of Object.entries(shape)) {
        if (!sub || typeof sub.safeParse !== 'function') continue;
        const res = sub.safeParse(v[k]);
        if (!res.success) return res;
        out[k] = res.data;
      }
      return ok(out);
    }),
    array: item => makeSchema(v => {
      if (!Array.isArray(v)) return err('expected array');
      if (!item || typeof item.safeParse !== 'function') return ok(v);
      const out = [];
      for (const el of v) {
        const res = item.safeParse(el);
        if (!res.success) return res;
        out.push(res.data);
      }
      return ok(out);
    }),
    record: (kOrV, maybeV) => {
      const valSchema = maybeV ?? kOrV;
      return makeSchema(v => {
        if (!v || typeof v !== 'object' || Array.isArray(v)) return err('expected record');
        if (!valSchema || typeof valSchema.safeParse !== 'function') return ok(v);
        const out = {};
        for (const [k, val] of Object.entries(v)) {
          const res = valSchema.safeParse(val);
          if (!res.success) return res;
          out[k] = res.data;
        }
        return ok(out);
      });
    },
    union: schemas => makeSchema(v => {
      if (!Array.isArray(schemas) || !schemas.length) return ok(v);
      for (const s of schemas) {
        if (s && typeof s.safeParse === 'function') {
          const res = s.safeParse(v);
          if (res.success) return res;
        }
      }
      return err('union mismatch');
    }),
    preprocess: (fn, schema) => makeSchema(v => {
      const next = typeof fn === 'function' ? fn(v) : v;
      return schema && typeof schema.safeParse === 'function' ? schema.safeParse(next) : ok(next);
    }),
    enum: vals => makeSchema(v => Array.isArray(vals) && vals.includes(v) ? ok(v) : err('enum mismatch')),
    literal: val => makeSchema(v => v === val ? ok(v) : err('literal mismatch')),
    tuple: () => makeSchema(v => Array.isArray(v) ? ok(v) : err('expected tuple')),
    any: () => makeSchema(),
    unknown: () => makeSchema(),
    null: () => makeSchema(v => v === null ? ok(null) : err('expected null')),
    undefined: () => makeSchema(v => v === undefined ? ok(undefined) : err('expected undefined')),
    void: () => makeSchema(v => v === undefined ? ok(undefined) : err('expected void')),
    never: () => makeSchema(() => err('never')),
    coerce: {
      number: () => makeSchema(v => { const n = Number(v); return Number.isFinite(n) ? ok(n) : err('expected number'); }),
      string: () => makeSchema(v => ok(String(v ?? ''))),
      boolean: () => makeSchema(v => ok(Boolean(v))),
      date: () => makeSchema(v => ok(new Date(v))),
    },
  };
  zObj.z = zObj;
  zObj.default = zObj;
  window.z = zObj;
  fallbackZod = zObj;
}
if (!window.jQuery && !window.$) {
  const measureLoaded = () => {
    window.__nyxRequestMeasure?.();
    setTimeout(() => window.__nyxRequestMeasure?.(), 150);
    setTimeout(() => window.__nyxRequestMeasure?.(), 600);
  };
  const reportLoadFailure = (target, url, err) => {
    console.error('[Nyx $.load failed]', url, err);
    if (closed) return;
    try {
      if (!target || typeof document.createElement !== 'function') return;
      let notice = target.querySelector?.('[data-nyx-load-error]');
      if (!notice) {
        notice = document.createElement('div');
        notice.setAttribute('data-nyx-load-error', '');
        notice.setAttribute('role', 'alert');
        notice.style.cssText = 'padding:10px;color:#a32727;background:#fff2f2;font:13px/1.5 sans-serif;white-space:normal';
        target.appendChild(notice);
      }
      notice.textContent = '卡片加载失败：' + String(err?.message || err || '未知错误').slice(0, 160);
    } catch (_) {}
    measureLoaded();
  };
  const absolute = (value, base) => { try { return new URL(value, base).href; } catch (_) { return value; } };
  const execScripts = async (nodes, target, base) => {
    for (const old of nodes) {
      requireLive();
      const type = (old.getAttribute('type') || '').trim().toLowerCase();
      if (type && !['module', 'importmap', 'text/javascript', 'application/javascript', 'text/ecmascript', 'application/ecmascript'].includes(type)) continue;
      const s = document.createElement('script');
      for (const attr of Array.from(old.attributes || [])) s.setAttribute(attr.name, attr.value);
      const src = s.getAttribute('src');
      if (src) s.setAttribute('src', absolute(src, base));
      if (old.textContent) s.textContent = old.textContent;
      const isModule = type === 'module';
      // 动态 classic 脚本默认 async；逐个等待，确保依赖先于使用方执行。
      if (src && !old.hasAttribute('async')) s.async = false;
      let timer;
      const loaded = new Promise((resolve, reject) => {
        if (!src && !isModule) { resolve(); return; }
        const finish = fn => value => { clearTimeout(timer); fn(value); };
        s.addEventListener('load', finish(resolve), {once: true});
        s.addEventListener('error', finish(() => reject(Error('脚本或模块加载失败：' + (src || 'inline module')))), {once: true});
        timer = setTimeout(() => reject(Error('脚本或模块加载超时')), 45000);
      });
      let executionError;
      const captureError = event => { if (event.target === window || event.error) executionError = event.error || Error(event.message || '脚本执行失败'); };
      window.addEventListener?.('error', captureError);
      try {
        if (old.ownerDocument === document && document.contains(old) && old.parentNode) {
          old.parentNode.replaceChild(s, old);
        } else {
          (target || document.head || document.body || document.documentElement)?.appendChild(s);
        }
        await loaded;
        requireLive();
        if (executionError) throw executionError;
      } finally {
        clearTimeout(timer);
        window.removeEventListener?.('error', captureError);
      }
    }
  };
  const wrapEl = els => {
    const list = els.filter(Boolean);
    const obj = {
      length: list.length,
      0: list[0],
      each(fn) { list.forEach((el, i) => fn.call(el, i, el)); return obj; },
      not(sel) { return wrapEl(list.filter(el => typeof sel === 'string' ? !el.matches?.(sel) : el !== sel)); },
      filter(sel) { return wrapEl(list.filter(el => typeof sel === 'string' ? el.matches?.(sel) : typeof sel === 'function' ? sel(el) : el === sel)); },
      remove() { list.forEach(el => el.remove?.()); return obj; },
      html(v) { if (v === undefined) return list[0]?.innerHTML ?? ''; list.forEach(el => { el.innerHTML = String(v); void execScripts(Array.from(el.querySelectorAll('script')), el, document.baseURI).catch(err => reportLoadFailure(el, document.baseURI, err)); }); return obj; },
      text(v) { if (v === undefined) return list[0]?.textContent ?? ''; list.forEach(el => { el.textContent = String(v); }); return obj; },
      append(v) { list.forEach(el => { if (typeof v === 'string') el.insertAdjacentHTML('beforeend', v); else if (v) el.appendChild(v); }); return obj; },
      empty() { list.forEach(el => { el.innerHTML = ''; }); return obj; },
      show() { list.forEach(el => { el.style.display = ''; }); return obj; },
      hide() { list.forEach(el => { el.style.display = 'none'; }); return obj; },
      addClass(c) { list.forEach(el => String(c).split(/\s+/).filter(Boolean).forEach(x => el.classList.add(x))); return obj; },
      removeClass(c) { list.forEach(el => String(c).split(/\s+/).filter(Boolean).forEach(x => el.classList.remove(x))); return obj; },
      toggleClass(c, f) { list.forEach(el => el.classList.toggle(c, f)); return obj; },
      attr(k, v) { if (v === undefined) return list[0]?.getAttribute(k); list.forEach(el => el.setAttribute(k, String(v))); return obj; },
      css(k, v) { if (typeof k === 'object') { list.forEach(el => Object.assign(el.style, k)); } else if (v === undefined) { return list[0] ? getComputedStyle(list[0])[k] : ''; } else { list.forEach(el => { el.style[k] = v; }); } return obj; },
      on(ev, fn) { list.forEach(el => String(ev).split(/\s+/).filter(Boolean).forEach(e => el.addEventListener(e, fn))); return obj; },
      off(ev, fn) { list.forEach(el => String(ev).split(/\s+/).filter(Boolean).forEach(e => el.removeEventListener(e, fn))); return obj; },
      click(fn) { if (!fn) list.forEach(el => el.click?.()); else obj.on('click', fn); return obj; },
      val(v) { if (v === undefined) return list[0]?.value ?? ''; list.forEach(el => { el.value = String(v); }); return obj; },
      find(sel) { return wrapEl(list.flatMap(el => Array.from(el.querySelectorAll(sel)))); },
      load(url, cb) {
        const sourceUrl = String(url);
        fetch(sourceUrl).then(r => { if (!r.ok) throw new Error('HTTP ' + r.status); return r.text(); }).then(async html => {
          for (const el of list) {
            if (el === document.body) {
              const doc = new DOMParser().parseFromString(html, 'text/html');
              const headScripts = [];
              if (doc.head) {
                for (const node of Array.from(doc.head.querySelectorAll('style, link[rel="stylesheet"]'))) {
                  const live = document.importNode(node, true);
                  if (live.getAttribute('href')) live.setAttribute('href', absolute(live.getAttribute('href'), sourceUrl));
                  document.head?.appendChild(live);
                }
                for (const s of Array.from(doc.head.querySelectorAll('script'))) {
                  headScripts.push(s);
                }
              }
              el.innerHTML = doc.body ? doc.body.innerHTML : html;
              for (const node of Array.from(el.querySelectorAll('[src], [href], [poster]'))) {
                for (const key of ['src', 'href', 'poster']) {
                  const value = node.getAttribute(key);
                  if (value && !value.startsWith('#')) node.setAttribute(key, absolute(value, sourceUrl));
                }
              }
              const scripts = [...headScripts, ...Array.from(el.querySelectorAll('script'))];
              // 完整外链页面不能依赖不渲染/不校验的轻量占位库；仅按实际全局引用升级。
              const source = scripts.map(s => s.textContent || '').join('\n');
              const imports = [];
              if (fallbackVue && window.Vue === fallbackVue && /\bVue\s*\./.test(source)) imports.push(
                import('https://testingcf.jsdelivr.net/npm/vue@3.5.13/dist/vue.esm-browser.prod.js').then(v => { requireLive(); if (window.Vue === fallbackVue) window.Vue = v; }));
              if (fallbackLodash && window._ === fallbackLodash && /\b_\s*[.(]/.test(source)) imports.push(
                import('https://testingcf.jsdelivr.net/npm/lodash@4.17.21/+esm').then(v => { requireLive(); if (window._ === fallbackLodash) window._ = v.default || v; }));
              if (fallbackZod && window.z === fallbackZod && /\bz\s*\./.test(source)) imports.push(
                import('https://testingcf.jsdelivr.net/npm/zod@4.1.12/+esm').then(v => { requireLive(); if (window.z === fallbackZod) window.z = v.z || v; }));
              await Promise.all(imports);
              // 只补发远端脚本新注册的 ready 回调，避免重跑当前文档已有的初始化监听器。
              const addReady = document.addEventListener;
              const loadedReady = function(type, listener, options) {
                if (type === 'DOMContentLoaded' && document.readyState !== 'loading' && listener) {
                  setTimeout(() => { if (!closed) {
                    try { const event = new Event('DOMContentLoaded'); if (typeof listener === 'function') listener.call(document, event); else listener.handleEvent?.(event); }
                    catch (err) { reportLoadFailure(el, sourceUrl, err); }
                  } }, 0);
                  return;
                }
                return addReady.call(this, type, listener, options);
              };
              document.addEventListener = loadedReady;
              try { await execScripts(scripts, document.head || el, sourceUrl); }
              finally { if (document.addEventListener === loadedReady) document.addEventListener = addReady; }
            } else {
              el.innerHTML = html;
              await execScripts(Array.from(el.querySelectorAll('script')), el, sourceUrl);
            }
          }
          requireLive();
          measureLoaded();
          if (typeof cb === 'function') cb(html, 'success');
        }).catch(err => {
          list.forEach(el => reportLoadFailure(el, sourceUrl, err));
          if (typeof cb === 'function') cb('', 'error', err);
        });
        return obj;
      },
    };
    return obj;
  };
  const jq = sel => {
    if (typeof sel === 'function') {
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', sel, { once: true });
      else sel();
      return;
    }
    if (typeof sel === 'string') {
      if (sel.trim().startsWith('<')) {
        const tpl = document.createElement('template');
        tpl.innerHTML = sel.trim();
        return wrapEl(Array.from(tpl.content.childNodes));
      }
      return wrapEl(Array.from(document.querySelectorAll(sel)));
    }
    if (sel && sel.nodeType) return wrapEl([sel]);
    return wrapEl([]);
  };
  jq.ajax = opts => fetch(opts.url, { method: opts.method || opts.type || 'GET', body: opts.data }).then(r => r.text());
  jq.get = (url, cb) => fetch(url).then(r => r.text()).then(t => { cb?.(t); return t; });
  window.jQuery = window.$ = jq;
}
if (!window.SillyTavern) {
  const eventSource = {
    on: (type, fn) => eventOn(type, fn),
    once: (type, fn) => eventOnce(type, fn),
    off: (type, fn) => eventRemoveListener(type, fn),
    removeListener: (type, fn) => eventRemoveListener(type, fn),
    emit: (type, ...args) => dispatch(type, args, false),
  };
  const localVars = {
    get: key => getVariables({ type: 'chat' })[key],
    set: (key, val) => insertOrAssignVariables({ [key]: val }, { type: 'chat' }),
    has: key => own(getVariables({ type: 'chat' }), key),
    del: key => deleteVariable(key, { type: 'chat' }),
  };
  const getContext = () => ({
    chatId: state.context.chatId ?? 'nyx-chat',
    getCurrentChatId: () => state.context.chatId ?? 'nyx-chat',
    characterId: state.context.characterId ?? state.context.characterName ?? 'nyx-char',
    characters: [{ name: state.context.characterName ?? '', data: { extensions: { world: getCurrentCharPrimaryLorebook() } } }],
    name1: state.context.userName ?? '',
    name2: state.context.characterName ?? '',
    chatMetadata: { variables: clone(state.variables.chat ?? {}), world_info: getCurrentCharPrimaryLorebook() },
    extensionSettings: {},
    eventSource,
    eventTypes: tavern_events,
    event_types: tavern_events,
    variables: { local: localVars },
    substituteParams: substitudeMacros,
    saveChat: () => flush(),
    saveMetadata: () => flush(),
    saveMetadataDebounced: () => void flush().catch(() => {}),
    executeSlashCommandsWithOptions: async text => ({ pipe: await api.triggerSlash(text), isError: false }),
    getWorldInfoNames: getWorldbookNames,
    isMobile: () => true,
    chat: state.messages.map(m => ({
      name: m.name,
      is_user: m.role === 'user',
      is_system: m.role === 'system',
      mes: m.swipes[m.swipe_id] ?? '',
      swipe_id: m.swipe_id,
      swipes: m.swipes,
      variables: m.swipes_data,
    })),
  });
  window.SillyTavern = {
    getContext,
    getCurrentChatId: () => state.context.chatId ?? 'nyx-chat',
    getCharacterId: () => state.context.characterId ?? state.context.characterName ?? 'nyx-char',
    eventSource,
    eventTypes: tavern_events,
    event_types: tavern_events,
    variables: { local: localVars },
  };
} else {
  if (typeof window.SillyTavern.getCurrentChatId !== 'function') {
    window.SillyTavern.getCurrentChatId = () => state.context.chatId ?? 'nyx-chat';
  }
}
if (!window.Mvu) {
  window.Mvu = {
    events: Object.freeze({
      VARIABLE_INITIALIZED: 'mag_variable_initialized',
      VARIABLE_UPDATE_STARTED: 'mag_variable_update_started',
      COMMAND_PARSED: 'mag_command_parsed',
      VARIABLE_UPDATE_ENDED: 'mag_variable_update_ended',
      BEFORE_MESSAGE_UPDATE: 'mag_before_message_update',
    }),
    getMvuData(option) {
      const vars = getVariables(option ?? { type: 'message', message_id: 'latest' });
      if (vars && typeof vars === 'object') {
        if (vars.stat_data && typeof vars.stat_data === 'object') return vars;
        return Object.assign({}, vars, { stat_data: {} });
      }
      return { stat_data: {} };
    },
    async replaceMvuData(data, option) {
      replaceVariables(data, option ?? { type: 'message', message_id: 'latest' });
      await flush();
      return data;
    },
  };
}
const attachedFrames = new WeakSet();
function attachFrame(frame) {
  if (frame === window) return;
  let frameDocument;
  try { frameDocument = frame.document; } catch (_) { return; }
  if (!frameDocument || attachedFrames.has(frameDocument)) return;
  attachedFrames.add(frameDocument);
  const owned = new Map();
  let frameElement = null;
  try { frameElement = frame.frameElement; } catch (_) {}
  const cachedId = frameElement?.id || frame.__TH_IFRAME_ID || frame.name || '';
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
  const frameName = () => { try { return frame.frameElement?.id || frame.__TH_IFRAME_ID || frame.name || ''; } catch (_) { return frame.__TH_IFRAME_ID || ''; } };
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
  const doc = frameDocument;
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
