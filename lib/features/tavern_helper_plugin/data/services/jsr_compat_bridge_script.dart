// 生成酒馆助手兼容入口，维护同步消息变量镜像并向 Nyx 宿主异步写穿。
import 'dart:convert';

import 'package:nyx/core/platform/compatibility/compatibility_method_catalog.dart';

import 'tavern_composer_script.dart';
import 'tavern_legacy_api_script.dart';
import 'tavern_shared_events_script.dart';
import 'tavern_write_coordinator_script.dart';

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
              'nativeCapabilityAliases':
                  CompatibilityMethodCatalog.capabilityAliases,
            })
            .replaceAll('<', r'\u003c')
            .replaceAll('\u2028', r'\u2028')
            .replaceAll('\u2029', r'\u2029');
    return '(function(config){"use strict";\n${TavernSharedEventsScript.source}\n${TavernComposerScript.source}\n${TavernWriteCoordinatorScript.source}\n${TavernLegacyApiScript.source}\n$_runtime\n})($config);';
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
  getTavernFile: 'file.read', uploadTavernFile: 'file.write', deleteTavernFile: 'file.delete',
  getProxyPresetNames: 'preset.proxy.names', replaceScriptInfo: 'script.info.replace',
  installExtension: 'extension.install', uninstallExtension: 'extension.uninstall',
  reinstallExtension: 'extension.reinstall', updateExtension: 'extension.update',
  getExtensionInstallationInfo: 'extension.catalog', getExtensionStatus: 'extension.catalog',
  getExtensionType: 'extension.catalog', isInstalledExtension: 'extension.catalog',
  rebindCharWorldbooks: 'worldbook.character.rebind', setCurrentCharLorebooks: 'worldbook.character.replace',
  rebindGlobalWorldbooks: 'worldbook.global.rebind',
  updateFrontendVersion: 'version.frontend.update', updateTavernHelper: 'version.helper.update',
  reloadIframe: 'compat.reload',
  getTavernHelperVersion: 'compat.version', getFrontendVersion: 'compat.version', getTavernVersion: 'context.version.tavern',
  getNyxCapabilities: 'compat.diagnostics', getNyxCapabilityDetails: 'compat.diagnostics', getNyxBridgeState: 'compat.diagnostics',
  getChatMessages: 'chat.get', setChatMessages: 'chat.set', createChatMessages: 'chat.create',
  deleteChatMessages: 'chat.delete', rotateChatMessages: 'chat.rotate',
  getVariables: 'vars.read', getAllVariables: 'vars.read', replaceVariables: 'vars.set',
  registerVariableSchema: 'vars.schema.register',
  insertOrAssignVariables: 'vars.update', insertVariables: 'vars.update', updateVariablesWith: 'vars.update', deleteVariable: 'vars.update',
  getCharData: 'character.get', getCharacter: 'character.get',
  getCharacterIds: 'character.catalog', getCharacterNames: 'character.catalog',
  getChatHistoryBrief: 'chat.history', getChatHistoryDetail: 'resource.document',
  getPersona: 'persona.get', getPreset: 'preset.get',
  getPersonaNames: 'persona.catalog', getPersonaIds: 'persona.catalog',
  getPresetNames: 'preset.catalog', createPreset: 'preset.create',
  createOrReplacePreset: 'preset.createOrReplace', replacePreset: 'preset.update',
  updatePresetWith: 'preset.update', deletePreset: 'preset.delete',
  setDefaultPreset: 'preset.default.set', loadPreset: 'preset.session.set',
  setPreset: 'preset.session.set', renamePreset: 'preset.update',
  createPersona: 'persona.create', createOrReplacePersona: 'persona.createOrReplace',
  replacePersona: 'persona.update', updatePersonaWith: 'persona.update',
  setDefaultPersona: 'persona.default.set',
  deletePersona: 'persona.delete',
  getCurrentCharacterName: 'context.characterName', getCurrentCharacterId: 'context.characterId',
  getCharAvatarPath: 'context.characterAvatar',
  getCurrentPersonaName: 'context.personaName', getCurrentPersonaId: 'context.personaId',
  getPersonaAvatarPath: 'context.personaAvatar',
  eventOn: 'events.local', eventOnce: 'events.local', eventMakeFirst: 'events.local', eventMakeLast: 'events.local',
  eventRemoveListener: 'events.local', eventClearEvent: 'events.local', eventClearListener: 'events.local', eventClearAll: 'events.local',
  eventEmit: 'events.local', eventEmitAndWait: 'events.local',
  // 按钮监听就是本页 events.local 的本地注册；按钮表读取只投影本页已授权的本地状态。
  eventOnButton: 'events.local', getAllEnabledScriptButtons: 'script.buttons.read',
  initializeGlobal: 'compat.globals', waitGlobalInitialized: 'compat.globals',
  generate: 'generate.start', generateRaw: 'generate.raw', stopGenerationById: 'generate.cancel', stopAllGeneration: 'generate.cancel',
  injectPrompts: 'prompt.inject', uninjectPrompts: 'prompt.inject',
  substitudeMacros: 'macro.substitute', substituteMacros: 'macro.substitute',
  triggerSlash: 'slash.trigger', triggerSlashWithResult: 'slash.trigger',
  getLorebookEntries: 'worldbook.entries', getLorebookSettings: 'worldbook.settings', setLorebookSettings: 'worldbook.settings.set', getCharLorebooks: 'worldbook.characterNames',
  getLorebooks: 'worldbook.names', getWorldbookNames: 'worldbook.names',
  getCurrentCharPrimaryLorebook: 'worldbook.characterNames', getCharWorldbookNames: 'worldbook.characterNames',
  getChatLorebook: 'worldbook.chatName', getChatWorldbookName: 'worldbook.chatName', getWorldbook: 'worldbook.get',
  getGlobalWorldbookNames: 'worldbook.globalNames',
  getTavernRegexes: 'regex.read', isCharacterTavernRegexesEnabled: 'regex.read',
  replaceTavernRegexes: 'regex.replace', updateTavernRegexesWith: 'regex.replace',
  importRawTavernRegex: 'regex.import',
  setLorebookEntries: 'worldbook.replace', createLorebookEntries: 'worldbook.replace', createLorebookEntry: 'worldbook.replace',
  deleteLorebookEntries: 'worldbook.replace', deleteLorebookEntry: 'worldbook.replace', replaceLorebookEntries: 'worldbook.replace',
  updateLorebookEntriesWith: 'worldbook.replace', updatelorebookEntriesWith: 'worldbook.replace',
  replaceWorldbook: 'worldbook.replace', updateWorldbookWith: 'worldbook.replace',
  createWorldbookEntries: 'worldbook.replace', deleteWorldbookEntries: 'worldbook.replace',
  createWorldbook: 'worldbook.replace', createOrReplaceWorldbook: 'worldbook.replace',
  deleteWorldbook: 'worldbook.replace', deleteLorebook: 'worldbook.replace',
  rebindChatWorldbook: 'worldbook.replace', setChatLorebook: 'worldbook.replace',
  getOrCreateChatWorldbook: 'worldbook.replace',
  getLastMessageId: 'chat.get', getCurrentMessageId: 'context.message_id', getIframeName: 'context.message_id',
  getMessageId: 'compat.frameName', getScriptId: 'context.script_id', errorCatched: 'compat.errors',
  createCharacter: 'character.create', createOrReplaceCharacter: 'character.createOrReplace',
  deleteCharacter: 'character.delete', replaceCharacter: 'character.update',
  updateCharacterWith: 'character.update', importRawCharacter: 'character.import',
  importRawChat: 'chat.import', importRawPreset: 'preset.import', importRawWorldbook: 'worldbook.import',
  getScriptInfo: 'script.info', getScriptName: 'script.name', getScriptTrees: 'script.trees',
  replaceScriptTrees: 'script.trees.replace', updateScriptTreesWith: 'script.trees.update',
  retrieveDisplayedMessage: 'message.displayed', getModelList: 'model.list',
  registerMacroLike: 'macro.like.register', unregisterMacroLike: 'macro.like.unregister',
});
const capabilityNames = [
  'file.read','file.write','file.delete','preset.proxy.names','script.info.replace',
  'extension.catalog','extension.install','extension.uninstall','extension.reinstall','extension.update',
  'worldbook.character.rebind','worldbook.character.replace','worldbook.global.rebind',
  'version.frontend.update','version.helper.update','compat.reload',
  'getTavernHelperVersion','getFrontendVersion','getTavernVersion',
  'state.flush','chat.get','chat.history','chat.draft.get','chat.draft.set','chat.set','chat.create','chat.delete','chat.rotate','vars.get','vars.read','vars.update','vars.set','vars.schema.register',
  'events.local','events.subscribe','events.unsubscribe','events.emit','events.emitAndWait',
  'event.subscribe','event.unsubscribe','event.emit','event.emitAndWait','event.ack',
  'script.buttons.read',
  'generate.start','generate.raw','generate.cancel','prompt.inject','slash.trigger',
  'worldbook.entries','worldbook.settings','worldbook.settings.set','worldbook.character','worldbook.get','worldbook.document','worldbook.replace',
  'worldbook.names','worldbook.characterNames','worldbook.chatName','worldbook.globalNames',
  'regex.format','regex.read','regex.replace','regex.import',
  'character.get','character.catalog','character.create','character.createOrReplace','character.delete','character.update','character.import',
  'chat.import','preset.import','worldbook.import','script.info','script.name','script.trees','script.trees.replace','script.trees.update',
  'message.displayed','model.list','macro.like.register','macro.like.unregister','persona.get','persona.catalog','persona.create','persona.createOrReplace','persona.update','persona.delete','persona.default.set',
  'preset.get','preset.catalog','preset.create','preset.createOrReplace','preset.update','preset.delete','preset.default.set','preset.session.set','preset.session.merge',
  'session.resources','resource.document','chat.history','settings.session.sampling','helper.version','macro.substitute',
  'compat.version','compat.diagnostics','compat.globals','compat.frameName','compat.errors',
  'context.characterName','context.characterId','context.characterAvatar','context.personaName','context.personaId','context.personaAvatar','context.message_id','context.script_id',
  'context.version.frontend','context.version.tavern',
  'storage.set','storage.remove','storage.clear','storage.reset',
  'ui.popup','ui.notice','ui.notice.clear',
  ...['global','character','preset','chat','message','script','extension'].flatMap(scope => ['vars.read.' + scope,'vars.write.' + scope]),
  ...Object.keys(publicCapabilityAliases),
];
const nativeCapabilityAliases = Object.freeze({
  ...config.nativeCapabilityAliases,
  'vars.schema.register': 'vars.schema.register',
  'getCharacter': 'character.get', 'getPersona': 'persona.get', 'getPreset': 'preset.get',
  'getGlobalWorldbookNames': 'resource.worldbook.globalNames',
});
const nativeCapabilities = Object.freeze({ ...(config.hostCapabilities ?? {}) });
if (Object.values(nativeCapabilities).some(value => ![true,false,'partial'].includes(value))) fail('invalid');
const initialContext = config.state?.context ?? {};
// The native frame owns a stable per-card script identity. It namespaces the
// `script` variable scope without inventing a character-level script registry.
const frameScriptId = (() => {
  const index = window.__nyxCardMessageIndex;
  if (Number.isSafeInteger(index)) return 'nyx-card-' + index;
  const backgroundId = window.__nyxBackgroundScriptId;
  return typeof backgroundId === 'string' && backgroundId ? backgroundId : null;
})();
const localCapabilities = {
  'compat.version': true, 'compat.reload': true, 'compat.diagnostics': true, 'compat.globals': true, 'compat.frameName': true, 'compat.errors': true,
  'events.local': 'partial', 'macro.substitute': 'partial',
  // 只读本页按钮表；不跨帧、不读宿主，也没有为它新增原生请求。
  'script.buttons.read': true,
  'context.characterName': typeof initialContext.characterName === 'string',
  'context.characterId': typeof initialContext.characterId === 'string',
  'context.version.frontend': typeof initialContext.versions?.frontend === 'string' && !!initialContext.versions.frontend,
  'context.version.tavern': typeof initialContext.versions?.tavern === 'string' && !!initialContext.versions.tavern,
  'context.message_id': Number.isSafeInteger(window.__nyxCardMessageIndex ?? initialContext.message_id),
  'context.script_id': (frameScriptId ?? initialContext.script_id) !== undefined &&
    typeof (frameScriptId ?? initialContext.script_id) === 'string' && !!(frameScriptId ?? initialContext.script_id),
  'getLastMessageId': nativeCapabilities['chat.messages.get'] === true || nativeCapabilities['chat.messages.get'] === 'partial',
  'getCurrentMessageId': Number.isSafeInteger(window.__nyxCardMessageIndex ?? initialContext.message_id),
  'getIframeName': Number.isSafeInteger(window.__nyxCardMessageIndex ?? initialContext.message_id) ||
    (typeof initialContext.script_id === 'string' && !!initialContext.script_id),
  'getMessageId': true,
  'getScriptId': (frameScriptId ?? initialContext.script_id) !== undefined &&
    typeof (frameScriptId ?? initialContext.script_id) === 'string' && !!(frameScriptId ?? initialContext.script_id),
  // Schema 只登记在当前兼容运行时；不会进入原生变量读写或 Nyx 核心。
  'vars.schema.register': 'partial',
  'getWorldbookNames': nativeCapabilities['resource.worldbook.names'] === true || nativeCapabilities['resource.worldbook.names'] === 'partial',
  'getCurrentCharPrimaryLorebook': nativeCapabilities['resource.worldbook.characterNames'] === true || nativeCapabilities['resource.worldbook.characterNames'] === 'partial',
  'getCharWorldbookNames': nativeCapabilities['resource.worldbook.characterNames'] === true || nativeCapabilities['resource.worldbook.characterNames'] === 'partial',
  'getChatWorldbookName': nativeCapabilities['resource.worldbook.chatName'] === true || nativeCapabilities['resource.worldbook.chatName'] === 'partial',
  'getChatLorebook': nativeCapabilities['resource.worldbook.chatName'] === true || nativeCapabilities['resource.worldbook.chatName'] === 'partial',
  'getLorebooks': nativeCapabilities['resource.worldbook.names'] === true || nativeCapabilities['resource.worldbook.names'] === 'partial',
  'getGlobalWorldbookNames': nativeCapabilities['resource.worldbook.globalNames'] === true || nativeCapabilities['resource.worldbook.globalNames'] === 'partial',
  'getCharAvatarPath': typeof initialContext.characterAvatar === 'string',
  'getCurrentPersonaName': initialContext.personaName === null || typeof initialContext.personaName === 'string',
  'getCurrentPersonaId': initialContext.personaId === null || typeof initialContext.personaId === 'string',
  'getPersonaAvatarPath': initialContext.personaAvatar === null || typeof initialContext.personaAvatar === 'string',
};
const declared = Object.fromEntries(capabilityNames.flatMap(alias => {
  const native = nativeCapabilityAliases[alias] ?? alias;
  // A method's existence does not grant all variable scopes. Native scope keys
  // and native method keys always take precedence over compatibility hints.
  const key = own(nativeCapabilities, native) ? native : alias;
  if (!own(nativeCapabilities, key) && !own(localCapabilities, alias)) return [];
  let value = own(nativeCapabilities, key) ? nativeCapabilities[key] : localCapabilities[alias];
  const lossy = ['chat.set','chat.create','chat.delete','chat.rotate','chat.history','vars.set','character.get','character.catalog',
    'regex.format','regex.read','regex.replace','regex.import',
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
// 宿主显式声明 prompt.inject 时由宿主生成管线消费；否则只有桥发起的生成能携带注入。
if (!own(nativeCapabilities, 'prompt.inject')) declared['prompt.inject'] = declared['generate.start'] || false;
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
  'extension.install': 'Installs validated Nyx packages, not Git extensions; local/global map to the shared package library.',
  'extension.update': 'Checks the stored package source and uses validated package upgrade CAS; running documents keep their pinned release.',
  'extension.catalog': 'Real Nyx package metadata; no fabricated Git branch, commit or update status.',
  'version.frontend.update': 'Legacy alias of helper-package update; bundled helpers are updated only with the application.',
  'version.helper.update': 'Uses the installed helper package source; bundled helpers cannot be upgraded independently.',
  'preset.proxy.names': 'Provider names from the model connection catalog; no endpoints, headers or credentials.',
  'file.read': 'Reads plugin-private files, not arbitrary device paths.',
  'file.write': 'Writes plugin-private files; user-selected exports are separate.',
  'worldbook.character.rebind': 'Current-character shared bindings with catalog CAS; not another character or chat-local binding.',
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
  'persona.get': 'Current session persona projection only, not the persona library.',
  'preset.get': 'Current session preset projection only, not the preset library.',
  'settings.session.sampling': 'Current-session sparse sampling overrides only: temp_openai, top_p_openai, freq_pen_openai, pres_pen_openai, openai_max_tokens. Omitted fields inherit; null omits the parameter. extensionSettings remains script/extension-private session data; other host settings are unsupported.',
  'events.local': 'Local listener registration, ordering and cleanup; native subscriptions require their separate capability.',
  'macro.substitute': 'Snapshot user/character/message and authorized variable macros only; unknown macro syntax is preserved.',
  'worldbook.entries': 'Selected session books only; frozen paged legacy DTO and host equality filters; outlet entries unavailable; complete results limited to 1000 entries/8 MiB.',
  'worldbook.settings': 'Session settings subset; no global selections or token-budget equivalence.',
  'worldbook.character': 'Current character and selected session books only.',
  'worldbook.get': 'Paged partial DTO for a uniquely named selected session book; complete results limited to 1000 entries/8 MiB; no global access.',
  'worldbook.replace': 'Selected-book field/structure edits and native-confirmed catalog management/current-chat rebinding; staged bounded drafts publish through guarded catalog/session owners; unbound creation grants only that exact book for this activation; no global/character rebinding.',
  'worldbook.names': 'Prepared names of selected current-session books only, not a global catalog; no writes.',
  'worldbook.characterNames': 'Prepared current-character primary/additional selections only; no global access or writes.',
  'worldbook.chatName': 'Prepared current-chat selection only when explicitly available; no global access or writes.',
  'worldbook.globalNames': 'Prepared shared-default worldbook bindings from their real owner; this is not the catalog or the session list.',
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
let state = snapshot(config.state);
// 草稿有独立修订，不参与消息/变量 CAS，也不能因会话 revision 未变而丢失。
const initialComposer = state.context.composer;
delete state.context.composer;
let committed = clone(state), sequence = 0, mutation = 0;
let closed = false, runtimeReady = false;
const sourceContext = {message_id: state.context.message_id, script_id: state.context.script_id};
const localSnapshot = value => {
  const next = snapshot(value);
  for (const name of ['message_id', 'script_id']) {
    if (sourceContext[name] === undefined) delete next.context[name];
    else next.context[name] = sourceContext[name];
  }
  return next;
};
const listeners = new Map(), generations = new Map(), prompts = new Map(), reservations = new Map();
const authorEvents = createSharedTavernEvents(window);
const buttonEvents = new Set();
// registerVariableSchema 的 schema 保持真实对象引用，仅在当前兼容运行时有效。
const variableSchemas = new Map();
const requests = new Set();
let legacyApi = null, legacySaving = 0;
let refreshStDocument = () => {}, releaseStDocument = () => {};
const writeCoordinator = createTavernWriteCoordinator(window, state, {
  isLive: () => !closed,
  same: sameJson,
  error: hostError,
  receive: (next, saved) => {
    const previous = committed;
    state = localSnapshot(next); committed = localSnapshot(saved); mutation++;
    legacyApi?.notify();
    refreshStDocument();
    return previous;
  },
  announce: (previous, next) => {
    if (runtimeReady) announceSnapshot(localSnapshot(previous), localSnapshot(next));
  },
});
const requireLive = () => { if (closed) fail('unavailable'); writeCoordinator.check(); };
// Compatibility names never cross the host boundary. Convert them to the
// native dispatcher contract without owning or duplicating business state.
function nativeRequest(method, params) {
  switch (method) {
    // 这两个旧入口只在本页同步读取或由业务宿主自行判定，不经方法别名转换。
    case 'chat.get': case 'events.ack': return [method, params];
    case 'chat.set': return ['chat.messages.set', { patches: params.messages,
      options: params.options, opId: params.opId, expectedRevision: params.expectedRevision }];
    case 'chat.create': return ['chat.messages.create', { drafts: params.messages,
      options: params.options, opId: params.opId, expectedRevision: params.expectedRevision }];
    case 'chat.delete': return ['chat.messages.delete', { message_ids: params.message_ids,
      options: params.options, opId: params.opId, expectedRevision: params.expectedRevision }];
    case 'chat.rotate': return ['chat.messages.rotate', { begin: params.begin, middle: params.middle,
      end: params.end, options: params.options, opId: params.opId, expectedRevision: params.expectedRevision }];
    default: return [config.nativeCapabilityAliases[method] ?? method, params];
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
  const next = clone(state); apply(next);
  const encoded = clone(params), after = snapshot(next), opId = String(++sequence);
  const sharedScope = method === 'vars.set' && ['global','character'].includes(encoded.target?.type);
  return writeCoordinator.write(after, baseline =>
    request(method, {...encoded, opId, expectedRevision: baseline}), sharedScope);
}
async function flushBarrier(persist, {signal} = {}) {
  if (closed) fail('unavailable');
  if (signal?.aborted) fail('cancelled');
  return writeCoordinator.flush(revision => persist({signal, revision}), signal);
}
async function flush({signal} = {}) {
  await flushBarrier(({signal: persistSignal, revision}) => request('state.flush', {revision}, {signal: persistSignal}), {signal});
}
function index(value, length = state.messages.length, boundary = false) {
  let result = integer(value);
  if (result < 0) result += length;
  if (result < 0 || result >= length + (boundary ? 1 : 0)) fail('invalid');
  return result;
}
// 与 TH string_to_range 一致：先宏展开，负数按深度换算，两端 clamp 到 [0, len-1] 后排序；格式非法返回 null。
function range(value) {
  if (typeof value !== 'string' && typeof value !== 'number') return null;
  let text = String(value);
  if (text.includes('{{')) {
    try { text = substitudeMacros(text); }
    catch (_) { text = text.replace(/\{\{lastMessageId\}\}/gi, String(state.messages.length - 1)); }
  }
  const parts = text.trim().match(/^(-?\d+)(?:\s*-\s*(-?\d+))?$/);
  if (!parts) return null;
  const max = state.messages.length - 1;
  const clamp = n => { const number = Number(n); return Math.min(Math.max(number < 0 ? max + number + 1 : number, 0), Math.max(max, 0)); };
  const [begin, end] = [clamp(parts[1]), clamp(parts[2] ?? parts[1])].sort((a, b) => a - b);
  return Number.isSafeInteger(begin) && Number.isSafeInteger(end) ? [begin, end] : null;
}
function getChatMessages(value, options = {}) {
  requireLive();
  options = record(options);
  const bounds = range(value);
  if (!['all','system','assistant','user'].includes(options.role ?? 'all') ||
      !['all','hidden','unhidden'].includes(options.hide_state ?? 'all') ||
      (options.include_swipes !== undefined && typeof options.include_swipes !== 'boolean')) fail('invalid');
  if (!bounds) return [];
  const [begin, end] = bounds;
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
/** 已废弃的单条入口仍走批量消息 owner，保持旧参数顺序和刷新语义。 */
function setChatMessage(fieldValues, messageId, options = {}) {
  if (typeof fieldValues === 'string') fieldValues = {message: fieldValues};
  if (!fieldValues || typeof fieldValues !== 'object' || Array.isArray(fieldValues) ||
      typeof messageId !== 'number' || !Number.isSafeInteger(messageId)) fail('invalid');
  options = record(options);
  const swipe = options.swipe_id ?? 'current';
  if (swipe !== 'current' && (!Number.isSafeInteger(swipe) || swipe < 0)) fail('invalid');
  const refresh = options.refresh ?? 'display_and_render_current';
  const mapped = {...record(fieldValues), message_id: messageId,
    ...(swipe === 'current' ? {} : {swipe_id: swipe})};
  const refreshMode = refresh === 'none' ? 'none' : refresh === 'all' ? 'all' : 'affected';
  return setChatMessages([mapped], {refresh: refreshMode});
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
  // TH 同步 setter 的同值会话变量无需重复落盘；已有写入仍由共享 flush 等待真实保存结果。
  if (t.type === 'chat' && sameJson(value, state.variables.chat)) return;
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
// 监听器队列按帧保序，发送节奏在同一 surface 共享；每秒最多 20 次，给其他宿主请求留出额度。
// 共享项只存时间戳，不串联不同帧的 Promise，避免帧销毁后阻塞其他脚本。
const nativeListenerPacer = (() => {
  let host = window;
  try { if (window.parent && window.parent !== window && window.parent.document) host = window.parent; } catch (_) {}
  const key = '__nyxTavernHelperListenerPacing';
  let pacing;
  try {
    pacing = host[key];
    if (!pacing) {
      pacing = {nextAt: 0};
      Object.defineProperty(host, key, {value: pacing, configurable: true});
    }
  } catch (_) { pacing = {nextAt: 0}; }
  const now = typeof host.performance?.now === 'function' ? host.performance.now.bind(host.performance) : Date.now;
  const delay = (callback, wait) => {
    const schedule = typeof host.setTimeout === 'function' ? host.setTimeout.bind(host) : setTimeout;
    return schedule(callback, wait);
  };
  return {pacing, now, delay};
})();
let nativeListenerQueue = Promise.resolve();
function queueNativeListener(method, params, report) {
  nativeListenerQueue = nativeListenerQueue.then(async () => {
    while (!closed) {
      const now = nativeListenerPacer.now();
      const wait = nativeListenerPacer.pacing.nextAt - now;
      if (wait <= 0) {
        nativeListenerPacer.pacing.nextAt = now + 50;
        return request(method, params);
      }
      await new Promise(resolve => nativeListenerPacer.delay(resolve, wait));
    }
  }).catch(report);
}
function subscribeNative(event, entry, order) {
  // 宿主生命周期和脚本按钮由原生投递；作者钩子在同一 surface 共享真实参数引用。
  if (!hostEventNames.has(event) && !buttonEvents.has(event)) return;
  if (!nativeEventCapable('event.subscribe')) return;
  entry.native = true;
  const params = { event, listenerId: entry.id, once: entry.once };
  if (order) params.order = order;
  queueNativeListener('event.subscribe', params, error => { console.error(hostError(error)); });
}
function unsubscribeNative(event, entry) {
  if (!entry.native || !nativeEventCapable('event.unsubscribe')) return;
  queueNativeListener('event.unsubscribe', { event, listenerId: entry.id }, () => {});
}
// 与 SillyTavern eventSource 一致：应用级就绪事件对迟到的监听器补发上一次参数。
// 卡片桥加载时宿主应用已完成初始化，故以空参数预置；宿主经 emitEvent 重发时覆盖。
const autoFireEvents = new Set(['app_ready', 'app_initialized']);
const autoFireArgs = new Map([...autoFireEvents].map(type => [type, []]));
function rememberAutoFire(type, args) {
  if (autoFireEvents.has(type)) autoFireArgs.set(type, [...args]);
}
function invokeListener(type, listener, args) {
  const report = error => console.error('[Nyx event listener]', type, error);
  try {
    const result = listener(...args);
    if (result && typeof result.then === 'function') return Promise.resolve(result).catch(report);
  } catch (error) { report(error); }
}
// 与 SillyTavern EventEmitter.on 相同，注册时同步补发。
function autoFire(type, entry) {
  if (!autoFireArgs.has(type) || closed) return;
  if (entry.once) eventRemoveListener(type, entry.listener);
  invokeListener(type, entry.listener, autoFireArgs.get(type));
}
function eventOn(type, listener, once = false, order) {
  requireCapability('events.local');
  if (typeof type !== 'string' || !type || typeof listener !== 'function') fail('invalid');
  if (typeof once !== 'boolean' || (order !== undefined && order !== 'first' && order !== 'last')) fail('invalid');
  const entries = listeners.get(type) ?? [];
  if (!entries.some(entry => entry.listener === listener)) {
    const entry = { listener, once, id: listenerId(listener),
      isLive: () => !closed,
      remove: () => eventRemoveListener(type, listener),
      invoke: args => invokeListener(type, listener, args),
    };
    if (order === 'first') entries.unshift(entry); else entries.push(entry);
    listeners.set(type, entries);
    if (!hostEventNames.has(type)) authorEvents.add(type, entry, order === 'first');
    subscribeNative(type, entry, order);
    autoFire(type, entry);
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
  if (!hostEventNames.has(type)) authorEvents.add(type, found, first);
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
  for (const entry of removed) authorEvents.remove(type, entry);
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
  rememberAutoFire(type, args);
  for (const entry of [...(listeners.get(type) ?? [])]) {
    if (closed) return;
    if (!(listeners.get(type) ?? []).includes(entry)) continue;
    if (entry.once) eventRemoveListener(type, entry.listener);
    // 单个监听器同步抛错或异步拒绝只记日志，不终止后续监听器。
    const result = invokeListener(type, entry.listener, args);
    if (wait) await result;
  }
}
// 作者事件只在同一 surface 内广播，保留引用并允许监听器嵌套发事件。
// eventEmit 逐个 await 监听器后解析为 Promise<void>。
function eventEmit(type, ...args) {
  requireAuthorEvent(type);
  return authorEvents.emit(type, args, true);
}
// eventEmitAndWait 与 JS-Slash-Runner 一致为同步 void，不等待异步监听器。
function eventEmitAndWait(type, ...args) {
  requireAuthorEvent(type);
  void authorEvents.emit(type, args, false);
}
// 宿主经 RPC 调用的可信派发入口，可派发生命周期事件并更新 autoFire 参数；不挂到作者 window。
function emitEvent(name, ...args) {
  requireLive();
  if (typeof name !== 'string' || !name) fail('invalid');
  return dispatch(name, clone(args), true);
}
const tavernNames = `APP_READY APP_INITIALIZED EXTRAS_CONNECTED MESSAGE_SWIPED MESSAGE_SENT MESSAGE_RECEIVED MESSAGE_EDITED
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
  return authorEvents.emit(type, args, wait);
}
// Native -> script delivery used by ChatCardEventAdapter. The adapter sends
// only {eventId,event,listenerId,args} in the script payload and expects exactly
// one event.ack for that eventId. Unknown listener or thrown callback is acked
// false; no local lifecycle event can be manufactured through this entry point.
function eventDelivery(packet) {
  requireLive();
  if (closed) return false;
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
  if (!entry || closed) { ack(); return false; }
  if (entry.once) eventRemoveListener(event, entry.listener, false);
  try {
    const result = entry.listener(...args);
    if (result && typeof result.then === 'function') {
      return result.then(
        () => { if (closed) { ack(); return false; } ok = true; ack(); return true; },
        error => { console.error(error); ack(); return false; },
      );
    }
    if (closed) { ack(); return false; }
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
// 脚本按钮：按 script_id 保存在桥状态，变更经 script.buttons.set 交宿主持久化。
// 宿主可在快照 context.script_buttons（{script_id: ScriptButton[]}）中回填已保存的列表。
// 按钮事件名与 JS-Slash-Runner 相同：`${script_id}_${getStringHash(name)}`（cyrb53）。
function stringHash(text, seed = 0) {
  let h1 = 0xdeadbeef ^ seed, h2 = 0x41c6ce57 ^ seed;
  for (let i = 0; i < text.length; i++) {
    const ch = text.charCodeAt(i);
    h1 = Math.imul(h1 ^ ch, 2654435761);
    h2 = Math.imul(h2 ^ ch, 1597334677);
  }
  h1 = Math.imul(h1 ^ (h1 >>> 16), 2246822507) ^ Math.imul(h2 ^ (h2 >>> 13), 3266489909);
  h2 = Math.imul(h2 ^ (h2 >>> 16), 2246822507) ^ Math.imul(h1 ^ (h1 >>> 13), 3266489909);
  return 4294967296 * (2097151 & h2) + (h1 >>> 0);
}
function normalizeButtons(value) {
  if (!Array.isArray(value)) fail('invalid');
  return value.map(button => {
    if (!button || typeof button !== 'object' || typeof button.name !== 'string' ||
        (button.visible !== undefined && typeof button.visible !== 'boolean')) fail('invalid');
    return { name: button.name, visible: button.visible ?? true };
  });
}
const scriptButtons = new Map();
for (const [id, buttons] of Object.entries(initialContext.script_buttons ?? {})) {
  try { if (id) scriptButtons.set(id, normalizeButtons(buttons)); } catch (_) {}
}
function buttonScriptId(id) {
  requireLive();
  if (typeof id !== 'string' || !id) fail('unavailable');
  return id;
}
function buttonEvent(id, name) {
  if (typeof name !== 'string') fail('invalid');
  const event = buttonScriptId(id) + '_' + stringHash(name);
  buttonEvents.add(event);
  return event;
}
function scriptButtonsOf(id) { return clone(scriptButtons.get(buttonScriptId(id)) ?? []); }
function replaceButtonsOf(id, buttons) {
  const key = buttonScriptId(id), next = normalizeButtons(buttons);
  if (sameJson(scriptButtons.get(key) ?? [], next)) return;
  scriptButtons.set(key, next);
  if (nativeCapabilities['script.buttons.set'] === false) return;
  void request('script.buttons.set', { script_id: key, buttons: next }).catch(error => console.error(hostError(error)));
}
function updateButtonsWith(id, updater) {
  if (typeof updater !== 'function') fail('invalid');
  const result = updater(scriptButtonsOf(id));
  const publish = value => { replaceButtonsOf(id, value); return scriptButtonsOf(id); };
  return result && typeof result.then === 'function' ? Promise.resolve(result).then(publish) : publish(result);
}
function appendButtonsOf(id, buttons) {
  const additions = normalizeButtons(buttons);
  updateButtonsWith(id, current => [...current, ...additions.filter(button => !current.some(b => b.name === button.name))]);
}
// 两种重载：(buttons) 或 (script_id, buttons)；与 TH 一致，始终作用于调用方脚本。
const buttonArgs = (first, second) => typeof first === 'string' ? second : first;
function buttonApi(currentScriptId) {
  return {
    getButtonEvent: name => buttonEvent(currentScriptId(), name),
    getScriptButtons: () => scriptButtonsOf(currentScriptId()),
    replaceScriptButtons: (first, second) => replaceButtonsOf(currentScriptId(), buttonArgs(first, second)),
    updateScriptButtonsWith: updater => updateButtonsWith(currentScriptId(), updater),
    appendInexistentScriptButtons: (first, second) => appendButtonsOf(currentScriptId(), buttonArgs(first, second)),
  };
}
function getAllEnabledScriptButtons() {
  requireLive();
  const map = {};
  scriptButtons.forEach((buttons, id) => {
    const visible = buttons.filter(button => button.visible);
    if (visible.length) map[id] = visible.map(button => ({ button_id: buttonEvent(id, button.name), button_name: button.name }));
  });
  return map;
}
// 提示注入：同步登记到本地表并经 prompt.inject 交宿主；filter 函数不跨边界，只在桥发起的生成中求值。
// 宿主协议：{action:'inject', prompts, once} 与 {action:'uninject', ids}。
let promptSequence = 0;
function sendPromptChange(params) {
  if (capabilities['prompt.inject'] === 'unsupported') return;
  void request('prompt.inject', params).catch(error => console.error(hostError(error)));
}
function injectPrompts(values, options = {}) {
  requireCapability('prompt.inject');
  if (!Array.isArray(values) || !options || typeof options !== 'object') fail('invalid');
  const once = options.once === true;
  const entries = values.map(value => {
    if (!value || typeof value !== 'object') fail('invalid');
    const { filter, ...serializable } = value;
    const entry = record({ id: 'nyx-prompt-' + (++promptSequence), position: 'in_chat', depth: 0,
      role: 'system', content: '', ...serializable });
    if (typeof entry.id !== 'string' || !entry.id || typeof entry.content !== 'string' ||
        !['in_chat','none'].includes(entry.position) || !['system','user','assistant'].includes(entry.role) ||
        !Number.isSafeInteger(entry.depth) || entry.depth < 0 || (filter !== undefined && typeof filter !== 'function')) fail('invalid');
    return { ...entry, filter, once };
  });
  entries.forEach(entry => prompts.set(entry.id, entry));
  sendPromptChange({ action: 'inject', once, prompts: entries.map(({ filter, once: _, ...prompt }) => prompt) });
  let removed = false;
  const stops = [];
  const uninject = () => {
    if (removed) return;
    removed = true;
    stops.forEach(stop => stop.stop());
    // 同 id 已被后续注入替换时，旧句柄不撤销新项。
    const ids = entries.filter(entry => prompts.get(entry.id) === entry).map(entry => entry.id);
    if (ids.length && !closed) uninjectPrompts(ids);
  };
  if (once) {
    for (const type of [iframe_events.GENERATION_ENDED, tavern_events.GENERATION_ENDED, tavern_events.GENERATION_STOPPED]) {
      stops.push(eventOnce(type, uninject));
    }
  }
  return { uninject };
}
function uninjectPrompts(ids) {
  requireCapability('prompt.inject');
  if (!Array.isArray(ids) || ids.some(id => typeof id !== 'string')) fail('invalid');
  ids.forEach(id => { prompts.delete(id); reservations.delete(id); });
  sendPromptChange({ action: 'uninject', ids: [...ids] });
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
// 变量宏与 JS-Slash-Runner macro_like 一致：路径按 lodash get 语义解析，结果剔除 `$` 开头的键。
const macroScopes = '(message|chat|character|preset|global)';
function macroPathValue(variables, path) {
  const keys = path.trim().replace(/\[(?:(\d+)|["']([^"']*)["'])\]/g, (_, n, key) => '.' + (n ?? key)).split('.').filter(Boolean);
  let value = variables;
  for (const key of keys) value = value && typeof value === 'object' && own(value, key) ? value[key] : undefined;
  const strip = input => Array.isArray(input) ? input.map(strip) : input && typeof input === 'object'
    ? Object.fromEntries(Object.entries(input).filter(([key]) => !key.startsWith('$')).map(([key, item]) => [key, strip(item)]))
    : input;
  return value === undefined ? null : strip(value);
}
// 宏只读取已授权作用域；作用域不可读时返回 undefined，宏原样保留。
function macroVariables(scope) {
  if (!['supported','partial'].includes(capabilities['vars.read.' + scope])) return undefined;
  try {
    if (scope !== 'message') return readVariables({type: scope});
    const id = Number.isSafeInteger(state.context.message_id) ? state.context.message_id : state.messages.length - 1;
    if (id < 0 || !state.messages[id]) return {};
    return readVariables({type: 'message', message_id: id, swipe_id: state.messages[id].swipe_id});
  } catch (_) { return undefined; }
}
// YAML 块样式输出：多行字符串用 literal 块，quoted 模式下字符串一律双引号。
function yamlScalar(value, quoted) {
  if (value === null || value === undefined) return 'null';
  if (typeof value !== 'string') return String(value);
  const plain = !quoted && value !== '' && value.trim() === value &&
    !/^[-?:,\[\]{}#&*!|>'"%@`]/.test(value) && !/: |\s#/.test(value) && !value.endsWith(':') &&
    !/^(?:null|~|true|false|yes|no|on|off|[-+]?(?:\d[\d_]*(?:\.\d*)?|\.\d+)(?:e[-+]?\d+)?|0x[0-9a-f]+|\.inf|\.nan)$/i.test(value);
  return plain ? value : JSON.stringify(value);
}
function yamlKey(key) {
  return /^[^\s\-?:,\[\]{}#&*!|>'"%@`][^:#\n]*$/.test(key) && key.trim() === key ? key : JSON.stringify(key);
}
function yamlInline(value, indent, quoted) {
  if (typeof value === 'string' && value.includes('\n')) {
    const pad = ' '.repeat(indent + 2);
    return (value.endsWith('\n') ? '|' : '|-') + '\n' + value.replace(/\n$/, '').split('\n').map(line => line ? pad + line : '').join('\n');
  }
  if (value && typeof value === 'object') {
    if (!(Array.isArray(value) ? value.length : Object.keys(value).length)) return Array.isArray(value) ? '[]' : '{}';
    return '\n' + yamlBlock(value, indent + 2, quoted);
  }
  return yamlScalar(value, quoted);
}
function yamlBlock(value, indent, quoted) {
  const pad = ' '.repeat(indent);
  if (Array.isArray(value)) {
    return value.map(item => {
      if (item && typeof item === 'object' && !Array.isArray(item) && Object.keys(item).length) {
        return pad + '- ' + yamlBlock(item, indent + 2, quoted).slice(indent + 2);
      }
      const inline = yamlInline(item, indent, quoted);
      return pad + '-' + (inline.startsWith('\n') ? inline : ' ' + inline);
    }).join('\n');
  }
  return Object.entries(value).map(([key, item]) => {
    const inline = yamlInline(item, indent, quoted);
    return pad + yamlKey(key) + ':' + (inline.startsWith('\n') ? inline : ' ' + inline);
  }).join('\n');
}
function yamlStringify(value, quoted) {
  if (value && typeof value === 'object' && (Array.isArray(value) ? value.length : Object.keys(value).length)) {
    return yamlBlock(value, 0, quoted);
  }
  return yamlInline(value, 0, quoted).replace(/^\n/, '');
}
// 同一行多个 format 宏时，`^(.*)` 贪婪匹配最后一个，再递归展开前缀，使缩进按最终前缀宽度计算。
function formatVariableMacros(text, quoted) {
  const suffix = quoted ? '_variable_quoted' : '_variable';
  const single = new RegExp('^(.*)\\{\\{format_' + macroScopes + suffix + '::(.*?)\\}\\}', 'im');
  const apply = (whole, prefix, scope, path) => {
    const variables = macroVariables(scope.toLowerCase());
    if (variables === undefined) return whole;
    const nested = prefix.match(single);
    if (nested) prefix = apply(nested[0], nested[1], nested[2], nested[3]) + prefix.slice(nested[0].length);
    const value = macroPathValue(variables, path);
    const output = typeof value === 'string' ? value : yamlStringify(value, quoted).trimEnd();
    return prefix + output.replace(/\n/g, '\n' + ' '.repeat(prefix.length));
  };
  return text.replace(new RegExp(single.source, 'gim'), apply);
}
function substituteVariableMacros(text) {
  const expanded = text.replace(new RegExp('\\{\\{get_' + macroScopes + '_variable::(.*?)\\}\\}', 'gi'), (whole, scope, path) => {
    const variables = macroVariables(scope.toLowerCase());
    if (variables === undefined) return whole;
    const value = macroPathValue(variables, path);
    return typeof value === 'string' ? value : JSON.stringify(value);
  });
  return formatVariableMacros(formatVariableMacros(expanded, true), false);
}
const macroLikeEntries = new Map();
function registerMacroLike(regex, replacer) {
  requireLive();
  if (!(regex instanceof RegExp) || typeof replacer !== 'function') fail('invalid');
  const key = regex.source + '/' + regex.flags;
  macroLikeEntries.set(key, {regex, replacer});
  return {unregister: () => { macroLikeEntries.delete(key); }};
}
function unregisterMacroLike(regex) {
  requireLive();
  if (!(regex instanceof RegExp)) fail('invalid');
  return macroLikeEntries.delete(regex.source + '/' + regex.flags);
}
function applyMacroLike(text) {
  let result = text;
  for (const entry of macroLikeEntries.values()) {
    entry.regex.lastIndex = 0;
    result = result.replace(entry.regex, (...args) => {
      const substring = args[0];
      const offset = args[args.length - 2];
      const source = args[args.length - 1];
      const captures = args.slice(1, typeof offset === 'number' ? -2 : -1);
      const context = Object.freeze({
        sessionId: state.context.sessionId ?? '',
        messageId: state.context.message_id ?? null,
        variables: clone(state.variables),
      });
      const value = entry.replacer(context, substring, ...captures);
      if (typeof value !== 'string') fail('invalid');
      return value;
    });
  }
  return result;
}
function substitudeMacros(text) {
  requireLive();
  if (typeof text !== 'string') fail('invalid');
  text = applyMacroLike(text);
  text = substituteVariableMacros(text);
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
  const names = state.context.worldbooks?.global;
  if (!Array.isArray(names) || names.some(name => !validWorldbookName(name)) || new Set(names).size !== names.length) fail('unavailable');
  return clone(names);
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
  const original = new Map(before.entries.map(entry => [entry.uid,entry]));
  const retained = new Set(entries.map(entry => entry.uid));
  const structural = entries.length < before.entries.length ||
    before.entries.some((entry,index) => entry.uid !== entries[index]?.uid);
  const patches = before.entries.filter(entry => !retained.has(entry.uid))
    .map(entry => ({uid: entry.uid,remove: true}));
  for (const [index,entry] of entries.entries()) {
    const baseline = original.get(entry.uid);
    const patch = baseline ? compactWorldbookEntry(entry,baseline) : worldbookCreateEntry(entry);
    if (structural) patch.index = index;
    if (Object.keys(patch).length > 1) patches.push(patch);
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
function managementWorldbookReply(input, key) {
  const hasSnapshot = input && typeof input === 'object' && own(input,'snapshot');
  const partialBinding = key === 'name' && input && typeof input === 'object' && own(input,'bindingApplied');
  const reply = worldbookReply(input,[...(key ? [key] : []),...(hasSnapshot ? ['snapshot'] : []),
    ...(partialBinding ? ['bindingApplied'] : [])]);
  if (hasSnapshot) {
    const snapshot = reply.snapshot;
    if (!snapshot || snapshot.status !== 'ready' || !Array.isArray(snapshot.names) ||
        snapshot.names.some(name => !validWorldbookName(name)) ||
        new Set(snapshot.names).size !== snapshot.names.length) fail('invalid');
    writeCoordinator.receiveOwnerContext({worldbooks: clone(snapshot)});
  }
  if (partialBinding) {
    if (reply.bindingApplied !== false || !validWorldbookName(reply.name) || !hasSnapshot) fail('invalid');
    const error = Error('Worldbook was created, but current-chat binding failed: ' + reply.name);
    error.code = 'unavailable';
    error.committedWorldbookName = reply.name;
    error.bindingApplied = false;
    throw error;
  }
  return key ? reply[key] : undefined;
}
function createWorldbookDraft(entries) {
  if (!Array.isArray(entries)) fail('invalid');
  if (entries.length > 1000) fail('limit');
  const drafts = entries.map(entry => worldbookJson(entry));
  if (drafts.some(entry => !entry || typeof entry !== 'object' || Array.isArray(entry))) fail('invalid');
  let uid = drafts.reduce((max,entry) => own(entry,'uid') && Number.isSafeInteger(entry.uid)
    ? Math.max(max,entry.uid) : max,-1);
  const complete = drafts.map(entry => ({name: '',content: '',...entry,
    uid: own(entry,'uid') ? entry.uid : ++uid}));
  return copyWorldbookEntries(complete).map(worldbookCreateEntry);
}
async function stageWorldbookManagement(management, name, entries) {
  requireCapability('worldbook.replace');
  if (!validWorldbookName(name)) fail('invalid');
  // Freeze before entering the mutation queue; a caller cannot change the
  // reviewed catalog draft while another write or native dialog is pending.
  const patches = createWorldbookDraft(entries), chunks = worldbookPatchChunks(patches);
  if (chunks.length > 256) fail('limit');
  return worldbookMutation(async () => {
    let transaction, committed = false;
    try {
      const started = worldbookReply(await request('worldbook.replace',worldbookWire({
        v: 1,stage: 'begin',management,name,total: patches.length,
      })),['transaction']);
      if (typeof started.transaction !== 'string' || !started.transaction.length ||
          started.transaction.length > 256 || started.transaction.includes('\u0000')) fail('invalid');
      transaction = started.transaction;
      let offset = 0;
      for (const chunk of chunks) {
        requireLive();
        const appended = worldbookReply(await request('worldbook.replace',worldbookWire({
          v: 1,stage: 'append',transaction,offset,patches: chunk,
        })),['nextOffset']);
        if (appended.nextOffset !== offset + chunk.length) fail('invalid');
        offset = appended.nextOffset;
      }
      const result = managementWorldbookReply(await request('worldbook.replace',worldbookWire({
        v: 1,stage: 'commit',transaction,
      })),'created');
      if (typeof result !== 'boolean') fail('invalid');
      committed = true;
      return result;
    } finally {
      if (transaction && !committed) {
        try { await request('worldbook.replace',worldbookWire({v: 1,stage: 'abort',transaction})); }
        catch (_) { /* Preserve the original failure; the host also expires stages. */ }
      }
    }
  });
}
function createWorldbook(name, entries = []) {
  return stageWorldbookManagement('create',name,entries);
}
function createOrReplaceWorldbook(name, entries = []) {
  return stageWorldbookManagement('upsert',name,entries);
}
function deleteWorldbook(name) {
  requireCapability('worldbook.replace');
  if (!validWorldbookName(name)) fail('invalid');
  return worldbookMutation(async () => {
    const deleted = managementWorldbookReply(await request('worldbook.replace',{
      v: 1,management: 'delete',name,
    }),'deleted');
    if (typeof deleted !== 'boolean') fail('invalid');
    return deleted;
  });
}
function rebindChatWorldbook(chat, name) {
  requireCurrentWorldbookScope(chat);
  requireCapability('worldbook.replace');
  if (name !== null && !validWorldbookName(name)) fail('invalid');
  return worldbookMutation(async () => {
    managementWorldbookReply(await request('worldbook.replace',{
      v: 1,management: 'rebind',chat,name,
    }));
  });
}
function setChatLorebook(name) { return rebindChatWorldbook('current', name); }
function getOrCreateChatWorldbook(chat, name) {
  requireCurrentWorldbookScope(chat);
  requireCapability('worldbook.replace');
  if (name !== undefined && !validWorldbookName(name)) fail('invalid');
  return worldbookMutation(async () => {
    const result = managementWorldbookReply(await request('worldbook.replace',{
      v: 1,management: 'getOrCreate',chat,...(name === undefined ? {} : {name}),
    }),'name');
    if (!validWorldbookName(result)) fail('invalid');
    return result;
  });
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
  const targets = new Set(uids);
  let deleteOccurred = false;
  const entries = await updateWorldbookEntries(name, current => {
    const retained = current.filter(entry => !targets.has(entry.uid));
    deleteOccurred = retained.length !== current.length;
    return retained;
  }, 'worldbook.entries');
  return {entries, delete_occurred: deleteOccurred};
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
  const deleted = [];
  const worldbook = await updateWorldbookEntries(name, current => current.filter(entry => {
    if (!predicate(clone(entry))) return true;
    deleted.push(clone(entry));
    return false;
  }), 'worldbook.get');
  return {worldbook, deleted_entries: deleted};
}
// 插件内的同会话共享对象只保留真实脚本发布的引用，不经 JSON/RPC 传递函数。
// 每个发布者独立占位；关闭一个帧时回退到仍存活的发布者，不能把其他帧的库删掉。
// 真实 MVU 还会直接写 window.parent.Mvu 并删除它，因此 parent setter/getter 也纳入同一注册表。
const globalOwner = {};
const externalGlobalOwner = {};
const globalWaitCancels = new Set();
const globalRegistry = (() => {
  let host = window;
  try { if (window.parent && window.parent !== window && window.parent.document) host = window.parent; } catch (_) {}
  const key = '__nyxTavernHelperGlobals';
  let registry = null;
  try {
    registry = host[key];
    if (!registry) {
      registry = {values: new Map(), publishers: new Map(), waiters: new Map(), bindings: new Map(), sequence: 0, host};
      Object.defineProperty(host, key, {value: registry, configurable: true});
    }
  } catch (_) {
    host = window;
    registry = host[key];
    if (!registry) {
      registry = {values: new Map(), publishers: new Map(), waiters: new Map(), bindings: new Map(), sequence: 0, host};
      Object.defineProperty(host, key, {value: registry, configurable: true});
    }
  }
  // 页面热替换或旧文档留下的注册表只补齐结构，不丢已有发布者。
  registry.values ??= new Map();
  registry.publishers ??= new Map();
  registry.waiters ??= new Map();
  registry.bindings ??= new Map();
  registry.sequence ??= 0;
  registry.host ??= host;
  return registry;
})();
const validGlobalName = name => typeof name === 'string' && /^[A-Za-z_$][A-Za-z0-9_$]{0,127}$/.test(name) &&
  !['__proto__','prototype','constructor'].includes(name);
function parentDescriptor(name) {
  try { return Object.getOwnPropertyDescriptor(globalRegistry.host, name); } catch (_) { return undefined; }
}
function parentOwns(name) {
  try { return Object.prototype.hasOwnProperty.call(globalRegistry.host, name); } catch (_) { return false; }
}
function parentBindingAlive(name) {
  const binding = globalRegistry.bindings.get(name), descriptor = parentDescriptor(name);
  return !!binding && descriptor?.get === binding.getter && descriptor?.set === binding.setter;
}
function refreshExternalGlobal(name) {
  if (name !== 'Mvu') return;
  const descriptor = parentDescriptor(name);
  // A descriptor owned by this bridge is already represented by publishers.
  // Never replace the parent property with a setter: MagVarUpdate assigns
  // parent.Mvu directly before it emits its readiness event.
  if (parentBindingAlive(name)) return;
  if (!parentOwns(name)) {
    globalRegistry.publishers.get(name)?.delete(externalGlobalOwner);
    return;
  }
  try {
    const value = globalRegistry.host[name];
    const previous = globalRegistry.publishers.get(name)?.get(externalGlobalOwner)?.value;
    if (value !== undefined && value !== previous) publishGlobal(name, value, externalGlobalOwner, true);
  } catch (_) {}
}
function selectGlobal(name) {
  const publishers = globalRegistry.publishers.get(name);
  let current = null;
  for (const entry of publishers?.values() ?? []) {
    if (current === null || entry.order > current.order) current = entry;
  }
  if (current === null) globalRegistry.values.delete(name);
  else globalRegistry.values.set(name, current);
  return current;
}
function currentGlobal(name) {
  refreshExternalGlobal(name);
  return selectGlobal(name);
}
function publishGlobal(name, value, owner, external = false) {
  let publishers = globalRegistry.publishers.get(name);
  if (!publishers) {
    publishers = new Map();
    globalRegistry.publishers.set(name, publishers);
  }
  publishers.set(owner, {value, owner, external, order: ++globalRegistry.sequence});
  const current = selectGlobal(name);
  if (current !== null) {
    for (const ready of [...(globalRegistry.waiters.get(name) ?? [])]) ready();
  }
  return value;
}
function installParentGlobal(name) {
  // Observe the real parent property. The upstream MVU publisher owns its
  // property and must remain able to assign/delete it without interception.
  if (name === 'Mvu') refreshExternalGlobal(name);
}
function bindGlobal(name, target = window) {
  // Do not install a setter on the lexical host: upstream writes host.Mvu.
  if (name === 'Mvu' && target === globalRegistry.host) return;
  const descriptor = Object.getOwnPropertyDescriptor(target, name);
  if (!descriptor || descriptor.configurable) Object.defineProperty(target, name, {
    configurable: true, enumerable: true,
    get: () => closed ? undefined : currentGlobal(name)?.value,
    // 已登记接口仍允许作者再次赋值，更新当前帧的发布项并沿用其卸载生命周期。
    set: value => { requireLive(); publishGlobal(name, value, globalOwner); },
  });
}
function initializeGlobal(name, value) {
  requireLive();
  if (!validGlobalName(name)) fail('invalid');
  publishGlobal(name, value, globalOwner);
  bindGlobal(name);
  void dispatch('global_' + name + '_initialized', [], false);
}
async function waitGlobalInitialized(name, timeoutMs) {
  requireLive();
  if (!validGlobalName(name)) fail('invalid');
  installParentGlobal(name);
  if (currentGlobal(name) === null) {
    await new Promise((resolve, reject) => {
      let timer;
      let poll;
      const waiting = globalRegistry.waiters.get(name) ?? new Set();
      const cleanup = () => {
        waiting.delete(ready); globalWaitCancels.delete(cancel);
        if (!waiting.size) globalRegistry.waiters.delete(name);
        if (timer !== undefined) clearTimeout(timer);
        if (poll !== undefined) clearTimeout(poll);
      };
      const ready = () => { cleanup(); resolve(); };
      const check = () => {
        if (currentGlobal(name) !== null) { ready(); return; }
        poll = setTimeout(check, 20);
      };
      const cancel = () => { cleanup(); reject(Object.assign(Error('closed'), {code: 'closed'})); };
      waiting.add(ready); globalRegistry.waiters.set(name, waiting); globalWaitCancels.add(cancel);
      if (timeoutMs !== undefined) timer = setTimeout(() => {
        cleanup(); reject(Object.assign(Error('timeout'), {code: 'timeout'}));
      }, Math.max(1, Number(timeoutMs) || 8000));
      check();
    });
  }
  requireLive();
  bindGlobal(name);
}
function releaseGlobals() {
  for (const cancel of [...globalWaitCancels]) cancel();
  for (const [name, publishers] of globalRegistry.publishers) {
    if (publishers.delete(globalOwner)) currentGlobal(name);
    if (!publishers.size) globalRegistry.publishers.delete(name);
  }
}
// TH 合并顺序：楼层帧 global→character→chat→0..当前楼；脚本帧 global→character→script→chat→0..最新楼。
function allVariables({messageId, scriptId} = {}) {
  requireLive();
  requireCapability('vars.read');
  const readable = scope => capabilities['vars.read.' + scope] === 'supported' || capabilities['vars.read.' + scope] === 'partial';
  const merged = {};
  const scopes = Number.isSafeInteger(messageId) ? ['global', 'character', 'chat'] : ['global', 'character', 'script', 'chat'];
  for (const scope of scopes) {
    if (!readable(scope)) continue;
    if (scope === 'script') {
      const id = scriptId ?? state.context.script_id;
      if (typeof id === 'string' && id) merge(merged, clone(readVariables({type: 'script', script_id: id})));
      continue;
    }
    if (!own(state.variables, scope)) fail('unavailable');
    merge(merged, clone(readVariables({type: scope})));
  }
  if (readable('message')) {
    const last = Number.isSafeInteger(messageId) ? Math.min(messageId, state.messages.length - 1) : state.messages.length - 1;
    const partial = capabilities['vars.read.message'] === 'partial';
    for (let id = 0; id <= last; id++) {
      if (partial && id !== state.context.message_id) continue;
      const source = state.messages[id];
      merge(merged, clone(source.swipes_data[source.swipe_id] ?? {}));
    }
  }
  return merged;
}
const getAllVariables = () => allVariables({
  messageId: Number.isSafeInteger(state.context.message_id) ? state.context.message_id : undefined,
});
// 世界书设置走同步镜像：优先宿主快照字段，其次启动时预取的结果。
let worldbookSettingsMirror = null;
function getLorebookSettings() {
  requireCapability('worldbook.settings');
  const value = state.context.worldbookSettings ?? worldbookSettingsMirror;
  if (!value || typeof value !== 'object' || Array.isArray(value)) fail('unavailable');
  return clone(value);
}
// TH setter 同步更新镜像，实际会话扫描覆盖经有界写入队列持久化。
function setLorebookSettings(settings) {
  requireCapability('worldbook.settings.set');
  const patch = record(settings), current = getLorebookSettings();
  for (const [key, value] of Object.entries(patch)) {
    if (!own(current, key) || key.startsWith('nyx_')) fail('invalid');
    if (key === 'scan_depth') {
      if (!Number.isSafeInteger(value) || value < 0 || value > 1000) fail('invalid');
    } else if (key === 'include_names') {
      if (typeof value !== 'boolean') fail('invalid');
    } else if (!sameJson(value, current[key])) fail('unavailable');
  }
  if (Object.entries(patch).every(([key, value]) => sameJson(value, current[key]))) return;
  void write('worldbook.settings.set', {settings: patch}, next => {
    next.context.worldbookSettings = {...current, ...patch};
  }).catch(error => console.error(hostError(error)));
}
// 与 TH 一致同步返回当前角色绑定的世界书；镜像缺失时按 TH 当前角色无绑定处理。
function getCharLorebooks(options = {}) {
  requireLive();
  const name = options?.name ?? 'current';
  if (name !== 'current' && name !== state.context.characterName) fail('unavailable');
  try {
    const books = getCharWorldbookNames('current');
    return {primary: books.primary, additional: [...books.additional]};
  } catch (error) {
    if (error?.code === 'unavailable' || error?.code === 'unsupported') return {primary: null, additional: []};
    throw error;
  }
}
function errorCatched(fn) {
  if (typeof fn !== 'function') fail('invalid');
  const onError = error => {
    try {
      const text = error?.stack || error?.message || String(error);
      window.toastr?.error?.(text, error?.name ?? 'Error');
    } catch (_) {}
    console.error(error);
    throw error;
  };
  return (...args) => {
    try {
      const result = fn(...args);
      return result && typeof result.then === 'function' ? result.then(undefined, onError) : result;
    } catch (error) {
      return onError(error);
    }
  };
}
// 角色查询只使用 native 授权投影或当前快照，不合成假角色卡。
async function getCharacterCatalog() {
  const result = await request('character.catalog');
  if (!result || !Array.isArray(result.items)) fail('invalid');
  return result.items;
}
async function getCharacterNames() {
  requireCapability('getCharacterNames');
  return (await getCharacterCatalog()).map(item => String(item.name ?? '')).filter(Boolean);
}
async function getCharacterIds() {
  requireCapability('getCharacterIds');
  return (await getCharacterCatalog()).map(item => String(item.id ?? '') + '.png').filter(Boolean);
}
async function getChatHistoryBrief(name = 'current') {
  requireCapability('getChatHistoryBrief');
  if (name !== 'current' && name !== state.context.characterName && name !== state.context.characterId) fail('unavailable');
  const result = await request('chat.history');
  if (!result || !Array.isArray(result.items)) fail('invalid');
  return clone(result.items);
}
async function getChatHistoryDetail(data, isGroupChat = false) {
  requireCapability('getChatHistoryDetail');
  if (!Array.isArray(data) || typeof isGroupChat !== 'boolean') fail('invalid');
  const output = {};
  for (const item of data) {
    if (!item || typeof item.file_name !== 'string') continue;
    const rows = await legacyApi.readDocument('chat', item.file_name);
    output[item.file_name] = Array.isArray(rows) ? rows.slice(1) : [];
  }
  return output;
}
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
const getCurrentPersonaName = () => {
  requireCapability('getCurrentPersonaName');
  return typeof state.context.personaName === 'string' ? state.context.personaName : null;
};
const getCurrentPersonaId = () => {
  requireCapability('getCurrentPersonaId');
  return typeof state.context.personaId === 'string' ? state.context.personaId : null;
};
const getCharAvatarPath = (name = 'current') => {
  requireCapability('getCharAvatarPath');
  if (name !== 'current' && name !== state.context.characterName && name !== state.context.characterId) return null;
  return typeof state.context.characterAvatar === 'string' ? state.context.characterAvatar : null;
};
const getPersonaAvatarPath = (name = 'current') => {
  requireCapability('getPersonaAvatarPath');
  if (name !== 'current' && name !== state.context.personaName && name !== state.context.personaId) return null;
  return typeof state.context.personaAvatar === 'string' ? state.context.personaAvatar : null;
};
function getCharData(name = 'current') {
  requireCapability('getCharData');
  if (name !== 'current' && name !== state.context.characterName && name !== state.context.characterId) return null;
  const data = state.context.characterData;
  if (!data || typeof data !== 'object') fail('unavailable');
  return clone(data);
}
async function getCharacter(name = 'current') {
  requireCapability('getCharacter');
  if (name !== 'current' && name !== state.context.characterName && name !== state.context.characterId) return null;
  const result = await request('character.get');
  if (!result || typeof result !== 'object' || Array.isArray(result)) fail('invalid');
  return clone(result);
}
async function getPersona(name = 'current') {
  requireCapability('getPersona');
  if (name !== 'current') fail('unavailable');
  const result = await request('persona.get');
  if (!result || typeof result !== 'object' || Array.isArray(result)) fail('invalid');
  return clone(result);
}
async function getPreset(name = 'in_use') {
  requireCapability('getPreset');
  if (name === 'in_use') {
    const result = await request('preset.get');
    if (!result || typeof result !== 'object' || Array.isArray(result)) fail('invalid');
    return clone(result);
  }
  const {preset} = await getPresetByName(name);
  return clone(preset);
}
async function getLoadedPresetName() {
  const preset = await getPreset('in_use');
  return typeof preset.name === 'string' ? preset.name : null;
}
async function getPersonaCatalog() {
  requireCapability('persona.catalog');
  const result = await request('persona.catalog');
  if (!result || !Array.isArray(result.items) || !Number.isSafeInteger(result.revision)) fail('invalid');
  return result;
}
async function getPersonaNames() {
  return (await getPersonaCatalog()).items.map(item => String(item.name ?? '')).filter(Boolean);
}
async function getPersonaIds() {
  return (await getPersonaCatalog()).items.map(item => String(item.avatar_id ?? '')).filter(Boolean);
}
async function mutatePersona(op, name, persona) {
  const catalog = await getPersonaCatalog();
  return request(op, {name, ...(persona === undefined ? {} : {persona: clone(persona)}), expectedRevision: catalog.revision});
}
async function createPersona(name, persona = {}) {
  const result = await mutatePersona('persona.create', name, persona);
  return result.created === true;
}
async function createOrReplacePersona(name, persona = {}) {
  const result = await mutatePersona('persona.createOrReplace', name, persona);
  return result.created === true;
}
async function replacePersona(name, persona) {
  if (!persona || typeof persona !== 'object' || Array.isArray(persona)) fail('invalid');
  await mutatePersona('persona.update', name, persona);
}
async function updatePersonaWith(name, updater) {
  if (typeof updater !== 'function') fail('invalid');
  const catalog = await getPersonaCatalog();
  const current = catalog.items.find(item => item.name === name || item.avatar_id === name || item.id === name);
  if (!current) fail('unavailable');
  const next = await updater(clone(current));
  if (!next || typeof next !== 'object' || Array.isArray(next)) fail('invalid');
  const result = await request('persona.update', {name, persona: clone(next), expectedRevision: catalog.revision});
  return clone(result.persona);
}
async function deletePersona(name) {
  const result = await mutatePersona('persona.delete', name);
  return result.deleted === true;
}
async function setDefaultPersona(name) {
  const catalog = await getPersonaCatalog();
  const result = await request('persona.default.set', {name, expectedRevision: catalog.revision});
  return result.revision;
}
async function getPresetCatalog() {
  requireCapability('preset.catalog');
  const result = await request('preset.catalog');
  if (!result || !Array.isArray(result.items) || !Number.isSafeInteger(result.revision)) fail('invalid');
  return result;
}
async function getPresetNames() {
  return (await getPresetCatalog()).items.map(item => String(item.name ?? '')).filter(Boolean);
}
async function getPresetByName(name) {
  const catalog = await getPresetCatalog();
  const matches = catalog.items.filter(item => item.name === name || item.id === name);
  if (matches.length !== 1) fail(matches.length ? 'conflict' : 'unavailable');
  return {catalog, preset: matches[0]};
}
async function createPreset(name, preset) {
  const catalog = await getPresetCatalog();
  const result = await request('preset.create', {name, preset: clone(preset), expectedRevision: catalog.revision});
  return result.created === true;
}
async function createOrReplacePreset(name, preset) {
  const catalog = await getPresetCatalog();
  const result = await request('preset.createOrReplace', {name, preset: clone(preset), expectedRevision: catalog.revision});
  return result.created === true;
}
async function replacePreset(name, preset) {
  const {catalog} = await getPresetByName(name);
  await request('preset.update', {name, preset: clone(preset), expectedRevision: catalog.revision});
}
async function updatePresetWith(name, updater) {
  if (typeof updater !== 'function') fail('invalid');
  const {catalog, preset} = await getPresetByName(name);
  const next = await updater(clone(preset));
  if (!next || typeof next !== 'object' || Array.isArray(next)) fail('invalid');
  const result = await request('preset.update', {name, preset: clone(next), expectedRevision: catalog.revision});
  return clone(result.preset);
}
async function deletePreset(name) {
  const {catalog} = await getPresetByName(name);
  const result = await request('preset.delete', {name, expectedRevision: catalog.revision});
  return result.deleted === true;
}
async function renamePreset(name, nextName) {
  const {catalog, preset} = await getPresetByName(name);
  const next = {...clone(preset), name: nextName};
  await request('preset.update', {name, preset: next, expectedRevision: catalog.revision});
}
async function setDefaultPreset(name) {
  const catalog = await getPresetCatalog();
  const item = name == null ? null : catalog.items.find(value => value.name === name || value.id === name);
  if (name != null && !item) fail('unavailable');
  const result = await request('preset.default.set', {id: item?.id ?? null, expectedRevision: catalog.revision});
  return result.revision;
}
async function loadPreset(name) {
  const {preset} = await getPresetByName(name);
  const result = await request('preset.session.set', {id: preset.id, mode: 'selected'});
  return result.applied === true;
}
async function setPreset(presetName, preset) {
  if (preset === undefined) { preset = presetName; presetName = 'in_use'; }
  if (typeof presetName !== 'string' || !preset || typeof preset !== 'object' || Array.isArray(preset)) fail('invalid');
  const current = presetName === 'in_use' ? await getPreset('in_use') : (await getPresetByName(presetName)).preset;
  return clone(await request('preset.session.merge', {id: current.id, preset: clone(preset)}));
}
function getTavernHelperExtensionId() { requireLive(); return state.context.helperPluginId ?? 'nyx.tavern-helper'; }
function getOrCreateChatLorebook(chat, name) { return getOrCreateChatWorldbook(chat, name); }
function createLorebook(name, entries = []) { return createWorldbook(name, entries); }
function isAdmin() { requireLive(); return [true,'partial'].includes(nativeCapabilities['extension.install']); }
function getExtensionStatus(id = getTavernHelperExtensionId()) { return getExtensionInstallationInfo(id); }
function getExtensionType(id = getTavernHelperExtensionId()) {
  const entry = packageEntry(id); return !entry ? null : entry.source === 'app_provided' ? 'system' : 'global';
}
function isInstalledExtension(name) { return !!packageEntry(name); }
function isPresetNormalPrompt() { return false; }
function isPresetPlaceholderPrompt() { return false; }
function isPresetSystemPrompt() { return false; }
function getHostVersion(name, key) {
  requireCapability(name);
  const value = state.context.versions?.[key];
  if (typeof value !== 'string' || !value) fail('unavailable');
  return value;
}
function formatAsDisplayedMessage(text, options = {}) {
  requireLive();
  if (typeof text !== 'string' || !options || typeof options !== 'object' || Array.isArray(options)) fail('invalid');
  const messageId = options.message_id ?? 'last';
  if (messageId !== 'last' && messageId !== 'last_user' && messageId !== 'last_char' &&
      !Number.isSafeInteger(messageId)) fail('invalid');
  const escaped = substitudeMacros(text)
    .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
    .replace(/\\r?\\n/g, '<br>');
  return '<p>' + escaped + '</p>';
}
async function formatAsTavernRegexedString(text, sourceOrOptions = 'ai_output', destinationOrOptions = 'display', formatOptions = {}) {
  requireCapability('regex.format');
  if (typeof text !== 'string') fail('invalid');

  // Tavern Helper's public contract uses (text, source, destination, options).
  // Keep the object form accepted by earlier Nyx builds for cards already using it.
  let source = sourceOrOptions;
  let destination = destinationOrOptions;
  let options = formatOptions;
  if (sourceOrOptions && typeof sourceOrOptions === 'object' && !Array.isArray(sourceOrOptions)) {
    options = sourceOrOptions;
    source = options.source ?? 'ai_output';
    destination = options.destination ?? 'display';
  }
  if (!options || typeof options !== 'object' || Array.isArray(options)) fail('invalid');
  const allowedSources = ['user_input','ai_output','slash_command','world_info','reasoning'];
  if (!allowedSources.includes(source) || !['display','prompt'].includes(destination)) fail('invalid');
  if (options.depth !== undefined &&
      (!Number.isSafeInteger(options.depth) || options.depth < 0)) fail('invalid');
  if (options.character_name !== undefined) {
    if (typeof options.character_name !== 'string' || !options.character_name) fail('invalid');
    const currentName = state.context.characterName;
    const currentId = state.context.characterId;
    if (options.character_name !== currentName && options.character_name !== currentId) fail('unavailable');
  }
  const params = {text, source, destination,
    ...(options.depth === undefined ? {} : {options: {depth: options.depth}})};
  return request('regex.format', params).then(result => {
    if (!result || typeof result.text !== 'string') fail('invalid');
    return result.text;
  });
}
async function refreshOneMessage(messageId) {
  requireLive();
  if (!Number.isSafeInteger(messageId)) fail('invalid');
  const id = index(messageId);
  await dispatch(tavern_events.MESSAGE_UPDATED, [id], true);
}
async function getTavernRegexes(options = {}) {
  requireCapability('regex.read');
  if (!options || typeof options !== 'object' || Array.isArray(options)) fail('invalid');
  const type = options.type ?? 'current';
  const enableState = options.enable_state ?? 'all';
  if (type !== 'current' || !['all','enabled','disabled'].includes(enableState)) fail('invalid');
  const result = await request('regex.read', {type, enableState});
  if (!Array.isArray(result)) fail('invalid');
  return clone(result);
}
function isCharacterTavernRegexesEnabled() {
  requireCapability('regex.read');
  return true;
}
// 使用当前卡片 iframe 的 HTMLAudioElement，不向宿主注入网络凭据。
const audioState = Object.fromEntries(['bgm','ambient'].map(type => [type, {
  list: [], settings: {enabled: true, mode: 'repeat_all', muted: false, volume: 100},
  index: -1, element: null,
}]));
function audioType(type) {
  if (type !== 'bgm' && type !== 'ambient') fail('invalid');
  return audioState[type];
}
function audioItem(value) {
  if (!value || typeof value !== 'object' || Array.isArray(value) || typeof value.url !== 'string' ||
      !value.url || value.url.length > 4096 || value.url.includes('\\u0000')) fail('invalid');
  const title = value.title === undefined ? value.url.split('/').pop() || value.url : value.title;
  if (typeof title !== 'string' || !title || title.length > 512) fail('invalid');
  return {title, url: value.url};
}
function audioList(type) { return audioType(type).list.map(clone); }
function audioElement(type) {
  const state = audioType(type);
  if (!state.element) {
    state.element = document.createElement('audio');
    state.element.preload = 'auto';
    state.element.addEventListener('ended', () => {
      if (state.settings.mode === 'repeat_one') { state.element.currentTime = 0; void state.element.play(); return; }
      if (state.index + 1 < state.list.length) { state.index++; state.element.src = state.list[state.index].url; void state.element.play(); }
    });
  }
  state.element.volume = state.settings.volume / 100;
  state.element.muted = state.settings.muted || !state.settings.enabled;
  return state.element;
}
function getAudioList(type) { requireLive(); return audioList(type); }
function replaceAudioList(type, values) {
  requireLive(); if (!Array.isArray(values)) fail('invalid');
  const state = audioType(type); state.list = values.map(audioItem); state.index = -1;
  if (state.element) { state.element.pause(); state.element.removeAttribute('src'); }
}
function appendAudioList(type, values) {
  requireLive(); if (!Array.isArray(values)) fail('invalid');
  const state = audioType(type);
  for (const value of values.map(audioItem)) if (!state.list.some(item => item.url === value.url || item.title === value.title)) state.list.push(value);
}
function getAudioSettings(type) { requireLive(); return clone(audioType(type).settings); }
function setAudioSettings(type, patch) {
  requireLive(); if (!patch || typeof patch !== 'object' || Array.isArray(patch)) fail('invalid');
  const state = audioType(type), next = {...state.settings, ...record(patch)};
  if (typeof next.enabled !== 'boolean' || typeof next.muted !== 'boolean' ||
      !['repeat_one','repeat_all','shuffle','play_one_and_stop'].includes(next.mode) ||
      !Number.isFinite(next.volume) || next.volume < 0 || next.volume > 100) fail('invalid');
  state.settings = {...next}; if (state.element) { state.element.volume = next.volume / 100; state.element.muted = next.muted || !next.enabled; }
}
function getCurrentAudio(type) {
  requireLive(); const state = audioType(type), element = state.element;
  const item = state.index >= 0 ? state.list[state.index] : null;
  return {src: item?.url ?? '', title: item?.title ?? '', playing: !!element && !element.paused, progress: element && element.duration ? element.currentTime / element.duration * 100 : 0};
}
function playAudio(type, value) {
  requireLive(); const state = audioType(type), item = audioItem(value);
  let index = state.list.findIndex(entry => entry.url === item.url || entry.title === item.title);
  if (index < 0) { state.list.push(item); index = state.list.length - 1; }
  state.index = index; const element = audioElement(type); element.src = item.url; return element.play().catch(() => fail('unavailable'));
}
function pauseAudio(type) { requireLive(); const element = audioType(type).element; element?.pause(); }
function audioEnable(type, enabled = true) { const state = audioType(type); state.settings.enabled = !!enabled; if (!state.settings.enabled) pauseAudio(type); }
function audioMode(type, mode) { setAudioSettings(type, {mode}); }
function audioSelect(type, index) { const state = audioType(type); if (!Number.isSafeInteger(index) || index < 0 || index >= state.list.length) fail('invalid'); state.index = index; }
function audioPlay(type) { const state = audioType(type); if (state.index < 0) fail('unavailable'); return playAudio(type, state.list[state.index]); }
function audioImport(type, value) { return playAudio(type, value); }
async function replaceTavernRegexes(regexes, option = {}) {
  requireCapability('regex.replace');
  if (!Array.isArray(regexes) || !option || typeof option !== 'object' || Array.isArray(option)) fail('invalid');
  const type = option.type ?? 'current';
  if (type !== 'current') fail('unavailable');
  return request('regex.replace', {type, regexes: clone(regexes)});
}
async function updateTavernRegexesWith(updater, option = {}) {
  if (typeof updater !== 'function') fail('invalid');
  const current = await getTavernRegexes({...option, type: option.type ?? 'current'});
  const next = await updater(clone(current));
  if (!Array.isArray(next)) fail('invalid');
  await replaceTavernRegexes(next, option);
  return clone(next);
}
async function importRawTavernRegex(name, content) {
  requireCapability('regex.import');
  if (typeof name !== 'string' || !name || typeof content !== 'string') fail('invalid');
  let parsed;
  try { parsed = JSON.parse(content); } catch (_) { fail('invalid'); }
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) fail('invalid');
  return request('regex.import', {name, regex: clone(parsed)});
}
function registerVariableSchema(schema, option = {}) {
  requireLive();
  if (!schema || typeof schema !== 'object' || typeof option !== 'object' || option === null || Array.isArray(option)) fail('invalid');
  const type = option.type;
  if (!['global', 'preset', 'character', 'chat', 'message'].includes(type)) fail('invalid');
  variableSchemas.set(type, schema);
}
// 每个入口映射真实 owner；大文件使用既有文档分块，不放宽普通 RPC 信封。
const unimplementedCalls = new Map();
function fileName(path) {
  if (typeof path !== 'string' || !path.length) fail('invalid');
  return path.replace(/^\/?users\/files\//, '');
}
async function getTavernFile(path) {
  requireCapability('file.read');
  if (typeof path !== 'string' || !path) fail('invalid');
  if (/^https?:\/\//i.test(path)) return window.fetch(path, {cache: 'no-store', credentials: 'omit'});
  const file = await legacyApi.readDocument('file', fileName(path));
  if (file === null) return new Response('', {status: 404});
  if (!file || typeof file.base64 !== 'string' || typeof file.mimeType !== 'string') fail('invalid');
  let binary; try { binary = atob(file.base64); } catch (_) { fail('invalid'); }
  const bytes = Uint8Array.from(binary, value => value.charCodeAt(0));
  return new Response(bytes, {headers: {'content-type': file.mimeType}});
}
async function uploadTavernFile(filename, base64) {
  requireCapability('file.write');
  if (typeof base64 !== 'string') fail('invalid');
  const receipt = await legacyApi.writeDocument('file', fileName(filename), {base64, mimeType: 'application/octet-stream'});
  if (typeof receipt?.path !== 'string' || !receipt.path) fail('invalid');
  return receipt.path;
}
async function deleteTavernFile(filename) {
  requireCapability('file.delete');
  const receipt = await request('file.delete', {path: fileName(filename)});
  return receipt?.deleted === true;
}
function packageId(value) {
  if (typeof value !== 'string' || !value) fail('invalid');
  return ['JS-Slash-Runner','tavern-helper','nyx.tavern-helper'].includes(value) ? getTavernHelperExtensionId() : value;
}
function installedPackages() {
  requireLive();
  if (!Array.isArray(state.context.pluginCatalog)) fail('unavailable');
  return state.context.pluginCatalog;
}
function packageEntry(id) { return installedPackages().find(item => item.id === packageId(id) && item.installed !== false); }
async function refreshPackages() {
  const receipt = await request('extension.catalog', {});
  if (!receipt || !Array.isArray(receipt.items)) fail('invalid');
  writeCoordinator.receiveOwnerContext({pluginCatalog: clone(receipt.items)});
}
async function getExtensionInstallationInfo(id) {
  requireCapability('extension.catalog'); await refreshPackages();
  const entry = packageEntry(id); return entry ? clone(entry) : null;
}
function extensionResponse(receipt) {
  if (!receipt || typeof receipt.ok !== 'boolean') fail('invalid');
  return new Response(JSON.stringify(receipt), {status: receipt.ok ? 200 : 404, headers: {'content-type': 'application/json'}});
}
async function installExtension(url, type = 'local') {
  requireCapability('extension.install');
  if (typeof url !== 'string' || !url || !['local','global'].includes(type)) fail('invalid');
  const receipt = await request('extension.install', {url, type});
  await refreshPackages();
  return extensionResponse(receipt);
}
async function uninstallExtension(id) {
  requireCapability('extension.uninstall');
  const receipt = await request('extension.uninstall', {id: packageId(id)});
  await refreshPackages();
  return extensionResponse(receipt);
}
async function updateExtension(id) {
  requireCapability('extension.update');
  const receipt = await request('extension.update', {id: packageId(id)});
  await refreshPackages();
  return extensionResponse(receipt);
}
async function reinstallExtension(id) {
  requireCapability('extension.reinstall');
  const receipt = await request('extension.reinstall', {id: packageId(id)});
  await refreshPackages();
  return extensionResponse(receipt);
}
async function updateHelperVersion(method) {
  requireCapability(method);
  const receipt = await request(method, {id: getTavernHelperExtensionId()});
  await refreshPackages();
  // 随应用编译的插件没有独立安装包，检查成功不等于已经完成一次版本升级。
  return receipt?.updated === true;
}
function getProxyPresetNames() {
  requireCapability('getProxyPresetNames');
  const providers = state.context.modelProviders;
  if (!Array.isArray(providers) || providers.some(item => typeof item?.name !== 'string')) fail('unavailable');
  return providers.map(item => item.name);
}
async function setScriptInfo(scriptId, info) {
  requireCapability('script.info.replace');
  if (typeof info !== 'string' || typeof scriptId !== 'string' || !scriptId) fail('invalid');
  await request('script.info.replace', {scriptId, info});
}
function replaceScriptInfo(info) { return setScriptInfo(state.context.script_id, info); }
async function rebindGlobalWorldbooks(names) {
  requireCapability('worldbook.global.rebind');
  if (!Array.isArray(names) || names.some(name => !validWorldbookName(name))) fail('invalid');
  const receipt = await request('worldbook.global.rebind', {names: clone(names)});
  if (receipt?.ok !== true || !receipt.snapshot) fail('invalid');
  writeCoordinator.receiveOwnerContext({worldbooks: clone(receipt.snapshot)});
}
async function rebindCharWorldbooks(name, books) {
  requireCapability('worldbook.character.rebind');
  if (typeof name !== 'string' || !books || typeof books !== 'object' || Array.isArray(books) ||
      !(books.primary === null || validWorldbookName(books.primary)) || !Array.isArray(books.additional) ||
      books.additional.some(value => !validWorldbookName(value))) fail('invalid');
  const receipt = await request('worldbook.character.rebind', {name, primary: books.primary, additional: clone(books.additional)});
  if (receipt?.ok !== true || !receipt.snapshot) fail('invalid');
  writeCoordinator.receiveOwnerContext({worldbooks: clone(receipt.snapshot)});
}
async function setCurrentCharLorebooks(books) {
  requireCapability('worldbook.character.replace');
  if (!books || typeof books !== 'object' || Array.isArray(books) ||
      Object.keys(books).some(key => !['primary','additional'].includes(key)) ||
      (own(books,'primary') && !(books.primary === null || validWorldbookName(books.primary))) ||
      (own(books,'additional') && (!Array.isArray(books.additional) || books.additional.some(name => !validWorldbookName(name))))) fail('invalid');
  const receipt = await request('worldbook.character.replace', {name: 'current', ...clone(books)});
  if (receipt?.ok !== true || !receipt.snapshot) fail('invalid');
  writeCoordinator.receiveOwnerContext({worldbooks: clone(receipt.snapshot)});
}
async function reloadIframe() { requireLive(); await flush(); window.location.reload(); }

async function createCharacter(name, character = {}) {
  requireCapability('character.create');
  const result = await request('character.create', {name, character: clone(character)});
  return result.created === true;
}
async function createOrReplaceCharacter(name, character = {}) {
  requireCapability('character.createOrReplace');
  const result = await request('character.createOrReplace', {name, character: clone(character)});
  return result.created === true;
}
async function deleteCharacter(name, options = {}) {
  requireCapability('character.delete');
  if (!options || typeof options !== 'object' || Array.isArray(options)) fail('invalid');
  const result = await request('character.delete', {name, delete_chats: options.delete_chats === true});
  return result.deleted === true;
}
async function replaceCharacter(name, character) {
  requireCapability('character.update');
  if (!character || typeof character !== 'object' || Array.isArray(character)) fail('invalid');
  await request('character.update', {name, character: clone(character)});
}
async function updateCharacterWith(name, updater) {
  if (typeof updater !== 'function') fail('invalid');
  const current = await getCharacter(name);
  const next = await updater(clone(current));
  await replaceCharacter(name, next);
  return clone(next);
}
async function importRawCharacter(name, content) {
  requireCapability('character.import');
  if (typeof name !== 'string' || !name || !content || typeof content.arrayBuffer !== 'function') fail('invalid');
  const bytes = new Uint8Array(await content.arrayBuffer());
  let binary = ''; for (let i = 0; i < bytes.length; i += 0x6000) binary += String.fromCharCode(...bytes.subarray(i, i + 0x6000));
  return request('character.import', {name, base64: btoa(binary)}).then(() => new Response(''));
}
async function importRawChat(name, content) {
  requireCapability('chat.import');
  if (typeof name !== 'string' || !name || typeof content !== 'string') fail('invalid');
  await request('chat.import', {name, content}); return new Response('');
}
async function importRawPreset(name, content) {
  requireCapability('preset.import');
  if (typeof name !== 'string' || !name || typeof content !== 'string') fail('invalid');
  const result = await request('preset.import', {name, content}); return result.ok === true;
}
async function importRawWorldbook(name, content) {
  requireCapability('worldbook.import');
  if (typeof name !== 'string' || !name || typeof content !== 'string') fail('invalid');
  await request('worldbook.import', {name, content}); return new Response('');
}
function getScriptTrees(option = {}) {
  requireCapability('script.trees');
  if (!option || typeof option !== 'object' || Array.isArray(option) || option.type !== 'character') fail('unsupported');
  return request('script.trees', {type: option.type, scriptId: state.context.script_id});
}
async function getScriptName() {
  requireCapability('script.name'); return request('script.name', {type: 'character', scriptId: state.context.script_id});
}
async function getScriptInfo() {
  requireCapability('script.info'); return request('script.info', {type: 'character', scriptId: state.context.script_id});
}
const api = {
  getTavernFile, uploadTavernFile, deleteTavernFile, getProxyPresetNames,
  installExtension, uninstallExtension, reinstallExtension, updateExtension,
  getExtensionInstallationInfo,
  replaceScriptInfo, rebindGlobalWorldbooks, rebindCharWorldbooks, setCurrentCharLorebooks, reloadIframe,
  updateFrontendVersion: () => updateHelperVersion('version.frontend.update'),
  updateTavernHelper: () => updateHelperVersion('version.helper.update'),
  getTavernHelperVersion: () => { requireCapability('getTavernHelperVersion'); return config.version.split('+')[0]; },
  getFrontendVersion: () => { requireCapability('getFrontendVersion'); return config.version.split('+')[0]; },
  getTavernVersion: () => getHostVersion('getTavernVersion', 'tavern'),
  getNyxCapabilities: () => capabilities,
  getNyxCapabilityDetails: () => capabilityDetails,
  getNyxBridgeState: () => Object.freeze({
    lifecycle: closed ? 'closed' : writeCoordinator.fault ? 'failed' : 'ready', capabilities, capabilityDetails,
    registeredVariableSchemas: Object.freeze([...variableSchemas.keys()]),
    unimplementedCalls: Object.fromEntries(unimplementedCalls),
  }),
  getChatMessages, setChatMessages, setChatMessage, createChatMessages, deleteChatMessages, rotateChatMessages,
  createCharacter, createOrReplaceCharacter, deleteCharacter, replaceCharacter, updateCharacterWith,
  importRawCharacter, importRawChat, importRawPreset, importRawWorldbook, getScriptTrees, getScriptName, getScriptInfo,
  replaceScriptTrees: async (trees, option = {}) => {
    requireCapability('script.trees.replace');
    if (!Array.isArray(trees) || option?.type !== 'character') fail('invalid');
    return request('script.trees.replace', {type: option.type, scriptId: state.context.script_id, trees: clone(trees)});
  },
  updateScriptTreesWith: async (updater, option = {}) => {
    if (typeof updater !== 'function' || option?.type !== 'character') fail('invalid');
    const current = await getScriptTrees(option);
    const next = await updater(clone(current));
    if (!Array.isArray(next)) fail('invalid');
    await request('script.trees.update', {type: option.type, scriptId: state.context.script_id, trees: clone(next)});
    return clone(next);
  },
  retrieveDisplayedMessage: async message_id => {
    requireCapability('message.displayed');
    if (!Number.isSafeInteger(message_id) || message_id < 0) fail('invalid');
    return request('message.displayed', {message_id});
  },
  getModelList: async custom_api => {
    requireCapability('model.list');
    if (!custom_api || typeof custom_api !== 'object' || typeof custom_api.apiurl !== 'string') fail('invalid');
    return request('model.list', {apiurl: custom_api.apiurl, key: custom_api.key});
  },
  registerMacroLike,
  unregisterMacroLike,
  getVariables, getAllVariables, replaceVariables, insertOrAssignVariables, insertVariables, updateVariablesWith, deleteVariable,
  registerVariableSchema,
  getCharData, getCharacter, getCharacterIds, getCharacterNames, getChatHistoryBrief, getChatHistoryDetail,
  getPersona, getPersonaIds, getPersonaNames, getPreset, getLoadedPresetName, getPresetNames,
  getPresetCatalog, createPreset, createOrReplacePreset, replacePreset, updatePresetWith, deletePreset,
  renamePreset, setDefaultPreset, loadPreset, setPreset,
  createPersona, createOrReplacePersona, replacePersona, updatePersonaWith, deletePersona,
  getCurrentCharacterName, getCurrentCharacterId,
  getCharAvatarPath, getCurrentPersonaName, getCurrentPersonaId, getPersonaAvatarPath,
  getTavernHelperExtensionId, getOrCreateChatLorebook, createLorebook,
  isAdmin, getExtensionStatus, getExtensionType,
  isInstalledExtension, isPresetNormalPrompt, isPresetPlaceholderPrompt, isPresetSystemPrompt,
  formatAsDisplayedMessage, formatAsTavernRegexedString, refreshOneMessage,
  getTavernRegexes, isCharacterTavernRegexesEnabled,
  getAudioList, getAudioSettings, getCurrentAudio, playAudio, pauseAudio,
  replaceAudioList, appendAudioList, setAudioSettings, audioEnable, audioMode, audioSelect, audioPlay, audioImport,
  replaceTavernRegexes, updateTavernRegexesWith, importRawTavernRegex,
  eventOn, eventOnce, eventMakeFirst, eventMakeLast, eventEmit, eventEmitAndWait,
  eventRemoveListener, eventClearEvent, eventClearListener, eventClearAll, tavern_events, iframe_events,
  ...buttonApi(() => state.context.script_id),
  eventOnButton: (name, listener) => eventOn(buttonEvent(state.context.script_id, name), listener),
  getAllEnabledScriptButtons,
  initializeGlobal, waitGlobalInitialized,
  generate: input => generateUsing('generate.start',input), generateRaw: input => generateUsing('generate.raw',input),
  stopGenerationById, stopAllGeneration: () => { for (const id of [...generations.keys()]) stopGenerationById(id); return true; },
  injectPrompts, uninjectPrompts, substitudeMacros, substituteMacros: substitudeMacros,
  triggerSlash: async command => { requireCapability('slash.trigger'); await flush(); return request('slash.trigger',{ command: String(command ?? '') }); },
  triggerSlashWithResult: async command => { requireCapability('slash.trigger'); await flush(); return request('slash.trigger',{ command: String(command ?? '') }); },
  getLorebookEntries,
  getLorebookSettings, setLorebookSettings, getCharLorebooks,
  getLorebooks: getWorldbookNames,
  getCurrentCharPrimaryLorebook,
  getChatLorebook: () => getChatWorldbookName('current'),
  setLorebookEntries, createLorebookEntries, createLorebookEntry,
  deleteLorebookEntries, deleteLorebookEntry, replaceLorebookEntries,
  updateLorebookEntriesWith, updatelorebookEntriesWith: updateLorebookEntriesWith,
  getWorldbookNames, getCharWorldbookNames, getChatWorldbookName, getWorldbook,
  getGlobalWorldbookNames,
  replaceWorldbook, updateWorldbookWith, createWorldbookEntries, deleteWorldbookEntries,
  createWorldbook, createOrReplaceWorldbook, deleteWorldbook,
  deleteLorebook: deleteWorldbook, rebindChatWorldbook, setChatLorebook,
  getOrCreateChatWorldbook,
  getLastMessageId: () => Math.max(state.messages.length-1, 0),
  getCurrentMessageId: () => state.context.message_id ?? fail('unavailable'),
  getIframeName: () => Number.isSafeInteger(state.context.message_id) ? 'TH-message--' + state.context.message_id + '--0' :
    typeof state.context.script_id === 'string' && state.context.script_id ? 'TH-script--' + state.context.script_id : fail('unavailable'),
  getMessageId: name => {
    const parts = String(name ?? '').split('--');
    const id = Number(parts[1]);
    if (parts[0] !== 'TH-message' || !parts[1] || !Number.isSafeInteger(id) || id < 0) fail('invalid');
    return id;
  },
  getScriptId: () => state.context.script_id ?? fail('unavailable'),
  errorCatched,
};
// 能力门禁由每个实现自己声明（读变量按 scope、生成按 generate.*），
// 不在入口统一包裹：本地 getter 的数据缺失要报 unavailable，而不是把方法判为不存在。
Object.assign(window, api);
window.TavernHelper = Object.assign(window.TavernHelper ?? {}, api);
if (!state.context.worldbookSettings &&
    (capabilities['worldbook.settings'] === 'supported' || capabilities['worldbook.settings'] === 'partial')) {
  request('worldbook.settings').then(value => {
    if (value && typeof value === 'object' && !Array.isArray(value)) worldbookSettingsMirror = record(value);
  }).catch(() => {});
}
// 原生卡脚本入口：新卡直接按原生方法名调用，旧酒馆卡继续走上方的 TavernHelper 兼容面。
// 两条路共用同一个原生 dispatcher、能力表和请求租约，不存在第二套业务状态。
const nyxMethods = Object.freeze(new Set([
  'file.read','file.write','file.delete','preset.proxy.names','script.info.replace',
  'extension.catalog','extension.install','extension.uninstall','extension.reinstall','extension.update',
  'worldbook.character.rebind','worldbook.character.replace','worldbook.global.rebind',
  'version.frontend.update','version.helper.update',
  'state.persist','ui.popup','ui.notice','ui.notice.clear','chat.messages.set','chat.messages.create','chat.messages.delete','chat.messages.rotate',
  'vars.replace','resource.document','resource.worldbook.get','resource.worldbook.document','resource.worldbook.replace','resource.worldbook.entries',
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
    ({signal: persistSignal, revision}) => nyxCall('state.persist', {revision}, {signal: persistSignal}),
    options,
  ),
});
window.Nyx = nyx;
const interactionText = value => {
  if (typeof value !== 'string') return String(value?.textContent ?? value ?? '');
  if (!value.includes('<')) return value;
  const template = document.createElement('template');
  template.innerHTML = value;
  template.content.querySelectorAll('script,style').forEach(node => node.remove());
  template.content.querySelectorAll('br').forEach(node => node.replaceWith('\n'));
  return template.content.textContent ?? '';
};
if (!window.toastr) {
  let noticeSequence = 0;
  const pendingNotices = new WeakMap();
  const toast = kind => (message, title = '', options = {}) => {
    requireLive(); options = record(options ?? {});
    const id = 'card-notice-' + (++noticeSequence);
    const token = Object.freeze({nyxNoticeId: id});
    const duration = Number(options.timeOut ?? 3000);
    if (!Number.isFinite(duration)) fail('invalid');
    const pending = request('ui.notice', {id, kind, message: interactionText(message),
      title: interactionText(title), durationMs: Math.max(500, Math.min(30000, Math.round(duration)))});
    pendingNotices.set(token, pending);
    pending.catch(error => console.error('[Nyx notice]', error.code ?? 'unavailable'));
    return token;
  };
  const clear = token => {
    requireLive();
    const pending = token && typeof token === 'object' ? pendingNotices.get(token) : null;
    const id = token?.nyxNoticeId;
    const done = Promise.resolve(pending).then(() => request('ui.notice.clear', id ? {id} : {}));
    done.catch(error => console.error('[Nyx notice]', error.code ?? 'unavailable'));
    return done;
  };
  window.toastr = {info: toast('info'), success: toast('success'), warning: toast('warning'),
    error: toast('error'), clear, remove: clear};
}
// 宿主先在已授权文档中预加载清单；在作者脚本执行前同步发布加载成功的库。
const offlineLibraries = bridge.offlineLibraries ?? {};
const offlineLibraryModules = bridge.offlineLibraryModules ?? {};
for (const name of ['_', 'Vue', 'z', 'YAML']) {
  if (!own(offlineLibraries, name)) continue;
  const module = own(offlineLibraryModules, name) ? offlineLibraryModules[name] : null;
  if (!module) {
    console.warn('[Nyx offline script unavailable]', name);
    continue;
  }
  // YAML 必须是审核版 yaml 2，与上游相同，保留 Document/merge/诊断而不伪造 js-yaml 别名。
  const value = name === '_' ? module.default : module;
  initializeGlobal(name, value);
}
bridge.offlineLibrariesReady = Promise.resolve();
bindGlobal('Mvu');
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
}
// 后台脚本的 jQuery 与酒馆助手一致，默认查询同会话父页；只登记真实挂载的脚本，卸载即移除。
const backgroundScriptUi = (() => {
  const id = window.__nyxBackgroundScriptId;
  if (typeof id !== 'string' || !id) return null;
  let doc;
  try { doc = window.parent?.document; } catch (_) { return null; }
  if (typeof doc?.createElement !== 'function' || !doc.body) return null;
  let root = doc.getElementById('tavern_helper');
  if (!root) {
    root = doc.createElement('div'); root.id = 'tavern_helper'; root.hidden = true;
    root.setAttribute('data-nyx-background-scripts', ''); doc.body.appendChild(root);
  }
  const node = doc.createElement('div');
  node.setAttribute('data-type', 'script'); node.setAttribute('data-script-id', id);
  root.appendChild(node);
  return {document: doc, root, node};
})();
function releaseBackgroundScriptUi() {
  if (!backgroundScriptUi) return;
  const {root, node} = backgroundScriptUi;
  node.remove();
  if (root.hasAttribute('data-nyx-background-scripts') && root.childElementCount === 0) root.remove();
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
  const jqEventStore = new WeakMap();
  const jqEventTokens = events => String(events ?? '').split(/\s+/).filter(Boolean).map(value => {
    const parts = value.split('.');
    return {type: parts.shift() || '', namespaces: parts.filter(Boolean)};
  });
  const jqEventHandler = (handler, target, event) => {
    if (handler === false) {
      event.preventDefault(); event.stopImmediatePropagation(); return;
    }
    if (typeof handler === 'function') return handler.call(target, event);
    if (handler && typeof handler.handleEvent === 'function') return handler.handleEvent.call(target, event);
  };
  const jqDelegatedTarget = (target, root, selector) => {
    let node = target?.nodeType === 1 ? target : target?.parentElement;
    while (node) {
      if (node.matches?.(selector)) return node;
      if (node === root) break;
      node = node.parentElement;
    }
    return null;
  };
  const jqBind = (root, events, selector, handler) => {
    if (!root?.addEventListener) return;
    const delegated = typeof selector === 'string';
    if (!delegated) { handler = selector; selector = null; }
    if (typeof handler !== 'function' && handler !== false && typeof handler?.handleEvent !== 'function') return;
    const records = jqEventStore.get(root) ?? [];
    jqEventStore.set(root, records);
    for (const token of jqEventTokens(events)) {
      if (!token.type) continue;
      const listener = event => {
        const target = selector ? jqDelegatedTarget(event.target, root, selector) : root;
        if (target) jqEventHandler(handler, target, event);
      };
      root.addEventListener(token.type, listener);
      records.push({type: token.type, namespaces: token.namespaces, selector, handler, listener});
    }
  };
  const jqUnbind = (root, events, selector, handler) => {
    if (!root?.removeEventListener) return;
    if (typeof selector !== 'string' && handler === undefined) { handler = selector; selector = null; }
    const requested = jqEventTokens(events);
    const records = jqEventStore.get(root) ?? [];
    const matches = record => {
      const tokens = requested.length ? requested : [{type: '', namespaces: []}];
      return tokens.some(token =>
        (!token.type || token.type === record.type) &&
        token.namespaces.every(namespace => record.namespaces.includes(namespace)) &&
        (selector === null || selector === undefined || selector === record.selector) &&
        (handler === undefined || handler === record.handler)
      );
    };
    for (let index = records.length - 1; index >= 0; index--) {
      if (!matches(records[index])) continue;
      root.removeEventListener(records[index].type, records[index].listener);
      records.splice(index, 1);
    }
    if (!records.length) jqEventStore.delete(root);
  };
  // prop 读取真实 DOM property（尤其 checkbox.checked），不能用 attr 的字符串值替代。
  const jqPropFix = new Map([['for', 'htmlFor'], ['class', 'className'],
    ...['tabIndex','readOnly','maxLength','cellSpacing','cellPadding','rowSpan','colSpan','useMap','frameBorder','contentEditable']
      .map(name => [name.toLowerCase(), name])]);
  const jqPropName = (el, key) => el.namespaceURI && el.namespaceURI !== 'http://www.w3.org/1999/xhtml'
    ? String(key) : jqPropFix.get(String(key)) ?? String(key);
  const wrapEl = els => {
    const list = els.filter(Boolean);
    const obj = {
      length: list.length,
      0: list[0],
      toArray() { return list.slice(); },
      each(fn) { list.forEach((el, i) => fn.call(el, i, el)); return obj; },
      not(sel) { return wrapEl(list.filter(el => typeof sel === 'string' ? !el.matches?.(sel) : el !== sel)); },
      filter(sel) { return wrapEl(list.filter(el => typeof sel === 'string' ? el.matches?.(sel) : typeof sel === 'function' ? sel(el) : el === sel)); },
      remove() { list.forEach(el => el.remove?.()); return obj; },
      html(v) { if (v === undefined) return list[0]?.innerHTML ?? ''; list.forEach(el => { el.innerHTML = String(v); void execScripts(Array.from(el.querySelectorAll('script')), el, document.baseURI).catch(err => reportLoadFailure(el, document.baseURI, err)); }); return obj; },
      text(v) { if (v === undefined) return list[0]?.textContent ?? ''; list.forEach(el => { el.textContent = String(v); }); return obj; },
      append(v) { const nodes = v?.toArray?.() ?? (v?.nodeType ? [v] : []); list.forEach((el, index) => { if (typeof v === 'string') el.insertAdjacentHTML('beforeend', v); else nodes.forEach(node => el.appendChild(index === list.length - 1 ? node : node.cloneNode(true))); }); return obj; },
      appendTo(target) { jq(target).append(obj); return obj; },
      clone() { return wrapEl(list.map(el => el.cloneNode(true))); },
      empty() { list.forEach(el => { el.innerHTML = ''; }); return obj; },
      show() { list.forEach(el => { el.style.display = ''; }); return obj; },
      hide() { list.forEach(el => { el.style.display = 'none'; }); return obj; },
      addClass(c) { list.forEach(el => String(c).split(/\s+/).filter(Boolean).forEach(x => el.classList.add(x))); return obj; },
      removeClass(c) { list.forEach(el => String(c).split(/\s+/).filter(Boolean).forEach(x => el.classList.remove(x))); return obj; },
      toggleClass(c, f) { list.forEach(el => el.classList.toggle(c, f)); return obj; },
      attr(k, v) { if (v === undefined) return list[0]?.getAttribute(k); list.forEach(el => el.setAttribute(k, String(v))); return obj; },
      prop(k, v) {
        if (k && typeof k === 'object') { for (const key of Object.keys(k)) obj.prop(key, k[key]); return obj; }
        if (v === undefined) { const el = list[0]; return el && ![2,3,8].includes(el.nodeType) ? el[jqPropName(el, k)] : undefined; }
        list.forEach((el, index) => {
          if ([2,3,8].includes(el.nodeType)) return;
          const key = jqPropName(el, k), next = typeof v === 'function' ? v.call(el, index, el[key]) : v;
          if (next !== undefined) el[key] = next;
        });
        return obj;
      },
      removeProp(k) { list.forEach(el => { delete el[jqPropName(el, k)]; }); return obj; },
      css(k, v) { if (typeof k === 'object') { list.forEach(el => Object.assign(el.style, k)); } else if (v === undefined) { return list[0] ? getComputedStyle(list[0])[k] : ''; } else { list.forEach(el => { el.style[k] = v; }); } return obj; },
      on(ev, selector, fn) { list.forEach(el => jqBind(el, ev, selector, fn)); return obj; },
      off(ev, selector, fn) { list.forEach(el => jqUnbind(el, ev, selector, fn)); return obj; },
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
              // 只补发载入脚本新注册的 ready 回调，避免重跑当前文档已有的初始化监听器。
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
  const jq = (sel, context) => {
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
      const root = context?.toArray?.()[0] ?? context ?? backgroundScriptUi?.document ?? document;
      return wrapEl(Array.from(root?.querySelectorAll?.(sel) ?? []));
    }
    if (sel?.toArray) return wrapEl(sel.toArray());
    if (sel && sel.nodeType) return wrapEl([sel]);
    return wrapEl([]);
  };
  jq.ajax = opts => fetch(opts.url, { method: opts.method || opts.type || 'GET', body: opts.data }).then(r => r.text());
  jq.get = (url, cb) => fetch(url).then(r => r.text()).then(t => { cb?.(t); return t; });
  window.jQuery = window.$ = jq;
}
async function loadWorldInfo(name) {
  requireCapability('worldbook.document');
  if (!validWorldbookName(name)) fail('invalid');
  const chunks = [], encoder = new TextEncoder(), maxBytes = 24 * 1024 * 1024;
  let offset = 0, revision, total, bytes = 0;
  // A normal page carries 32 Ki UTF-16 units; bound aggregate bytes as pages arrive.
  for (let count = 0; count <= 1024; count++) {
    const params = {name, offset, ...(revision === undefined ? {} : {revision})};
    // Only this side-effect-free read retries a rate-limit rejection. All other
    // errors, including revision/lease expiry, propagate without another call.
    let response;
    for (let retry = 0; ; retry++) {
      try { response = await request('worldbook.document', params); break; }
      catch (error) {
        if (error?.code !== 'busy' || retry >= 2) throw error;
        await new Promise(resolve => setTimeout(resolve, 1050));
        requireLive();
      }
    }
    const page = worldbookReply(response, ['name','offset','nextOffset','total','revision','chunk']);
    if (page.name !== name || page.offset !== offset ||
        !Number.isSafeInteger(page.total) || page.total < 0 ||
        typeof page.revision !== 'string' || !page.revision.length ||
        (revision !== undefined && page.revision !== revision)) fail('stale');
    if (page.total > maxBytes) fail('limit');
    if (revision === undefined) { revision = page.revision; total = page.total; }
    else if (page.total !== total) fail('stale');
    if (page.chunk !== null && typeof page.chunk !== 'string') fail('invalid');
    if (page.chunk !== null) {
      bytes += encoder.encode(page.chunk).length;
      if (bytes > maxBytes) fail('limit');
      chunks.push(page.chunk);
    }
    const next = page.nextOffset;
    if (next === null) {
      if (offset + (page.chunk?.length ?? 0) !== page.total) fail('invalid');
      const encoded = chunks.join('');
      if (encoded.length !== total || encoder.encode(encoded).length > maxBytes) fail('limit');
      let value;
      try { value = JSON.parse(encoded); } catch (_) { fail('invalid'); }
      if (!value || typeof value !== 'object' || Array.isArray(value)) fail('invalid');
      return value;
    }
    if (!Number.isSafeInteger(next) || next <= offset || next > page.total ||
        next !== offset + (page.chunk?.length ?? 0)) fail('invalid');
    offset = next;
  }
  fail('limit');
}
if (!window.SillyTavern) {
  const eventSource = {
    on: (type, fn) => eventOn(type, fn),
    once: (type, fn) => eventOnce(type, fn),
    off: (type, fn) => eventRemoveListener(type, fn),
    removeListener: (type, fn) => eventRemoveListener(type, fn),
    emit: (type, ...args) => hostEventNames.has(type) ? dispatch(type, args, true) : eventEmit(type, ...args),
    emitAndWait: (type, ...args) => {
      if (hostEventNames.has(type)) void dispatch(type, args, false);
      else eventEmitAndWait(type, ...args);
    },
  };
  const localVars = {
    get: key => getVariables({ type: 'chat' })[key],
    set: (key, val) => insertOrAssignVariables({ [key]: val }, { type: 'chat' }),
    has: key => own(getVariables({ type: 'chat' }), key),
    del: key => deleteVariable(key, { type: 'chat' }),
  };
  // ST 活镜像保持数组与楼层引用；完整行仅通过分页文档读取，不向通用快照加入大聊天文件。
  const stChat = [], chatMetadata = {}, extensionSettings = {}, chatCompletionSettings = {};
  const settingsKey = 'nyxExtensionSettings';
  const settingsTarget = () => {
    const extensionId = state.context.extension_id;
    if (typeof extensionId === 'string' && extensionId) return {type: 'extension', extension_id: extensionId};
    return {type: 'script', script_id: frameScriptId ?? state.context.script_id};
  };
  let settingsBase = {};
  const syncExtensionSettings = () => {
    if (!sameJson(extensionSettings, settingsBase)) return;
    const scope = settingsTarget();
    if (![true, 'partial'].includes(capabilities['vars.read.' + scope.type]) ||
        typeof scope[scope.type + '_id'] !== 'string') return;
    const value = getVariables(scope)[settingsKey] ?? {};
    if (sameJson(settingsBase, value)) return;
    const next = record(value);
    for (const key of Object.keys(extensionSettings)) delete extensionSettings[key];
    Object.assign(extensionSettings, next); settingsBase = clone(next);
  };
  const settingsSource = () => {
    const value = state.context.chatCompletionSettings;
    return value && typeof value === 'object' && !Array.isArray(value) ? record(value) : null;
  };
  const samplingFields = new Set(['temp_openai', 'top_p_openai', 'freq_pen_openai', 'pres_pen_openai', 'openai_max_tokens']);
  let samplingBase = {};
  const syncSamplingSettings = () => {
    if (!sameJson(chatCompletionSettings, samplingBase)) return;
    const next = settingsSource() ?? {};
    for (const key of Object.keys(chatCompletionSettings)) delete chatCompletionSettings[key];
    Object.assign(chatCompletionSettings, next); samplingBase = clone(next);
  };
  const saveSettingsDebounced = ({signal} = {}) => {
    requireLive();
    const pending = (async () => {
      if (signal?.aborted) fail('cancelled');
      // extensionSettings 是当前脚本/扩展的会话私有数据，经既有变量 owner 保存。
      const privateSettings = record(extensionSettings);
      const privateChanged = !sameJson(privateSettings, settingsBase);
      let privateScope, privateVariables;
      if (privateChanged) {
        privateScope = target(settingsTarget());
        requireCapability('vars.set');
        privateVariables = getVariables(privateScope);
        if (!sameJson(privateVariables[settingsKey] ?? {}, settingsBase)) fail('stale');
      }
      const settings = record(chatCompletionSettings), source = settingsSource();
      let samplingSaved;
      if (!sameJson(settings, samplingBase)) {
        requireCapability('settings.session.sampling');
        if (!source) fail('unsupported');
        if (!sameJson(source, samplingBase)) fail('stale');
        const changed = Object.keys(settings).filter(key => !own(samplingBase, key) || !sameJson(settings[key], samplingBase[key]));
        const reset = Object.keys(samplingBase).filter(key => !own(settings, key));
        if ([...changed, ...reset].some(key => !samplingFields.has(key))) fail('unsupported');
        for (const key of changed) {
          const value = settings[key];
          if (value !== null && (typeof value !== 'number' || !Number.isFinite(value) ||
              (key === 'openai_max_tokens' && !Number.isSafeInteger(value)))) fail('invalid');
        }
        if (signal?.aborted) fail('cancelled');
        const patch = Object.fromEntries(changed.map(key => [key, settings[key]]));
        // 使用既有跨帧写队列、快照和修订屏障，不创建第二套设置 owner。
        const after = clone(state); after.context.chatCompletionSettings = settings;
        const opId = 'sampling-' + (++sequence);
        samplingSaved = writeCoordinator.write(snapshot(after), expectedRevision =>
          request('resource.document', {op: 'sessionSettings.set', settings: patch, reset, opId, expectedRevision}, {signal}), false);
        samplingBase = clone(settings);
      }
      if (privateChanged) {
        replaceAt({...privateVariables, [settingsKey]: privateSettings}, privateScope);
        settingsBase = clone(privateSettings);
      }
      if (samplingSaved) await samplingSaved;
      await flush({signal});
    })();
    pending.catch(error => console.error('[Nyx settings]', error.code ?? 'save_failed'));
    return pending;
  };
  syncExtensionSettings(); syncSamplingSettings();
  const stBases = new WeakMap(), stEditBases = new WeakMap(), stVariableBases = new WeakMap(), stSourceIndices = new WeakMap();
  let stMutation = -1, stMetadataBase = null, stMetadataDocumentBase = null, stMetadataVariableBase = null;
  let stDocumentRevision = -1, stAutoAttemptRevision = -1, stDocumentPending = null, stHydrationSequence = 0, stRefreshQueued = false;
  const withoutVariables = value => { const copy = clone(value); delete copy.variables; return copy; };
  const currentChatId = () => state.context.chatId ?? 'nyx-chat';
  const stIndices = () => {
    const values = state.context.chatMessageIndices ?? state.messages.map((_, id) => id);
    if (!Array.isArray(values) || values.some((id, i) => !Number.isSafeInteger(id) || id < 0 ||
        id >= state.messages.length || (i > 0 && id <= values[i - 1]))) fail('invalid');
    return values;
  };
  const stMessage = m => {
    const extra = clone(m.swipes_info[m.swipe_id] ?? {});
    if (m.role === 'system' && extra.type === undefined) extra.type = 'narrator';
    return {
      name: m.name, is_user: m.role === 'user', is_system: m.is_hidden,
      mes: m.swipes[m.swipe_id] ?? '', swipe_id: m.swipe_id, swipes: clone(m.swipes),
      variables: clone(m.swipes_data), swipe_info: clone(m.swipes_info), extra,
    };
  };
  const syncStMirror = () => {
    syncSamplingSettings();
    const indices = stIndices();
    if (stMutation === mutation) return;
    stMutation = mutation;
    const currentById = new Map(stChat.map(entry => [stSourceIndices.get(entry), entry]));
    indices.forEach((sourceId, i) => {
      const m = state.messages[sourceId], current = currentById.get(sourceId);
      if (current && typeof current === 'object' && sameJson(stBases.get(current), m)) { stChat[i] = current; return; }
      const next = current && typeof current === 'object' ? current : {};
      const projected = stMessage(m), previousBase = stEditBases.get(next);
      // 底层消息变化先更新公开投影，send_date 与其他原文档字段保留至完整读取覆盖。
      Object.assign(next, projected);
      stBases.set(next, clone(m));
      stEditBases.set(next, previousBase ? {...previousBase, ...withoutVariables(projected)} : withoutVariables(next));
      stVariableBases.set(next, clone(next.variables ?? null)); stSourceIndices.set(next, sourceId);
      stChat[i] = next;
    });
    stChat.length = indices.length;
    const chatVariables = state.variables.chat ?? {};
    if (!sameJson(stMetadataBase, chatVariables)) {
      stMetadataBase = clone(chatVariables);
      chatMetadata.variables = clone(chatVariables);
      stMetadataVariableBase = clone(chatVariables);
    }
    if (stDocumentRevision < 0) {
      try { chatMetadata.world_info = getCurrentCharPrimaryLorebook(); } catch (_) { chatMetadata.world_info = null; }
      stMetadataDocumentBase = stMetadataDocumentBase === null ? withoutVariables(chatMetadata) :
        {...stMetadataDocumentBase, world_info: chatMetadata.world_info};
    }
  };
  const stMirrorDirty = () => {
    const indices = stIndices();
    return stChat.length !== indices.length || stChat.some((entry, id) =>
      !entry || stSourceIndices.get(entry) !== indices[id] || !sameJson(stEditBases.get(entry), withoutVariables(entry)) ||
      !sameJson(stVariableBases.get(entry), entry.variables ?? null)) ||
      !sameJson(stMetadataDocumentBase, withoutVariables(chatMetadata)) ||
      !sameJson(stMetadataVariableBase, chatMetadata.variables ?? null);
  };
  async function hydrateStDocument({fresh = false, signal} = {}) {
    if (!legacyApi || !nyxSupports('resource.document')) return;
    if (stDocumentPending && !fresh) return stDocumentPending.promise;
    if (fresh) stDocumentPending?.controller?.abort();
    const id = currentChatId(), revision = state.revision, ticket = ++stHydrationSequence;
    const controller = typeof AbortController === 'function' ? new AbortController() : null;
    const abort = () => controller?.abort();
    signal?.addEventListener('abort', abort, {once: true});
    if (signal?.aborted) abort();
    const pending = {controller, promise: null};
    pending.promise = (async () => {
      const rows = await legacyApi.readDocument('chat', id, {signal: controller?.signal ?? signal});
      requireLive();
      if (ticket !== stHydrationSequence || id !== currentChatId() || revision !== state.revision ||
          !sameJson(state.messages, committed.messages) || !sameJson(state.variables.chat, committed.variables.chat)) fail('stale');
      if (!fresh) { syncStMirror(); if (stMirrorDirty()) return; }
      const indices = stIndices();
      if (!Array.isArray(rows) || rows.length !== indices.length + 1 ||
          rows.some(row => !row || typeof row !== 'object' || Array.isArray(row))) fail('invalid');
      const metadata = rows[0].chat_metadata ?? {};
      if (!metadata || typeof metadata !== 'object' || Array.isArray(metadata)) fail('invalid');
      rows.slice(1).forEach((row, id) => {
        const current = stChat[id];
        const next = current && typeof current === 'object' ? current : {};
        for (const key of Object.keys(next)) delete next[key];
        Object.assign(next, clone(row));
        stChat[id] = next; stBases.set(next, clone(state.messages[indices[id]])); stEditBases.set(next, withoutVariables(next));
        stVariableBases.set(next, clone(next.variables ?? null)); stSourceIndices.set(next, indices[id]);
      });
      stChat.length = rows.length - 1;
      for (const key of Object.keys(chatMetadata)) delete chatMetadata[key];
      Object.assign(chatMetadata, clone(metadata));
      stMetadataBase = clone(state.variables.chat ?? {}); stMetadataDocumentBase = withoutVariables(chatMetadata);
      stMetadataVariableBase = clone(chatMetadata.variables ?? null);
      stMutation = mutation; stDocumentRevision = revision;
    })().finally(() => {
      signal?.removeEventListener('abort', abort);
      if (stDocumentPending === pending) stDocumentPending = null;
    });
    stDocumentPending = pending;
    return pending.promise;
  }
  refreshStDocument = () => {
    if (closed || !runtimeReady || !legacyApi || !nyxSupports('resource.document') || legacySaving ||
        stRefreshQueued || stDocumentPending || stDocumentRevision === state.revision || stAutoAttemptRevision === state.revision) return;
    stRefreshQueued = true;
    Promise.resolve().then(() => {
      if (!closed && !legacySaving) { stAutoAttemptRevision = state.revision; return hydrateStDocument(); }
    }).catch(() => {}).finally(() => { stRefreshQueued = false; });
  };
  releaseStDocument = () => { ++stHydrationSequence; stDocumentPending?.controller?.abort(); };
  // 变量沿用既有写穿与屏障；保存完成后用同一原文档刷新 live，供作者与 JSONL 导出逐字段核对。
  const saveChat = async ({signal} = {}) => {
    requireLive(); syncStMirror();
    ++legacySaving; legacyApi?.notify();
    try {
      const indices = stIndices();
      if (stChat.length !== indices.length) fail('unsupported');
      const changes = [];
      stChat.forEach((entry, id) => {
        const sourceId = indices[id], source = state.messages[sourceId];
        if (!entry || typeof entry !== 'object' || stSourceIndices.get(entry) !== sourceId ||
            !sameJson(stEditBases.get(entry), withoutVariables(entry))) fail('unsupported');
        if (sameJson(stVariableBases.get(entry), entry.variables ?? null)) return;
        const tables = entry.variables;
        if (!tables || typeof tables !== 'object') fail('invalid');
        source.swipes_data.forEach((data, swipe) => {
          const value = tables[swipe] ?? {};
          if (!sameJson(value, data)) changes.push([value, {type: 'message', message_id: sourceId, swipe_id: swipe}]);
        });
      });
      if (!sameJson(stMetadataDocumentBase, withoutVariables(chatMetadata))) fail('unsupported');
      const metadataVariables = chatMetadata.variables ?? {};
      if (!sameJson(stMetadataVariableBase, chatMetadata.variables ?? null) &&
          !sameJson(metadataVariables, state.variables.chat ?? {})) changes.push([metadataVariables, {type: 'chat'}]);
      changes.forEach(([value, t]) => replaceAt(value, t));
      await flush({signal});
      await hydrateStDocument({fresh: true, signal});
    } finally {
      --legacySaving; legacyApi?.notify();
    }
  };
  const POPUP_TYPE = Object.freeze({ TEXT: 1, CONFIRM: 2, INPUT: 3, DISPLAY: 4, CROP: 5 });
  const POPUP_RESULT = Object.freeze({ AFFIRMATIVE: 1, NEGATIVE: 0, CANCELLED: null,
    CUSTOM1: 1001, CUSTOM2: 1002, CUSTOM3: 1003, CUSTOM4: 1004, CUSTOM5: 1005,
    CUSTOM6: 1006, CUSTOM7: 1007, CUSTOM8: 1008, CUSTOM9: 1009 });
  // 确认、输入和关闭均取自当前原生对话框；CROP 无法由文本交互表达，明确拒绝。
  const callGenericPopup = async (content, type = POPUP_TYPE.TEXT, inputValue, options = {}) => {
    requireLive(); options = record(options ?? {});
    const kind = ({1: 'text', 2: 'confirm', 3: 'input', 4: 'display'})[type];
    if (!kind) fail('unsupported');
    const buttons = options.customButtons ?? [];
    if (!Array.isArray(buttons) || buttons.length > 5) fail('invalid');
    const result = await request('ui.popup', {
      kind, message: interactionText(content), title: interactionText(options.title ?? ''),
      defaultValue: String(inputValue ?? ''),
      confirmLabel: typeof options.okButton === 'string' ? options.okButton : '确定',
      cancelLabel: typeof options.cancelButton === 'string' ? options.cancelButton : '取消',
      multiline: !!(options.rows > 1 || options.multiline),
      customButtons: buttons.map(value => typeof value === 'string' ? value : String(value?.text ?? value?.label ?? '')),
    }, {signal: options.signal});
    return kind === 'input' ? (result.code === 1 ? result.value : null) : result.code;
  };
  // 绝不暴露凭据；脚本拿到的是可自由修改的新空对象。
  const getRequestHeaders = () => ({});
  // ST 候选切换复用同一条消息写入链路，保留宿主的会话、候选和保存校验。
  const swipeTo = async (_event, direction, options = {}) => {
    requireLive();
    options = record(options);
    const id = index(options.forceMesId ?? state.messages.length - 1);
    const entry = state.messages[id];
    const selected = options.forceSwipeId === undefined ? entry.swipe_id +
      (direction === 'right' ? 1 : direction === 'left' ? -1 : fail('invalid')) : integer(options.forceSwipeId);
    if (selected < 0 || selected >= entry.swipes.length) fail('invalid');
    if (selected === entry.swipe_id) return;
    await setChatMessages([{message_id: id, swipe_id: selected}]);
  };
  window.swipe = swipeTo;
  const currentCharacter = () => {
    const source = state.context.characterData ?? {}, data = {}, extensions = {};
    // 同步上下文只投影标量；完整 extensions、脚本与内嵌书由 document 分页接口返回。
    for (const [key, value] of Object.entries(source.data ?? source)) {
      if (value === null || ['string', 'number', 'boolean'].includes(typeof value)) data[key] = value;
    }
    for (const [key, value] of Object.entries(source.data?.extensions ?? source.extensions ?? {})) {
      if (value === null || ['string', 'number', 'boolean'].includes(typeof value)) extensions[key] = value;
    }
    try { extensions.world = getCurrentCharPrimaryLorebook(); } catch (_) { extensions.world ??= ''; }
    data.extensions = extensions;
    return {
      name: source.name ?? data.name ?? state.context.characterName ?? '',
      avatar: source.avatar ?? state.context.avatar ?? state.context.characterAvatar,
      chat: source.chat ?? currentChatId(),
      description: data.description,
      personality: data.personality,
      scenario: data.scenario,
      data,
    };
  };
  const getContext = () => {
    syncStMirror(); syncExtensionSettings(); refreshStDocument();
    const generating = state.context.generation?.generatingMessageIndex;
    return {
      chatId: currentChatId(),
      getCurrentChatId: currentChatId,
      characterId: 0,
      characters: [currentCharacter()],
      groupId: null,
      streamingProcessor: state.context.generation?.busy === true || (Number.isSafeInteger(generating) && generating >= 0) ? {messageId: generating} : null,
      name1: state.context.userName ?? '',
      name2: state.context.characterName ?? '',
      chat: stChat,
      chatMetadata,
      extensionSettings,
      saveSettingsDebounced,
      chatCompletionSettings,
      eventSource,
      eventTypes: tavern_events,
      event_types: tavern_events,
      variables: { local: localVars },
      substituteParams: substitudeMacros,
      saveChat,
      openCharacterChat: (id, options) => legacyApi?.openCharacterChat(id, options) ?? Promise.reject(Object.assign(Error('unavailable'), {code: 'unavailable'})),
      swipe: {to: swipeTo},
      saveMetadata: saveChat,
      saveMetadataDebounced: () => void saveChat().catch(() => {}),
      executeSlashCommandsWithOptions: async text => ({ pipe: await api.triggerSlash(text), isError: false }),
      getWorldInfoNames: getWorldbookNames,
      isMobile: () => true,
      callGenericPopup, POPUP_TYPE, POPUP_RESULT, getRequestHeaders,
    };
  };
  window.SillyTavern = {
    getContext,
    // MVU 从顶层上下文核对消息作者；名称随权威快照更新，不能只在 getContext 中提供。
    get name1() { return state.context.userName ?? ''; },
    get name2() { return state.context.characterName ?? ''; },
    get chat() { syncStMirror(); return stChat; },
    get chatMetadata() { syncStMirror(); return chatMetadata; },
    get extensionSettings() { syncExtensionSettings(); return extensionSettings; },
    saveSettingsDebounced,
    get chatCompletionSettings() { syncStMirror(); return chatCompletionSettings; },
    getCurrentChatId: currentChatId,
    getCharacterId: () => 0,
    saveChat,
    openCharacterChat: (id, options) => legacyApi?.openCharacterChat(id, options) ?? Promise.reject(Object.assign(Error('unavailable'), {code: 'unavailable'})),
    callGenericPopup, POPUP_TYPE, POPUP_RESULT, getRequestHeaders,
    eventSource,
    eventTypes: tavern_events,
    event_types: tavern_events,
    variables: { local: localVars },
    loadWorldInfo,
  };
} else {
  if (typeof window.SillyTavern.getCurrentChatId !== 'function') {
    window.SillyTavern.getCurrentChatId = () => state.context.chatId ?? 'nyx-chat';
  }
  if (typeof window.SillyTavern.loadWorldInfo !== 'function') {
    window.SillyTavern.loadWorldInfo = loadWorldInfo;
  }
}
// 后台脚本按 ST 惯例从 parent 取得上下文；父页只转发当前仍存活文档的真实接口。
// 接口仍使用发布文档自己的原生租约，父页不会创建另一套请求身份。
function publishHostFacade(name, value) {
  const host = globalRegistry.host;
  if (host === window || value === undefined) return;
  const descriptor = Object.getOwnPropertyDescriptor(host, name);
  const binding = globalRegistry.bindings.get(name);
  if (descriptor && (!binding || descriptor.get !== binding.getter || descriptor.set !== binding.setter)) return;
  publishGlobal(name, value, globalOwner);
  if (!binding) {
    const getter = () => currentGlobal(name)?.value;
    globalRegistry.bindings.set(name, {getter});
    Object.defineProperty(host, name, {configurable: true, get: getter});
  }
}
publishHostFacade('SillyTavern', window.SillyTavern);
publishHostFacade('swipe', window.swipe);
legacyApi = createTavernLegacyApi(window, {
  request, isLive: () => !closed, context: () => state.context,
  isSaving: () => legacySaving > 0, host: globalRegistry.host,
});
Object.defineProperty(window, '__nyxTavernModules', {value: legacyApi, configurable: true});
publishHostFacade('__nyxTavernModules', legacyApi);
legacyApi.notify();
const releaseComposer = createTavernComposerAdapter(window, request, () => !closed,
  [true, 'partial'].includes(nativeCapabilities['chat.draft.get']) &&
  [true, 'partial'].includes(nativeCapabilities['chat.draft.set']));
releaseComposer.applySnapshot?.(initialComposer);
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
      get: () => { try { return closed ? undefined : currentGlobal('Mvu')?.value; } catch (_) { return undefined; } },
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
    reloadIframe: async () => { requireLive(); await flush(); frame.location.reload(); },
    getIframeName: () => frameName() || api.getIframeName(),
    getAllVariables: () => {
      const parts = frameName().split('--'), id = Number(parts[1]);
      if (parts[0] === 'TH-message' && parts[1] && Number.isSafeInteger(id) && id >= 0) return allVariables({messageId: id});
      if (parts[0] === 'TH-script') return allVariables({scriptId: scriptId()});
      return api.getAllVariables();
    },
    eventOn: (type,listener) => listen(type,listener,false),
    eventOnce: (type,listener) => listen(type,listener,true),
    eventMakeFirst: (type,listener) => listen(type,listener,false,'first'),
    eventMakeLast: (type,listener) => listen(type,listener,false,'last'),
    eventRemoveListener: stop,
    eventClearEvent: type => { owned.get(type)?.forEach((_,listener) => stop(type,listener)); owned.delete(type); },
    eventClearListener: listener => { owned.forEach((_,type) => stop(type,listener)); },
    eventClearAll: clearOwned,
    getScriptId: scriptId,
    replaceScriptInfo: info => setScriptInfo(scriptId(), info),
    ...buttonApi(scriptId),
    eventOnButton: (name, listener) => listen(buttonEvent(scriptId(), name), listener, false),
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
  if (!frame.SillyTavern && window.SillyTavern) frame.SillyTavern = window.SillyTavern;
  const releaseLegacyFrame = legacyApi.attachFrame(frame);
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
    scoped.eventClearAll(); releaseLegacyFrame();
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
// 权威快照在会话写队列排空后统一发布；收到回复以宿主完成序号为准，不在流式占位出现时提前派发。
function announceSnapshot(previous, next) {
  const generation = next.context.generation, priorGeneration = previous.context.generation;
  const completed = generation?.completedMessageIndex;
  const received = Number.isSafeInteger(generation?.completedSerial) &&
    generation.completedSerial > (priorGeneration?.completedSerial ?? 0) &&
    Number.isSafeInteger(completed) && completed >= 0 &&
    next.messages[completed]?.role === 'assistant';
  for (let i = 0; i < next.messages.length; i++) {
    const before = previous.messages[i], after = next.messages[i];
    if (!before) {
      if (after.role === 'user') void dispatch('message_sent', [i], false);
      else if (i !== generation?.generatingMessageIndex && !(received && i === completed))
        void dispatch('message_received', [i], true);
    } else if (!sameJson(before,after)) {
      if (before.swipe_id !== after.swipe_id) void dispatch('message_swiped', [i], false);
      void dispatch('message_updated', [i], false);
    }
  }
  if (received) void dispatch('message_received', [completed], true);
  if (previous.messages.length > next.messages.length)
    void dispatch('message_deleted', [next.messages.length], false);
}
function coordinatedSnapshot(value) {
  const next = snapshot(value);
  const composer = next.context.composer;
  delete next.context.composer;
  releaseComposer.applySnapshot?.(composer);
  return next;
}
function syncSnapshot(value) {
  return !closed && writeCoordinator.sync(coordinatedSnapshot(value));
}
Object.assign(bridge, {
  abi: config.abi, compatibility: 'nyx', capabilities, capabilityDetails, api, flush, attachFrame, syncSnapshot, eventDelivery,
  // 宿主 RPC 事件派发入口：仅宿主持有 bridge 引用，可派发生命周期事件。
  emitEvent,
  getSnapshot: () => clone(state),
  // 写入尚未确认时不可用外部快照覆盖乐观操作；宿主应稍后重试。
  reset: value => {
    if (closed) fail('busy');
    writeCoordinator.reset(coordinatedSnapshot(value));
  },
  // Backward-compatible local author event delivery, not a trusted host port.
  dispatch: dispatchAuthorEvent,
  close: () => {
    if (closed) return;
    releaseStDocument(); legacyApi?.release();
    closed = true; writeCoordinator.close(); variableSchemas.clear(); macroLikeEntries.clear(); releaseComposer(); releaseGlobals(); releaseBackgroundScriptUi(); eventClearAll(); prompts.clear(); reservations.clear();
    legacyApi?.notify();
    generations.forEach(token => { token.cancelled = true; token.cancel(); });
    generations.clear();
    requests.forEach(controller => controller.abort());
    requests.clear();
    bridge.closeTransport?.();
  },
});
runtimeReady = true;
refreshStDocument();
// Native revoke must not be redirected by later author assignments.
Object.defineProperty(bridge, 'close', {value: bridge.close, writable: false, configurable: false});
window.addEventListener('pagehide', () => bridge.close(), { once: true });
''';
}
