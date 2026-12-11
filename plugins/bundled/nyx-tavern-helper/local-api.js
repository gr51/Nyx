// 实现文档内音频、宏、变量结构和脚本按钮，保留同步返回与文档撤销清理。
export function createLocalApi({check, fail, clone, request, readSnapshot, updateSnapshot, author, flushResources, refreshResources}) {
  const own = (value, key) => Object.prototype.hasOwnProperty.call(value, key);
  const record = value => {
    if (!value || typeof value !== 'object' || Array.isArray(value)) fail('invalid');
    return value;
  };
  const schemas = new Map(), macros = new Map(), audio = new Map();
  const schemaScopes = ['global', 'preset', 'character', 'chat', 'message'];
  let schemaOwners, disposed = false;
  const syncSchemas = snapshot => {
    if (disposed) return;
    check();
    const owners = {character: snapshot.context?.characterId ?? snapshot.context?.characterAvatar ?? null,
      preset: snapshot.scopeOwners?.preset ?? null,
      scopes: Object.fromEntries(schemaScopes.map(scope => [scope, snapshot.scopeOwners?.[scope] ?? null]))};
    if (schemaOwners) {
      if (schemaOwners.character !== owners.character) {
        for (const scope of ['character', 'chat', 'message']) schemas.delete(scope);
      }
      if (schemaOwners.preset !== owners.preset) schemas.delete('preset');
      for (const scope of schemaScopes) if (schemaOwners.scopes[scope] !== owners.scopes[scope]) schemas.delete(scope);
    }
    schemaOwners = owners;
  };
  const parseVariables = (scope, values, snapshot) => {
    syncSchemas(snapshot);
    const schema = schemas.get(scope);
    if (!schema) return clone(record(values));
    const result = schema.parse(clone(record(values)));
    if (result && typeof result.then === 'function') fail('invalid');
    return clone(record(result));
  };
  const script = () => {
    check();
    const id = window.__nyxBackgroundScriptId;
    if (typeof id !== 'string' || !id) fail('not_found');
    return id;
  };
  const path = value => {
    if (typeof value !== 'string' || value.length > 4096) fail('invalid');
    const parts = value.replace(/\[(?:"([^"\\]*)"|'([^'\\]*)'|(\d+))\]/g, (_, a, b, c) => `.${a ?? b ?? c}`).split('.').filter(Boolean);
    if (parts.some(part => ['__proto__', 'prototype', 'constructor'].includes(part))) fail('invalid');
    return parts;
  };
  const lookup = (root, key) => {
    if (root && own(root, key)) return root[key];
    for (const part of path(key)) {
      if (root == null || typeof root !== 'object' || !own(root, part)) return undefined;
      root = root[part];
    }
    return root;
  };
  const yaml = (value, indent = 0) => {
    const scalar = item => item === undefined ? '' : typeof item === 'string' ? JSON.stringify(item) : JSON.stringify(item);
    if (value === null || typeof value !== 'object') return scalar(value);
    const entries = Array.isArray(value) ? value.map(item => [null, item]) : Object.entries(value);
    if (!entries.length) return Array.isArray(value) ? '[]' : '{}';
    return entries.map(([key, item]) => {
      const prefix = ' '.repeat(indent) + (key === null ? '-' : `${JSON.stringify(key)}:`);
      return item && typeof item === 'object' && Object.keys(item).length
        ? `${prefix}\n${yaml(item, indent + 2)}` : `${prefix} ${scalar(item)}`;
    }).join('\n');
  };
  const variableScope = scope => {
    const snapshot = readSnapshot();
    if (scope === 'message') {
      const index = window.__nyxCardMessageIndex ?? snapshot.messages.length - 1;
      const message = snapshot.messages[index];
      return message?.variables?.[message.swipeIndex] ?? {};
    }
    const id = scope === 'script' ? script() : scope === 'extension' ? snapshot.context?.extension_id : undefined;
    if ((scope === 'script' || scope === 'extension') && (typeof id !== 'string' || !id)) fail('not_found');
    const key = id ? `${scope}:${id}` : scope;
    return own(snapshot.variables ?? {}, key) ? snapshot.variables[key] : undefined;
  };
  function substituteMacros(value) {
    check();
    if (typeof value !== 'string') fail('invalid');
    const snapshot = readSnapshot(), context = snapshot.context ?? {};
    const known = {user: context.userName ?? '', char: context.characterName ?? '',
      lastMessageId: String(snapshot.messages.length - 1), ...(context.macros ?? {})};
    let output = value.replace(/\{\{(getvar|getglobalvar|get_message_variable|get_chat_variable|get_character_variable|get_preset_variable)::([^{}]+)\}\}/gi,
      (_, operation, key) => {
        const scope = {getvar: 'chat', getglobalvar: 'global', get_message_variable: 'message',
          get_chat_variable: 'chat', get_character_variable: 'character', get_preset_variable: 'preset'}[operation.toLowerCase()];
        const item = lookup(variableScope(scope), key.trim());
        return item == null ? '' : typeof item === 'object' ? JSON.stringify(item) : String(item);
      });
    output = output.replace(/\{\{(user|char|lastMessageId)\}\}/gi, (raw, key) => {
      const name = Object.keys(known).find(item => item.toLowerCase() === key.toLowerCase());
      return name === undefined ? raw : String(known[name]);
    });
    output = output.replace(/\{\{(format_message_variable|format_chat_variable|format_character_variable|format_preset_variable)::([^{}]+)\}\}/gi,
      (_, operation, key) => yaml(lookup(variableScope(operation.toLowerCase().slice(7, -9)), key.trim())));
    for (const {regex, replace} of macros.values()) {
      check(); regex.lastIndex = 0;
      output = output.replace(regex, (...args) => {
        const index = window.__nyxCardMessageIndex;
        const result = replace({...(index == null ? {} : {message_id: index}),
          ...(snapshot.messages[index]?.role ? {role: snapshot.messages[index].role} : {})}, ...args);
        if (typeof result !== 'string') fail('invalid');
        return result;
      });
      if (output.length > 16 * 1024 * 1024) fail('limit');
    }
    return output;
  }
  const macroKey = regex => {
    if (!(regex instanceof RegExp) || regex.source.length > 8192) fail('invalid');
    return `${regex.source}\0${regex.flags}`;
  };
  const flattenScripts = (trees, inherited = true, out = []) => {
    if (!Array.isArray(trees)) return out;
    for (const entry of trees) {
      if (!entry || typeof entry !== 'object') continue;
      if (entry.type === 'folder') flattenScripts(entry.scripts, inherited && entry.enabled !== false, out);
      else if (entry.type === 'script') out.push({...entry, enabled: inherited && entry.enabled !== false});
    }
    return out;
  };
  const scripts = () => {
    const snap = readSnapshot();
    return Array.isArray(snap.scripts) ? snap.scripts : flattenScripts(snap.scriptTrees?.character ?? []);
  };
  const currentScript = () => scripts().find(item => item.id === script()) ?? fail('not_found');
  const buttons = value => {
    if (!Array.isArray(value) || value.length > 64) fail('invalid');
    const names = new Set();
    return value.map(item => {
      record(item);
      if (typeof item.name !== 'string' || !item.name.trim() || item.name.length > 256 ||
          typeof item.visible !== 'boolean' || names.has(item.name)) fail('invalid');
      names.add(item.name); return {name: item.name, visible: item.visible};
    });
  };
  const buttonEvent = (id, name) => `nyx_script_button:${encodeURIComponent(id)}:${encodeURIComponent(name)}`;
  const pendingWrites = new Set();
  let writeFailure;
  const track = promise => {
    pendingWrites.add(promise);
    promise.then(() => pendingWrites.delete(promise), error => {
      writeFailure = error; pendingWrites.delete(promise);
      console.error('[TavernHelper write]', error);
    });
  };
  function replaceScriptButtons(value) {
    check(); if (writeFailure) throw writeFailure;
    const item = currentScript(), next = buttons(value), expected = clone(item.button ?? {enabled: false, buttons: []});
    updateSnapshot({scripts: scripts().map(entry => entry.id === item.id
      ? {...entry, button: {...expected, buttons: next}} : entry)});
    const task = request('script.buttons', {expected, buttons: next}).catch(error => {
      updateSnapshot({scripts: scripts().map(entry => entry.id === item.id ? {...entry, button: expected} : entry)});
      throw error;
    });
    track(task);
  }
  function updateScriptButtonsWith(updater) {
    check(); if (typeof updater !== 'function') fail('invalid');
    const before = clone(currentScript().button?.buttons ?? []), result = updater(clone(before));
    const commit = value => { check(); const next = buttons(value); replaceScriptButtons(next); return clone(next); };
    return result && typeof result.then === 'function' ? result.then(commit) : commit(result);
  }
  const audioType = type => {
    check();
    if (type !== 'bgm' && type !== 'ambient') fail('invalid');
    if (!audio.has(type)) audio.set(type, {list: [], index: -1, element: null,
      settings: {enabled: true, mode: 'repeat_all', muted: false, volume: 100}});
    return audio.get(type);
  };
  const audioItem = value => {
    record(value);
    if (typeof value.url !== 'string' || !value.url || value.url.length > 8192 || /[\x00-\x1f\x7f]/.test(value.url)) fail('invalid');
    let parsed;
    try { parsed = new URL(value.url, document.baseURI); } catch (_) { fail('invalid'); }
    if (!['https:', 'http:', 'blob:', 'data:'].includes(parsed.protocol) ||
        parsed.protocol === 'data:' && !/^data:audio\//i.test(value.url)) fail('invalid');
    const title = value.title ?? value.url.split(/[/?#]/).filter(Boolean).at(-1) ?? value.url;
    if (typeof title !== 'string' || !title || title.length > 512) fail('invalid');
    return {title, url: value.url};
  };
  const audioElement = state => {
    if (!state.element) {
      state.element = document.createElement('audio');
      state.element.preload = 'metadata';
      state.element.addEventListener('ended', () => {
        try {
          check();
          if (!state.settings.enabled || !state.list.length || state.settings.mode === 'play_one_and_stop') return;
          if (state.settings.mode === 'shuffle') {
            const count = state.list.length;
            state.index = count < 2 ? 0 : (state.index + 1 + Math.floor(Math.random() * (count - 1))) % count;
          } else if (state.settings.mode === 'repeat_all') state.index = (state.index + 1) % state.list.length;
          playSelected(state);
        } catch (_) {}
      });
    }
    state.element.volume = state.settings.volume / 100;
    state.element.muted = state.settings.muted || !state.settings.enabled;
    return state.element;
  };
  function playSelected(state) {
    check();
    if (!state.settings.enabled || state.index < 0 || !state.list[state.index]) return;
    const element = audioElement(state), item = state.list[state.index];
    if (element.getAttribute('src') !== item.url) element.src = item.url;
    if (element.ended) element.currentTime = 0;
    Promise.resolve(element.play()).catch(error => console.error('[TavernHelper audio]', error));
  }
  function setAudioSettings(type, patch) {
    const state = audioType(type); record(patch);
    if (Object.keys(patch).some(key => !['enabled', 'mode', 'muted', 'volume'].includes(key))) fail('invalid');
    const next = {...state.settings, ...patch};
    if (typeof next.enabled !== 'boolean' || typeof next.muted !== 'boolean' ||
        !['repeat_one', 'repeat_all', 'shuffle', 'play_one_and_stop'].includes(next.mode) ||
        !Number.isFinite(next.volume) || next.volume < 0 || next.volume > 100) fail('invalid');
    state.settings = next;
    if (state.element) { audioElement(state); if (!next.enabled) state.element.pause(); }
  }
  const defaultMime = {character: 'image/png', chat: 'application/x-ndjson', preset: 'application/json',
    worldbook: 'application/json', regex: 'application/json'};
  async function importRaw(kind, name, content, option = {}) {
    check(); record(option);
    if (Object.keys(option).some(key => !['scope', 'mimeType'].includes(key)) ||
        option.scope !== undefined && !['session', 'global'].includes(option.scope)) fail('invalid');
    if (typeof Blob !== 'undefined' && name instanceof Blob) {
      if (content !== undefined) fail('invalid');
      content = name; name = typeof name.name === 'string' ? name.name : `import.${kind === 'character' ? 'png' : kind === 'chat' ? 'jsonl' : 'json'}`;
    }
    if (typeof name !== 'string' || !name.trim() || name.length > 512 || /[\x00-\x1f\x7f]/.test(name)) fail('invalid');
    let bytes, contentType;
    if (typeof content === 'string') bytes = new TextEncoder().encode(content);
    else if (content instanceof Uint8Array) bytes = new Uint8Array(content);
    else if (typeof Blob !== 'undefined' && content instanceof Blob) {
      if (content.size > 16 * 1024 * 1024) fail('limit');
      contentType = content.type;
      bytes = new Uint8Array(await content.arrayBuffer()); check();
    } else fail('invalid');
    if (!bytes.length) fail('invalid');
    if (bytes.length > 16 * 1024 * 1024) fail('limit');
    const mimeType = option.mimeType ?? (contentType || defaultMime[kind]);
    if (typeof mimeType !== 'string' || !mimeType || mimeType.length > 128 || /[\x00-\x1f\x7f]/.test(mimeType)) fail('invalid');
    if (typeof refreshResources !== 'function') fail('unavailable');
    await flushResources?.(); check();
    const receipt = await request('imports.raw', {kind, name, bytes: Array.from(bytes), mimeType,
      ...(option.scope === undefined ? {} : {scope: option.scope})});
    check();
    if (!receipt || typeof receipt !== 'object' || Array.isArray(receipt) || receipt.kind !== kind) fail('invalid_response');
    if (kind === 'character') {
      if (typeof receipt.created !== 'boolean' || typeof receipt.id !== 'string' || !receipt.id ||
          ['worldbookLost', 'regexLost', 'catalogResourcesLost'].some(key => typeof receipt[key] !== 'boolean')) fail('invalid_response');
    } else if (kind === 'chat') {
      if (receipt.created !== true || typeof receipt.sessionId !== 'string' || !receipt.sessionId || receipt.selected !== false ||
          !Number.isSafeInteger(receipt.messageCount) || receipt.messageCount < 0) fail('invalid_response');
    } else if (receipt.created !== true || !['global', 'session'].includes(receipt.scope) ||
        !Number.isSafeInteger(receipt.catalogRevision) || receipt.catalogRevision < 0 ||
        !Array.isArray(receipt.imported) || !receipt.imported.length || receipt.imported.some(item =>
          !item || typeof item !== 'object' || Array.isArray(item) || typeof item.id !== 'string' || !item.id ||
          typeof item.name !== 'string' || !item.name || !Number.isSafeInteger(item.revision) || item.revision < 0) ||
        receipt.scope === 'session' && (typeof receipt.sessionId !== 'string' || !receipt.sessionId)) fail('invalid_response');
    try { await refreshResources(); check(); }
    catch (error) {
      throw Object.assign(new Error(error?.code ?? 'refresh_failed'), {code: error?.code ?? 'refresh_failed',
        cause: error, importCommitted: true, importReceipt: clone(receipt)});
    }
    return kind === 'character' || kind === 'chat'
      ? new Response(JSON.stringify(receipt), {status: 200, headers: {'Content-Type': 'application/json'}}) : true;
  }
  const api = {
    importRawCharacter: (name, content, option) => importRaw('character', name, content, option),
    importRawChat: (name, content, option) => importRaw('chat', name, content, option),
    importRawPreset: (name, content, option) => importRaw('preset', name, content, option),
    importRawWorldbook: (name, content, option) => importRaw('worldbook', name, content, option),
    importRawTavernRegex: (name, content, option) => importRaw('regex', name, content, option),
    registerVariableSchema(schema, option = {type: 'chat'}) {
      check(); record(option); syncSchemas(readSnapshot());
      if (!schema || typeof schema.parse !== 'function' || !schemaScopes.includes(option.type) ||
          Object.keys(option).some(key => key !== 'type')) fail('invalid');
      schemas.set(option.type, schema);
    },
    registerMacroLike(regex, replace) {
      check(); if (typeof replace !== 'function') fail('invalid');
      const key = macroKey(regex);
      if (!macros.has(key) && macros.size >= 128) fail('limit');
      macros.set(key, {regex, replace});
      return {unregister() { if (macros.get(key)?.replace === replace) macros.delete(key); }};
    },
    unregisterMacroLike(regex) { check(); macros.delete(macroKey(regex)); },
    substitudeMacros: substituteMacros, substituteMacros,
    getScriptButtons() { check(); return clone(currentScript().button?.buttons ?? []); },
    replaceScriptButtons,
    appendScriptButtons(value) {
      const before = api.getScriptButtons(), added = buttons(value);
      replaceScriptButtons([...before, ...added.filter(item => !before.some(previous => previous.name === item.name))]);
    },
    updateScriptButtonsWith,
    getButtonEvent(name) {
      const id = script(); if (typeof name !== 'string' || !name || name.length > 256) fail('invalid');
      return buttonEvent(id, name);
    },
    eventOnButton(name, listener) { return author.api.eventOn(api.getButtonEvent(name), listener); },
    getAllEnabledScriptButtons() {
      check();
      return Object.fromEntries(scripts().filter(item => item.enabled && item.button?.enabled).map(item => [item.id,
        (item.button.buttons ?? []).filter(button => button.visible).map(button => ({
          button_id: buttonEvent(item.id, button.name), button_name: button.name,
        }))]));
    },
    getAudioList(type) { return clone(audioType(type).list); },
    replaceAudioList(type, values) {
      const state = audioType(type);
      if (!Array.isArray(values) || values.length > 256) fail('limit');
      const next = values.map(audioItem);
      if (state.element) { state.element.pause(); state.element.removeAttribute('src'); state.element.load(); }
      state.list = next; state.index = -1;
    },
    appendAudioList(type, values) {
      const state = audioType(type);
      if (!Array.isArray(values) || values.length > 256) fail('limit');
      const next = [...state.list];
      for (const item of values.map(audioItem)) if (!next.some(previous => previous.title === item.title || previous.url === item.url)) next.push(item);
      if (next.length > 256) fail('limit'); state.list = next;
    },
    getAudioSettings(type) { return clone(audioType(type).settings); },
    setAudioSettings,
    getCurrentAudio(type) {
      const state = audioType(type), element = state.element, item = state.list[state.index];
      return {src: item?.url ?? '', title: item?.title ?? '', playing: !!element && !element.paused && !element.ended,
        progress: element && Number.isFinite(element.duration) && element.duration > 0
          ? Math.max(0, Math.min(100, element.currentTime / element.duration * 100)) : 0};
    },
    playAudio(type, value) {
      const state = audioType(type), item = audioItem(value);
      let index = state.list.findIndex(previous => previous.title === item.title || previous.url === item.url);
      if (index < 0) { if (state.list.length >= 256) fail('limit'); index = state.list.push(item) - 1; }
      state.index = index; playSelected(state);
    },
    pauseAudio(type) { audioType(type).element?.pause(); },
    audioEnable(type, enabled = true) { setAudioSettings(type, {enabled}); },
    audioMode(type, mode) { setAudioSettings(type, {mode}); },
    audioSelect(type, index) {
      const state = audioType(type);
      if (!Number.isSafeInteger(index) || index < 0 || index >= state.list.length) fail('invalid');
      const wasPlaying = !!state.element && !state.element.paused; state.element?.pause(); state.index = index;
      if (state.element) state.element.src = state.list[index].url;
      if (wasPlaying) playSelected(state);
    },
    audioPlay(type) { const state = audioType(type); if (state.index < 0) fail('not_found'); playSelected(state); },
    audioImport(type, value) { return api.playAudio(type, value); },
    formatAsDisplayedMessage(value) {
      const escaped = substituteMacros(value).replace(/[&<>"']/g, char => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'}[char]));
      return `<p>${escaped.replace(/\r?\n/g, '<br>')}</p>`;
    },
    async formatAsTavernRegexedString(value, source = 'ai_output', destination = 'display', options = {}) {
      check(); record(options);
      if (typeof value !== 'string' || !['user_input', 'ai_output', 'slash_command', 'world_info', 'reasoning'].includes(source) ||
          !['display', 'prompt'].includes(destination) || Object.keys(options).some(key => !['depth', 'character_name'].includes(key)) ||
          options.depth != null && (!Number.isSafeInteger(options.depth) || options.depth < 0) ||
          options.character_name != null && (typeof options.character_name !== 'string' || options.character_name.length > 512)) fail('invalid');
      const result = await request('regex.format', {text: value, source, destination,
        ...(options.depth == null ? {} : {depth: options.depth}),
        ...(options.character_name == null ? {} : {characterName: options.character_name})});
      check(); if (typeof result !== 'string') fail('invalid_response'); return result;
    },
    async refreshOneMessage(index) {
      check();
      if (!Number.isSafeInteger(index) || index < 0 || index >= readSnapshot().messages.length) fail('invalid');
      await request('display.refresh', {index});
    },
  };
  api.appendInexistentScriptButtons = api.appendScriptButtons;
  return {api, schemas, schemaConsumer: {parse: parseVariables, sync: syncSchemas}, async flush() {
    check(); await Promise.all([...pendingWrites]); check(); if (writeFailure) throw writeFailure;
  }, dispose() {
    disposed = true; macros.clear(); schemas.clear();
    for (const state of audio.values()) {
      if (!state.element) continue;
      state.element.pause(); state.element.removeAttribute('src'); state.element.load();
    }
    audio.clear();
  }};
}
