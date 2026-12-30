// @nyx-sandbox-bridge-module
// 用宿主的会话快照和 swipe 选择能力建立酒馆宿主门面，作者脚本按原生 ST 原语即可跳转。
// 工厂会被字符串化后嵌入沙箱帧，函数体只能引用参数与全局内建。
export function createSillyTavernCompat({readSnapshot, request, check, fail, getApi}) {
  const registryKey = '__nyxSillyTavernProviders';
  const provider = {readSnapshot, request, check, getApi};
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
  const activeApi = () => {
    const entry = source();
    return typeof entry.getApi === 'function' ? entry.getApi() : null;
  };
  const submitUserMessage = async text => {
    const message = String(text ?? '').trim();
    if (!message) return '';
    // 直接走宿主原生发送入口（chat.sendMessage），一步完成：清草稿、写入用户消息并触发真实回复生成。
    // 发送沿用当前存活提供者的授权与会话校验；仅在发送成功后清空隐藏输入框。
    const entry = source();
    try {
      await entry.request('chat.sendMessage', {text: message});
      try {
        const textarea = host.document?.getElementById('send_textarea');
        if (textarea && String(textarea.value ?? '').trim() === message) {
          textarea.__nyxComposerApplying = true;
          try { textarea.value = ''; } finally { textarea.__nyxComposerApplying = false; }
        }
      } catch (_) {}
      return '';
    } catch (error) {
      if (error?.code === 'busy' || /busy/i.test(String(error?.message ?? ''))) throw error;
      console.error('[SillyTavern compat] chat.sendMessage failed', error);
      throw error;
    }
  };
  const triggerSlash = command => {
    const raw = String(command ?? '').trim();
    if (!raw) return Promise.resolve('');
    const match = /^\/swipe(?:\s+(left|right))?$/i.exec(raw);
    if (match) return swipeTo(match[1] || 'right');
    const api = activeApi();
    if (api && typeof api.triggerSlash === 'function') {
      return Promise.resolve(api.triggerSlash(raw));
    }
    return Promise.resolve('');
  };
  const triggerSlashWithResult = command =>
    triggerSlash(command).then(pipe => ({pipe: typeof pipe === 'string' ? pipe : ''}));
  const executeSlashCommands = triggerSlash;
  const primaryWorldbookName = current => {
    const charId = current?.context?.characterId;
    const resources = current?.resources;
    const primary = charId && resources?.bindings?.characters?.[charId]?.primary;
    const books = Array.isArray(resources?.worldbooks) ? resources.worldbooks : [];
    if (primary) {
      const match = books.find(item => item.id === primary || item.name === primary);
      if (match?.name) return match.name;
      if (typeof primary === 'string') return primary;
    }
    const charName = current?.context?.characterName ?? '';
    if (charName) {
      const byName = books.find(item => item.name === charName);
      if (byName?.name) return byName.name;
    }
    return '';
  };
  const currentCharacterEntry = current => {
    const ctx = current?.context ?? {};
    const charId = ctx.characterId;
    if (!charId) return null;
    const name = ctx.characterName ?? '';
    const avatar = `${charId}.png`;
    const world = primaryWorldbookName(current);
    return {
      name,
      avatar,
      chat: ctx.chatId ?? '',
      data: {
        name,
        extensions: {world},
      },
    };
  };
  const getRequestHeaders = () => ({'Content-Type': 'application/json'});
  // 对齐原生酒馆的 SillyTavern.chat：按消息 id 复用同一对象引用并原地更新字段，
  // 避免脚本（如 MVU 异步回调）校验 `SillyTavern.chat[i] === s` 时因重复构造对象而恒假。
  let cachedChatSessionId = null;
  let cachedChatRevision = -1;
  let cachedChatLength = -1;
  const cachedChatById = new Map();
  const cachedChatList = [];
  const syncCachedChat = current => {
    const sid = current?.context?.sessionId ?? null;
    const rev = Number(current?.revision ?? -1);
    const messages = Array.isArray(current?.messages) ? current.messages : [];
    if (sid === cachedChatSessionId && rev === cachedChatRevision && messages.length === cachedChatLength) {
      return cachedChatList;
    }
    if (sid !== cachedChatSessionId) {
      cachedChatById.clear();
      cachedChatSessionId = sid;
    }
    const seen = new Set();
    cachedChatList.length = messages.length;
    for (let i = 0; i < messages.length; i++) {
      const message = messages[i];
      const key = message.id ?? `#${i}`;
      seen.add(key);
      let entry = cachedChatById.get(key);
      if (!entry) {
        entry = {};
        cachedChatById.set(key, entry);
      }
      const swipeIndex = message.swipeIndex ?? 0;
      const baseExtra = (Array.isArray(message.swipeInfo) && message.swipeInfo[swipeIndex] &&
        typeof message.swipeInfo[swipeIndex] === 'object') ? message.swipeInfo[swipeIndex] : {};
      entry.name = message.name ?? (message.role === 'user' ? 'User' : 'Character');
      entry.mes = message.text ?? '';
      entry.message = message.text ?? '';
      entry.is_user = message.role === 'user';
      // 酒馆中 is_system=true 表示隐藏楼层，旁白系统消息通过 extra.type='narrator' 区分。
      entry.is_system = message.hidden === true || message.role === 'system';
      entry.is_hidden = message.hidden === true;
      entry.swipe_id = swipeIndex;
      entry.swipes = Array.isArray(message.swipes) ? message.swipes.slice() : [];
      entry.swipe_info = Array.isArray(message.swipeInfo) ? message.swipeInfo.slice() : [];
      entry.variables = Array.isArray(message.variables) ? message.variables.slice() : [];
      entry.extra = {
        ...baseExtra,
        ...(message.role === 'system' ? {type: 'narrator'} : {}),
        variables: (message.variables && message.variables[swipeIndex]) || {},
      };
      cachedChatList[i] = entry;
    }
    for (const key of Array.from(cachedChatById.keys())) {
      if (!seen.has(key)) cachedChatById.delete(key);
    }
    cachedChatRevision = rev;
    cachedChatLength = messages.length;
    return cachedChatList;
  };
  const getContext = () => {
    const current = snapshot();
    const chat = syncCachedChat(current);
    const charEntry = currentCharacterEntry(current);
    return {
      chat,
      chatMetadata: syncChatMetadata(current),
      characters: charEntry ? [charEntry] : [],
      characterId: charEntry ? 0 : null,
      groupId: null,
      streamingProcessor: null,
      getRequestHeaders,
      eventSource,
      get event_types() { return activeApi()?.tavern_events ?? {}; },
      saveChat: async () => true,
      swipe,
      executeSlashCommands,
      sendMessageAsUser: submitUserMessage,
      callGenericPopup,
      POPUP_TYPE,
      POPUP_RESULT,
      generate: async () => {
        // 原生酒馆的 context.generate() 会在 #send_textarea 有内容时先作为用户消息发出，
        // 卡片脚本常直接写入 #send_textarea 后调用 context.generate() 而不点 #send_but。
        let pendingDraft = '';
        try {
          const textarea = host.document?.getElementById('send_textarea');
          if (textarea) pendingDraft = String(textarea.value ?? '').trim();
        } catch (_) {}
        if (pendingDraft) return submitUserMessage(pendingDraft);
        const api = activeApi();
        if (!api || typeof api.generate !== 'function') fail('unavailable');
        const generated = await api.generate({});
        const reply = typeof generated === 'string' ? generated : '';
        if (reply && typeof api.createChatMessages === 'function') {
          await api.createChatMessages([{role: 'assistant', message: reply}]);
        }
        return reply;
      },
      chatId: current.context?.chatId ?? null,
    };
  };
  const getCurrentChatId = () => {
    try { return snapshot().context?.chatId ?? null; } catch (_) { return null; }
  };
  const contextValue = () => {
    try { return snapshot().context ?? {}; } catch (_) { return {}; }
  };
  const currentUserName = () => contextValue().personaName || contextValue().userName || 'User';
  let cachedMetaSessionId = null;
  let cachedChatMetadata = {variables: {}};
  const syncChatMetadata = current => {
    const sid = current?.context?.sessionId ?? null;
    if (sid !== cachedMetaSessionId) {
      cachedMetaSessionId = sid;
      cachedChatMetadata = {variables: {}};
    }
    cachedChatMetadata.variables = current?.variables?.chat ?? {};
    return cachedChatMetadata;
  };
  const POPUP_TYPE = Object.freeze({TEXT: 1, CONFIRM: 2, INPUT: 3, DISPLAY: 4});
  const POPUP_RESULT = Object.freeze({AFFIRMATIVE: 1, NEGATIVE: 0});
  const popupKindFor = type => {
    if (type === POPUP_TYPE.CONFIRM || type === 'confirm') return 'confirm';
    if (type === POPUP_TYPE.INPUT || type === 'input') return 'input';
    if (type === POPUP_TYPE.DISPLAY || type === 'display') return 'display';
    return 'text';
  };
  const callGenericPopup = async (content, type = POPUP_TYPE.TEXT, inputValue = '', popupOptions = {}) => {
    const entry = source();
    const opts = popupOptions && typeof popupOptions === 'object' ? popupOptions : {};
    const kind = popupKindFor(type);
    const message = typeof content === 'string'
      ? content
      : (content && typeof content === 'object' && typeof content.textContent === 'string'
        ? content.textContent
        : String(content ?? ''));
    const payload = {
      kind,
      message,
      ...(typeof opts.title === 'string' ? {title: opts.title.slice(0, 240)} : {}),
      ...(kind === 'input' ? {defaultValue: String(inputValue ?? '')} : {}),
      ...(typeof opts.okButton === 'string' && opts.okButton ? {confirmLabel: opts.okButton.slice(0, 80)} : {}),
      ...(typeof opts.cancelButton === 'string' && opts.cancelButton ? {cancelLabel: opts.cancelButton.slice(0, 80)} : {}),
      ...(opts.rows > 1 || opts.multiline === true ? {multiline: true} : {}),
    };
    if (Array.isArray(opts.customButtons) && opts.customButtons.length) {
      const labels = opts.customButtons
        .map(btn => typeof btn === 'string' ? btn : (typeof btn?.text === 'string' ? btn.text : ''))
        .filter(Boolean)
        .slice(0, 5)
        .map(item => item.slice(0, 80));
      if (labels.length) payload.customButtons = labels;
    }
    try {
      const result = await entry.request('ui.popup', payload);
      if (!result || typeof result !== 'object') return null;
      if (kind === 'input') {
        return result.code === POPUP_RESULT.AFFIRMATIVE ? (result.value ?? '') : null;
      }
      return result.code ?? null;
    } catch (error) {
      console.error('[SillyTavern compat] callGenericPopup failed', error);
      return null;
    }
  };
  const eventSource = Object.freeze({
    on(type, listener) { return activeApi()?.eventOn?.(type, listener); },
    once(type, listener) { return activeApi()?.eventOnce?.(type, listener); },
    makeFirst(type, listener) { return activeApi()?.eventMakeFirst?.(type, listener); },
    makeLast(type, listener) { return activeApi()?.eventMakeLast?.(type, listener); },
    removeListener(type, listener) { return activeApi()?.eventRemoveListener?.(type, listener); },
    off(type, listener) { return activeApi()?.eventRemoveListener?.(type, listener); },
    emit(type, ...args) { return activeApi()?.eventEmit?.(type, ...args); },
    emitAndWait(type, ...args) { return activeApi()?.eventEmitAndWait?.(type, ...args); },
  });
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
  const worldbookEntryToTh = (raw, index) => {
    const uid = Number.isSafeInteger(Number(raw?.uid)) ? Number(raw.uid) : index;
    const keys = Array.isArray(raw?.key) ? raw.key.map(String) : [];
    const secondary = Array.isArray(raw?.keysecondary) ? raw.keysecondary.map(String) : [];
    const type = raw?.constant ? 'constant' : (raw?.selective === false ? 'normal' : 'selective');
    return {
      uid,
      name: String(raw?.comment ?? ''),
      enabled: raw?.disable !== true,
      content: String(raw?.content ?? ''),
      probability: Number.isFinite(Number(raw?.probability)) ? Number(raw.probability) : 100,
      strategy: {
        type,
        keys,
        keys_secondary: {logic: 'and_any', keys: secondary},
        scan_depth: 'same_as_global',
      },
      position: {
        type: typeof raw?.position === 'string' ? raw.position : 'before_character_definition',
        role: Number.isFinite(Number(raw?.role)) ? Number(raw.role) : 0,
        depth: Number.isFinite(Number(raw?.depth)) ? Number(raw.depth) : 4,
        order: Number.isFinite(Number(raw?.order)) ? Number(raw.order) : 100,
      },
    };
  };
  const convertCharacterBook = book => {
    const entries = {};
    const list = Array.isArray(book?.entries) ? book.entries : [];
    list.forEach((raw, index) => {
      if (!raw || typeof raw !== 'object') return;
      const ext = raw.extensions && typeof raw.extensions === 'object' ? raw.extensions : {};
      const uid = Number.isSafeInteger(Number(raw.id)) ? Number(raw.id) : index;
      const position = ext.position ?? (raw.position === 'after_char' ? 1 : 0);
      entries[String(uid)] = {
        uid,
        key: Array.isArray(raw.keys) ? raw.keys.map(String) : [],
        keysecondary: Array.isArray(raw.secondary_keys) ? raw.secondary_keys.map(String) : [],
        comment: String(raw.comment ?? raw.name ?? ''),
        content: String(raw.content ?? ''),
        constant: raw.constant === true,
        vectorized: ext.vectorized === true,
        selective: raw.selective !== false,
        selectiveLogic: Number.isFinite(Number(ext.selectiveLogic)) ? Number(ext.selectiveLogic) : 0,
        addMemo: true,
        order: Number.isFinite(Number(raw.insertion_order)) ? Number(raw.insertion_order) : 100,
        position,
        disable: raw.enabled === false,
        excludeRecursion: ext.exclude_recursion === true,
        preventRecursion: ext.prevent_recursion === true,
        delayUntilRecursion: ext.delay_until_recursion ?? false,
        probability: Number.isFinite(Number(ext.probability)) ? Number(ext.probability) : 100,
        useProbability: ext.useProbability !== false,
        depth: Number.isFinite(Number(ext.depth)) ? Number(ext.depth) : 4,
        group: String(ext.group ?? ''),
        groupOverride: ext.group_override === true,
        groupWeight: Number.isFinite(Number(ext.group_weight)) ? Number(ext.group_weight) : 100,
        scanDepth: ext.scan_depth ?? null,
        caseSensitive: ext.case_sensitive ?? null,
        matchWholeWords: ext.match_whole_words ?? null,
        useGroupScoring: ext.use_group_scoring ?? null,
        automationId: String(ext.automation_id ?? ''),
        role: Number.isFinite(Number(ext.role)) ? Number(ext.role) : 0,
        sticky: Number.isFinite(Number(ext.sticky)) ? Number(ext.sticky) : 0,
        cooldown: Number.isFinite(Number(ext.cooldown)) ? Number(ext.cooldown) : 0,
        delay: Number.isFinite(Number(ext.delay)) ? Number(ext.delay) : 0,
        displayIndex: Number.isFinite(Number(ext.display_index)) ? Number(ext.display_index) : index,
      };
    });
    return {entries};
  };
  const sharedWorldbook = (() => {
    try {
      const host = globalThis.parent && globalThis.parent !== globalThis ? globalThis.parent : globalThis;
      if (!host.__nyxRawWorldbookCache) host.__nyxRawWorldbookCache = new Map();
      if (!host.__nyxRawWorldbookInflight) host.__nyxRawWorldbookInflight = new Map();
      return {cache: host.__nyxRawWorldbookCache, inflight: host.__nyxRawWorldbookInflight};
    } catch (_) {
      return {cache: new Map(), inflight: new Map()};
    }
  })();
  const worldbook = async name => {
    const entry = source();
    const state = snapshot(), books = Array.isArray(state.resources?.worldbooks) ? state.resources.worldbooks : [];
    const match = books.find(item => item.id === name || item.name === name);
    if (!match) fail('not_found');
    const cacheKey = `${match.expected?.scope ?? 'session'}:${match.id}`;
    const expectedRev = match.expected?.revision;
    const toResult = value => {
      if (!value || !Array.isArray(value.entries)) fail('invalid_response');
      return {entries: Object.fromEntries(value.entries.map((item, index) =>
        [String(item.uid), worldbookEntry(item, index)]))};
    };
    const cached = sharedWorldbook.cache.get(cacheKey);
    if (cached && cached.revision === expectedRev) return toResult(cached.value);
    const pending = sharedWorldbook.inflight.get(cacheKey);
    if (pending && pending.revision === expectedRev) return toResult(await pending.promise);
    const promise = (async () => {
      const value = await entry.request('worldbook.get', {name: match.id, scope: match.expected?.scope});
      if (!value || !Array.isArray(value.entries)) fail('invalid_response');
      sharedWorldbook.cache.set(cacheKey, {revision: value.expected?.revision ?? expectedRev, value});
      return value;
    })();
    const inflight = {revision: expectedRev, promise};
    sharedWorldbook.inflight.set(cacheKey, inflight);
    try { return toResult(await promise); }
    finally { if (sharedWorldbook.inflight.get(cacheKey) === inflight) sharedWorldbook.inflight.delete(cacheKey); }
  };
  // 扩展在前端帧里读写这两张设置表；数值语义由插件处理，宿主只保证对象稳定可写。
  const extensionSettings = {}, chatCompletionSettings = {};
  const facade = Object.freeze({
    get chat() { return getContext().chat; },
    get name1() { return currentUserName(); },
    get name2() { return contextValue().characterName ?? ''; },
    get characters() { return getContext().characters; },
    get characterId() { return getContext().characterId; },
    get groupId() { return null; },
    get streamingProcessor() { return null; },
    get chatMetadata() { return syncChatMetadata(snapshot()); },
    get extensionSettings() { return extensionSettings; },
    get chatCompletionSettings() { return chatCompletionSettings; },
    eventSource,
    get event_types() { return activeApi()?.tavern_events ?? {}; },
    getContext, getCurrentChatId, swipe, executeSlashCommands,
    saveChat: async () => true,
    saveSettingsDebounced() {},
    getRequestHeaders,
    getCharacterCardFields: () => ({name: contextValue().characterName ?? '', description: '', personality: '',
      scenario: '', mesExamples: '', persona: ''}),
    callGenericPopup,
    POPUP_TYPE,
    POPUP_RESULT,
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
  const syncChatDom = messages => {
    try {
      const doc = host.document;
      const root = doc?.body || doc?.documentElement;
      if (!doc || !root) return;
      const list = Array.isArray(messages) ? messages : [];
      let chat = doc.getElementById('chat');
      if (!chat) {
        chat = doc.createElement('div');
        chat.id = 'chat';
        chat.setAttribute('data-nyx-st-chat', '1');
        chat.style.cssText = 'width:100%;margin:0;padding:0;box-sizing:border-box;';
        root.appendChild(chat);
      }
      const existing = new Map();
      for (const node of Array.from(chat.children || [])) {
        const mesid = node.getAttribute?.('mesid');
        if (mesid != null) existing.set(mesid, node);
      }
      for (let i = 0; i < list.length; i++) {
        const key = String(i);
        const isUser = list[i]?.role === 'user' ? 'true' : 'false';
        let mes = existing.get(key);
        if (!mes) {
          mes = doc.createElement('div');
          mes.className = 'mes';
          mes.setAttribute('mesid', key);
          mes.setAttribute('is_user', isUser);
          const mesText = doc.createElement('div');
          mesText.className = 'mes_text';
          mes.appendChild(mesText);
          chat.appendChild(mes);
        } else {
          if (mes.getAttribute('is_user') !== isUser) mes.setAttribute('is_user', isUser);
          if (!mes.querySelector('.mes_text')) {
            const mesText = doc.createElement('div');
            mesText.className = 'mes_text';
            mes.insertBefore(mesText, mes.firstChild);
          }
          existing.delete(key);
        }
      }
      for (const staleNode of existing.values()) {
        staleNode.remove();
      }
    } catch (_) {}
  };
  // 程序化写 value 不会派发原生 input 事件，jQuery 的 trigger('input') 也不会调用
  // 原生监听器；因此把 value 写入本身当作草稿同步信号，宿主回写时用
  // __nyxComposerApplying 标记，避免把宿主状态再发回宿主。
  const syncComposerDraft = value => {
    try {
      const textarea = host.document?.getElementById('send_textarea');
      if (!textarea || typeof value !== 'string') return;
      if (textarea.value === value) return;
      textarea.__nyxComposerApplying = true;
      try {
        textarea.value = value;
      } finally {
        textarea.__nyxComposerApplying = false;
      }
    } catch (_) {}
  };
  // 酒馆前端卡片常直接读写父文档 #send_textarea 并触发 #send_but.click()；在兼容父页提供隐藏 DOM 契约。
  const ensureComposerDom = () => {
    try {
      const doc = host.document;
      const root = doc?.body || doc?.documentElement;
      if (!doc || !root) return;
      let textarea = doc.getElementById('send_textarea');
      if (!textarea) {
        textarea = doc.createElement('textarea');
        textarea.id = 'send_textarea';
        textarea.style.display = 'none';
        textarea.setAttribute('aria-hidden', 'true');
        textarea.tabIndex = -1;
        root.appendChild(textarea);
      }
      let sendButton = doc.getElementById('send_but');
      if (!sendButton) {
        sendButton = doc.createElement('button');
        sendButton.id = 'send_but';
        sendButton.type = 'button';
        sendButton.style.display = 'none';
        sendButton.setAttribute('aria-hidden', 'true');
        sendButton.tabIndex = -1;
        root.appendChild(sendButton);
      }
      if (!textarea.__nyxComposerBound) {
        Object.defineProperty(textarea, '__nyxComposerBound', {value: true});
        const valueDesc = Object.getOwnPropertyDescriptor(
          (host.HTMLTextAreaElement || HTMLTextAreaElement).prototype,
          'value',
        );
        const readNative = () =>
          valueDesc?.get ? String(valueDesc.get.call(textarea) ?? '') : '';
        const writeNative = text => {
          if (valueDesc?.set) valueDesc.set.call(textarea, text);
        };
        let lastSynced = readNative();
        const syncDraft = () => {
          const text = readNative();
          if (text === lastSynced) return;
          lastSynced = text;
          let entry;
          try { entry = source(); } catch (_) { return; }
          Promise.resolve(entry.request('draft.set', {text})).catch(() => {});
        };
        // 卡片脚本常用 `$(parent.document).find('#send_textarea').val(text)` 填充输入框，
        // 这只走 value 赋值。拦截实例上的 value 写入并透传原生属性，让程序化填充也进入草稿。
        Object.defineProperty(textarea, 'value', {
          configurable: true,
          get: () => readNative(),
          set: next => {
            const text = next == null ? '' : String(next);
            const prev = readNative();
            if (text !== prev) writeNative(text);
            if (textarea.__nyxComposerApplying) {
              lastSynced = text;
            } else {
              syncDraft();
            }
          },
        });
        textarea.addEventListener('input', syncDraft);
        textarea.addEventListener('change', syncDraft);
      }
      if (!sendButton.__nyxComposerBound) {
        Object.defineProperty(sendButton, '__nyxComposerBound', {value: true});
        sendButton.addEventListener('click', () => {
          const text = String(textarea.value ?? '').trim();
          if (!text) return;
          textarea.value = '';
          submitUserMessage(text).catch(error => {
            console.error('[SillyTavern compat] #send_but submit failed', error);
          });
        });
      }
      try { syncComposerDraft(snapshot().context?.composer?.text); } catch (_) {}
    } catch (_) {}
  };
  // 为通过动态 import() 访问原生酒馆内部模块的作者脚本提供通用兼容表。
  const compatModules = Object.freeze({
    '/script.js': Object.freeze({
      isGenerating: () => {
        try { return snapshot().context?.generation?.busy === true; } catch (_) { return false; }
      },
      get isChatSaving() { return false; },
    }),
    '/scripts/world-info.js': Object.freeze({
      convertCharacterBook,
      loadWorldInfo: worldbook,
    }),
    '/scripts/user.js': Object.freeze({
      getCurrentUserHandle: () => {
        try { return String(contextValue().personaName || contextValue().userName || 'default-user'); } catch (_) { return 'default-user'; }
      },
    }),
  });
  const patchEval = target => {
    try {
      if (!target || typeof target.eval !== 'function') return;
      Object.defineProperty(target, '__nyxCompatModules', {value: compatModules, configurable: true, writable: true});
      if (target.__nyxCompatEvalPatched) return;
      const nativeEval = target.eval;
      const wrappedEval = function(code) {
        if (typeof code === 'string' && code.includes('import(')) {
          const rewritten = code.replace(
            /\bimport\(\s*(['"])(\/(?:script\.js|scripts\/world-info\.js|scripts\/user\.js))\1\s*\)/g,
            (_, _quote, mod) => `Promise.resolve(window.__nyxCompatModules[${JSON.stringify(mod)}])`,
          );
          if (rewritten !== code) return nativeEval.call(target, rewritten);
        }
        return nativeEval.call(target, code);
      };
      Object.defineProperty(target, '__nyxCompatEvalPatched', {value: true});
      Object.defineProperty(target, 'eval', {value: wrappedEval, configurable: true, writable: true});
    } catch (_) {}
  };
  const jsonResponse = (payload, status = 200) => new Response(JSON.stringify(payload), {
    status,
    headers: {'Content-Type': 'application/json'},
  });
  const handleCompatApi = async (pathname, init) => {
    let body = {};
    if (typeof init?.body === 'string' && init.body.trim()) {
      try { body = JSON.parse(init.body); } catch (_) { body = {}; }
    }
    try {
      if (pathname === '/api/characters/get') {
        const entry = source();
        const raw = await entry.request('character.get', {name: 'current'});
        const content = raw?.expected?.content;
        const parsed = typeof content === 'string' ? JSON.parse(content) : content;
        if (!parsed || typeof parsed !== 'object') {
          console.error('[SillyTavern compat] characters/get missing content', raw ? Object.keys(raw) : raw);
          return jsonResponse({error: 'not_found'}, 404);
        }
        const world = primaryWorldbookName(snapshot());
        if (world && parsed.data && typeof parsed.data === 'object') {
          if (!parsed.data.extensions || typeof parsed.data.extensions !== 'object') parsed.data.extensions = {};
          if (!parsed.data.extensions.world) parsed.data.extensions.world = world;
        }
        return jsonResponse(parsed, 200);
      }
      if (pathname === '/api/worldinfo/get') {
        const name = typeof body?.name === 'string' ? body.name : '';
        if (!name) return jsonResponse({error: 'invalid'}, 400);
        try {
          return jsonResponse(await worldbook(name), 200);
        } catch (error) {
          console.error('[SillyTavern compat] worldinfo/get failed', name, error?.code, error?.message);
          return jsonResponse({error: error?.code ?? 'not_found'}, error?.code === 'not_found' ? 404 : 500);
        }
      }
      if (pathname === '/api/worldinfo/edit') {
        const name = typeof body?.name === 'string' ? body.name : '';
        const rawEntries = body?.data?.entries;
        const api = activeApi();
        if (!name || !rawEntries || typeof rawEntries !== 'object' || !api || typeof api.replaceWorldbook !== 'function') {
          return jsonResponse({error: 'unsupported'}, 501);
        }
        const list = Object.values(rawEntries).map((item, index) => worldbookEntryToTh(item, index));
        await api.replaceWorldbook(name, list);
        return jsonResponse({ok: true}, 200);
      }
      if (pathname === '/api/chats/get') {
        return jsonResponse(getContext().chat, 200);
      }
      if (pathname === '/api/chats/export') {
        const current = snapshot();
        const header = {
          user_name: current.context?.personaName || current.context?.userName || 'User',
          character_name: current.context?.characterName ?? '',
          create_date: '',
          chat_metadata: {},
        };
        const rows = [header, ...getContext().chat];
        const jsonl = rows.map(row => JSON.stringify(row)).join('\n');
        return jsonResponse({result: jsonl}, 200);
      }
      return jsonResponse({error: 'unsupported_in_nyx', path: pathname}, 501);
    } catch (error) {
      console.error('[SillyTavern compat] api failed', pathname, error?.code ?? '', error?.message ?? String(error));
      throw error;
    }
  };
  const patchFetch = target => {
    try {
      if (!target || typeof target.fetch !== 'function' || target.__nyxCompatFetchPatched) return;
      const nativeFetch = target.fetch.bind(target);
      const wrappedFetch = function(input, init) {
        try {
          const rawUrl = typeof input === 'string' ? input : (input && typeof input.url === 'string' ? input.url : '');
          if (rawUrl) {
            const parsed = new URL(rawUrl, target.location?.href || window.location.href);
            if (parsed.origin === (target.location?.origin || window.location.origin) &&
                parsed.pathname.startsWith('/api/')) {
              return handleCompatApi(parsed.pathname, init);
            }
          }
        } catch (_) {}
        return nativeFetch(input, init);
      };
      Object.defineProperty(target, '__nyxCompatFetchPatched', {value: true});
      Object.defineProperty(target, 'fetch', {value: wrappedFetch, configurable: true, writable: true});
    } catch (_) {}
  };
  const define = (target, name, value) => {
    try {
      if (Object.prototype.hasOwnProperty.call(target, name)) return;
      Object.defineProperty(target, name, {value, configurable: true, writable: true, enumerable: true});
    } catch (_) {}
  };
  return {
    install() {
      // 作者脚本优先查 window.parent.SillyTavern 与父页 #send_textarea/#send_but，同时保留本帧全局供直接访问。
      define(host, 'SillyTavern', facade);
      define(host, 'swipe', swipeTo);
      define(host, 'triggerSlash', triggerSlash);
      define(host, 'triggerSlashWithResult', triggerSlashWithResult);
      patchEval(host);
      patchFetch(host);
      ensureComposerDom();
      try { syncChatDom(snapshot().messages); } catch (_) {}
      if (host !== window) {
        define(window, 'SillyTavern', facade);
        define(window, 'swipe', swipeTo);
        patchEval(window);
        patchFetch(window);
      }
    },
    syncComposerDraft,
    syncChatDom,
  };
}
