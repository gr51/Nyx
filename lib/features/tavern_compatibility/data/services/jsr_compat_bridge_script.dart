// 生成酒馆助手兼容入口，维护同步消息变量镜像并向 Nyx 宿主异步写穿。
import 'dart:convert';

/// 消息采用 TH include_swipes 形态，message 变量只存于 swipes_data。
/// 其他变量键为 global/character/preset/chat、`script:<id>`、`extension:<id>`。
/// 宿主须验证 expectedRevision、按 opId 幂等提交并返回递增 revision。
final class JsrCompatBridgeScript {
  const JsrCompatBridgeScript({this.version = '4.12.2'});

  final String version;
  static const protocolVersion = 1;

  /// Legacy generic-transport hints for callers that still opt into this DTO.
  /// The card surface must pass its live nativeCapabilities instead; these hints
  /// are never authorization and do not represent full native API coverage.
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
    'vars.write.message': false,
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
const publicCapabilityAliases = Object.freeze({
  getTavernHelperVersion: 'compat.version', getFrontendVersion: 'context.version.frontend', getTavernVersion: 'context.version.tavern',
  getNyxCapabilities: 'compat.diagnostics', getNyxCapabilityDetails: 'compat.diagnostics', getNyxBridgeState: 'compat.diagnostics',
  getChatMessages: 'chat.get', setChatMessages: 'chat.set', createChatMessages: 'chat.create',
  deleteChatMessages: 'chat.delete', rotateChatMessages: 'chat.rotate',
  getVariables: 'vars.read', getAllVariables: 'vars.read', replaceVariables: 'vars.set',
  insertOrAssignVariables: 'vars.update', insertVariables: 'vars.update', updateVariablesWith: 'vars.update', deleteVariable: 'vars.update',
  getCharData: 'character.get', getCurrentCharacterName: 'context.characterName', getCurrentCharacterId: 'context.characterId',
  eventOn: 'events.local', eventOnce: 'events.local', eventMakeFirst: 'events.local', eventMakeLast: 'events.local',
  eventRemoveListener: 'events.local', eventClearEvent: 'events.local', eventClearListener: 'events.local', eventClearAll: 'events.local',
  eventEmit: 'event.emit', eventEmitAndWait: 'event.emitAndWait',
  initializeGlobal: 'compat.globals', waitGlobalInitialized: 'compat.globals',
  generate: 'generate.start', generateRaw: 'generate.raw', stopGenerationById: 'generate.cancel', stopAllGeneration: 'generate.cancel',
  injectPrompts: 'prompt.inject', uninjectPrompts: 'prompt.inject',
  substitudeMacros: 'macro.substitute', substituteMacros: 'macro.substitute',
  triggerSlash: 'slash.trigger', triggerSlashWithResult: 'slash.trigger',
  getLorebookEntries: 'worldbook.entries', getLorebookSettings: 'worldbook.settings', getCharLorebooks: 'worldbook.character',
  getLorebooks: 'worldbook.names', getWorldbookNames: 'worldbook.names',
  getCurrentCharPrimaryLorebook: 'worldbook.characterNames', getCharWorldbookNames: 'worldbook.characterNames',
  getChatLorebook: 'worldbook.chatName', getChatWorldbookName: 'worldbook.chatName', getWorldbook: 'worldbook.get',
  getGlobalWorldbookNames: 'worldbook.globalNames',
  setLorebookEntries: 'worldbook.replace', createLorebookEntries: 'worldbook.replace', createLorebookEntry: 'worldbook.replace',
  deleteLorebookEntries: 'worldbook.replace', deleteLorebookEntry: 'worldbook.replace', replaceLorebookEntries: 'worldbook.replace',
  updateLorebookEntriesWith: 'worldbook.replace', updatelorebookEntriesWith: 'worldbook.replace',
  replaceWorldbook: 'worldbook.replace', updateWorldbookWith: 'worldbook.replace',
  createWorldbookEntries: 'worldbook.replace', deleteWorldbookEntries: 'worldbook.replace',
  getLastMessageId: 'chat.get', getCurrentMessageId: 'context.message_id', getIframeName: 'context.message_id',
  getMessageId: 'compat.frameName', getScriptId: 'context.script_id', errorCatched: 'compat.errors',
});
const capabilityNames = [
  'getTavernHelperVersion','getFrontendVersion','getTavernVersion',
  'state.flush','chat.get','chat.set','chat.create','chat.delete','chat.rotate','vars.get','vars.read','vars.update','vars.set',
  'events.local','events.subscribe','events.unsubscribe','events.emit','events.emitAndWait',
  'event.subscribe','event.unsubscribe','event.emit','event.emitAndWait','event.ack',
  'generate.start','generate.raw','generate.cancel','prompt.inject','slash.trigger',
  'worldbook.entries','worldbook.settings','worldbook.character','worldbook.get','worldbook.replace',
  'worldbook.names','worldbook.characterNames','worldbook.chatName','worldbook.globalNames',
  'character.get','persona.get','preset.get','session.resources','helper.version','macro.substitute',
  'compat.version','compat.diagnostics','compat.globals','compat.frameName','compat.errors',
  'context.characterName','context.characterId','context.message_id','context.script_id',
  'context.version.frontend','context.version.tavern',
  'storage.set','storage.remove','storage.clear','storage.reset',
  ...['global','character','preset','chat','message','script','extension'].flatMap(scope => ['vars.read.' + scope,'vars.write.' + scope]),
  ...Object.keys(publicCapabilityAliases),
];
const nativeCapabilityAliases = Object.freeze({
  'state.flush': 'state.persist', 'chat.get': 'chat.messages.get',
  'events.emit': 'event.emit', 'events.emitAndWait': 'event.emitAndWait',
  'events.subscribe': 'event.subscribe', 'events.unsubscribe': 'event.unsubscribe',
  'chat.set': 'chat.messages.set', 'chat.create': 'chat.messages.create',
  'chat.delete': 'chat.messages.delete', 'chat.rotate': 'chat.messages.rotate', 'vars.set': 'vars.replace',
  'storage.set': 'storage.entries.set', 'storage.remove': 'storage.entries.remove',
  'storage.clear': 'storage.entries.clear', 'storage.reset': 'storage.entries.reset',
  'worldbook.entries': 'resource.worldbook.entries', 'worldbook.settings': 'resource.worldbook.settings',
  'worldbook.character': 'resource.worldbook.character', 'worldbook.get': 'resource.worldbook.get',
  'worldbook.replace': 'resource.worldbook.replace', 'worldbook.names': 'resource.worldbook.names',
  'worldbook.characterNames': 'resource.worldbook.characterNames', 'worldbook.chatName': 'resource.worldbook.chatName',
  'worldbook.globalNames': 'resource.worldbook.globalNames',
  'getGlobalWorldbookNames': 'resource.worldbook.globalNames',
  'slash.trigger': 'commands.execute', 'generate.start': 'generation.start', 'generate.raw': 'generation.raw', 'generate.cancel': 'generation.cancel',
});
const nativeCapabilities = Object.freeze({ ...(config.hostCapabilities ?? {}) });
if (Object.values(nativeCapabilities).some(value => ![true,false,'partial'].includes(value))) fail('invalid');
const initialContext = config.state?.context ?? {};
// The native frame owns a stable per-card script identity. It namespaces the
// `script` variable scope without inventing a character-level script registry.
const frameScriptId = (() => {
  const index = window.__nyxCardMessageIndex;
  return Number.isSafeInteger(index) ? 'nyx-card-' + index : null;
})();
const localCapabilities = {
  'compat.version': true, 'compat.diagnostics': true, 'compat.globals': true, 'compat.frameName': true, 'compat.errors': true,
  'events.local': 'partial', 'macro.substitute': 'partial',
  'context.characterName': typeof initialContext.characterName === 'string',
  'context.characterId': typeof initialContext.characterId === 'string',
  'context.version.frontend': typeof initialContext.versions?.frontend === 'string' && !!initialContext.versions.frontend,
  'context.version.tavern': typeof initialContext.versions?.tavern === 'string' && !!initialContext.versions.tavern,
  'context.message_id': Number.isSafeInteger(window.__nyxCardMessageIndex ?? initialContext.message_id),
  'context.script_id': (frameScriptId ?? initialContext.script_id) !== undefined &&
    typeof (frameScriptId ?? initialContext.script_id) === 'string' && !!(frameScriptId ?? initialContext.script_id),
  'getLastMessageId': nativeCapabilities['chat.messages.get'] === true || nativeCapabilities['chat.messages.get'] === 'partial',
  'getCurrentMessageId': Number.isSafeInteger(window.__nyxCardMessageIndex ?? initialContext.message_id),
  'getIframeName': Number.isSafeInteger(window.__nyxCardMessageIndex ?? initialContext.message_id),
  'getMessageId': true,
  'getScriptId': (frameScriptId ?? initialContext.script_id) !== undefined &&
    typeof (frameScriptId ?? initialContext.script_id) === 'string' && !!(frameScriptId ?? initialContext.script_id),
  'getWorldbookNames': nativeCapabilities['resource.worldbook.names'] === true || nativeCapabilities['resource.worldbook.names'] === 'partial',
  'getCurrentCharPrimaryLorebook': nativeCapabilities['resource.worldbook.characterNames'] === true || nativeCapabilities['resource.worldbook.characterNames'] === 'partial',
  'getCharWorldbookNames': nativeCapabilities['resource.worldbook.characterNames'] === true || nativeCapabilities['resource.worldbook.characterNames'] === 'partial',
  'getChatWorldbookName': nativeCapabilities['resource.worldbook.chatName'] === true || nativeCapabilities['resource.worldbook.chatName'] === 'partial',
  'getChatLorebook': nativeCapabilities['resource.worldbook.chatName'] === true || nativeCapabilities['resource.worldbook.chatName'] === 'partial',
  'getLorebooks': nativeCapabilities['resource.worldbook.names'] === true || nativeCapabilities['resource.worldbook.names'] === 'partial',
  'getGlobalWorldbookNames': nativeCapabilities['resource.worldbook.globalNames'] === true || nativeCapabilities['resource.worldbook.globalNames'] === 'partial',
};
const declared = Object.fromEntries(capabilityNames.flatMap(alias => {
  const native = nativeCapabilityAliases[alias] ?? alias;
  // A method's existence does not grant all variable scopes. Native scope keys
  // and native method keys always take precedence over compatibility hints.
  const key = own(nativeCapabilities, native) ? native : alias;
  if (!own(nativeCapabilities, key) && !own(localCapabilities, alias)) return [];
  let value = own(nativeCapabilities, key) ? nativeCapabilities[key] : localCapabilities[alias];
  const lossy = ['chat.set','chat.create','chat.delete','chat.rotate','vars.set','character.get',
    'worldbook.entries','worldbook.settings','worldbook.character','worldbook.get','worldbook.replace',
    'worldbook.names','worldbook.characterNames','worldbook.chatName','worldbook.globalNames','slash.trigger','generate.start','generate.raw'].includes(alias);
  return [[alias, lossy && value ? 'partial' : value]];
}));
for (const scope of ['global','character','chat']) {
  const present = own(config.state?.variables ?? {}, scope);
  if (declared['vars.read.' + scope] && !present) declared['vars.read.' + scope] = false;
}
const readableScopes = ['global','character','preset','chat','message','script','extension'].filter(scope => declared['vars.read.' + scope]);
declared['vars.read'] = readableScopes.length ? 'partial' : false;
declared['vars.update'] = readableScopes.some(scope => declared['vars.write.' + scope]) && declared['vars.set'] ? 'partial' : false;
// Prompt registration is synchronous local state. It is actually consumable
// only when a real generation route accepts the injected prompt payload.
declared['prompt.inject'] = declared['generate.start'] || false;
for (const [name, alias] of Object.entries(publicCapabilityAliases)) {
  if (own(declared, alias)) declared[name] = declared[alias];
}
// Synchronous getters must have a real bootstrap projection. Native async read
// availability alone cannot claim that these synchronous public getters work.
if (declared.getCharData && (!initialContext.characterData || typeof initialContext.characterData !== 'object')) declared.getCharData = false;
const declaredCapabilities = Object.freeze(declared);
const capabilities = Object.freeze(Object.fromEntries(capabilityNames.map(key =>
  [key, !own(declaredCapabilities,key) ? 'unknown' : declaredCapabilities[key] === 'partial' ? 'partial' :
    declaredCapabilities[key] ? 'supported' : 'unsupported'])));
const partialNotes = {
  'chat.set': 'Host-validated field subset; data/extra only for the source active candidate; role changes are unavailable.',
  'chat.create': 'Structural writes are host-gated and expose only the native draft subset; this is not full message-creation parity.',
  'chat.delete': 'Structural writes are host-gated and expose only the native delete subset; this is not full message-deletion parity.',
  'chat.rotate': 'Structural writes are host-gated and expose only the native rotate subset; this is not full structural-mutation parity.',
  'generate.start': 'Host-mediated generation subset; not full generation lifecycle or prompt-pipeline parity.',
  'generate.raw': 'Host-mediated raw-generation subset; not full generation lifecycle or prompt-pipeline parity.',
  'generate.cancel': 'Host-mediated cancellation subset; not full generation lifecycle parity.',
  'vars.set': 'Only explicitly declared variable scopes are written through their native owner and CAS receipt.',
  'vars.read': 'Synchronous reads use the authorized scope tables present in the native snapshot; unsupported scopes are never fabricated.',
  'vars.update': 'Read-modify-write is available only for scopes with both native read and write authority.',
  'vars.read.message': 'Any existing message and swipe, read from the persisted candidate table.',
  'vars.write.message': 'Any existing message and swipe, written through the durable record owner with a revision CAS receipt.',
  'character.get': 'Current character public projection only, not the complete character library.',
  'events.local': 'Local listener registration, ordering and cleanup; native subscriptions require their separate capability.',
  'macro.substitute': 'Snapshot user/character/message and authorized variable macros only; unknown macro syntax is preserved.',
  'worldbook.entries': 'Selected session books only; frozen paged legacy DTO and host equality filters; outlet entries unavailable; complete results limited to 1000 entries/8 MiB.',
  'worldbook.settings': 'Session settings subset; no global selections or token-budget equivalence.',
  'worldbook.character': 'Current character and selected session books only.',
  'worldbook.get': 'Paged partial DTO for a uniquely named selected session book; complete results limited to 1000 entries/8 MiB; no global access.',
  'worldbook.replace': 'Selected-session-book field deltas and tail-only UID additions; staged pages publish through one revision CAS; native metadata retained; no deletion/reordering.',
  'worldbook.names': 'Prepared names of selected current-session books only, not a global catalog; no writes.',
  'worldbook.characterNames': 'Prepared current-character primary/additional selections only; no global access or writes.',
  'worldbook.chatName': 'Prepared current-chat selection only when explicitly available; no global access or writes.',
  'worldbook.globalNames': 'Full catalog names only; requires an available current-session resource repository, no entries or writes.',
};
const capabilityDetails = Object.freeze(Object.fromEntries(capabilityNames
  .filter(key => capabilities[key] === 'partial')
  .map(key => [key, partialNotes[key] ?? partialNotes[publicCapabilityAliases[key]] ?? 'Native host subset; not full TavernHelper parity.'])));
function requireCapability(name) {
  requireLive();
  // 未声明（unknown）不阻断：旧传输没有能力表，调用仍交宿主裁决；
  // 只有本地或宿主明确声明为 false 的入口才在此拒绝。
  if (own(capabilities, name) && capabilities[name] === 'unsupported') fail('unsupported');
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
  if (frameScriptId) context.script_id = frameScriptId;
  const next = { revision, messages: (value.messages ?? []).map(message), variables: record(value.variables ?? {}), context };
  if (context.characterData && typeof context.characterData === 'object') context.characterData = record(context.characterData);
  if (context.worldbooks && typeof context.worldbooks === 'object') context.worldbooks = record(context.worldbooks);
  // Storage keys are opaque strings; the transport validates their values and
  // copies them into a Map, so keys such as "constructor" remain literal data.
  if (value.localStorage != null && typeof window.__nyxHydrateStorage === 'function') {
    window.__nyxHydrateStorage(value.localStorage, value.localStorageState);
  }
  return next;
}
let state = snapshot(config.state), committed = clone(state), sequence = 0, mutation = 0;
let tail = Promise.resolve(), fault = null, closed = false, outstanding = 0, pendingSnapshot = null, pendingWriteError = null;
const listeners = new Map(), generations = new Map(), prompts = new Map(), reservations = new Map();
const requests = new Set();
const requireLive = () => { if (closed) fail('unavailable'); if (fault) throw fault; };
// Compatibility names never cross the host boundary. Convert them to the
// native dispatcher contract without owning or duplicating business state.
function nativeRequest(method, params) {
  switch (method) {
    case 'vars.get': return ['vars.get', params];
    case 'worldbook.names': return ['resource.worldbook.names', params];
    case 'worldbook.globalNames': return ['resource.worldbook.globalNames', params];
    case 'worldbook.characterNames': return ['resource.worldbook.characterNames', params];
    case 'worldbook.chatName': return ['resource.worldbook.chatName', params];
    case 'character.get': case 'persona.get': case 'preset.get': case 'session.resources':
    case 'helper.version': case 'macro.substitute': return [method, params];
    case 'events.subscribe': return ['event.subscribe', params];
    case 'events.unsubscribe': return ['event.unsubscribe', params];
    case 'events.emit': return ['event.emit', params];
    case 'events.emitAndWait': return ['event.emitAndWait', params];
    case 'event.subscribe': case 'event.unsubscribe': case 'event.emit': case 'event.emitAndWait': case 'event.ack':
      return [method, params];
    case 'chat.set': return ['chat.messages.set', { patches: params.messages,
      options: params.options, opId: params.opId, expectedRevision: params.expectedRevision }];
    case 'chat.create': return ['chat.messages.create', { drafts: params.messages,
      options: params.options, opId: params.opId, expectedRevision: params.expectedRevision }];
    case 'chat.delete': return ['chat.messages.delete', { message_ids: params.message_ids,
      options: params.options, opId: params.opId, expectedRevision: params.expectedRevision }];
    case 'chat.rotate': return ['chat.messages.rotate', { begin: params.begin, middle: params.middle,
      end: params.end, options: params.options, opId: params.opId, expectedRevision: params.expectedRevision }];
    case 'vars.set': return ['vars.replace', params];
    case 'state.flush': return ['state.persist', params];
    case 'worldbook.get': return ['resource.worldbook.get', params];
    case 'worldbook.replace': return ['resource.worldbook.replace', params];
    case 'worldbook.entries': return ['resource.worldbook.entries', params];
    case 'worldbook.settings': return ['resource.worldbook.settings', params];
    case 'worldbook.character': return ['resource.worldbook.character', params];
    case 'slash.trigger': return ['commands.execute', params];
    case 'generate.start': return ['generation.start', params];
    case 'generate.raw': return ['generation.raw', params];
    case 'generate.cancel': return ['generation.cancel', params];
    case 'storage.set': return ['storage.entries.set', params];
    case 'storage.remove': return ['storage.entries.remove', params];
    case 'storage.clear': return ['storage.entries.clear', params];
    case 'storage.reset': return ['storage.entries.reset', params];
    default: return [method, params];
  }
}
// signal 属于可选 transport 参数，不序列化到 RPC；真正取消和租约验证仍由宿主负责。
async function request(method, params = {}, {signal} = {}) {
  requireCapability(method);
  if (signal?.aborted) fail('cancelled');
  const controller = typeof AbortController === 'function' ? new AbortController() : null;
  const abort = () => controller?.abort();
  if (controller) requests.add(controller);
  signal?.addEventListener('abort', abort, {once: true});
  try {
    const [nativeMethod, nativeParams] = nativeRequest(method, params);
    const result = await bridge.request(nativeMethod, clone(nativeParams), {signal: controller?.signal ?? signal});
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
    const mapped = hostError(error);
    state = clone(committed); mutation++;
    // 每次 void 写的失败都先进入持久化屏障；只有既有分类中的永久错误才毒化入口。
    pendingWriteError = pendingWriteError ?? mapped;
    fault = fault ?? mapped;
    throw fault;
  }).finally(() => { outstanding--; applyPendingSnapshot(); });
  // void API 的持久化错误由 flush、后续调用和诊断统一暴露。
  tail = pending.catch(() => {});
  return pending;
}
async function flushBarrier(persist, {signal} = {}) {
  for (;;) {
    requireLive();
    if (signal?.aborted) fail('cancelled');
    const pending = tail;
    await pending; requireLive();
    if (pending !== tail) continue;
    if (pendingWriteError) {
      const error = pendingWriteError;
      pendingWriteError = null;
      throw error;
    }
    const result = await persist({signal});
    if (pending !== tail) continue;
    if (pendingWriteError) {
      const error = pendingWriteError;
      pendingWriteError = null;
      throw error;
    }
    return result;
  }
}
async function flush({signal} = {}) {
  await flushBarrier(({signal: persistSignal}) => request('state.flush', { revision: committed.revision }, {signal: persistSignal}), {signal});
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
  requireCapability('vars.' + (reading ? 'read.' : 'write.') + type);
  if (type === 'message') {
    const latest = option.message_id === undefined || option.message_id === 'latest';
    // TH 的 latest 读取跳过隐藏消息；显式 -1 与写入则定位末楼。
    let last = -1;
    if (reading && latest) {
      for (let n = state.messages.length-1; n >= 0; n--) {
        if (!state.messages[n].is_hidden) { last = n; break; }
      }
    }
    if (reading && latest && last < 0) return { type, message_id: null };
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
function readVariables(t) {
  requireCapability('vars.read.' + t.type);
  if (t.type === 'message') {
    if (t.message_id === null) return {};
    const source = state.messages[t.message_id];
    if (!source) fail('unavailable');
    if (capabilities['vars.read.message'] === 'partial' &&
        (t.message_id !== state.context.message_id || t.swipe_id !== source.swipe_id)) fail('unsupported');
    return source.swipes_data[t.swipe_id];
  }
  const key = variableKey(t);
  if (!own(state.variables, key)) {
    // Script-owned tables start empty and are created by their first native
    // write; chat, global and character tables must exist natively.
    if (t.type === 'preset' || t.type === 'script' || t.type === 'extension') return {};
    fail('unavailable');
  }
  return state.variables[key];
}
function getVariables(option) {
  requireLive();
  const t = target(option, true);
  return clone(readVariables(t));
}
function replaceAt(variables, t) {
  requireCapability('vars.write.' + t.type);
  requireCapability('vars.set');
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
let listenerSequence = 0;
const eventListenerIds = new WeakMap();
function listenerId(listener) {
  let id = eventListenerIds.get(listener);
  if (!id) { id = 'listener-' + (++listenerSequence); eventListenerIds.set(listener, id); }
  return id;
}
const nativeEventCapable = method =>
  capabilities[method] === 'supported' || capabilities[method] === 'partial';
function subscribeNative(event, entry, order) {
  // Local listener lifecycle is always available; native cross-frame delivery
  // is advertised separately and must never be requested as an unsupported RPC.
  if (!nativeEventCapable('event.subscribe')) return;
  const params = { event, listenerId: entry.id, once: entry.once };
  if (order) params.order = order;
  request('event.subscribe', params).catch(error => { console.error(hostError(error)); });
}
function unsubscribeNative(event, entry) {
  if (!nativeEventCapable('event.unsubscribe')) return;
  void request('event.unsubscribe', { event, listenerId: entry.id }).catch(() => {});
}
function eventOn(type, listener, once = false, order) {
  requireCapability('events.local');
  if (typeof type !== 'string' || !type || typeof listener !== 'function') fail('invalid');
  if (typeof once !== 'boolean' || (order !== undefined && order !== 'first' && order !== 'last')) fail('invalid');
  const entries = listeners.get(type) ?? [];
  if (!entries.some(entry => entry.listener === listener)) {
    const entry = { listener, once, id: listenerId(listener) };
    if (order === 'first') entries.unshift(entry); else entries.push(entry);
    listeners.set(type, entries);
    subscribeNative(type, entry, order);
  }
  return { stop: () => eventRemoveListener(type, listener) };
}
function eventOnce(type, listener) { return eventOn(type, listener, true); }
function reorderListener(type, listener, first) {
  const entries = listeners.get(type) ?? [];
  const found = entries.find(entry => entry.listener === listener);
  if (!found) return eventOn(type, listener, false, first ? 'first' : 'last');
  const at = entries.indexOf(found);
  entries.splice(at, 1);
  if (first) entries.unshift(found); else entries.push(found);
  subscribeNative(type, found, first ? 'first' : 'last');
  return { stop: () => eventRemoveListener(type, listener) };
}
function eventMakeFirst(type, listener) { return reorderListener(type, listener, true); }
function eventMakeLast(type, listener) { return reorderListener(type, listener, false); }
function eventRemoveListener(type, listener, notify = true) {
  const existing = listeners.get(type) ?? [];
  const removed = existing.filter(entry => entry.listener === listener);
  const entries = existing.filter(entry => entry.listener !== listener);
  if (entries.length) listeners.set(type, entries); else listeners.delete(type);
  if (notify) for (const entry of removed) unsubscribeNative(type, entry);
}
function eventClearAll() { for (const type of [...listeners.keys()]) eventClearEvent(type); }
function eventClearEvent(type) {
  for (const entry of [...(listeners.get(type) ?? [])]) eventRemoveListener(type, entry.listener);
}
function eventClearListener(listener) {
  for (const type of [...listeners.keys()]) eventRemoveListener(type, listener);
}
function clearChatScopedState(type) {
  if (type === 'chat_id_changed') { prompts.clear(); reservations.clear(); }
}
async function dispatch(type, args, wait) {
  if (closed) return;
  clearChatScopedState(type);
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
// Author emits cross the native event adapter, which targets the emitting
// document and returns each delivery through eventDelivery. Calling the local
// listeners here as well would double-deliver, so the adapter is authoritative.
// eventEmit 返回可 await 的入队确认；eventEmitAndWait 等待监听器投递完成。
// 两者均按 TavernHelper/JS-Slash-Runner 公共签名解析为 Promise<void>，不泄漏宿主回执 DTO。
async function eventEmit(type, ...args) {
  requireAuthorEvent(type);
  await request('event.emit', { event: type, args });
}
async function eventEmitAndWait(type, ...args) {
  requireAuthorEvent(type);
  await request('event.emitAndWait', { event: type, args });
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
// Native -> script delivery used by ChatCardEventAdapter. The adapter sends
// only {eventId,event,listenerId,args} in the script payload and expects exactly
// one event.ack for that eventId. Unknown listener or thrown callback is acked
// false; no local lifecycle event can be manufactured through this entry point.
function eventDelivery(packet) {
  requireLive();
  const delivery = record(packet);
  const eventId = delivery.eventId, event = delivery.event;
  clearChatScopedState(event);
  const target = delivery.listenerId, args = delivery.args;
  if (typeof eventId !== 'string' || !eventId || eventId.length > 128 ||
      typeof event !== 'string' || !event ||
      typeof target !== 'string' || !target ||
      !Array.isArray(args)) fail('invalid');
  const entry = (listeners.get(event) ?? []).find(item => item.id === target);
  let ok = false;
  const ack = () => { void request('event.ack', { eventId, ok }).catch(() => {}); };
  if (!entry) { ack(); return false; }
  if (entry.once) eventRemoveListener(event, entry.listener, false);
  try {
    const result = entry.listener(...args);
    if (result && typeof result.then === 'function') {
      return result.then(
        () => { ok = true; ack(); return true; },
        error => { console.error(error); ack(); return false; },
      );
    }
    ok = true;
    ack();
    return true;
  } catch (error) {
    console.error(error);
    ack();
    return false;
  }
}
window.__nyxCompatEventDelivery = eventDelivery;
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
    // Keep one-shot registrations until the host accepts the generation request;
    // cancellation or failed transport must not consume a prompt.
    const result = await request(method, { config: { ...config, injects: [...(Array.isArray(config.injects) ? config.injects : []), ...injected] } }, {signal: controller?.signal});
    consumed.forEach(entry => { if (prompts.get(entry.id) === entry) prompts.delete(entry.id); });
    // STARTED/ENDED 只能由真实宿主生命周期推送，发出请求不等于已开始生成。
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
  const visible = scope => ['supported','partial'].includes(capabilities['vars.read.' + scope]) ? readVariables({type: scope}) : {};
  const vars = Object.assign({}, visible('global'), visible('character'), visible('chat'));
  const known = { user: state.context.userName ?? '', char: state.context.characterName ?? '',
    lastMessageId: String(state.messages.length-1), ...(state.context.macros ?? {}) };
  return text.replace(/\{\{(getvar|getglobalvar)::([^{}]+)\}\}|\{\{([^{}]+)\}\}/gi, (whole, kind, path, name) => {
    if (kind) {
      let value = kind.toLowerCase() === 'getglobalvar' ? visible('global') : vars;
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
// 世界书 JSON 在复制前计量，不执行自定义 getter/toJSON，也不接受循环或非 JSON 数据。
function worldbookJson(input, maxBytes = 256 * 1024, maxNodes = 8192) {
  const pageBytes = maxBytes, encoder = new TextEncoder(), ancestors = new Set();
  let nodes = 0, usedBytes = 0;
  const charge = value => {
    usedBytes += encoder.encode(JSON.stringify(value)).length;
    if (usedBytes > pageBytes) fail('limit');
  };
  function copy(value, depth) {
    if (++nodes > maxNodes || depth > 24) fail('limit');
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
    if (array && (value.length > maxNodes || keys.length !== value.length + 1 ||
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
  const result = copy(input, 0);
  if (encoder.encode(JSON.stringify(result)).length > pageBytes) fail('limit');
  return result;
}
function worldbookReply(input, keys) {
  const reply = worldbookJson(input);
  if (!reply || typeof reply !== 'object' || Array.isArray(reply) ||
      Object.keys(reply).length !== keys.length || keys.some(key => !own(reply,key))) fail('invalid');
  return reply;
}
function worldbookPage(input) {
  return worldbookReply(input, ['entries','nextOffset','total','revision']);
}
function freezeWorldbook(value) {
  if (value && typeof value === 'object') {
    Object.values(value).forEach(freezeWorldbook);
    Object.freeze(value);
  }
  return value;
}
const worldbookReads = new WeakMap(), worldbookEntryReads = new WeakMap();
// 两种公开读取都聚合宿主分页；legacy 游标及 total 对应宿主过滤后的固定列表。
// 修订与原始条目仅在桥内冻结，作者始终拿到可修改的完整数组。
async function readWorldbook(name, method = 'worldbook.get', options = {}) {
  requireCapability(method);
  if (!validWorldbookName(name)) fail('invalid');
  options = worldbookJson(options, 64 * 1024, 2048);
  if (!options || typeof options !== 'object' || Array.isArray(options)) fail('invalid');
  const before = method === 'worldbook.get' || state.context.worldbooks !== undefined
    ? freezeWorldbook(clone(selectedWorldbooks(method))) : null;
  if (before && !before.names.includes(name)) fail('unavailable');
  const entries = [], uids = new Set(), encoder = new TextEncoder();
  let offset = 0, revision, total, bytes = 2;
  const checkSelection = () => {
    requireLive();
    if (before && !sameJson(before, selectedWorldbooks(method))) fail('stale');
  };
  // 每页至少前进一个 UID；1000 条总限自然约束页数，不因小页另行截断完整书。
  for (let count = 0; count <= 1000; count++) {
    checkSelection();
    const params = {name, ...(method === 'worldbook.entries' ? {options} : {}),
      offset, ...(revision === undefined ? {} : {revision})};
    const page = worldbookPage(await request(method, params));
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
    if (page.nextOffset === null) return Object.freeze({name, method,
      options: freezeWorldbook(options), entries: freezeWorldbook(entries), revision, checkSelection});
    offset = page.nextOffset;
  }
  fail('limit');
}
function exposeWorldbookRead(snapshot) {
  const entries = clone(snapshot.entries);
  worldbookReads.set(entries, snapshot);
  snapshot.entries.forEach((entry,index) => worldbookEntryReads.set(entries[index], {snapshot,index}));
  return entries;
}
async function getWorldbook(name) {
  return exposeWorldbookRead(await readWorldbook(name));
}
async function getLorebookEntries(name, options = {}) {
  return exposeWorldbookRead(await readWorldbook(name, 'worldbook.entries', options));
}
function getGlobalWorldbookNames() {
  requireCapability('getGlobalWorldbookNames');
  return request('worldbook.globalNames', {}).then(result => {
    if (!result || !Array.isArray(result.names) || result.names.some(name => !validWorldbookName(name)) || new Set(result.names).size !== result.names.length) fail('invalid');
    return clone(result.names);
  });
}
function normalizeWorldbookPosition(pos) {
  if (typeof pos === 'string') {
    if (pos.startsWith('at_depth_as_')) {
      const role = pos.slice('at_depth_as_'.length) || 'system';
      return { type: 'at_depth', role };
    }
    return { type: pos };
  }
  return pos && typeof pos === 'object' ? clone(pos) : pos;
}
const worldbookFieldShape = Object.freeze({
  name: true, content: true, enabled: true, probability: true,
  strategy: {type: true, keys: true, keys_secondary: {keys: true, logic: true}, scan_depth: true},
  position: {type: true, role: true, depth: true, order: true},
  recursion: {prevent_incoming: true, prevent_outgoing: true, delay_until: true},
  effect: {sticky: true, cooldown: true, delay: true},
});
const worldbookFieldAliases = Object.freeze({
  comment: ['name'], keys: ['strategy','keys'], key: ['strategy','keys'],
  type: ['strategy','type'], constant: ['strategy','type'],
  filters: ['strategy','keys_secondary','keys'], filter: ['strategy','keys_secondary','keys'],
  logic: ['strategy','keys_secondary','logic'], scan_depth: ['strategy','scan_depth'],
  depth: ['position','depth'], order: ['position','order'],
  exclude_recursion: ['recursion','prevent_incoming'], prevent_recursion: ['recursion','prevent_outgoing'],
  delay_until_recursion: ['recursion','delay_until'],
  sticky: ['effect','sticky'], cooldown: ['effect','cooldown'], delay: ['effect','delay'],
});
function worldbookAliasValue(key, value) {
  if (key === 'constant') {
    if (typeof value !== 'boolean') fail('invalid');
    return value ? 'constant' : 'selective';
  }
  if (key === 'delay_until_recursion') return value === false ? null : value === true ? 1 : value;
  if (['sticky','cooldown','delay'].includes(key) && value === 0) return null;
  return value;
}
function worldbookValueAt(value, path) {
  for (const key of path) value = value && typeof value === 'object' && own(value,key) ? value[key] : undefined;
  return value;
}
function putWorldbookField(target, path, value) {
  let parent = target;
  for (const key of path.slice(0,-1)) parent = parent[key] ??= {};
  const key = path[path.length-1];
  if (own(parent,key) && !sameJson(parent[key],value)) fail('invalid');
  parent[key] = value;
}
// legacy 字段只用于映射已有值；未投影的原始模型字段仍由宿主保留，不能在这里重建。
function canonicalWorldbookEntry(entry) {
  const result = {};
  for (const key of Object.keys(worldbookFieldShape)) {
    if (own(entry,key)) result[key] = key === 'position'
      ? normalizeWorldbookPosition(entry[key]) : clone(entry[key]);
  }
  if (!own(result,'name') && own(entry,'comment')) result.name = entry.comment;
  for (const [key,path] of Object.entries(worldbookFieldAliases)) {
    if (!own(entry,key) || key === 'comment' || (key === 'depth' && entry[key] === null) ||
        worldbookValueAt(result,path) !== undefined) continue;
    putWorldbookField(result,path,worldbookAliasValue(key,entry[key]));
  }
  return result;
}
function compactWorldbookEntry(entry, before) {
  const baseline = canonicalWorldbookEntry(before), out = {uid: before.uid};
  const add = (path, value) => {
    if (!sameJson(value,worldbookValueAt(baseline,path))) putWorldbookField(out,path,value);
  };
  const fields = (value, shape, path) => {
    if (!value || typeof value !== 'object' || Array.isArray(value)) fail('invalid');
    for (const [key,item] of Object.entries(value)) {
      const at = [...path,key];
      if (sameJson(item,worldbookValueAt(baseline,at))) continue;
      if (!own(shape,key)) fail('unsupported');
      if (shape[key] === true) add(at,item); else fields(item,shape[key],at);
    }
  };
  for (const [key,value] of Object.entries(entry)) {
    if (key === 'uid' || (own(before,key) && sameJson(value,before[key]))) continue;
    if (own(worldbookFieldAliases,key)) {
      add(worldbookFieldAliases[key],worldbookAliasValue(key,value));
    } else if (own(worldbookFieldShape,key)) {
      if (worldbookFieldShape[key] === true) add([key],value);
      else fields(key === 'position' ? normalizeWorldbookPosition(value) : value, worldbookFieldShape[key], [key]);
    } else fail('unsupported');
  }
  return out;
}
function copyWorldbookEntries(input) {
  if (!Array.isArray(input)) fail('invalid');
  if (input.length > 1000) fail('limit');
  const encoder = new TextEncoder(), entries = [], uids = new Set();
  let bytes = 2;
  for (const value of input) {
    const entry = worldbookJson(value);
    if (!entry || typeof entry !== 'object' || Array.isArray(entry) ||
        !Number.isSafeInteger(entry.uid) || entry.uid < 0 || uids.has(entry.uid)) fail('invalid');
    bytes += encoder.encode(JSON.stringify(entry)).length + (entries.length ? 1 : 0);
    if (bytes > 8 * 1024 * 1024) fail('limit');
    uids.add(entry.uid); entries.push(entry);
  }
  return entries;
}
// 真实卡的新增模板只放行这些确定的中性默认值，非默认元数据不能静默丢弃。
const worldbookCreateDefaults = Object.freeze({
  group: '', ignoreBudget: false, matchWholeWords: null, caseSensitive: null,
  useGroupScoring: null, addMemo: true, automationId: '', outletName: '',
  characterFilter: {isExclude: false, names: [], tags: []}, triggers: [],
  groupOverride: false, groupWeight: 100, matchCharacterDepthPrompt: false,
  matchCharacterDescription: false, matchCharacterPersonality: false, matchCreatorNotes: false,
  matchPersonaDescription: false, matchScenario: false,
});
function worldbookCreateEntry(entry) {
  if (typeof entry.name !== 'string' || typeof entry.content !== 'string') fail('invalid');
  const input = {...entry};
  for (const [key,value] of Object.entries(worldbookCreateDefaults)) {
    if (!own(input,key)) continue;
    if (!sameJson(input[key],value)) fail('unsupported');
    delete input[key];
  }
  for (const [key,target] of [['excludeRecursion','prevent_incoming'],['preventRecursion','prevent_outgoing']]) {
    if (!own(input,key)) continue;
    if (typeof input[key] !== 'boolean') fail('invalid');
    const recursion = input.recursion ??= {};
    if (!recursion || typeof recursion !== 'object' || Array.isArray(recursion)) fail('invalid');
    if (own(recursion,target) && recursion[target] !== input[key]) fail('invalid');
    input.recursion = {...recursion,[target]: input[key]};
    delete input[key];
  }
  const {uid,...create} = compactWorldbookEntry(input,{uid: entry.uid});
  return {uid,create};
}
function worldbookPatches(before, entries) {
  entries = copyWorldbookEntries(entries);
  const length = before.entries.length;
  if (entries.length < length || before.entries.some((entry,index) => entry.uid !== entries[index].uid)) fail('unsupported');
  const patches = entries.slice(0,length).map((entry,index) => compactWorldbookEntry(entry,before.entries[index]))
    .filter(patch => Object.keys(patch).length > 1);
  let maxUid = before.entries.reduce((max,entry) => Math.max(max,entry.uid),-1);
  // 旧序列必须完整保留；仅尾部附加严格递增且不冲突的新 UID。
  for (const entry of entries.slice(length)) {
    if (entry.uid <= maxUid) fail('unsupported');
    patches.push(worldbookCreateEntry(entry)); maxUid = entry.uid;
  }
  if (patches.length > 1000 || new TextEncoder().encode(JSON.stringify(patches)).length > 8 * 1024 * 1024) fail('limit');
  return patches;
}
// 每包为 Native 256 KiB/8192 节点硬限留出完整信封余量；不以整本大小代替单包计量。
function worldbookWire(params) {
  return worldbookJson(params, 192 * 1024 - 4096, 7000 - 64);
}
function worldbookPatchChunks(patches) {
  const chunks = [], transaction = 'x'.repeat(256);
  let chunk = [], offset = 0;
  for (const patch of patches) {
    const candidate = [...chunk,patch];
    try {
      worldbookWire({v: 1, stage: 'append', transaction, offset, patches: candidate});
      chunk = candidate;
    } catch (error) {
      if (error.code !== 'limit' || !chunk.length) throw error;
      chunks.push(chunk); offset += chunk.length; chunk = [patch];
      // 单条大文本不可拆成几次真实 replace；需宿主另行提供字段文本暂存分片协议。
      worldbookWire({v: 1, stage: 'append', transaction, offset, patches: chunk});
    }
  }
  if (chunk.length) chunks.push(chunk);
  return chunks;
}
async function commitWorldbook(before, entries) {
  requireCapability('worldbook.replace');
  before.checkSelection();
  const patches = worldbookPatches(before,entries), chunks = worldbookPatchChunks(patches);
  if (chunks.length > 256) fail('limit');
  if (!patches.length) return false;
  let transaction, committed = false;
  try {
    const started = worldbookReply(await request('worldbook.replace', worldbookWire({
      v: 1, stage: 'begin', name: before.name, revision: before.revision, total: patches.length,
    })), ['transaction']);
    if (typeof started.transaction === 'string' && started.transaction.length > 0 &&
        started.transaction.length <= 256 && !started.transaction.includes('\u0000')) transaction = started.transaction;
    if (!transaction) fail('invalid');
    let offset = 0;
    for (const chunk of chunks) {
      before.checkSelection();
      const appended = worldbookReply(await request('worldbook.replace', worldbookWire({
        v: 1, stage: 'append', transaction, offset, patches: chunk,
      })), ['nextOffset']);
      if (!Number.isSafeInteger(appended.nextOffset) || appended.nextOffset !== offset + chunk.length) fail('invalid');
      offset = appended.nextOffset;
    }
    before.checkSelection();
    const result = worldbookReply(await request('worldbook.replace', worldbookWire({
      v: 1, stage: 'commit', transaction,
    })), ['updated']);
    if (typeof result.updated !== 'boolean') fail('invalid');
    committed = true;
    return result.updated;
  } finally {
    if (transaction && !committed) {
      try {
        const aborted = worldbookReply(await request('worldbook.replace', worldbookWire({v: 1, stage: 'abort', transaction})), ['aborted']);
        if (typeof aborted.aborted !== 'boolean') fail('invalid');
      } catch (_) { /* 原始失败优先；宿主还负责租约撤销后的暂存清理。 */ }
    }
  }
}
let worldbookTail = Promise.resolve();
function worldbookMutation(work) {
  requireCapability('worldbook.replace');
  const pending = worldbookTail.then(() => { requireLive(); return work(); });
  worldbookTail = pending.catch(() => {});
  return pending;
}
function replaceWorldbookEntries(name, entries, method) {
  requireCapability('worldbook.replace');
  if (!validWorldbookName(name) || !Array.isArray(entries)) fail('invalid');
  const remembered = worldbookReads.get(entries), frozen = copyWorldbookEntries(entries);
  let baseline = remembered;
  if (!baseline && frozen.length) {
    const markers = entries.map(entry => worldbookEntryReads.get(entry)).filter(Boolean);
    const sources = new Set(markers.map(marker => marker.snapshot));
    if (sources.size > 1) fail('stale');
    const sourceSnapshot = sources.values().next().value;
    if (sourceSnapshot) {
      if (sourceSnapshot.name !== name) fail('stale');
      baseline = sourceSnapshot;
      for (let index = 0; index < baseline.entries.length; index++) {
        const marker = worldbookEntryReads.get(entries[index]);
        if (!marker || marker.snapshot !== baseline || marker.index !== index ||
            frozen[index]?.uid !== baseline.entries[index].uid) fail('stale');
      }
    }
  }
  if (baseline && (baseline.name !== name ||
      (baseline.method === 'worldbook.entries' && baseline.options.filter !== undefined &&
       baseline.options.filter !== 'none'))) fail('unsupported');
  return worldbookMutation(async () => {
    const before = baseline ?? await readWorldbook(name,method);
    await commitWorldbook(before,frozen);
  });
}
async function replaceWorldbook(name, entries, options) {
  await replaceWorldbookEntries(name,entries,'worldbook.get');
}
function updateWorldbookEntries(name, updater, method) {
  requireCapability('worldbook.replace');
  if (!validWorldbookName(name) || typeof updater !== 'function') fail('invalid');
  return worldbookMutation(async () => {
    const before = await readWorldbook(name,method);
    const updated = await updater(clone(before.entries));
    await commitWorldbook(before,updated);
    return exposeWorldbookRead(await readWorldbook(name,method));
  });
}
async function updateWorldbookWith(name, updater, options) {
  return updateWorldbookEntries(name,updater,'worldbook.get');
}
function getCurrentCharPrimaryLorebook() {
  try { return getCharWorldbookNames('current').primary ?? null; } catch (_) { return null; }
}
async function setLorebookEntries(name, patches) {
  requireCapability('worldbook.replace');
  if (!validWorldbookName(name)) fail('invalid');
  const frozen = copyWorldbookEntries(patches);
  const byUid = new Map(frozen.map(patch => [patch.uid,patch]));
  return updateWorldbookEntries(name, current => {
    // 未知 UID 不能被忽略并声称写入成功；结构变更需要独立宿主契约。
    if (frozen.some(patch => !current.some(entry => entry.uid === patch.uid))) fail('unsupported');
    return current.map(entry => {
      const patch = byUid.get(entry.uid);
      if (!patch) return entry;
      const next = {...entry,...patch};
      for (const key of ['strategy','position','recursion','effect']) {
        if (patch[key] && typeof patch[key] === 'object' && !Array.isArray(patch[key]) &&
            entry[key] && typeof entry[key] === 'object' && !Array.isArray(entry[key])) {
          next[key] = merge(clone(entry[key]),patch[key]);
        }
      }
      return next;
    });
  }, 'worldbook.entries');
}
async function appendWorldbookEntries(name, newEntries, method) {
  requireCapability('worldbook.replace');
  if (!validWorldbookName(name) || !Array.isArray(newEntries)) fail('invalid');
  if (newEntries.length > 1000) fail('limit');
  const drafts = newEntries.map(entry => worldbookJson(entry));
  if (drafts.some(entry => !entry || typeof entry !== 'object' || Array.isArray(entry))) fail('invalid');
  if (new TextEncoder().encode(JSON.stringify(drafts)).length > 8 * 1024 * 1024) fail('limit');
  const createdUids = [];
  const worldbook = await updateWorldbookEntries(name, current => {
    let uid = current.reduce((max,entry) => Math.max(max,entry.uid),-1);
    const created = drafts.map(entry => {
      if (!Number.isSafeInteger(++uid)) fail('limit');
      createdUids.push(uid);
      return {...entry,uid};
    });
    return [...current,...created];
  }, method);
  return {worldbook, new_entries: worldbook.filter(entry => createdUids.includes(entry.uid))};
}
async function createLorebookEntries(name, newEntries) {
  const result = await appendWorldbookEntries(name,newEntries,'worldbook.entries');
  return {entries: result.worldbook, new_uids: result.new_entries.map(entry => entry.uid)};
}
async function createLorebookEntry(name, fieldValues) {
  const result = await createLorebookEntries(name, [fieldValues ?? {}]);
  return result.new_uids[0] ?? 0;
}
async function deleteLorebookEntries(name, uids) {
  requireCapability('worldbook.replace');
  if (!validWorldbookName(name) || !Array.isArray(uids) ||
      uids.some(uid => !Number.isSafeInteger(uid) || uid < 0)) fail('invalid');
  const targets = new Set(uids), current = await getLorebookEntries(name);
  if (current.some(entry => targets.has(entry.uid))) fail('unsupported');
  return {entries: current, delete_occurred: false};
}
async function deleteLorebookEntry(name, uid) {
  const result = await deleteLorebookEntries(name, [uid]);
  return result.delete_occurred;
}
async function replaceLorebookEntries(name, entries) {
  await replaceWorldbookEntries(name,entries,'worldbook.entries');
}
async function updateLorebookEntriesWith(name, updater) {
  return updateWorldbookEntries(name,updater,'worldbook.entries');
}
async function createWorldbookEntries(name, newEntries, options) {
  return appendWorldbookEntries(name,newEntries,'worldbook.get');
}
async function deleteWorldbookEntries(name, predicate) {
  requireCapability('worldbook.replace');
  if (typeof predicate !== 'function') fail('invalid');
  const current = await getWorldbook(name), deleted = current.filter(entry => predicate(clone(entry)));
  // 删除/重排必须有明确宿主 UID 结构写能力，不能被字段差量静默丢弃。
  if (deleted.length) fail('unsupported');
  return {worldbook: current, deleted_entries: []};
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
  requireCapability('vars.read');
  const merged = {};
  for (const scope of ['global', 'character', 'chat']) {
    const capability = 'vars.read.' + scope;
    if (capabilities[capability] === 'unsupported' || capabilities[capability] === 'unknown') continue;
    if (!own(state.variables, scope)) fail('unavailable');
    merge(merged, clone(readVariables({type: scope})));
  }
  if (capabilities['vars.read.message'] !== 'unsupported' && capabilities['vars.read.message'] !== 'unknown') {
    const last = (() => { for (let i = state.messages.length - 1; i >= 0; i--) if (!state.messages[i].is_hidden) return i; return -1; })();
    const readable = capabilities['vars.read.message'] !== 'partial' || last === state.context.message_id;
    if (last >= 0 && readable) merge(merged, clone(readVariables({type: 'message', message_id: last, swipe_id: state.messages[last].swipe_id})));
  }
  return merged;
};
// 角色查询只使用 native 授权投影或当前快照，不合成假角色卡。
const getCurrentCharacterName = () => {
  requireCapability('getCurrentCharacterName');
  if (typeof state.context.characterName !== 'string') fail('unavailable');
  return state.context.characterName;
};
const getCurrentCharacterId = () => {
  requireCapability('getCurrentCharacterId');
  if (typeof state.context.characterId !== 'string') fail('unavailable');
  return state.context.characterId;
};
function getCharData(name = 'current') {
  requireCapability('getCharData');
  if (name !== 'current' && name !== state.context.characterName && name !== state.context.characterId) return null;
  const data = state.context.characterData;
  if (!data || typeof data !== 'object') fail('unavailable');
  return clone(data);
}
function getHostVersion(name, key) {
  requireCapability(name);
  const value = state.context.versions?.[key];
  if (typeof value !== 'string' || !value) fail('unavailable');
  return value;
}
const api = {
  getTavernHelperVersion: () => { requireCapability('getTavernHelperVersion'); return config.version; },
  getFrontendVersion: () => getHostVersion('getFrontendVersion', 'frontend'),
  getTavernVersion: () => getHostVersion('getTavernVersion', 'tavern'),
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
  getLorebookEntries,
  getLorebookSettings: () => request('worldbook.settings'),
  getCharLorebooks: (options = {}) => request('worldbook.character',{ options }),
  getLorebooks: getWorldbookNames,
  getCurrentCharPrimaryLorebook,
  getChatLorebook: () => getChatWorldbookName('current'),
  setLorebookEntries, createLorebookEntries, createLorebookEntry,
  deleteLorebookEntries, deleteLorebookEntry, replaceLorebookEntries,
  updateLorebookEntriesWith, updatelorebookEntriesWith: updateLorebookEntriesWith,
  getWorldbookNames, getCharWorldbookNames, getChatWorldbookName, getWorldbook,
  getGlobalWorldbookNames,
  replaceWorldbook, updateWorldbookWith, createWorldbookEntries, deleteWorldbookEntries,
  getLastMessageId: () => state.messages.length-1,
  getCurrentMessageId: () => state.context.message_id ?? fail('unavailable'),
  getIframeName: () => 'TH-message--' + (state.context.message_id ?? fail('unavailable')) + '--0',
  getMessageId: name => {
    const parts = String(name ?? '').split('--');
    const id = Number(parts[1]);
    if (parts[0] !== 'TH-message' || !parts[1] || !Number.isSafeInteger(id) || id < 0) fail('invalid');
    return id;
  },
  getScriptId: () => state.context.script_id ?? fail('unavailable'),
  errorCatched: fn => (...args) => { try { return fn(...args); } catch (e) { console.error(e); } },
};
// 能力门禁由每个实现自己声明（读变量按 scope、生成按 generate.*），
// 不在入口统一包裹：本地 getter 的数据缺失要报 unavailable，而不是把方法判为不存在。
Object.assign(window, api);
window.TavernHelper = Object.assign(window.TavernHelper ?? {}, api);
// 原生卡脚本入口：新卡直接按原生方法名调用，旧酒馆卡继续走上方的 TavernHelper 兼容面。
// 两条路共用同一个原生 dispatcher、能力表和请求租约，不存在第二套业务状态。
const nyxMethods = Object.freeze(new Set([
  'state.persist','chat.messages.set','chat.messages.create','chat.messages.delete','chat.messages.rotate',
  'vars.replace','resource.worldbook.get','resource.worldbook.replace','resource.worldbook.entries',
  'resource.worldbook.settings','resource.worldbook.character','resource.worldbook.names',
  'resource.worldbook.characterNames','resource.worldbook.chatName','resource.worldbook.globalNames',
  'commands.execute','generation.start','generation.raw','generation.cancel',
  'storage.entries.set','storage.entries.remove','storage.entries.clear','storage.entries.reset',
  'event.subscribe','event.unsubscribe','event.emit','event.emitAndWait','event.ack',
]));
const nyxSupports = method => typeof method === 'string' && nyxMethods.has(method) &&
  own(nativeCapabilities, method) && nativeCapabilities[method] !== false;
const nyxCall = (method, params = {}, options = {}) => {
  requireLive();
  if (!nyxSupports(method)) fail('unsupported');
  return bridge.request(method, clone(record(params)), options);
};
const nyx = Object.freeze({
  apiVersion: '1.0.0',
  protocol: config.abi,
  get capabilities() { return nativeCapabilities; },
  supports: nyxSupports,
  call: nyxCall,
  flush: (options = {}) => flushBarrier(
    ({signal: persistSignal}) => nyxCall('state.persist', {revision: committed.revision}, {signal: persistSignal}),
    options,
  ),
});
window.Nyx = nyx;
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
  let activeEffectScope = null;
  const effectScope = () => {
    const cleanups = [];
    const scope = {
      active: true,
      run(fn) {
        if (!scope.active) return undefined;
        const prev = activeEffectScope;
        activeEffectScope = scope;
        try { return fn(); } finally { activeEffectScope = prev; }
      },
      stop() {
        if (!scope.active) return;
        scope.active = false;
        for (const fn of cleanups) { try { fn(); } catch (_) {} }
        cleanups.length = 0;
      },
      _cleanups: cleanups,
    };
    return scope;
  };
  const getCurrentScope = () => activeEffectScope;
  const onScopeDispose = fn => { if (activeEffectScope && typeof fn === 'function') activeEffectScope._cleanups.push(fn); };
  window.Vue = {
    version: '3.4.0-nyx-stub',
    ref: makeRef,
    shallowRef: makeRef,
    reactive: v => v && typeof v === 'object' ? v : {},
    shallowReactive: v => v && typeof v === 'object' ? v : {},
    readonly: v => v,
    markRaw: v => v,
    toRaw: v => v,
    isReactive: () => false,
    isReadonly: () => false,
    isProxy: () => false,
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
    createVNode: () => null,
    Text: Symbol('Text'),
    Fragment: Symbol('Fragment'),
    getCurrentInstance: () => null,
    hasInjectionContext: () => false,
    effectScope,
    getCurrentScope,
    onScopeDispose,
    onMounted: noop,
    onUnmounted: noop,
    onBeforeUnmount: noop,
    onUpdated: noop,
    provide: noop,
    inject: (_, d) => d,
  };
  fallbackVue = window.Vue;
}
if (!window.YAML) {
  window.YAML = {
    parse: text => {
      if (typeof text !== 'string' || !text.trim()) return undefined;
      try { return JSON.parse(text); } catch (_) { return undefined; }
    },
    stringify: value => JSON.stringify(value),
  };
}
if (!window._) {
  const toPath = p => Array.isArray(p) ? p.map(String) : String(p ?? '').replace(/\[(?:(\d+)|["']([^"']+)["'])\]/g, (_, n, k) => '.' + (n ?? k)).split('.').filter(Boolean);
  const wrapChain = val => ({
    entries: () => wrapChain(val && typeof val === 'object' ? Object.entries(val) : []),
    keys: () => wrapChain(val && typeof val === 'object' ? Object.keys(val) : []),
    values: () => wrapChain(val && typeof val === 'object' ? Object.values(val) : []),
    take: n => wrapChain(Array.isArray(val) ? val.slice(0, Math.max(0, Number(n) || 0)) : []),
    takeRight: n => wrapChain(Array.isArray(val) ? val.slice(Math.max(0, val.length - Math.max(0, Number(n) || 0))) : []),
    slice: (a, b) => wrapChain(Array.isArray(val) ? val.slice(a, b) : []),
    map: fn => wrapChain(Array.isArray(val) ? val.map(fn) : []),
    mapValues: fn => wrapChain(val && typeof val === 'object' && !Array.isArray(val) ? Object.fromEntries(Object.entries(val).map(([k, v]) => [k, typeof fn === 'function' ? fn(v, k, val) : v?.[fn]])) : {}),
    pickBy: fn => wrapChain(val && typeof val === 'object' && !Array.isArray(val) ? Object.fromEntries(Object.entries(val).filter(([k, v]) => typeof fn === 'function' ? fn(v, k) : Boolean(v))) : {}),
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
    takeRight: (arr, n = 1) => (Array.isArray(arr) ? arr.slice(Math.max(0, arr.length - Math.max(0, Number(n) || 0))) : []),
    mapValues: (obj, fn) => (obj && typeof obj === 'object' && !Array.isArray(obj) ? Object.fromEntries(Object.entries(obj).map(([k, v]) => [k, typeof fn === 'function' ? fn(v, k, obj) : v?.[fn]])) : {}),
    pickBy: (obj, fn) => (obj && typeof obj === 'object' && !Array.isArray(obj) ? Object.fromEntries(Object.entries(obj).filter(([k, v]) => typeof fn === 'function' ? fn(v, k) : Boolean(v))) : {}),
    cloneDeep: value => value === undefined ? undefined : clone(value),
    merge: (target, ...sources) => { for (const src of sources) if (src && typeof src === 'object') merge(target, src); return target; },
    isEqual: sameJson,
    isPlainObject: v => Boolean(v) && typeof v === 'object' && !Array.isArray(v),
    isArray: Array.isArray,
    isEmpty: v => v == null || (typeof v === 'string' || Array.isArray(v) ? v.length === 0 : typeof v === 'object' ? Object.keys(v).length === 0 : false),
    debounce(fn, wait = 0) { let t; return function(...a) { if (typeof fn !== 'function') return undefined; clearTimeout(t); t = setTimeout(() => fn.apply(this, a), wait); }; },
    throttle(fn, wait = 0) { let last = 0, t; return function(...a) { if (typeof fn !== 'function') return undefined; const now = Date.now(), rem = wait - (now - last); if (rem <= 0) { clearTimeout(t); t = null; last = now; return fn.apply(this, a); } if (!t) t = setTimeout(() => { t = null; last = Date.now(); fn.apply(this, a); }, rem); }; },
    once(fn) { let called = false, res; return function(...a) { if (!called && typeof fn === 'function') { called = true; res = fn.apply(this, a); } return res; }; },
    noop() {},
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
      nullish: () => makeSchema(v => v == null ? ok(v) : run(v)),
      default: d => makeSchema(v => v === undefined ? ok(typeof d === 'function' ? d() : clone(d)) : run(v)),
      prefault: d => makeSchema(v => v === undefined ? run(typeof d === 'function' ? d() : clone(d)) : run(v)),
      transform: fn => makeSchema(v => {
        const res = run(v);
        if (!res.success) return res;
        try { return ok(typeof fn === 'function' ? fn(res.data) : res.data); } catch (e) { return { success: false, error: e }; }
      }),
      pipe: next => makeSchema(v => {
        const res = run(v);
        if (!res.success) return res;
        return next && typeof next.safeParse === 'function' ? next.safeParse(res.data) : ok(res.data);
      }),
      refine: (fn, msg) => makeSchema(v => {
        const res = run(v);
        if (!res.success) return res;
        return typeof fn !== 'function' || fn(res.data) ? res : err(typeof msg === 'string' ? msg : 'refine failed');
      }),
      superRefine: fn => makeSchema(v => {
        const res = run(v);
        if (!res.success) return res;
        if (typeof fn === 'function') {
          let issue = null;
          fn(res.data, { addIssue: info => { issue = info?.message || 'refine failed'; } });
          if (issue) return err(issue);
        }
        return res;
      }),
      or: other => zObj.union([schema, other]),
      and: other => makeSchema(v => {
        const first = run(v);
        if (!first.success) return first;
        return other && typeof other.safeParse === 'function' ? other.safeParse(first.data) : first;
      }),
      describe: () => schema,
      trim: () => makeSchema(v => {
        const res = run(v);
        return res.success && typeof res.data === 'string' ? ok(res.data.trim()) : res;
      }),
      toLowerCase: () => makeSchema(v => {
        const res = run(v);
        return res.success && typeof res.data === 'string' ? ok(res.data.toLowerCase()) : res;
      }),
      toUpperCase: () => makeSchema(v => {
        const res = run(v);
        return res.success && typeof res.data === 'string' ? ok(res.data.toUpperCase()) : res;
      }),
      regex: () => schema,
      email: () => schema,
      url: () => schema,
      uuid: () => schema,
      startsWith: () => schema,
      endsWith: () => schema,
      includes: () => schema,
      length: () => schema,
      datetime: () => schema,
      nonoptional: () => schema,
      finite: () => schema,
      positive: () => schema,
      nonnegative: () => schema,
      negative: () => schema,
      multipleOf: () => schema,
      step: () => schema,
      loose: () => schema,
      strict: () => schema,
      passthrough: () => schema,
      catchall: () => schema,
      readonly: () => schema,
      brand: () => schema,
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
    looseObject: shape => zObj.object(shape),
    strictObject: shape => zObj.object(shape),
    prettifyError: e => String(e?.message || e || 'validation failed'),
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
    discriminatedUnion: (_k, schemas) => zObj.union(schemas),
    intersection: (a, b) => makeSchema(v => {
      const r1 = a && typeof a.safeParse === 'function' ? a.safeParse(v) : ok(v);
      if (!r1.success) return r1;
      return b && typeof b.safeParse === 'function' ? b.safeParse(r1.data) : r1;
    }),
    lazy: fn => makeSchema(v => {
      const inner = typeof fn === 'function' ? fn() : null;
      return inner && typeof inner.safeParse === 'function' ? inner.safeParse(v) : ok(v);
    }),
    function: () => makeSchema(v => typeof v === 'function' ? ok(v) : err('expected function')),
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
  let inlineModuleSeq = 0;
  const execScripts = async (nodes, target, base) => {
    for (const old of nodes) {
      requireLive();
      const type = (old.getAttribute('type') || '').trim().toLowerCase();
      if (type && !['module', 'importmap', 'text/javascript', 'application/javascript', 'text/ecmascript', 'application/ecmascript'].includes(type)) continue;
      const s = document.createElement('script');
      for (const attr of Array.from(old.attributes || [])) s.setAttribute(attr.name, attr.value);
      const src = s.getAttribute('src');
      if (src) s.setAttribute('src', absolute(src, base));
      const isModule = type === 'module';
      let modDoneKey = null;
      if (!src && isModule) {
        modDoneKey = '__nyx_mod_done_' + (++inlineModuleSeq);
        s.textContent = (old.textContent || '') + '\n;globalThis[' + JSON.stringify(modDoneKey) + ']?.();\n';
      } else if (old.textContent) {
        s.textContent = old.textContent;
      }
      // 动态 classic 脚本默认 async；逐个等待，确保依赖先于使用方执行。
      if (src && !old.hasAttribute('async')) s.async = false;
      let timer;
      let onModuleError = null;
      const loaded = new Promise((resolve, reject) => {
        if (!src && !isModule) { resolve(); return; }
        let settled = false;
        const settle = (fn, value) => {
          if (settled) return;
          settled = true;
          clearTimeout(timer);
          if (modDoneKey) { try { delete globalThis[modDoneKey]; } catch (_) {} }
          onModuleError = null;
          fn(value);
        };
        if (modDoneKey) {
          globalThis[modDoneKey] = () => settle(resolve);
          onModuleError = err => settle(reject, err);
        }
        s.addEventListener('load', () => settle(resolve), {once: true});
        s.addEventListener('error', () => settle(reject, Error('脚本或模块加载失败：' + (src || 'inline module'))), {once: true});
        timer = setTimeout(() => settle(reject, Error('脚本或模块加载超时')), 45000);
      });
      let executionError;
      const captureError = event => {
        if (event.target === window || event.error) {
          executionError = event.error || Error(event.message || '脚本执行失败');
          onModuleError?.(executionError);
        }
      };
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
                import('https://testingcf.jsdelivr.net/npm/zod@4.1.12/+esm').then(v => {
                  requireLive();
                  if (window.z === fallbackZod) {
                    const zns = v.z || v;
                    window.z = zns && zns.z ? zns : Object.assign({}, zns, v, { z: zns });
                  }
                }));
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
  abi: config.abi, compatibility: 'nyx', capabilities, capabilityDetails, api, flush, attachFrame, syncSnapshot, eventDelivery,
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
