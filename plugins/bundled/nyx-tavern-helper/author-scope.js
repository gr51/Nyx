// 为同一会话卡片的作者脚本提供保留引用的事件和全局对象，并随文档卸载撤销自身登记。
export function installAuthorScope() {
  const fail = code => { throw Object.assign(new Error(code), {code}); };
  const identity = window.NyxSandbox.context;
  const key = JSON.stringify([identity.sessionId, identity.cardId, identity.protocol]);
  let parent;
  try { parent = window.parent; void parent.document; } catch (_) { fail('unsupported'); }
  const registryKey = Symbol.for('nyx.tavern-helper.author-scopes.v1');
  if (!parent[registryKey]) Object.defineProperty(parent, registryKey, {value: new Map()});
  const scopes = parent[registryKey];
  if (!scopes.has(key)) {
    if (scopes.size >= 16) fail('limit');
    scopes.set(key, {owners: new Set(), events: new Map(), globals: new Map(), waiters: new Map(), parentBindings: new Map()});
  }
  const scope = scopes.get(key), owner = {}, cancels = new Set();
  scope.owners.add(owner);
  let closed = false;
  const check = () => { if (closed) fail('closed'); };
  const validName = name => typeof name === 'string' && /^[A-Za-z_$][A-Za-z0-9_$]{0,127}$/.test(name) &&
    !['__proto__', 'prototype', 'constructor', 'window', 'document', 'parent', 'top', 'self', 'NyxSandbox', 'TavernHelper'].includes(name);
  const hostNames = `APP_READY APP_INITIALIZED EXTRAS_CONNECTED MESSAGE_SWIPED MESSAGE_SENT MESSAGE_RECEIVED
MESSAGE_EDITED MESSAGE_DELETED MESSAGE_UPDATED MESSAGE_FILE_EMBEDDED MESSAGE_REASONING_EDITED MESSAGE_REASONING_DELETED
MESSAGE_SWIPE_DELETED MORE_MESSAGES_LOADED IMPERSONATE_READY CHAT_CHANGED GENERATION_AFTER_COMMANDS GENERATION_STARTED
GENERATION_STOPPED GENERATION_ENDED SD_PROMPT_PROCESSING EXTENSIONS_FIRST_LOAD EXTENSION_SETTINGS_LOADED SETTINGS_LOADED
SETTINGS_UPDATED MOVABLE_PANELS_RESET SETTINGS_LOADED_BEFORE SETTINGS_LOADED_AFTER CHATCOMPLETION_SOURCE_CHANGED
CHATCOMPLETION_MODEL_CHANGED OAI_PRESET_CHANGED_BEFORE OAI_PRESET_CHANGED_AFTER OAI_PRESET_EXPORT_READY
OAI_PRESET_IMPORT_READY CHAT_CREATED CHAT_DELETED CHAT_RENAMED GROUP_CHAT_DELETED GROUP_CHAT_CREATED
USER_MESSAGE_RENDERED CHARACTER_MESSAGE_RENDERED FORCE_SET_BACKGROUND GENERATE_BEFORE_COMBINE_PROMPTS
GENERATE_AFTER_COMBINE_PROMPTS GENERATE_AFTER_DATA GROUP_UPDATED GROUP_MEMBER_DRAFTED GROUP_WRAPPER_STARTED
GROUP_WRAPPER_FINISHED WORLD_INFO_ACTIVATED WORLDINFO_UPDATED WORLDINFO_SETTINGS_UPDATED TEXT_COMPLETION_SETTINGS_READY
CHAT_COMPLETION_SETTINGS_READY CHAT_COMPLETION_PROMPT_READY CHARACTER_FIRST_MESSAGE_SELECTED CHARACTER_EDITOR_OPENED
CHARACTER_EDITED CHARACTER_PAGE_LOADED CHARACTER_GROUP_OVERLAY_STATE_CHANGE_BEFORE
CHARACTER_GROUP_OVERLAY_STATE_CHANGE_AFTER CHARACTER_DUPLICATED CHARACTER_RENAMED CHARACTER_RENAMED_IN_PAST_CHAT
SMOOTH_STREAM_TOKEN_RECEIVED STREAM_TOKEN_RECEIVED STREAM_REASONING_DONE FILE_ATTACHMENT_DELETED
WORLDINFO_FORCE_ACTIVATE OPEN_CHARACTER_LIBRARY ONLINE_STATUS_CHANGED IMAGE_SWIPED CONNECTION_PROFILE_LOADED
CONNECTION_PROFILE_CREATED CONNECTION_PROFILE_DELETED CONNECTION_PROFILE_UPDATED TOOL_CALLS_PERFORMED
TOOL_CALLS_RENDERED CHARACTER_MANAGEMENT_DROPDOWN SECRET_WRITTEN SECRET_DELETED SECRET_ROTATED SECRET_EDITED
PRESET_CHANGED PRESET_DELETED PRESET_RENAMED PRESET_RENAMED_BEFORE MAIN_API_CHANGED WORLDINFO_ENTRIES_LOADED
WORLDINFO_SCAN_DONE MEDIA_ATTACHMENT_DELETED PERSONA_CHANGED PERSONA_CREATED PERSONA_UPDATED PERSONA_RENAMED
PERSONA_DELETED TTS_JOB_STARTED TTS_AUDIO_READY TTS_JOB_COMPLETE ITEMIZED_PROMPTS_LOADED ITEMIZED_PROMPTS_SAVED
ITEMIZED_PROMPTS_DELETED`.split(/\s+/);
  const tavern_events = Object.freeze(Object.assign(Object.fromEntries(hostNames.map(name => [name, name.toLowerCase()])), {
    CHAT_CHANGED: 'chat_id_changed', CHAT_LOADED: 'chatLoaded', GENERATION_AFTER_COMMANDS: 'GENERATION_AFTER_COMMANDS',
    CHARACTER_DELETED: 'characterDeleted', CHARACTER_MANAGEMENT_DROPDOWN: 'charManagementDropdown',
    SMOOTH_STREAM_TOKEN_RECEIVED: 'stream_token_received',
  }));
  const iframe_events = Object.freeze({
    MESSAGE_IFRAME_RENDER_STARTED: 'message_iframe_render_started', MESSAGE_IFRAME_RENDER_ENDED: 'message_iframe_render_ended',
    GENERATION_REQUESTED: 'js_generation_requested', GENERATION_STARTED: 'js_generation_started',
    STREAM_TOKEN_RECEIVED_FULLY: 'js_stream_token_received_fully',
    STREAM_TOKEN_RECEIVED_INCREMENTALLY: 'js_stream_token_received_incrementally', GENERATION_ENDED: 'js_generation_ended',
  });
  const reserved = new Set([...Object.values(tavern_events), ...Object.values(iframe_events)]);
  const eventType = type => {
    check();
    if (typeof type !== 'string' || !type || type.length > 128 || type.includes('\0')) fail('invalid');
    if (reserved.has(type) || type.startsWith('js_generation_')) fail('unsupported');
    return type;
  };
  function remove(type, entry) {
    const entries = scope.events.get(type);
    if (!entries) return;
    const index = entries.indexOf(entry);
    if (index >= 0) entries.splice(index, 1);
    if (!entries.length) scope.events.delete(type);
  }
  function eventRemoveListener(type, listener) {
    eventType(type);
    for (const entry of [...(scope.events.get(type) ?? [])]) {
      if (entry.owner === owner && entry.listener === listener) remove(type, entry);
    }
  }
  function add(type, listener, once = false, order) {
    eventType(type);
    if (typeof listener !== 'function' || typeof once !== 'boolean' ||
        (order !== undefined && order !== 'first' && order !== 'last')) fail('invalid');
    let entries = scope.events.get(type);
    if (!entries) {
      if (scope.events.size >= 128) fail('limit');
      scope.events.set(type, entries = []);
    }
    const existing = entries.find(entry => entry.owner === owner && entry.listener === listener);
    if (existing) {
      if (order) { remove(type, existing); if (!scope.events.has(type)) scope.events.set(type, entries); }
      else return {stop: () => eventRemoveListener(type, listener)};
    } else if ([...scope.events.values()].reduce((sum, rows) => sum + rows.length, 0) >= 256) fail('limit');
    const entry = existing ?? {owner, listener, once, live: () => !closed};
    if (order === 'first') entries.unshift(entry); else entries.push(entry);
    return {stop: () => eventRemoveListener(type, listener)};
  }
  function invoke(type, entry, args) {
    if (!entry.live() || !scope.events.get(type)?.includes(entry)) return Promise.resolve();
    if (entry.once) remove(type, entry);
    try { return Promise.resolve(entry.listener(...args)).catch(error => console.error('[TavernHelper event]', error)); }
    catch (error) { console.error('[TavernHelper event]', error); return Promise.resolve(); }
  }
  async function eventEmit(type, ...args) {
    eventType(type);
    for (const entry of [...(scope.events.get(type) ?? [])]) {
      check();
      await invoke(type, entry, args);
    }
  }
  function eventEmitAndWait(type, ...args) {
    eventType(type);
    for (const entry of [...(scope.events.get(type) ?? [])]) void invoke(type, entry, args);
  }
  const currentGlobal = name => scope.globals.get(name)?.at(-1);
  const bindings = new Map();
  function bind(target, name, shared) {
    const bound = shared ? scope.parentBindings : bindings;
    if (bound.has(name)) return;
    if (name in target) fail('unsupported');
    const getter = () => (shared || !closed) ? currentGlobal(name)?.value : undefined;
    // 作者脚本会在 initializeGlobal 之后直接给全局赋值（严格模式下 getter-only 会抛 TypeError）。
    const setter = value => {
      if (!shared && closed) return;
      const entries = scope.globals.get(name) ?? [];
      const prior = entries.findIndex(entry => entry.owner === owner);
      if (prior >= 0) entries.splice(prior, 1);
      entries.push({owner, value});
      scope.globals.set(name, entries);
    };
    Object.defineProperty(target, name, {configurable: true, enumerable: true, get: getter, set: setter});
    bound.set(name, {target, name, getter});
  }
  function initializeGlobal(name, value) {
    check();
    if (!validName(name)) fail('invalid');
    if (!scope.globals.has(name) && scope.globals.size >= 128) fail('limit');
    bind(window, name, false);
    if (parent !== window) bind(parent, name, true);
    const entries = scope.globals.get(name) ?? [];
    const prior = entries.findIndex(entry => entry.owner === owner);
    if (prior >= 0) entries.splice(prior, 1);
    entries.push({owner, value});
    scope.globals.set(name, entries);
    for (const ready of [...(scope.waiters.get(name) ?? [])]) ready();
    eventEmitAndWait(`global_${name}_initialized`);
  }
  async function waitGlobalInitialized(name, timeoutMs) {
    check();
    if (!validName(name) || (timeoutMs !== undefined && (!Number.isFinite(timeoutMs) || timeoutMs <= 0))) fail('invalid');
    bind(window, name, false);
    if (!currentGlobal(name)) {
      if ([...scope.waiters.values()].reduce((sum, rows) => sum + rows.size, 0) >= 128) fail('limit');
      await new Promise((resolve, reject) => {
        let timer;
        const waiters = scope.waiters.get(name) ?? new Set();
        const cleanup = () => {
          waiters.delete(ready); cancels.delete(cancel);
          if (!waiters.size) scope.waiters.delete(name);
          if (timer !== undefined) clearTimeout(timer);
        };
        const ready = () => { cleanup(); resolve(); };
        const cancel = () => { cleanup(); reject(Object.assign(new Error('closed'), {code: 'closed'})); };
        waiters.add(ready); scope.waiters.set(name, waiters); cancels.add(cancel);
        if (timeoutMs !== undefined) timer = setTimeout(() => {
          cleanup(); reject(Object.assign(new Error('timeout'), {code: 'timeout'}));
        }, Math.min(timeoutMs, 2147483647));
      });
    }
    check();
  }
  function dispose() {
    if (closed) return;
    closed = true;
    for (const cancel of [...cancels]) cancel();
    for (const [type, entries] of [...scope.events]) {
      for (const entry of [...entries]) if (entry.owner === owner) remove(type, entry);
    }
    for (const [name, entries] of scope.globals) {
      const next = entries.filter(entry => entry.owner !== owner);
      if (next.length) scope.globals.set(name, next); else scope.globals.delete(name);
    }
    for (const {target, name, getter} of bindings.values()) {
      if (Object.getOwnPropertyDescriptor(target, name)?.get === getter) delete target[name];
    }
    for (const [name, binding] of scope.parentBindings) {
      if (scope.globals.has(name)) continue;
      if (Object.getOwnPropertyDescriptor(binding.target, name)?.get === binding.getter) delete binding.target[name];
      scope.parentBindings.delete(name);
    }
    scope.owners.delete(owner);
    if (!scope.owners.size) scopes.delete(key);
  }
  return {dispose, api: {
    eventOn: add, eventOnce: (type, listener) => add(type, listener, true),
    eventMakeFirst: (type, listener) => add(type, listener, false, 'first'),
    eventMakeLast: (type, listener) => add(type, listener, false, 'last'),
    eventEmit, eventEmitAndWait, eventRemoveListener,
    eventClearEvent(type) {
      eventType(type);
      for (const entry of [...(scope.events.get(type) ?? [])]) if (entry.owner === owner) remove(type, entry);
    },
    eventClearListener(listener) {
      check();
      for (const [type, entries] of [...scope.events]) for (const entry of [...entries]) {
        if (entry.owner === owner && entry.listener === listener) remove(type, entry);
      }
    },
    eventClearAll() {
      check();
      for (const [type, entries] of [...scope.events]) for (const entry of [...entries]) {
        if (entry.owner === owner) remove(type, entry);
      }
    },
    initializeGlobal, waitGlobalInitialized, tavern_events, iframe_events,
  }};
}
