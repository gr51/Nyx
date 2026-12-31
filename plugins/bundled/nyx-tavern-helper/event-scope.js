// @nyx-sandbox-bridge-module
// 在同会话作者文档间保留事件参数和全局对象引用，宿主事件只由真实 owner 路径投递。
export function createEventScope() {
  const fail = code => { throw Object.assign(new Error(code), {code}); };
  const identity = window.NyxSandbox?.context;
  if (!identity) fail('unavailable');
  const key = JSON.stringify([identity.sessionId, identity.cardId, identity.protocol]);
  let parent = window;
  try { if (window.parent?.document) parent = window.parent; } catch (_) {}
  const registryKey = Symbol.for('nyx.helper.author.scope.v2');
  if (!parent[registryKey]) Object.defineProperty(parent, registryKey, {value: new Map(), configurable: true});
  const registry = parent[registryKey];
  if (!registry.has(key)) {
    registry.set(key, {owners: new Set(), events: new Map(), globals: new Map(), bindings: new Map(), waiters: new Map(), receipts: new Map(), subscribers: new Set()});
  }
  const scope = registry.get(key), owner = {}, localBindings = new Map(), cancels = new Set();
  if (!scope.subscribers) scope.subscribers = new Set();
  scope.owners.add(owner);
  let closed = false;
  const check = () => { if (closed) fail('stale_context'); };
  const names = `APP_READY APP_INITIALIZED EXTRAS_CONNECTED MESSAGE_SWIPED MESSAGE_SENT MESSAGE_RECEIVED MESSAGE_EDITED
MESSAGE_DELETED MESSAGE_UPDATED MESSAGE_FILE_EMBEDDED MESSAGE_REASONING_EDITED MESSAGE_REASONING_DELETED MESSAGE_SWIPE_DELETED
MORE_MESSAGES_LOADED IMPERSONATE_READY CHAT_CHANGED GENERATION_AFTER_COMMANDS GENERATION_STARTED GENERATION_STOPPED GENERATION_ENDED
SD_PROMPT_PROCESSING EXTENSIONS_FIRST_LOAD EXTENSION_SETTINGS_LOADED SETTINGS_LOADED SETTINGS_UPDATED MOVABLE_PANELS_RESET
SETTINGS_LOADED_BEFORE SETTINGS_LOADED_AFTER CHATCOMPLETION_SOURCE_CHANGED CHATCOMPLETION_MODEL_CHANGED
OAI_PRESET_CHANGED_BEFORE OAI_PRESET_CHANGED_AFTER OAI_PRESET_EXPORT_READY OAI_PRESET_IMPORT_READY CHAT_CREATED CHAT_DELETED
CHAT_RENAMED GROUP_CHAT_DELETED GROUP_CHAT_CREATED USER_MESSAGE_RENDERED CHARACTER_MESSAGE_RENDERED FORCE_SET_BACKGROUND
GENERATE_BEFORE_COMBINE_PROMPTS GENERATE_AFTER_COMBINE_PROMPTS GENERATE_AFTER_DATA GROUP_UPDATED GROUP_MEMBER_DRAFTED
GROUP_WRAPPER_STARTED GROUP_WRAPPER_FINISHED WORLD_INFO_ACTIVATED WORLDINFO_UPDATED WORLDINFO_SETTINGS_UPDATED
TEXT_COMPLETION_SETTINGS_READY CHAT_COMPLETION_SETTINGS_READY CHAT_COMPLETION_PROMPT_READY CHARACTER_FIRST_MESSAGE_SELECTED
CHARACTER_EDITOR_OPENED CHARACTER_EDITED CHARACTER_PAGE_LOADED CHARACTER_GROUP_OVERLAY_STATE_CHANGE_BEFORE
CHARACTER_GROUP_OVERLAY_STATE_CHANGE_AFTER CHARACTER_DUPLICATED CHARACTER_RENAMED CHARACTER_RENAMED_IN_PAST_CHAT
SMOOTH_STREAM_TOKEN_RECEIVED STREAM_TOKEN_RECEIVED STREAM_REASONING_DONE FILE_ATTACHMENT_DELETED WORLDINFO_FORCE_ACTIVATE
OPEN_CHARACTER_LIBRARY ONLINE_STATUS_CHANGED IMAGE_SWIPED CONNECTION_PROFILE_LOADED CONNECTION_PROFILE_CREATED
CONNECTION_PROFILE_DELETED CONNECTION_PROFILE_UPDATED TOOL_CALLS_PERFORMED TOOL_CALLS_RENDERED CHARACTER_MANAGEMENT_DROPDOWN
SECRET_WRITTEN SECRET_DELETED SECRET_ROTATED SECRET_EDITED PRESET_CHANGED PRESET_DELETED PRESET_RENAMED PRESET_RENAMED_BEFORE
MAIN_API_CHANGED WORLDINFO_ENTRIES_LOADED WORLDINFO_SCAN_DONE MEDIA_ATTACHMENT_DELETED PERSONA_CHANGED PERSONA_CREATED
PERSONA_UPDATED PERSONA_RENAMED PERSONA_DELETED TTS_JOB_STARTED TTS_AUDIO_READY TTS_JOB_COMPLETE ITEMIZED_PROMPTS_LOADED
ITEMIZED_PROMPTS_SAVED ITEMIZED_PROMPTS_DELETED`.split(/\s+/);
  const tavern_events = Object.freeze({...Object.fromEntries(names.map(name => [name, name.toLowerCase()])),
    CHAT_CHANGED: 'chat_id_changed', CHAT_LOADED: 'chatLoaded', GENERATION_AFTER_COMMANDS: 'GENERATION_AFTER_COMMANDS',
    CHARACTER_DELETED: 'characterDeleted', CHARACTER_MANAGEMENT_DROPDOWN: 'charManagementDropdown',
    SMOOTH_STREAM_TOKEN_RECEIVED: 'stream_token_received'});
  const iframe_events = Object.freeze({MESSAGE_IFRAME_RENDER_STARTED: 'message_iframe_render_started',
    MESSAGE_IFRAME_RENDER_ENDED: 'message_iframe_render_ended', GENERATION_REQUESTED: 'js_generation_requested',
    GENERATION_STARTED: 'js_generation_started', STREAM_TOKEN_RECEIVED_FULLY: 'js_stream_token_received_fully',
    STREAM_TOKEN_RECEIVED_INCREMENTALLY: 'js_stream_token_received_incrementally', GENERATION_ENDED: 'js_generation_ended'});
  const validEvent = type => {
    check(); if (typeof type !== 'string' || !type || type.length > 512 || type.includes('\0')) fail('invalid'); return type;
  };
  const remove = (type, entry) => {
    const rows = scope.events.get(type); if (!rows) return;
    const index = rows.indexOf(entry); if (index >= 0) rows.splice(index, 1);
    if (!rows.length) scope.events.delete(type);
  };
  const eventRemoveListener = (...args) => {
    const [type, listener] = args;
    validEvent(type); if (args.length !== 2 || typeof listener !== 'function') fail('invalid');
    for (const entry of [...scope.events.get(type) ?? []]) if (entry.owner === owner && entry.listener === listener) remove(type, entry);
  };
  const eventRemoveAllListeners = (...args) => {
    const [type] = args;
    validEvent(type); if (args.length !== 1) fail('invalid');
    for (const entry of [...scope.events.get(type) ?? []]) if (entry.owner === owner) remove(type, entry);
  };
  function add(args, once = false, order) {
    const [type, listener] = args;
    validEvent(type); if (args.length !== 2 || typeof listener !== 'function') fail('invalid');
    const rows = scope.events.get(type) ?? [];
    const found = rows.find(entry => entry.owner === owner && entry.listener === listener);
    if (found && !order) return {stop: () => eventRemoveListener(type, listener)};
    if (found) remove(type, found);
    const entry = found ?? {owner, listener, once, live: () => !closed};
    if (order === 'first') rows.unshift(entry); else rows.push(entry);
    scope.events.set(type, rows);
    return {stop: () => eventRemoveListener(type, listener)};
  }
  const reportError = error => {
    try { console.error('[TavernHelper event]', error); } catch (_) {}
  };
  const invoke = (type, entry, args) => {
    if (!entry.live() || !scope.events.get(type)?.includes(entry)) return Promise.resolve();
    if (entry.once) remove(type, entry);
    try { return Promise.resolve(entry.listener(...args)).catch(reportError); }
    catch (error) { reportError(error); return Promise.resolve(); }
  };
  const emit = async (type, args, wait, checkOwner = true) => {
    if (checkOwner) validEvent(type);
    else if (typeof type !== 'string' || !type || type.length > 512 || type.includes('\0')) fail('invalid');
    const globalMatch = /^global_([A-Za-z_$][A-Za-z0-9_$]{0,127})_initialized$/.exec(type);
    if (globalMatch) {
      const globalName = globalMatch[1];
      for (const notify of [...scope.subscribers]) notify(globalName);
    }
    for (const entry of [...scope.events.get(type) ?? []]) {
      if (checkOwner) check();
      const result = invoke(type, entry, args);
      if (wait) await result;
    }
  };
  const current = name => scope.globals.get(name)?.at(-1);
  const validGlobal = name => typeof name === 'string' && /^[A-Za-z_$][A-Za-z0-9_$]{0,127}$/.test(name) &&
    !['__proto__', 'prototype', 'constructor', 'window', 'document', 'parent', 'top', 'self', 'NyxSandbox', 'TavernHelper'].includes(name);
  const mark = getter => { try { Object.defineProperty(getter, '__nyxScope', {value: true}); } catch (_) {} return getter; };
  // 作者脚本直接写父页（window.parent.Mvu）时不经过 initializeGlobal，读取时回落到真实全局。
  const parentGlobal = name => {
    try {
      if (parent === window) return undefined;
      const descriptor = Object.getOwnPropertyDescriptor(parent, name);
      return descriptor?.get?.__nyxScope === true ? undefined : parent[name];
    } catch (_) { return undefined; }
  };
  const writeGlobal = (name, value) => {
    const entries = scope.globals.get(name) ?? [];
    const prior = entries.findIndex(entry => entry.owner === owner);
    if (prior >= 0) entries.splice(prior, 1);
    entries.push({owner, value});
    scope.globals.set(name, entries);
  };
  const bind = (target, name, shared) => {
    const bindings = shared ? scope.bindings : localBindings;
    if (bindings.has(name)) return;
    const descriptor = (() => { try { return Object.getOwnPropertyDescriptor(target, name); } catch (_) { return null; } })();
    if ((descriptor ? descriptor.get?.__nyxScope !== true : name in target)) {
      if (['_', 'Vue', 'z', 'YAML'].includes(name)) return;
      fail('conflict');
    }
    const getter = mark(() => shared || !closed ? current(name)?.value : undefined);
    // 作者脚本会在 initializeGlobal 之后直接给全局赋值（严格模式下 getter-only 会抛 TypeError）。
    const setter = value => { if (!shared && closed) return; writeGlobal(name, value); };
    Object.defineProperty(target, name, {get: getter, set: setter, configurable: true, enumerable: true});
    bindings.set(name, {target, getter});
  };
  const exposeGlobal = name => {
    if (localBindings.has(name)) return;
    let descriptor; try { descriptor = Object.getOwnPropertyDescriptor(window, name); } catch (_) {}
    if (descriptor && descriptor.get?.__nyxScope !== true) return;
    const getter = mark(() => {
      if (closed) return undefined;
      const entry = current(name);
      return entry ? entry.value : parentGlobal(name);
    });
    Object.defineProperty(window, name, {get: getter, set: value => { if (!closed) writeGlobal(name, value); },
      configurable: true, enumerable: true});
    localBindings.set(name, {target: window, getter});
  };
  const syncGlobalToWindow = name => {
    if (closed || !validGlobal(name) || localBindings.has(name)) return;
    try {
      if (current(name) !== undefined) bind(window, name, false);
      else if (parentGlobal(name) !== undefined) exposeGlobal(name);
    } catch (_) {}
  };
  scope.subscribers.add(syncGlobalToWindow);
  for (const name of scope.globals.keys()) syncGlobalToWindow(name);
  if (parent !== window) {
    if (!scope.parentGlobals) scope.parentGlobals = new Set();
    for (const name of scope.parentGlobals) syncGlobalToWindow(name);
    if (parentGlobal('Mvu') !== undefined) syncGlobalToWindow('Mvu');
  }
  const api = {
    tavern_events, iframe_events,
    eventOn: (...args) => add(args), eventOnce: (...args) => add(args, true),
    eventMakeFirst: (...args) => add(args, false, 'first'),
    eventMakeLast: (...args) => add(args, false, 'last'),
    eventRemoveListener, eventRemoveAllListeners,
    eventEmit(type, ...args) {
      validEvent(type);
      const globalMatch = /^global_([A-Za-z_$][A-Za-z0-9_$]{0,127})_initialized$/.exec(type);
      if (globalMatch && scope.parentGlobals) scope.parentGlobals.add(globalMatch[1]);
      return emit(type, args, false);
    },
    eventEmitAndWait(type, ...args) {
      validEvent(type);
      const globalMatch = /^global_([A-Za-z_$][A-Za-z0-9_$]{0,127})_initialized$/.exec(type);
      if (globalMatch && scope.parentGlobals) scope.parentGlobals.add(globalMatch[1]);
      return emit(type, args, true);
    },
    eventClearEvent: eventRemoveAllListeners,
    eventClearListener(listener) {
      check();
      for (const [type, rows] of scope.events) for (const entry of [...rows]) {
        if (entry.owner === owner && entry.listener === listener) remove(type, entry);
      }
    },
    eventClearAll() {
      check();
      for (const [type, rows] of scope.events) for (const entry of [...rows]) if (entry.owner === owner) remove(type, entry);
    },
    initializeGlobal(name, value) {
      check(); if (!validGlobal(name)) fail('invalid');
      bind(window, name, false); if (parent !== window) bind(parent, name, true);
      const entries = scope.globals.get(name) ?? [];
      const index = entries.findIndex(entry => entry.owner === owner); if (index >= 0) entries.splice(index, 1);
      entries.push({owner, value}); scope.globals.set(name, entries);
      for (const notify of [...scope.subscribers]) notify(name);
      for (const ready of [...scope.waiters.get(name) ?? []]) ready();
      void api.eventEmit(`global_${name}_initialized`).catch(reportError);
    },
    async waitGlobalInitialized(name, timeoutMs) {
      check(); if (!validGlobal(name) || timeoutMs !== undefined && (!Number.isFinite(timeoutMs) || timeoutMs <= 0)) fail('invalid');
      if (current(name) === undefined && parentGlobal(name) === undefined) {
        await new Promise((resolve, reject) => {
          let timer, listener;
          const rows = scope.waiters.get(name) ?? new Set();
          const cleanup = () => {
            rows.delete(ready); cancels.delete(cancel); clearTimeout(timer);
            try { listener?.stop(); } catch (_) {}
            if (!rows.size) scope.waiters.delete(name);
          };
          const ready = () => { cleanup(); resolve(); };
          const cancel = () => { cleanup(); reject(Object.assign(new Error('stale_context'), {code: 'stale_context'})); };
          rows.add(ready); scope.waiters.set(name, rows); cancels.add(cancel);
          // 作者脚本直接写父页全局后派发 global_<name>_initialized，与 initializeGlobal 使用同一完成信号。
          try { listener = add([`global_${name}_initialized`, ready]); } catch (_) {}
          if (timeoutMs !== undefined) timer = setTimeout(() => {
            cleanup(); reject(Object.assign(new Error('timeout'), {code: 'timeout'}));
          }, Math.min(2147483647, timeoutMs));
        });
      }
      // 本帧后续读取 Mvu 等全局时优先取共享表，未注册的直接回落到父页全局。
      if (current(name) !== undefined) bind(window, name, false); else exposeGlobal(name);
      check();
    },
  };
  return {api,
    emitHost(type, ...args) { return emit(type, args, true, false); },
    receiveHost(event, type, ...args) {
      check();
      if (event != null) {
        const receipt = `${event}:${type}`;
        if (scope.receipts.has(receipt)) return;
        scope.receipts.set(receipt, true);
        while (scope.receipts.size > 512) scope.receipts.delete(scope.receipts.keys().next().value);
      }
      void emit(type, args, true, false).catch(reportError);
    },
    dispose() {
      if (closed) return;
      api.eventClearAll(); closed = true;
      scope.subscribers.delete(syncGlobalToWindow);
      for (const cancel of [...cancels]) cancel();
      for (const [name, entries] of scope.globals) {
        const next = entries.filter(entry => entry.owner !== owner);
        if (next.length) scope.globals.set(name, next); else scope.globals.delete(name);
      }
      for (const [name, {target, getter}] of localBindings) {
        if (Object.getOwnPropertyDescriptor(target, name)?.get === getter) delete target[name];
      }
      for (const [name, binding] of scope.bindings) {
        if (scope.globals.has(name)) continue;
        if (Object.getOwnPropertyDescriptor(binding.target, name)?.get === binding.getter) delete binding.target[name];
        scope.bindings.delete(name);
      }
      scope.owners.delete(owner);
      if (!scope.owners.size) { registry.delete(key); if (!registry.size) delete parent[registryKey]; }
    },
  };
}
