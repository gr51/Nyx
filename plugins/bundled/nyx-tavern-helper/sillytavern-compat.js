// 用宿主的会话快照和 swipe 选择能力建立酒馆宿主门面，作者脚本按原生 ST 原语即可跳转。
// 工厂会被字符串化后嵌入沙箱帧，函数体只能引用参数与全局内建。
export function createSillyTavernCompat({readSnapshot, request, check, fail}) {
  const registryKey = '__nyxSillyTavernProviders';
  const provider = {readSnapshot, request, check};
  let shared = null;
  const host = (() => {
    try { return window.parent && window.parent !== window ? window.parent : window; } catch (_) { return window; }
  })();
  try { if (Array.isArray(host[registryKey])) shared = host[registryKey]; } catch (_) {}
  if (!Array.isArray(shared)) {
    shared = [];
    try {
      Object.defineProperty(host, registryKey, {value: shared, configurable: true});
    } catch (_) { shared = null; }
  }
  const registry = Array.isArray(shared) ? shared : [provider];
  if (registry !== null && !registry.includes(provider)) registry.push(provider);
  // 父页共享同一份数据源表；帧重建后旧提供者自然失效，由仍存活的帧继续供数。
  const source = () => {
    for (let index = registry.length - 1; index >= 0; index--) {
      const entry = registry[index];
      try { entry.check(); return entry; } catch (_) {}
    }
    fail('unavailable');
  };
  const snapshot = () => {
    const entry = source();
    const value = entry.readSnapshot();
    if (!value || !Array.isArray(value.messages)) fail('invalid_response');
    return value;
  };
  const swipeTo = (...args) => {
    let direction = 'right', options = {};
    for (const arg of args) {
      if (typeof arg === 'string') direction = arg;
      else if (arg && typeof arg === 'object') options = arg;
    }
    const entry = source();
    const messages = entry.readSnapshot().messages;
    const messageIndex = Number.isSafeInteger(options.forceMesId) ? options.forceMesId : 0;
    const message = messages[messageIndex];
    if (!message) return Promise.resolve(null);
    const total = Array.isArray(message.swipes) ? message.swipes.length : 1;
    let target = Number.isSafeInteger(options.forceSwipeId)
      ? options.forceSwipeId
      : message.swipeIndex + (direction === 'left' ? -1 : 1);
    target = Math.max(0, Math.min(total - 1, target));
    return Promise.resolve(entry.request('chat.selectSwipe', {messageId: message.id, swipeIndex: target}))
      .then(() => target, error => {
        // 作者脚本普遍不 await 该原语；拒绝必须在门面内消化。
        console.error('[SillyTavern compat] swipe failed', error);
        return null;
      });
  };
  const swipe = Object.freeze({to: swipeTo, show: swipeTo, hide() {}});
  const executeSlashCommands = command => {
    const match = /^\/swipe(?:\s+(left|right))?$/i.exec(String(command ?? '').trim());
    return match ? swipeTo(match[1] || 'right') : Promise.resolve('');
  };
  const getContext = () => {
    const current = snapshot();
    const chat = current.messages.map(message => ({
      name: message.name ?? (message.role === 'user' ? 'User' : 'Character'),
      mes: message.text ?? '',
      message: message.text ?? '',
      is_user: message.role === 'user',
      is_system: message.role === 'system',
      is_hidden: message.hidden === true,
      swipe_id: message.swipeIndex,
      swipes: Array.isArray(message.swipes) ? message.swipes.slice() : [],
      swipe_info: Array.isArray(message.swipeInfo) ? message.swipeInfo.slice() : [],
      // MVU 与扩展直接按 swipe 索引读取消息变量；同时保留 extra.variables 供旧脚本使用。
      variables: Array.isArray(message.variables) ? message.variables.slice() : [],
      extra: {variables: (message.variables && message.variables[message.swipeIndex]) || {}},
    }));
    return {
      chat,
      swipe,
      executeSlashCommands,
      chatId: current.context?.chatId ?? null,
      characterId: current.context?.characterId ?? null,
    };
  };
  const getCurrentChatId = () => {
    try { return snapshot().context?.chatId ?? null; } catch (_) { return null; }
  };
  const contextValue = () => {
    try { return snapshot().context ?? {}; } catch (_) { return {}; }
  };
  // 酒馆的 loadWorldInfo 返回按 uid 索引的原生世界书条目表（disable/comment 字段），
  // 而 TavernHelper 的条目是 enabled/name 结构；读取时在门面内转换，写入仍走 TH 结构。
  const worldbookEntry = (entry, index) => ({
    uid: entry.uid, comment: entry.name ?? '', content: entry.content ?? '', disable: entry.enabled === false,
    displayIndex: index, key: Array.isArray(entry.strategy?.keys) ? entry.strategy.keys : [],
    keysecondary: Array.isArray(entry.strategy?.keys_secondary?.keys) ? entry.strategy.keys_secondary.keys : [],
    constant: entry.strategy?.type === 'constant', selective: entry.strategy?.type === 'selective',
    order: entry.position?.order ?? 100, depth: entry.position?.depth ?? 4,
    position: entry.position?.type ?? 'before_character_definition', role: entry.position?.role ?? 0,
    probability: entry.probability ?? 100,
  });
  const worldbook = async name => {
    const state = snapshot(), books = Array.isArray(state.resources?.worldbooks) ? state.resources.worldbooks : [];
    const match = books.find(item => item.id === name || item.name === name);
    if (!match) fail('not_found');
    const value = await request('worldbook.get', {name: match.id, scope: match.expected?.scope});
    if (!value || !Array.isArray(value.entries)) fail('invalid_response');
    return {entries: Object.fromEntries(value.entries.map((entry, index) =>
      [String(entry.uid), worldbookEntry(entry, index)]))};
  };
  // 扩展在前端帧里读写这两张设置表；数值语义由插件处理，宿主只保证对象稳定可写。
  const extensionSettings = {}, chatCompletionSettings = {};
  const facade = Object.freeze({
    get chat() { return getContext().chat; },
    get name1() { return contextValue().personaName ?? 'User'; },
    get name2() { return contextValue().characterName ?? ''; },
    get characters() { return []; },
    get characterId() { return contextValue().characterId ?? null; },
    get chatMetadata() { return {}; },
    get extensionSettings() { return extensionSettings; },
    get chatCompletionSettings() { return chatCompletionSettings; },
    getContext, getCurrentChatId, swipe, executeSlashCommands,
    saveChat: async () => true,
    saveSettingsDebounced() {},
    getRequestHeaders: () => ({}),
    getCharacterCardFields: () => ({name: contextValue().characterName ?? '', description: '', personality: '',
      scenario: '', mesExamples: '', persona: ''}),
    callGenericPopup: async () => null,
    POPUP_TYPE: Object.freeze({TEXT: 1, CONFIRM: 2, INPUT: 3}),
    POPUP_RESULT: Object.freeze({AFFIRMATIVE: 1, NEGATIVE: 0}),
    loadWorldInfo: worldbook,
    registerMacro() {},
    unregisterMacro() {},
    ToolManager: Object.freeze({
      registerFunctionTool() {}, unregisterFunctionTool() {},
      isToolCallingSupported: () => false, getRegisteredTools: () => [],
    }),
    getCurrentLocale: () => 'zh-cn',
    getChatCompletionModel: () => '',
  });
  const define = (target, name, value) => {
    try {
      if (Object.prototype.hasOwnProperty.call(target, name)) return;
      Object.defineProperty(target, name, {value, configurable: true, writable: true, enumerable: true});
    } catch (_) {}
  };
  return {
    install() {
      // 作者脚本优先查 window.parent.SillyTavern，同时保留本帧全局供直接访问。
      define(host, 'SillyTavern', facade);
      define(host, 'swipe', swipeTo);
      if (host !== window) {
        define(window, 'SillyTavern', facade);
        define(window, 'swipe', swipeTo);
      }
    },
  };
}
