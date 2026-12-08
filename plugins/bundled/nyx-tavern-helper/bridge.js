// 在公开会话沙箱内发布酒馆助手兼容入口；同步快照能力缺失时明确拒绝，宿主调用保持逐请求租约。
import {installAuthorScope} from './author-scope.js';

function installHelper(installScope) {
  const fail = code => { throw Object.assign(new Error(code), {code}); };
  const transport = window.NyxSandbox;
  if (!transport || typeof transport.request !== 'function') fail('unsupported');
  const author = installScope();
  let closed = false, pending = 0;
  const check = () => { if (closed) fail('closed'); };
  const record = value => {
    if (!value || typeof value !== 'object' || Array.isArray(value)) fail('invalid');
    return value;
  };
  const clone = value => JSON.parse(JSON.stringify(value));
  const unsupported = () => { check(); fail('unsupported'); };
  const request = async (method, params = {}) => {
    check();
    if (pending >= 12) fail('busy');
    pending++;
    try {
      const result = await transport.request({method, params});
      check();
      return result;
    } finally { pending--; }
  };
  const scriptId = () => {
    check();
    const id = window.__nyxBackgroundScriptId;
    if (typeof id !== 'string' || !id) fail('unsupported');
    return id;
  };
  const messageId = () => {
    check();
    const id = window.__nyxCardMessageIndex;
    if (!Number.isSafeInteger(id) || id < 0) fail('unsupported');
    return id;
  };
  const currentScope = scope => {
    if (scope !== 'current') fail('unsupported');
  };
  const scriptScope = option => {
    if (!option || option.type !== 'character' || Object.keys(option).some(key => key !== 'type')) fail('unsupported');
    scriptId();
  };
  const supportedMethods = new Set([
    'context.read', 'character.catalog', 'character.get', 'character.create', 'character.update', 'character.delete',
    'persona.get', 'persona.catalog', 'persona.create', 'persona.update', 'persona.delete', 'persona.session',
    'preset.get', 'preset.names', 'preset.session', 'worldbook.names', 'worldbook.get', 'worldbook.replace',
    'worldbook.bindings', 'worldbook.bindChat', 'script.read', 'script.info', 'script.replace',
    'display.message', 'models.list', 'macro.expand', 'draft.set', 'ui.popup', 'ui.notice', 'ui.clear',
    'file.read', 'file.write', 'file.delete', 'packages.list',
  ]);
  const fileKey = name => {
    if (typeof name !== 'string' || !name || name.length > 104) fail('invalid');
    return 'tavern-file.' + Array.from(new TextEncoder().encode(name))
      .map(byte => byte.toString(16).padStart(2, '0')).join('');
  };
  const api = {
    ...author.api,
    getTavernHelperVersion: () => { check(); return '1.0.0'; },
    getTavernHelperExtensionId: () => { check(); return 'nyx-tavern-helper'; },
    getCharacter: (name = 'current') => request('character.get', {name}),
    getCharacterNames: async () => (await request('character.catalog')).map(item => item.name),
    getCharacterIds: async () => (await request('character.catalog')).map(item => `${item.id}.png`),
    createCharacter: async (name, character = {}) => {
      const receipt = await request('character.create', {name, character});
      if (typeof receipt?.created !== 'boolean') fail('invalid_response');
      return receipt.created;
    },
    replaceCharacter: async (name, character) => { await request('character.update', {name, character}); },
    deleteCharacter: async (name, options = {}) => {
      record(options);
      if (Object.keys(options).some(key => key !== 'delete_chats')) fail('unsupported');
      return request('character.delete', {name, deleteChats: options.delete_chats === true});
    },
    getPersona: (name = 'current') => request('persona.get', {name}),
    getPersonaNames: async () => (await request('persona.catalog')).items.map(item => item.name),
    getPersonaIds: async () => (await request('persona.catalog')).items.map(item => item.avatar_id),
    replacePersona: async (name, persona) => {
      const catalog = await request('persona.catalog');
      await request('persona.update', {name, persona, expectedRevision: catalog.revision});
    },
    updatePersonaWith: async (name, updater) => {
      if (typeof updater !== 'function') fail('invalid');
      const catalog = await request('persona.catalog');
      const matches = catalog.items.filter(item => item.name === name || item.id === name || item.avatar_id === name);
      if (matches.length !== 1) fail(matches.length ? 'conflict' : 'not_found');
      const next = record(await updater(clone(matches[0])));
      await request('persona.update', {name, persona: next, expectedRevision: catalog.revision});
      return next;
    },
    deletePersona: async name => {
      const catalog = await request('persona.catalog');
      return request('persona.delete', {name, expectedRevision: catalog.revision});
    },
    getPreset: (name = 'in_use') => request('preset.get', {name}),
    getLoadedPresetName: async () => (await request('preset.get')).name,
    getPresetNames: () => request('preset.names'),
    loadPreset: name => request('preset.session', {name}),
    getWorldbook: async name => (await request('worldbook.get', {name})).entries,
    replaceWorldbook: async (name, entries) => {
      const current = await request('worldbook.get', {name});
      await request('worldbook.replace', {name, entries, expected: current.expected});
    },
    updateWorldbookWith: async (name, updater) => {
      if (typeof updater !== 'function') fail('invalid');
      const current = await request('worldbook.get', {name});
      const next = await updater(clone(current.entries));
      await request('worldbook.replace', {name, entries: next, expected: current.expected});
      return clone(next);
    },
    rebindChatWorldbook: async (chat = 'current', name) => {
      currentScope(chat);
      await request('worldbook.bindChat', {name});
    },
    getScriptTrees: async (option = {}) => {
      scriptScope(option);
      return (await request('script.read')).trees;
    },
    getScriptName: async () => { scriptId(); return (await request('script.read')).name; },
    getScriptInfo: async () => { scriptId(); return (await request('script.read')).info; },
    replaceScriptInfo: async info => { scriptId(); await request('script.info', {info}); },
    setScriptInfo: async (id, info) => {
      if (id !== scriptId()) fail('unsupported');
      await request('script.info', {info});
    },
    replaceScriptTrees: async (trees, option = {}) => {
      scriptScope(option);
      const current = await request('script.read');
      await request('script.replace', {trees, expected: current.trees});
    },
    updateScriptTreesWith: async (updater, option = {}) => {
      scriptScope(option);
      if (typeof updater !== 'function') fail('invalid');
      const current = await request('script.read'), next = await updater(clone(current.trees));
      await request('script.replace', {trees: next, expected: current.trees});
      return clone(next);
    },
    retrieveDisplayedMessage: index => request('display.message', {index}),
    getModelList: custom => {
      record(custom);
      return request('models.list', {apiurl: custom.apiurl, key: custom.key ?? ''});
    },
    getCurrentMessageId: messageId,
    getScriptId: scriptId,
    getIframeName: () => {
      check();
      return typeof window.__nyxBackgroundScriptId === 'string'
        ? `TH-script--${scriptId()}` : `TH-message--${messageId()}--0`;
    },
    getMessageId: name => {
      check();
      const match = /^TH-message--(\d+)--\d+$/.exec(name);
      if (!match || !Number.isSafeInteger(Number(match[1]))) fail('invalid');
      return Number(match[1]);
    },
    reloadIframe: () => { check(); window.location.reload(); },
    errorCatched: callback => {
      if (typeof callback !== 'function') fail('invalid');
      return (...args) => {
        check();
        try { return Promise.resolve(callback(...args)).catch(error => console.error('[TavernHelper script]', error)); }
        catch (error) { console.error('[TavernHelper script]', error); }
      };
    },
    getVariables: async options => {
      check();
      const scope = options && options.type ? options.type : 'chat';
      return window.Nyx.variables.readScope(scope);
    },
    replaceVariables: async (values, options) => {
      check();
      if (!values || typeof values !== 'object' || Array.isArray(values)) fail('invalid');
      const scope = options && options.type ? options.type : 'chat';
      await window.Nyx.variables.replaceScope(scope, values);
      return true;
    },
    insertOrAssignVariables: async (values, options) => {
      check();
      if (!values || typeof values !== 'object' || Array.isArray(values)) fail('invalid');
      await window.Nyx.variables.patchScope(options && options.type ? options.type : 'chat', values);
      return true;
    },
    insertVariables: async (values, options) => {
      check();
      if (!values || typeof values !== 'object' || Array.isArray(values)) fail('invalid');
      const scope = options && options.type ? options.type : 'chat';
      const patch = {};
      for (const [key, value] of Object.entries(values)) patch[key] = {$ifAbsent: value};
      await window.Nyx.variables.patchScope(scope, patch);
      return true;
    },
    deleteVariable: async (key, options) => {
      check();
      if (typeof key !== 'string' || !key) fail('invalid');
      const scope = options && options.type ? options.type : 'chat';
      const current = await window.Nyx.variables.readScope(scope);
      if (!(key in current)) return false;
      delete current[key];
      await window.Nyx.variables.replaceScope(scope, current);
      return true;
    },
    getWorldbookNames: () => { check(); return request('worldbook.names'); },
    getChatWorldbookName: async () => {
      check();
      return (await request('worldbook.bindings')).chat ?? null;
    },
    getCharWorldbookNames: async name => {
      check();
      const bindings = await request('worldbook.bindings');
      const target = name || 'current';
      const characters = bindings.characters || {};
      return characters[target] ?? (target === 'current' ? bindings.character ?? null : null);
    },
    getLorebooks: async name => (await request('worldbook.get', {name})).entries,
    getLorebookEntries: (name, filter) => request('worldbook.get', {name}).then(result => filter
      ? result.entries.filter(entry => Object.entries(filter).every(([key, value]) => entry[key] === value))
      : result.entries),
    setLorebookEntries: async (name, entries) => {
      check();
      const current = await request('worldbook.get', {name});
      await request('worldbook.replace', {name, entries, expected: current.expected});
      return true;
    },
    createLorebookEntry: async (name, entry) => {
      check();
      const current = await request('worldbook.get', {name});
      const uid = Math.max(0, ...current.entries.map(item => Number(item.uid) || 0)) + 1;
      const next = [...current.entries, {...entry, uid}];
      await request('worldbook.replace', {name, entries: next, expected: current.expected});
      return uid;
    },
    deleteLorebookEntry: async (name, uid) => {
      check();
      const current = await request('worldbook.get', {name});
      const next = current.entries.filter(entry => Number(entry.uid) !== Number(uid));
      await request('worldbook.replace', {name, entries: next, expected: current.expected});
      return true;
    },
    setChatLorebook: async name => {
      check();
      await request('worldbook.bindChat', {name});
      return true;
    },
    isInstalledExtension: async id => {
      check();
      if (typeof id !== 'string' || !id) fail('invalid');
      return (await window.Nyx.packages.list()).some(item => item.id === id);
    },
    getExtensionInstallationInfo: async id => {
      check();
      if (typeof id !== 'string' || !id) fail('invalid');
      return (await window.Nyx.packages.list()).find(item => item.id === id) ?? null;
    },
    getExtensionType: async id => {
      check();
      if (typeof id !== 'string' || !id) fail('invalid');
      const item = (await window.Nyx.packages.list()).find(entry => entry.id === id);
      return item ? 'local' : null;
    },
    installExtension: async url => {
      check();
      if (typeof url !== 'string' || !url) fail('invalid');
      const result = await window.Nyx.packages.install(url);
      return result != null;
    },
    uninstallExtension: async id => {
      check();
      if (typeof id !== 'string' || !id) fail('invalid');
      return window.Nyx.packages.remove(id);
    },
    updateExtension: async id => {
      check();
      if (typeof id !== 'string' || !id) fail('invalid');
      return (await window.Nyx.packages.update(id)) != null;
    },
    reinstallExtension: async id => {
      check();
      if (typeof id !== 'string' || !id) fail('invalid');
      return (await window.Nyx.packages.update(id, {reinstall: true})) != null;
    },
    isAdmin: () => { check(); return false; },
    getTavernVersion: () => { check(); return '1.0.0'; },
    getFrontendVersion: () => { check(); return '1.0.0'; },
    updateFrontendVersion: async () => { check(); return false; },
    updateTavernHelper: async () => { check(); return false; },
    getTavernFile: async name => {
      check();
      const value = await window.Nyx.storage.get(fileKey(name));
      return value ?? null;
    },
    uploadTavernFile: async (name, content) => {
      check();
      if (typeof content !== 'string') fail('invalid');
      await window.Nyx.storage.set(fileKey(name), content);
      return name;
    },
    deleteTavernFile: async name => {
      check();
      await window.Nyx.storage.delete(fileKey(name));
      return true;
    },
  };
  // 同步旧 API 依赖宿主尚未公开的完整镜像，不能用 Promise 或空集合替代原返回契约。
  const missing = `getChatMessages setChatMessages setChatMessage createChatMessages deleteChatMessages rotateChatMessages
getLastMessageId getVariables getAllVariables replaceVariables insertOrAssignVariables insertVariables updateVariablesWith
 deleteVariable registerVariableSchema getCharData getChatHistoryBrief getChatHistoryDetail getCurrentCharacterName
getCurrentCharacterId getCurrentPersonaName getCurrentPersonaId getCharAvatarPath getPersonaAvatarPath createOrReplaceCharacter
updateCharacterWith createPersona createOrReplacePersona getPresetCatalog createPreset createOrReplacePreset replacePreset
updatePresetWith deletePreset renamePreset setDefaultPreset setPreset setDefaultPersona getProxyPresetNames getTavernVersion
getFrontendVersion getNyxCapabilities getNyxCapabilityDetails getNyxBridgeState isAdmin getExtensionStatus getExtensionType
isInstalledExtension getExtensionInstallationInfo installExtension uninstallExtension reinstallExtension updateExtension
updateFrontendVersion updateTavernHelper importRawCharacter importRawChat importRawPreset importRawWorldbook getWorldbookNames
getCharWorldbookNames getChatWorldbookName getGlobalWorldbookNames getLorebooks getCharLorebooks getChatLorebook
getCurrentCharPrimaryLorebook getOrCreateChatWorldbook getOrCreateChatLorebook createLorebook getLorebookEntries getLorebookSettings
setLorebookSettings setLorebookEntries createLorebookEntries createLorebookEntry deleteLorebookEntries deleteLorebookEntry
replaceLorebookEntries updateLorebookEntriesWith updatelorebookEntriesWith createWorldbookEntries deleteWorldbookEntries
createWorldbook createOrReplaceWorldbook deleteWorldbook deleteLorebook setChatLorebook rebindGlobalWorldbooks rebindCharWorldbooks
setCurrentCharLorebooks getTavernRegexes isCharacterTavernRegexesEnabled replaceTavernRegexes updateTavernRegexesWith importRawTavernRegex
formatAsDisplayedMessage formatAsTavernRegexedString refreshOneMessage registerMacroLike unregisterMacroLike substitudeMacros
substituteMacros generate generateRaw stopGenerationById stopAllGeneration injectPrompts uninjectPrompts triggerSlash
triggerSlashWithResult getAudioList getAudioSettings getCurrentAudio playAudio pauseAudio replaceAudioList appendAudioList
setAudioSettings audioEnable audioMode audioSelect audioPlay audioImport getScriptButtons replaceScriptButtons appendScriptButtons
updateScriptButtonsWith getButtonEvent eventOnButton getAllEnabledScriptButtons isPresetNormalPrompt isPresetPlaceholderPrompt
isPresetSystemPrompt getTavernFile uploadTavernFile deleteTavernFile`.trim().split(/\s+/);
  for (const name of missing) if (!(name in api)) api[name] = unsupported;
  api.getNyxCapabilities = () => { check(); return capabilities; };
  api.getNyxBridgeState = () => { check(); return Object.freeze({lifecycle: 'ready', capabilities}); };
  const capabilities = Object.freeze(Object.fromEntries(Object.keys(api).map(name => [name, api[name] === unsupported ? 'unsupported' : 'partial'])));
  const nyx = Object.freeze({
    apiVersion: '1.0.0',
    supports: method => !closed && supportedMethods.has(method),
    call(method, params = {}) {
      if (!supportedMethods.has(method)) fail('unsupported');
      return request(method, params);
    },
  });
  Object.assign(window, api);
  window.TavernHelper = Object.assign(window.TavernHelper ?? {}, api);
  window.Nyx = nyx;
  const close = () => {
    if (closed) return;
    closed = true;
    author.dispose();
    window.removeEventListener('pagehide', close);
    window.removeEventListener('unload', close);
  };
  window.addEventListener('pagehide', close, {once: true});
  window.addEventListener('unload', close, {once: true});
}

export const helperBridgeScript = `;(${installHelper.toString()})(${installAuthorScope.toString()});`;
