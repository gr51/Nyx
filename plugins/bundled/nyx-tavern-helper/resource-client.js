// 同步目录与正则保留轻量镜像，异步正文按需读取，写入通过公共请求与 CAS 串行持久化。
export function createResourceApi({request, readSnapshot, updateSnapshot, check, fail, clone, commitSettings, onError}) {
  let closed = false, fault = null, tail = Promise.resolve(), optimistic = 0;
  const own = (value, key) => Object.prototype.hasOwnProperty.call(value, key);
  const record = value => { if (!value || typeof value !== 'object' || Array.isArray(value)) fail('invalid'); return value; };
  const array = (value, max = 1000) => { if (!Array.isArray(value) || value.length > max) fail('invalid'); return value; };
  const nameOf = value => { if (typeof value !== 'string' || !value.trim() || value.length > 256) fail('invalid'); return value; };
  const localCheck = () => { check(); if (closed) fail('closed'); if (fault) throw fault; };
  const resources = () => { localCheck(); return record(readSnapshot().resources); };
  const put = value => { check(); if (closed) fail('closed'); updateSnapshot({resources: value}); };
  const options = value => {
    record(value);
    if (Object.keys(value).some(key => key !== 'render') || value.render != null && !['debounced', 'immediate', 'none'].includes(value.render)) fail('invalid');
  };
  const strip = value => { const copy = clone(value); delete copy.expected; delete copy.scope; return copy; };
  const resolve = (items, name, aliases = [], required = true) => {
    nameOf(name);
    const exact = items.filter(item => item.id === name || aliases.some(key => item[key] != null && item[key] === name));
    const matches = exact.length ? exact : items.filter(item => item.name === name);
    if (matches.length > 1) fail('conflict');
    if (!matches.length && required) fail('not_found');
    return matches[0] ?? null;
  };
  const preset = (name = 'in_use', required = true) => {
    const state = resources(), value = name === 'in_use' ? state.currentPreset : resolve(state.presets, name, [], required);
    if (!value && required) fail('not_found');
    return value;
  };
  const book = (name, required = true) => {
    nameOf(name);
    const state = resources(), items = state.worldbooks;
    const exact = items.filter(item => item.id === name);
    const matches = exact.length ? exact : items.filter(item => item.name === name);
    if (matches.length > 1) {
      const preferred = Array.isArray(state.bindings?.preferredIds) ? state.bindings.preferredIds : [];
      for (const id of preferred) {
        const bound = matches.find(item => item.id === id);
        if (bound) return bound;
      }
      const sessionOnly = matches.filter(item => item.expected?.scope === 'session');
      if (sessionOnly.length === 1) return sessionOnly[0];
      fail('conflict');
    }
    if (!matches.length && required) fail('not_found');
    return matches[0] ?? null;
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
  const worldbookCache = sharedWorldbook.cache;
  const worldbookInflight = sharedWorldbook.inflight;
  const invalidateWorldbookCache = id => {
    if (id == null) worldbookCache.clear();
    else worldbookCache.delete(id);
  };
  const readBook = async (name, {fresh = false} = {}) => {
    localCheck();
    const current = book(name);
    const cacheKey = `${current.expected.scope}:${current.id}`;
    const expectedRev = current.expected.revision;
    if (!fresh) {
      const cached = worldbookCache.get(cacheKey);
      if (cached && cached.revision === expectedRev) return cached.value;
      const pending = worldbookInflight.get(cacheKey);
      if (pending && pending.revision === expectedRev) {
        const value = await pending.promise;
        localCheck();
        return value;
      }
    }
    const promise = (async () => {
      const value = record(await request('worldbook.get', {name: current.id, scope: current.expected.scope}));
      worldbookCache.set(cacheKey, {revision: value.expected?.revision ?? expectedRev, value});
      return value;
    })();
    const entry = {revision: expectedRev, promise};
    worldbookInflight.set(cacheKey, entry);
    try {
      const value = await promise;
      localCheck();
      return value;
    } finally {
      if (worldbookInflight.get(cacheKey) === entry) worldbookInflight.delete(cacheKey);
    }
  };
  const readCharacter = async name => {
    localCheck();
    const current = character(name);
    const value = record(await request('character.get', {name: current.id}));
    localCheck();
    const state = resources();
    return {...current, ...value, dto: {...record(value.dto), worldbook: state.bindings.characters[current.id]?.primary ??
      (current.id === state.currentCharacter ? state.bindings.primary : null)}};
  };
  const character = (name = 'current', required = true) => {
    const state = resources();
    const target = name === 'current' ? state.currentCharacter : name;
    if (target == null) { if (required) fail('not_found'); return null; }
    return resolve(state.characters, target, [], required);
  };
  const persona = (name = 'current', required = true) => {
    const state = resources();
    if (name === 'current') { if (!state.persona && required) fail('not_found'); return state.persona; }
    return resolve(state.personas, name, ['avatar_id'], required);
  };
  const refresh = async stamp => {
    const state = readSnapshot(), token = state.resources?.revisionToken;
    let next;
    try {
      next = record(await request('resource.snapshot', token == null ? {} : {revisionToken: token}));
    } catch (error) {
      if (error?.code !== 'unavailable' && error?.code !== 'busy') throw error;
      await new Promise(resolve => setTimeout(resolve, 250));
      localCheck();
      next = record(await request('resource.snapshot', token == null ? {} : {revisionToken: token}));
    }
    if (next.unchanged) return state.resources;
    if (stamp == null || stamp === optimistic) put(next);
    return next;
  };
  const enqueue = (work, rollback = null, label = '') => {
    check(); if (closed) fail('closed');
    const task = tail.then(async () => {
      check(); if (closed) fail('closed');
      // 新写入按最新镜像重试；最近一次失败由 flush 或读取方感知，不再永久阻断队列。
      fault = null;
      return work();
    });
    tail = task.then(() => { fault = null; }, error => {
      if (rollback) {
        try { put(rollback); } catch (_) { /* 已撤销的 surface 不再接收镜像。 */ }
      }
      fault = error;
      console.error('[TavernHelper resource-write] ' + label + ' code=' + (error?.code ?? '') +
        ' message=' + (error?.message ?? String(error)));
      if (typeof onError === 'function') { try { onError(error); } catch (_) { /* 故障仍由 flush 暴露。 */ } }
    });
    task.catch(() => {});
    return task;
  };
  const write = (method, args, project = value => value) => enqueue(async () => {
    // 会话目录修订随每次写入推进；参数在队列内生成，CAS 使用执行时的最新镜像。
    const resolveArgs = () => typeof args === 'function' ? args() : args;
    const send = async () => request(method, await resolveArgs());
    let result;
    for (let attempt = 1; ; attempt++) {
      try { result = await send(); break; } catch (error) {
        const retryable = error?.code === 'conflict' ||
          error?.code === 'resource_conflict' ||
          error?.code === 'busy';
        if (!retryable) throw error;
        // 并发写入推进了目录修订或宿主短时繁忙；刷新镜像并重建 expected，直到收敛或达到重试上限。
        console.error('[TavernHelper resource-write] ' + method + ' code=' + (error?.code ?? '') +
          ' attempt=' + attempt);
        if (attempt >= 3) throw error;
        if (error?.code === 'busy') {
          await new Promise(resolve => setTimeout(resolve, 200 * attempt));
        }
        try { await refresh(); } catch (_) { /* 刷新失败仍按原冲突重试。 */ }
      }
    }
    // 写入已经提交；镜像刷新失败交给周期快照重试，不能把成功的写入记为失败。
    try { await refresh(); } catch (error) {
      console.error('[TavernHelper resource-refresh] ' + method + ' code=' + (error?.code ?? '') +
        ' message=' + (error?.message ?? String(error)));
    }
    return project(result);
  }, null, method);
  const merge = (base, patch) => {
    if (Array.isArray(patch) || !patch || typeof patch !== 'object') return clone(patch);
    record(patch);
    const result = {...base};
    for (const [key, value] of Object.entries(patch)) {
      if (['__proto__', 'constructor', 'prototype'].includes(key)) fail('invalid');
      result[key] = value && typeof value === 'object' && !Array.isArray(value) ? merge(record(result[key] ?? {}), value) : clone(value);
    }
    return result;
  };
  const presetWrite = (method, name, dto = {}, option = {}) => {
    options(option); nameOf(name); record(dto);
    if (method === 'preset.create' && (name === 'in_use' || preset(name, false))) return Promise.resolve(false);
    return write(method, () => {
      const current = preset(name, false), state = resources();
      return {name, preset: clone(dto), ...(current ? {expected: current.expected} :
        {expectedCatalogRevision: state.catalog.session.catalogRevision})};
    }, value => value.created);
  };
  const worldbookWrite = (method, name, entries = [], option = {}) => {
    options(option); nameOf(name); array(entries);
    if (method === 'worldbook.create' && book(name, false)) return Promise.resolve(false);
    return write(method, async () => {
      const state = resources(), current = book(name, false);
      // 断言凭证来自宿主当前正文；镜像可能落后于其他写入。
      const fresh = current ? await readBook(current.id, {fresh: true}) : null;
      if (current) invalidateWorldbookCache(`${current.expected.scope}:${current.id}`);
      return {name: fresh?.id ?? current?.id ?? name, entries: clone(entries), ...(fresh ? {expected: fresh.expected} :
        {expectedCatalogRevision: state.catalog.session.catalogRevision})};
    }, value => {
      invalidateWorldbookCache();
      return value.created;
    });
  };
  const normalizeAvatar = dto => {
    if (!own(dto, 'avatar')) return dto;
    const value = dto.avatar;
    const isTyped = value instanceof Uint8Array;
    if (!isTyped && !Array.isArray(value)) return dto;
    if (!value.length) fail('invalid');
    const bytes = isTyped ? value : new Uint8Array(value.map(byte => {
      if (!Number.isInteger(byte) || byte < 0 || byte > 255) fail('invalid');
      return byte;
    }));
    let mime = 'image/png';
    if (bytes.length >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) mime = 'image/jpeg';
    else if (bytes.length >= 12 && bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46 &&
      bytes[8] === 0x57 && bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50) mime = 'image/webp';
    let binary = '';
    for (let offset = 0; offset < bytes.length; offset += 0x8000) {
      binary += String.fromCharCode(...bytes.subarray(offset, offset + 0x8000));
    }
    return {...dto, avatar: `data:${mime};base64,${btoa(binary)}`};
  };
  const characterWrite = async (method, name, dto = {}, option = {}) => {
    options(option); nameOf(name); record(dto);
    if (method === 'character.create' && (name === 'current' || character(name, false))) return false;
    return write(method, async () => {
      const listed = character(name, false);
      const current = listed ? await readCharacter(listed.id) : null;
      return {name: current?.id ?? name, character: clone(normalizeAvatar(dto)), ...(current ? {expected: current.expected} : {})};
    }, value => value.created);
  };
  const personaWrite = (method, name, dto = {}, option = {}) => {
    options(option); nameOf(name); record(dto);
    if (method === 'persona.create' && (name === 'current' || persona(name, false))) return Promise.resolve(false);
    return write(method, () => {
      const current = persona(name, false);
      return {name: current?.id ?? name, persona: clone(normalizeAvatar(dto)), expectedRevision: resources().personaRevision};
    }, value => value.created);
  };
  const currentChat = chat => { if (chat !== 'current') fail('unavailable'); };
  const normalIds = ['main', 'nsfw', 'jailbreak', 'enhanceDefinitions'];
  const placeholderIds = ['worldInfoBefore', 'personaDescription', 'charDescription', 'charPersonality',
    'scenario', 'worldInfoAfter', 'dialogueExamples', 'chatHistory'];
  const promptKind = (value, type) => {
    localCheck();
    if (!value || typeof value !== 'object' || typeof value.id !== 'string') return false;
    return type === 'system' ? normalIds.includes(value.id) : type === 'placeholder'
      ? placeholderIds.includes(value.id) : !normalIds.includes(value.id) && !placeholderIds.includes(value.id);
  };
  const api = {
    getPresetNames: () => resources().presets.map(item => item.name),
    getPresetCatalog: () => clone(resources().presets.map(item => ({id: item.id, name: item.name, revision: item.expected.revision}))),
    getLoadedPresetName: () => preset().name,
    getPreset: (name = 'in_use') => strip(preset(name)),
    loadPreset(name) {
      nameOf(name);
      const state = resources(), target = resolve(state.presets, name, [], false);
      if (!target || name === 'in_use') return false;
      const previous = clone(state), stamp = ++optimistic;
      put({...state, currentPresetId: target.id, currentPreset: clone(target),
        selection: {...state.selection, presetMode: 'selected', presetId: target.id}});
      enqueue(async () => {
        const remote = await request('resource.snapshot');
        await request('preset.session', {name: target.id, expectedSessionRevision: remote.selection.sessionRevision});
        await refresh(stamp);
      }, previous);
      return true;
    },
    createPreset: (name, dto = {}) => presetWrite('preset.create', name, dto),
    createOrReplacePreset: (name, dto = {}, option = {}) => presetWrite('preset.upsert', name, dto, option),
    replacePreset: async (name, dto, option = {}) => { await presetWrite('preset.replace', name, dto, option); },
    async updatePresetWith(name, updater, option = {}) {
      options(option); if (typeof updater !== 'function') fail('invalid');
      const current = clone(preset(name)), next = record(await updater(strip(current)));
      await write('preset.replace', () => ({name, preset: clone(next), expected: clone(preset(name)).expected}));
      return api.getPreset(name);
    },
    async setPreset(name, patch, option = {}) {
      options(option); const current = clone(preset(name)), next = merge(strip(current), record(patch));
      await write('preset.replace', () => ({name, preset: next, expected: clone(preset(name)).expected}));
      return api.getPreset(name);
    },
    deletePreset(name) {
      if (name === 'in_use') fail('invalid');
      const current = preset(name, false);
      return current ? write('preset.delete', () => ({name: current.id, expected: preset(current.id, false)?.expected ?? current.expected})) : Promise.resolve(false);
    },
    renamePreset(name, nextName) {
      nameOf(nextName); if (name === 'in_use' || nextName === 'in_use') return Promise.resolve(false);
      const current = preset(name, false);
      return current ? write('preset.rename', () => ({name: current.id, newName: nextName, expected: preset(current.id, false)?.expected ?? current.expected})) : Promise.resolve(false);
    },
    setDefaultPreset(name = null) {
      if (name != null) nameOf(name);
      return write('preset.default', () => ({name, expectedCatalogRevision: resources().catalog.global.catalogRevision}));
    },
    isPresetNormalPrompt: prompt => promptKind(prompt, 'normal'),
    isPresetSystemPrompt: prompt => promptKind(prompt, 'system'),
    isPresetPlaceholderPrompt: prompt => promptKind(prompt, 'placeholder'),
    getWorldbookNames: () => resources().worldbooks.map(item => item.name),
    getGlobalWorldbookNames: () => clone(resources().bindings.global),
    getCharWorldbookNames(name = 'current') {
      const state = resources(), target = character(name);
      return clone(target.id === state.currentCharacter ? {primary: state.bindings.primary, additional: state.bindings.additional}
        : state.bindings.characters[target.id] ?? {primary: null, additional: []});
    },
    getChatWorldbookName(chat = 'current') {
      currentChat(chat); const names = resources().bindings.chat;
      if (names.length > 1) fail('unavailable');
      return names[0] ?? null;
    },
    rebindGlobalWorldbooks(names) {
      array(names, 128); names.forEach(nameOf);
      return write('worldbook.bindGlobal', () => ({names: clone(names),
        expectedCatalogRevision: resources().catalog.global.catalogRevision}), () => undefined);
    },
    rebindCharWorldbooks(name, bindings) {
      const target = character(name), values = record(bindings); array(values.additional, 128).forEach(nameOf);
      if (values.primary != null) nameOf(values.primary);
      return write('worldbook.bindCharacter', () => ({character: target.id, primary: values.primary, names: clone(values.additional),
        expectedCatalogRevision: resources().catalog.global.catalogRevision}), () => undefined);
    },
    rebindChatWorldbook(chat = 'current', name) {
      currentChat(chat); if (name != null) nameOf(name);
      return write('worldbook.bindChat', () => ({name: name ?? null,
        expectedSessionRevision: resources().selection.sessionRevision}), () => undefined);
    },
    async getOrCreateChatWorldbook(chat = 'current', name) {
      currentChat(chat);
      const current = api.getChatWorldbookName(chat);
      if (current != null) return current;
      const target = name ?? `Chat ${Date.now()}`;
      if (!book(target, false)) await api.createWorldbook(target);
      await api.rebindChatWorldbook(chat, target);
      return target;
    },
    getWorldbook: async name => clone((await readBook(name)).entries),
    createWorldbook: (name, entries = []) => worldbookWrite('worldbook.create', name, entries),
    createOrReplaceWorldbook: (name, entries = [], option = {}) => worldbookWrite('worldbook.upsert', name, entries, option),
    replaceWorldbook: async (name, entries, option = {}) => { await worldbookWrite('worldbook.replace', name, entries, option); },
    async updateWorldbookWith(name, updater, option = {}) {
      options(option); if (typeof updater !== 'function') fail('invalid');
      const current = await readBook(name), entries = array(await updater(clone(current.entries)));
      await write('worldbook.replace', async () => {
        const fresh = await readBook(current.id, {fresh: true});
        invalidateWorldbookCache(`${current.expected.scope}:${current.id}`);
        return {name: fresh.id, entries: clone(entries), expected: fresh.expected};
      }, value => {
        invalidateWorldbookCache();
        return value;
      });
      return api.getWorldbook(current.id);
    },
    deleteWorldbook(name) {
      const current = book(name, false);
      return current ? write('worldbook.delete', () => {
        invalidateWorldbookCache(`${current.expected.scope}:${current.id}`);
        return {name: current.id, expected: book(current.id, false)?.expected ?? current.expected};
      }, value => {
        invalidateWorldbookCache();
        return value;
      }) : Promise.resolve(false);
    },
    async createWorldbookEntries(name, entries, option = {}) {
      options(option); array(entries);
      const current = await readBook(name), reserved = new Set(current.entries.map(row => row.uid));
      let next = 0;
      const added = entries.map(row => {
        record(row); while (reserved.has(next)) next++;
        const uid = next++; reserved.add(uid); return {...clone(row), uid};
      });
      await write('worldbook.replace', async () => {
        const fresh = await readBook(current.id, {fresh: true});
        invalidateWorldbookCache(`${current.expected.scope}:${current.id}`);
        return {name: fresh.id, entries: [...fresh.entries, ...added], expected: fresh.expected};
      }, value => {
        invalidateWorldbookCache();
        return value;
      });
      const worldbook = await api.getWorldbook(current.id), ids = new Set(added.map(row => row.uid));
      return {worldbook, new_entries: worldbook.filter(row => ids.has(row.uid))};
    },
    async deleteWorldbookEntries(name, predicate, option = {}) {
      options(option); if (typeof predicate !== 'function') fail('invalid');
      const current = await readBook(name), kept = [], removed = [];
      for (const entry of current.entries) {
        const decision = predicate(clone(entry));
        if (typeof decision !== 'boolean') fail('invalid');
        (decision ? removed : kept).push(entry);
      }
      if (removed.length) await write('worldbook.replace', async () => {
        const fresh = await readBook(current.id, {fresh: true});
        invalidateWorldbookCache(`${current.expected.scope}:${current.id}`);
        return {name: fresh.id, entries: kept.map(entry => fresh.entries.find(row => row.uid === entry.uid) ?? entry), expected: fresh.expected};
      }, value => {
        invalidateWorldbookCache();
        return value;
      });
      return {worldbook: await api.getWorldbook(current.id), deleted_entries: removed};
    },
    getCharacterNames: () => resources().characters.map(row => row.name),
    getCharacterIds: () => resources().characters.map(row => row.id),
    getCurrentCharacterName: () => character('current', false)?.name ?? null,
    getCurrentCharacterId: () => character('current', false)?.id ?? null,
    getCharAvatarPath: (name = 'current') => character(name, false)?.avatarPath ?? null,
    getCharacter: async (name = 'current') => clone((await readCharacter(name)).dto),
    createCharacter: (name, dto = {}) => characterWrite('character.create', name, dto),
    createOrReplaceCharacter: (name, dto = {}, option = {}) => characterWrite('character.upsert', name, dto, option),
    replaceCharacter: async (name, dto, option = {}) => { await characterWrite('character.update', name, dto, option); },
    async updateCharacterWith(name, updater, option = {}) {
      options(option); if (typeof updater !== 'function') fail('invalid');
      const current = await readCharacter(name), next = record(await updater(clone(current.dto)));
      await write('character.update', async () => {
        const fresh = await readCharacter(current.id);
        return {name: fresh.id, character: clone(normalizeAvatar(next)), expected: fresh.expected};
      });
      return api.getCharacter(current.id);
    },
    deleteCharacter(name, option = {}) {
      record(option);
      if (Object.keys(option).some(key => key !== 'delete_chats') || option.delete_chats != null && typeof option.delete_chats !== 'boolean') fail('invalid');
      const current = character(name, false);
      return current ? write('character.delete', {name: current.id, deleteChats: option.delete_chats === true}) : Promise.resolve(false);
    },
    getPersonaNames: () => resources().personas.map(row => row.name),
    getPersonaIds: () => resources().personas.map(row => row.avatar_id),
    getCurrentPersonaName: () => resources().persona?.name ?? null,
    getCurrentPersonaId: () => resources().persona?.avatar_id ?? null,
    getPersonaAvatarPath: (name = 'current') => persona(name, false)?.avatar_path ?? null,
    getPersona: (name = 'current') => clone(persona(name)),
    createPersona: (name, dto = {}, option = {}) => personaWrite('persona.create', name, dto, option),
    createOrReplacePersona: (name, dto = {}, option = {}) => personaWrite('persona.upsert', name, dto, option),
    replacePersona: async (name, dto, option = {}) => { await personaWrite('persona.update', name, dto, option); },
    async updatePersonaWith(name, updater, option = {}) {
      options(option); if (typeof updater !== 'function') fail('invalid');
      const current = clone(persona(name)), next = record(await updater(clone(current)));
      await write('persona.update', () => ({name: current.id, persona: clone(normalizeAvatar(next)),
        expectedRevision: resources().personaRevision}));
      return api.getPersona(current.id);
    },
    deletePersona(name) {
      const current = persona(name, false);
      return current ? write('persona.delete', () => ({name: current.id,
        expectedRevision: resources().personaRevision})) : Promise.resolve(false);
    },
    setDefaultPersona(name = null) {
      const current = name == null ? null : persona(name);
      return write('persona.default', () => ({name: current?.id ?? null,
        expectedRevision: resources().personaRevision}), () => undefined);
    },
  };
  const sourceRegex = raw => {
    if (own(raw, 'find_regex')) return clone(raw);
    if (typeof raw.id !== 'string' || !raw.id) fail('invalid_response');
    const codes = {user_input: 1, ai_output: 2, slash_command: 3, world_info: 5, reasoning: 6};
    return {id: raw.id, script_name: raw.scriptName ?? raw.name, enabled: raw.disabled !== true,
      find_regex: raw.findRegex, replace_string: raw.replaceString ?? '', trim_strings: clone(raw.trimStrings ?? []),
      source: Object.fromEntries(Object.entries(codes).map(([key, code]) => [key, (raw.placement ?? []).includes(code)])),
      destination: {display: raw.markdownOnly === true, prompt: raw.promptOnly === true},
      run_on_edit: raw.runOnEdit !== false, min_depth: raw.minDepth ?? null, max_depth: raw.maxDepth ?? null};
  };
  const regexTarget = option => {
    record(option);
    if (Object.keys(option).some(key => !['type', 'name', 'scope', 'enable_state'].includes(key))) fail('invalid');
    const type = option.type ?? option.scope;
    if (!['global', 'character', 'preset'].includes(type)) fail('invalid');
    const legacy = option.scope != null;
    if (type === 'global') return {type, legacy, items: resources().globalRegexes.map(strip),
      expected: {catalogRevision: resources().catalog.global.catalogRevision}, option: {type}};
    if (type === 'character') {
      const current = character(option.name ?? 'current');
      return {type, legacy, items: clone(current.regexes ?? []),
        expected: null, option: {type, name: current.id}};
    }
    const current = preset(option.name ?? 'in_use');
    return {type, legacy, items: clone(current.extensions?.regex_scripts ?? []).map(sourceRegex),
      expected: clone(current.expected), option: {type, name: option.name ?? 'in_use'}};
  };
  api.isCharacterTavernRegexesEnabled = () => {
    localCheck();
    return resources().selection?.characterRegexEnabled === true;
  };
  api.getTavernRegexes = (option = {type: 'global'}) => {
    const target = regexTarget(option);
    let result = clone(target.items);
    if (option.enable_state != null && option.enable_state !== 'all') {
      if (!['enabled', 'disabled'].includes(option.enable_state)) fail('invalid');
      result = result.filter(row => row.enabled === (option.enable_state === 'enabled'));
    }
    if (target.legacy) result = result.map(row => ({...row, scope: target.type === 'character' ? 'character' : 'global'}));
    return result;
  };
  const writableRegexTarget = async option => {
    const target = regexTarget(option);
    if (target.type !== 'character') return target;
    const remote = record(await request('regex.get', {option: target.option}));
    localCheck();
    return {...target, items: clone(array(remote.regexes, 128)), expected: clone(record(remote.expected))};
  };
  api.replaceTavernRegexes = async (regexes, option = {type: 'global'}) => {
    array(regexes, 128); await writableRegexTarget(option);
    await write('regex.replace', async () => {
      const target = await writableRegexTarget(option);
      return {option: target.option, regexes: clone(regexes), expected: target.expected};
    });
  };
  api.updateTavernRegexesWith = async (updater, option = {type: 'global'}) => {
    if (typeof updater !== 'function') fail('invalid');
    const target = await writableRegexTarget(option);
    const next = array(await updater(clone(target.items)), 128);
    await write('regex.replace', async () => {
      const fresh = await writableRegexTarget(option);
      return {option: fresh.option, regexes: clone(next), expected: fresh.expected};
    });
    return api.getTavernRegexes(option);
  };
  const toLore = (entry, index) => ({uid: entry.uid, display_index: index, comment: entry.name, enabled: entry.enabled,
    type: entry.strategy.type, position: entry.position.type === 'at_depth' ? `at_depth_as_${entry.position.role}` : entry.position.type,
    depth: entry.position.type === 'at_depth' ? entry.position.depth : null, order: entry.position.order, probability: entry.probability,
    keys: clone(entry.strategy.keys), logic: entry.strategy.keys_secondary.logic, filters: clone(entry.strategy.keys_secondary.keys),
    scan_depth: entry.strategy.scan_depth, case_sensitive: entry.extra?.caseSensitive ?? 'same_as_global',
    match_whole_words: entry.extra?.matchWholeWords ?? 'same_as_global', use_group_scoring: entry.extra?.useGroupScoring ?? false,
    automation_id: entry.extra?.automationId || null, exclude_recursion: entry.recursion.prevent_incoming,
    prevent_recursion: entry.recursion.prevent_outgoing, delay_until_recursion: entry.recursion.delay_until ?? false,
    content: entry.content, group: entry.extra?.group ?? '', group_prioritized: entry.extra?.groupOverride ?? false,
    group_weight: entry.extra?.groupWeight ?? 100, sticky: entry.effect.sticky, cooldown: entry.effect.cooldown, delay: entry.effect.delay});
  const fromLore = (value, baseline) => {
    record(value);
    const allowed = ['uid', 'display_index', 'comment', 'enabled', 'disable', 'type', 'constant', 'position', 'depth', 'order', 'probability',
      'keys', 'key', 'logic', 'filters', 'keysecondary', 'scan_depth', 'case_sensitive', 'match_whole_words', 'use_group_scoring',
      'automation_id', 'exclude_recursion', 'prevent_recursion', 'delay_until_recursion', 'content', 'group',
      'group_prioritized', 'group_weight', 'sticky', 'cooldown', 'delay'];
    if (Object.keys(value).some(key => !allowed.includes(key))) fail('invalid');
    const next = clone(baseline ?? {});
    for (const [source, target] of Object.entries({uid: 'uid', comment: 'name', content: 'content', enabled: 'enabled', probability: 'probability'})) {
      if (own(value, source)) next[target] = clone(value[source]);
    }
    if (!own(value, 'enabled') && own(value, 'disable')) next.enabled = !value.disable;
    const nested = (parent, field, key, convert = item => item) => {
      if (own(value, key)) { next[parent] ??= {}; next[parent][field] = convert(value[key]); }
    };
    nested('strategy', 'type', 'type');
    if (!own(value, 'type') && own(value, 'constant')) {
      next.strategy ??= {};
      next.strategy.type = value.constant ? 'constant' : 'selective';
    }
    nested('strategy', 'keys', 'keys');
    if (!own(value, 'keys') && own(value, 'key')) {
      next.strategy ??= {};
      next.strategy.keys = clone(value.key);
    }
    nested('strategy', 'scan_depth', 'scan_depth');
    if (own(value, 'logic') || own(value, 'filters') || own(value, 'keysecondary')) {
      next.strategy ??= {}; next.strategy.keys_secondary ??= {};
      if (own(value, 'logic')) next.strategy.keys_secondary.logic = value.logic;
      if (own(value, 'filters')) next.strategy.keys_secondary.keys = clone(value.filters);
      else if (own(value, 'keysecondary')) next.strategy.keys_secondary.keys = clone(value.keysecondary);
    }
    if (own(value, 'position')) {
      next.position ??= {};
      const match = /^at_depth_as_(system|user|assistant)$/.exec(value.position);
      next.position.type = match ? 'at_depth' : value.position;
      if (match) next.position.role = match[1];
    }
    if (value.depth != null) nested('position', 'depth', 'depth');
    nested('position', 'order', 'order');
    nested('recursion', 'prevent_incoming', 'exclude_recursion'); nested('recursion', 'prevent_outgoing', 'prevent_recursion');
    nested('recursion', 'delay_until', 'delay_until_recursion', item => item === false ? null : item === true ? 1 : item);
    for (const field of ['sticky', 'cooldown', 'delay']) nested('effect', field, field);
    for (const [source, target] of Object.entries({case_sensitive: 'caseSensitive', match_whole_words: 'matchWholeWords',
      use_group_scoring: 'useGroupScoring', automation_id: 'automationId', group: 'group', group_prioritized: 'groupOverride', group_weight: 'groupWeight'})) {
      nested('extra', target, source, item => item === 'same_as_global' ? null : item == null && source === 'automation_id' ? '' : item);
    }
    return next;
  };
  const loreEntries = async name => (await api.getWorldbook(name)).map(toLore);
  api.getLorebooks = api.getWorldbookNames;
  api.createLorebook = name => api.createWorldbook(name);
  api.deleteLorebook = api.deleteWorldbook;
  api.getCharLorebooks = (option = {}) => {
    record(option); const result = api.getCharWorldbookNames(option.name ?? 'current');
    if (option.type != null && !['all', 'primary', 'additional'].includes(option.type)) fail('invalid');
    return option.type === 'primary' ? {...result, additional: []} : option.type === 'additional' ? {...result, primary: null} : result;
  };
  api.getCurrentCharPrimaryLorebook = () => api.getCharWorldbookNames('current').primary;
  api.setCurrentCharLorebooks = patch => api.rebindCharWorldbooks('current', {...api.getCharWorldbookNames('current'), ...record(patch)});
  api.getChatLorebook = () => api.getChatWorldbookName('current');
  api.setChatLorebook = name => api.rebindChatWorldbook('current', name);
  api.getOrCreateChatLorebook = name => api.getOrCreateChatWorldbook('current', name);
  api.getLorebookEntries = async (name, option = {}) => {
    record(option); let result = await loreEntries(name);
    if (option.filter != null && option.filter !== 'none') {
      record(option.filter); result = result.filter(row => Object.entries(option.filter).every(([key, value]) => JSON.stringify(row[key]) === JSON.stringify(value)));
    }
    return result;
  };
  api.replaceLorebookEntries = async (name, values) => {
    const current = await readBook(name); array(values);
    const entries = values.map(value => fromLore(value, current.entries.find(row => row.uid === value.uid)));
    await write('worldbook.replace', async () => {
      const fresh = await readBook(current.id);
      return {name: fresh.id, entries, expected: fresh.expected};
    });
  };
  api.updateLorebookEntriesWith = async (name, updater) => {
    if (typeof updater !== 'function') fail('invalid');
    const current = await readBook(name), values = array(await updater(current.entries.map(toLore)));
    await write('worldbook.replace', async () => {
      const fresh = await readBook(current.id);
      return {name: fresh.id, entries: values.map(value => fromLore(value, fresh.entries.find(row => row.uid === value.uid) ?? current.entries.find(row => row.uid === value.uid))), expected: fresh.expected};
    });
    return loreEntries(current.id);
  };
  api.updatelorebookEntriesWith = api.updateLorebookEntriesWith;
  api.setLorebookEntries = async (name, values) => {
    const current = await readBook(name); array(values);
    const patches = new Map(values.map(value => [value.uid, value]));
    if (patches.size !== values.length || values.some(value => !current.entries.some(row => row.uid === value.uid))) fail('not_found');
    await write('worldbook.replace', async () => {
      const fresh = await readBook(current.id);
      return {name: fresh.id, entries: fresh.entries.map(row => patches.has(row.uid) ? fromLore(patches.get(row.uid), row) : row), expected: fresh.expected};
    });
    return loreEntries(current.id);
  };
  api.createLorebookEntries = async (name, values) => {
    const result = await api.createWorldbookEntries(name, array(values).map(value => fromLore(value)));
    return {entries: result.worldbook.map(toLore), new_uids: result.new_entries.map(row => row.uid)};
  };
  api.createLorebookEntry = async (name, value = {}) => (await api.createLorebookEntries(name, [value])).new_uids[0];
  api.deleteLorebookEntries = async (name, uids) => {
    const ids = new Set(array(uids));
    const result = await api.deleteWorldbookEntries(name, row => ids.has(row.uid));
    return {entries: result.worldbook.map(toLore), delete_occurred: result.deleted_entries.length > 0};
  };
  api.deleteLorebookEntry = async (name, uid) => (await api.deleteLorebookEntries(name, [uid])).delete_occurred;
  const toStInsertionStrategy = value => value === 'character_lore_first' ? 'character_first'
    : value === 'global_lore_first' ? 'global_first' : value;
  const fromStInsertionStrategy = value => value === 'character_first' ? 'character_lore_first'
    : value === 'global_first' ? 'global_lore_first' : value;
  const lorebookSettings = () => {
    localCheck();
    const state = readSnapshot(), settings = state.settings?.worldbook ?? state.conversation?.settings?.worldbook;
    if (!settings?.effective) fail('unavailable');
    const effective = record(settings.effective);
    const mapping = {scanDepth: 'scan_depth', includeNames: 'include_names', characterBudget: 'nyx_character_budget',
      minimumActivations: 'min_activations', minimumDepthMax: 'max_depth', recursive: 'recursive',
      caseSensitive: 'case_sensitive', matchWholeWords: 'match_whole_words',
      contextPercentage: 'context_percentage', budgetCap: 'budget_cap', maxRecursionSteps: 'max_recursion_steps',
      insertionStrategy: 'insertion_strategy', useGroupScoring: 'use_group_scoring', overflowAlert: 'overflow_alert'};
    const result = {selected_global_lorebooks: clone(resources().bindings.global)};
    for (const [source, target] of Object.entries(mapping)) {
      if (own(effective, source)) {
        result[target] = target === 'insertion_strategy' ? toStInsertionStrategy(effective[source]) : effective[source];
      }
    }
    return {settings, result};
  };
  api.getLorebookSettings = () => clone(lorebookSettings().result);
  api.setLorebookSettings = patch => {
    record(patch); const {settings, result} = lorebookSettings(), values = {...settings.overrides};
    const mapping = {scan_depth: 'scanDepth', include_names: 'includeNames', nyx_character_budget: 'characterBudget',
      context_percentage: 'contextPercentage', budget_cap: 'budgetCap', max_recursion_steps: 'maxRecursionSteps',
      insertion_strategy: 'insertionStrategy', use_group_scoring: 'useGroupScoring', overflow_alert: 'overflowAlert'};
    const recommendedOnly = {
      min_activations: 'integer', max_depth: 'integer',
      recursive: 'boolean', case_sensitive: 'boolean', match_whole_words: 'boolean',
    };
    const changed = [];
    for (const [key, value] of Object.entries(patch)) {
      if (key === 'selected_global_lorebooks') { array(value, 128).forEach(nameOf); changed.push(key); }
      else if (own(mapping, key)) {
        let normalized = value;
        if (['include_names', 'use_group_scoring', 'overflow_alert'].includes(key)) {
          if (typeof value !== 'boolean') fail('invalid');
        } else if (key === 'insertion_strategy') {
          normalized = fromStInsertionStrategy(value);
          if (!['evenly', 'character_lore_first', 'global_lore_first'].includes(normalized)) fail('invalid');
        } else {
          const max = key === 'scan_depth' ? 1000 : key === 'context_percentage' ? 100 : key === 'max_recursion_steps' ? 100 : 1000000;
          if (!Number.isInteger(value) || value < 0 || value > max) fail('invalid');
        }
        values[mapping[key]] = normalized; changed.push(key);
      } else if (own(recommendedOnly, key)) {
        const expected = recommendedOnly[key];
        if (expected === 'boolean' ? typeof value !== 'boolean' : (!Number.isInteger(value) || value < 0 || value > 1000)) {
          fail('invalid');
        }
      } else if (!own(result, key) || JSON.stringify(result[key]) !== JSON.stringify(value)) fail('unavailable');
    }
    const native = changed.some(key => key !== 'selected_global_lorebooks'), binding = changed.includes('selected_global_lorebooks');
    if (native && binding) fail('unavailable');
    if (native) {
      if (typeof commitSettings !== 'function') fail('unavailable');
      const task = commitSettings(clone(values));
      if (task && typeof task.then === 'function') enqueue(async () => { await task; }, clone(resources())).catch(() => {});
    } else if (binding) {
      const previous = clone(resources()), next = clone(previous);
      next.bindings.global = clone(patch.selected_global_lorebooks); put(next);
      enqueue(async () => {
        await request('worldbook.bindGlobal', {names: patch.selected_global_lorebooks,
          expectedCatalogRevision: previous.catalog.global.catalogRevision});
        await refresh();
      }, previous).catch(() => {});
    }
  };
  const missingContracts = Object.freeze({
    'character.worldbook': {reason: 'requires_cross_owner_atomic_commit', use: 'rebindCharWorldbooks'},
  });
  return {api, missingContracts,
    // 写入失败由调用方的 Promise 承担；flush 只把故障交给最近一次生成前的刷新，
    // 交付一次后清除，避免单次失败永久阻断后续生成。
    async flush() { await tail; const error = fault; fault = null; localCheck(); if (error) throw error; },
    dispose() { closed = true; },
  };
}
