// 以真实预载会话建立同步消息变量镜像，串行写穿公开原子事务并在失败时回滚。
export function createStateApi({seed, request, check, fail, clone, publish, refreshFrames}) {
  const own = (value, key) => Object.prototype.hasOwnProperty.call(value, key);
  const record = value => {
    if (!value || typeof value !== 'object' || Array.isArray(value)) fail('invalid');
    return value;
  };
  const validate = value => {
    record(value);
    if (!Number.isSafeInteger(value.revision) || value.revision < 0 || !Array.isArray(value.messages)) fail('invalid_response');
    record(value.variables); record(value.context);
    if (!Number.isSafeInteger(value.presetCatalogRevision) || value.presetCatalogRevision < 0) fail('invalid_response');
    if (value.scopeRevisions != null) {
      record(value.scopeRevisions);
      if (Object.values(value.scopeRevisions).some(revision => !Number.isSafeInteger(revision) || revision < 0)) fail('invalid_response');
    }
    if (value.scopeOwners != null) record(value.scopeOwners);
    const scopedKeys = new Set([...Object.keys(value.variables), ...Object.keys(value.scopeRevisions ?? {}),
      ...Object.keys(value.scopeOwners ?? {})].filter(key => key === 'preset' || key.startsWith('script:') || key.startsWith('extension:')));
    for (const key of scopedKeys) {
      const exists = own(value.variables, key), owner = value.scopeOwners?.[key];
      if (exists !== own(value.scopeRevisions ?? {}, key) || exists !== own(value.scopeOwners ?? {}, key) ||
          exists && (typeof owner !== 'string' || !owner || owner.length > 1024)) fail('invalid_response');
      if (exists) record(value.variables[key]);
      if (key.startsWith('extension:') && owner !== key) fail('invalid_response');
    }
    for (const message of value.messages) {
      record(message);
      if (typeof message.id !== 'string' || !message.id || !['user', 'assistant', 'system'].includes(message.role) ||
          !Array.isArray(message.swipes) || !message.swipes.length || message.swipes.some(item => typeof item !== 'string') ||
          !Number.isSafeInteger(message.swipeIndex) || message.swipeIndex < 0 || message.swipeIndex >= message.swipes.length ||
          !Array.isArray(message.variables) || message.variables.length !== message.swipes.length ||
          !Array.isArray(message.swipeInfo) || message.swipeInfo.length !== message.swipes.length) fail('invalid_response');
    }
    return clone(value);
  };
  const operationPrefix = Array.from(crypto.getRandomValues(new Uint8Array(16)), byte => byte.toString(16).padStart(2, '0')).join('');
  let committed = validate(seed), state = clone(committed), sequence = 0, fault, externalEpoch = 0, presetEpoch = 0, characterEpoch = 0;
  let tail = Promise.resolve(), closed = false, schemaConsumer;
  const writes = [], scopeEpochs = new Map(), extensionBaselines = new Set();
  const live = () => { check(); if (closed) fail('stale_context'); };
  const current = () => { live(); if (fault) throw fault; return state; };
  const emit = (previous, next) => {
    try { publish?.(previous, next); } catch (error) { console.error('[TavernHelper snapshot]', error); }
  };
  const characterOwner = snapshot => snapshot.context.characterId ?? snapshot.context.characterAvatar ?? null;
  const scopeChanged = (previous, next, key) => previous.scopeOwners?.[key] !== next.scopeOwners?.[key];
  const presetChanged = (previous, next) => scopeChanged(previous, next, 'preset');
  const selectionChanged = (previous, next) => presetChanged(previous, next) || previous.presetCatalogRevision !== next.presetCatalogRevision;
  const regresses = (previous, next) => next.revision < previous.revision || next.presetCatalogRevision < previous.presetCatalogRevision ||
    presetChanged(previous, next) && next.revision === previous.revision && next.presetCatalogRevision === previous.presetCatalogRevision ||
    Object.entries(previous.scopeRevisions ?? {}).some(([key, revision]) =>
      !scopeChanged(previous, next, key) && next.scopeRevisions?.[key] !== undefined && next.scopeRevisions[key] < revision);
  const advanced = (previous, next) => next.revision > previous.revision || selectionChanged(previous, next) ||
    characterOwner(previous) !== characterOwner(next) ||
    Number(next.buttonEventSerial ?? 0) > Number(previous.buttonEventSerial ?? 0) ||
    Object.entries(next.scopeRevisions ?? {}).some(([key, revision]) => scopeChanged(previous, next, key) || revision > (previous.scopeRevisions?.[key] ?? -1)) ||
    Object.keys(previous.scopeRevisions ?? {}).some(key => !own(next.scopeRevisions ?? {}, key));
  const snapshotFrom = value => {
    const next = validate({...committed, ...value});
    for (const [key, revision] of Object.entries(committed.scopeRevisions ?? {})) {
      // 独立 owner 的旧回执只能保留该表，不能回退同时刷新的其他作用域。
      if ((!scopeChanged(committed, next, key) && next.scopeRevisions?.[key] < revision) ||
          extensionBaselines.has(key) && !own(next.variables, key)) {
        next.variables[key] = clone(committed.variables[key]);
        next.scopeRevisions = {...next.scopeRevisions, [key]: revision};
        next.scopeOwners = {...next.scopeOwners, [key]: committed.scopeOwners?.[key]};
      }
    }
    return next;
  };
  const pinScope = (selected, snapshot = current()) => {
    const key = scopeKey(selected);
    return {key, owner: snapshot.scopeOwners?.[key], epoch: scopeEpochs.get(key) ?? 0,
      ...(['character', 'chat', 'message', 'script'].includes(selected.scope) ? {characterEpoch} : {}),
      ...(selected.scope === 'preset' ? {presetEpoch} : {})};
  };
  const matchesScope = (pin, snapshot) => !pin || pin.owner === snapshot.scopeOwners?.[pin.key] &&
    pin.epoch === (scopeEpochs.get(pin.key) ?? 0) &&
    (pin.characterEpoch === undefined || pin.characterEpoch === characterEpoch) &&
    (pin.presetEpoch === undefined || pin.presetEpoch === presetEpoch);
  const accept = (next, ownPresetWrite = false) => {
    if (presetChanged(committed, next) || selectionChanged(committed, next) && !ownPresetWrite) presetEpoch++;
    if (characterOwner(committed) !== characterOwner(next)) characterEpoch++;
    for (const key of new Set([...Object.keys(committed.scopeOwners ?? {}), ...Object.keys(next.scopeOwners ?? {})])) {
      if (scopeChanged(committed, next, key)) scopeEpochs.set(key, (scopeEpochs.get(key) ?? 0) + 1);
    }
    committed = next;
    for (const key of extensionBaselines) if (committed.scopeRevisions?.[key] > 0) extensionBaselines.delete(key);
    schemaConsumer?.sync(committed);
  };
  const rebuild = () => {
    state = clone(committed);
    for (const item of writes) if (matchesScope(item.pin, committed)) item.apply?.(state);
  };
  function updateSnapshot(value) {
    live();
    const next = snapshotFrom(value), previous = state;
    if (regresses(committed, next)) return false;
    const progressed = advanced(committed, next);
    const contentChanged = progressed && (
      selectionChanged(committed, next) ||
      characterOwner(committed) !== characterOwner(next) ||
      JSON.stringify(committed.messages) !== JSON.stringify(next.messages) ||
      JSON.stringify(committed.variables) !== JSON.stringify(next.variables)
    );
    if (contentChanged) externalEpoch++;
    accept(next);
    if (fault && !writes.length && progressed) fault = undefined;
    rebuild(); emit(previous, state); return true;
  }
  function mergeSnapshot(value) {
    live();
    // 资源和脚本目录有自己的 owner 修订；不把其刷新伪装成会话变更。
    const previous = state;
    committed = {...committed, ...value, revision: committed.revision, messages: committed.messages, variables: committed.variables,
      scopeRevisions: committed.scopeRevisions, scopeOwners: committed.scopeOwners, presetCatalogRevision: committed.presetCatalogRevision};
    schemaConsumer?.sync(committed);
    rebuild(); emit(previous, state);
  }
  function enqueue(change, apply, guard, pin) {
    const initial = current();
    const expectedRevision = committed.revision, epoch = externalEpoch;
    const operationId = `helper-${operationPrefix}-${++sequence}`;
    const item = {change: clone(change), apply, pin};
    if (apply) { apply(initial); writes.push(item); }
    const result = tail.then(async () => {
      live(); if (fault) throw fault;
      const before = clone(committed);
      if (!matchesScope(pin, before) || (guard ? !guard(before) : epoch !== externalEpoch || before.revision < expectedRevision)) fail('conflict');
      const payload = typeof change === 'function' ? change(before) : clone(item.change);
      if (payload.type === 'variables.replace') {
        const key = scopeKey(payload), revision = before.scopeRevisions?.[key];
        if (revision !== undefined) payload.expectedScopeRevision = revision;
        if (payload.scope === 'preset') payload.expectedPresetCatalogRevision = before.presetCatalogRevision;
      }
      const receipt = await request('state.commit', {expectedRevision: before.revision, operationId, change: payload});
      live();
      if (!matchesScope(pin, committed)) fail('conflict');
      if (!receipt || !Number.isSafeInteger(receipt.revision) || !receipt.snapshot || receipt.snapshot.revision !== receipt.revision) fail('invalid_response');
      const next = snapshotFrom(receipt.snapshot);
      if (!matchesScope(pin, next)) fail('conflict');
      const index = writes.indexOf(item); if (index >= 0) writes.splice(index, 1);
      const previous = state;
      const ownPresetWrite = payload.type === 'variables.replace' && payload.scope === 'preset';
      if (!regresses(committed, next)) {
        if (selectionChanged(committed, next) && !ownPresetWrite) externalEpoch++;
        accept(next, ownPresetWrite);
      }
      rebuild(); emit(previous, state);
      return receipt;
    });
    tail = result.catch(error => {
      const previous = state;
      const transient = error?.code === 'conflict' || error?.code === 'invalid_state' || error?.code === 'stale';
      if (transient || !matchesScope(pin, committed)) {
        const index = writes.indexOf(item); if (index >= 0) writes.splice(index, 1);
      } else { fault = error; writes.length = 0; }
      rebuild(); emit(previous, state);
    });
    // 同步 setter 仍返回 void；错误由后续调用及 flush 屏障可靠传播。
    result.catch(() => {});
    return result;
  }
  const flush = async () => { live(); await tail; live(); if (fault) throw fault; };
  const indexOf = (value, values = current().messages, boundary = false) => {
    if (!Number.isSafeInteger(value)) fail('invalid');
    let index = value; if (index < 0) index += values.length;
    if (index < 0 || index >= values.length + (boundary ? 1 : 0)) fail('invalid');
    return index;
  };
  const range = value => {
    const messages = current().messages;
    if (!messages.length) return null;
    if (typeof value === 'string') value = value.replace(/\{\{lastMessageId\}\}/gi, String(messages.length - 1));
    const match = /^(-?\d+)(?:\s*-\s*(-?\d+))?$/.exec(String(value).trim());
    if (!match) return null;
    const indices = [Number(match[1]), Number(match[2] ?? match[1])];
    if (indices.some(item => !Number.isSafeInteger(item))) fail('invalid');
    const bounds = indices.map(item => item < 0 ? messages.length + item : item).sort((a, b) => a - b);
    if (bounds[1] < 0 || bounds[0] >= messages.length) return null;
    return [Math.max(0, bounds[0]), Math.min(messages.length - 1, bounds[1])];
  };
  // 只读视图按两端候选校验。写入和冲突比较仍使用持久化变量。
  const visibleVariables = (message, swipe) => {
    const values = message.variables[swipe], snapshot = current(), view = snapshot.messageProjection;
    if (!view || view.messageId !== message.id || swipe !== message.swipeIndex ||
        view.candidateId !== message.candidateIds?.[swipe] || own(values, view.key)) return values;
    const source = snapshot.messages[view.sourceIndex];
    if (!source || source.id !== view.sourceId || source.candidateIds?.[source.swipeIndex] !== view.sourceCandidateId) return values;
    const value = view.value ?? source.variables[source.swipeIndex][view.key];
    return value == null ? values : {...values, [view.key]: value};
  };
  function getChatMessages(value, options = {}) {
    record(options);
    if (!['all', 'system', 'assistant', 'user'].includes(options.role ?? 'all') ||
        !['all', 'hidden', 'unhidden'].includes(options.hide_state ?? 'all') ||
        options.include_swipes != null && typeof options.include_swipes !== 'boolean') fail('invalid');
    const bounds = range(value); if (!bounds) return [];
    return current().messages.flatMap((message, index) => {
      if (index < bounds[0] || index > bounds[1] || options.role && options.role !== 'all' && message.role !== options.role ||
          options.hide_state === 'hidden' && !message.hidden || options.hide_state === 'unhidden' && message.hidden) return [];
      const common = {message_id: index, name: message.name, role: message.role, is_hidden: message.hidden};
      return [clone(options.include_swipes ? {...common, swipe_id: message.swipeIndex, swipes: message.swipes,
        swipes_data: message.variables.map((_, i) => visibleVariables(message, i)), swipes_info: message.swipeInfo} : {...common, message: message.swipes[message.swipeIndex],
        data: visibleVariables(message, message.swipeIndex), extra: message.swipeInfo[message.swipeIndex]})];
    });
  }
  const refreshOption = options => {
    record(options);
    if (!['none', 'affected', 'all'].includes(options.refresh ?? 'affected')) fail('invalid');
  };
  const messagePatch = (patch, before) => {
    record(patch);
    const allowed = ['message_id', 'name', 'role', 'is_hidden', 'message', 'data', 'extra', 'swipe_id', 'swipes', 'swipes_data', 'swipes_info'];
    if (Object.keys(patch).some(key => !allowed.includes(key))) fail('invalid');
    const next = {id: before.id};
    for (const [source, target] of Object.entries({name: 'name', role: 'role', is_hidden: 'hidden',
      message: 'text', data: 'data', extra: 'info', swipe_id: 'swipeIndex', swipes: 'swipes', swipes_data: 'variables', swipes_info: 'swipeInfo'})) {
      if (own(patch, source)) {
        const value = patch[source];
        if (source === 'data') next[target] = parseVariables('message', value);
        else if (source === 'swipes_data') {
          if (!Array.isArray(value) || value.length > 4096) fail('invalid');
          next[target] = value.map(item => parseVariables('message', item));
        } else next[target] = clone(value);
      }
    }
    return next;
  };
  async function setChatMessages(changes, options = {}) {
    refreshOption(options);
    if (!Array.isArray(changes) || changes.length > 4096) fail('invalid');
    await flush();
    const messages = current().messages;
    const ids = new Set();
    const affectedIndices = [];
    const patches = changes.map(patch => {
      record(patch); const index = indexOf(patch.message_id, messages), message = messages[index];
      if (ids.has(message.id)) fail('invalid'); ids.add(message.id);
      affectedIndices.push(index);
      return messagePatch(patch, message);
    });
    const refresh = options.refresh ?? 'affected';
    await enqueue({type: 'messages.patch', patches, refresh});
    if (refresh === 'all') refreshFrames?.('all');
    else if (refresh === 'affected' && affectedIndices.length) refreshFrames?.('affected', affectedIndices);
  }
  async function createChatMessages(values, options = {}) {
    refreshOption(options);
    if (!Array.isArray(values) || values.length > 4096) fail('invalid');
    await flush();
    const messages = current().messages, at = options.insert_before ?? options.insert_at ?? 'end';
    const beforeId = at === 'end' ? null : messages[indexOf(at, messages, true)]?.id ?? null;
    const drafts = values.map(value => {
      record(value);
      if (!['system', 'assistant', 'user'].includes(value.role) || typeof value.message !== 'string') fail('invalid');
      if (Object.keys(value).some(key => !['name', 'role', 'is_hidden', 'message', 'data', 'extra'].includes(key))) fail('invalid');
      return {role: value.role, text: value.message, name: value.name ??
        (value.role === 'user' ? current().context.userName : current().context.characterName) ?? '',
      hidden: value.is_hidden ?? false, variables: [parseVariables('message', value.data ?? {})], swipeInfo: [clone(record(value.extra ?? {}))]};
    });
    await enqueue({type: 'messages.create', messages: drafts, beforeId, refresh: options.refresh ?? 'affected'});
  }
  async function deleteChatMessages(values, options = {}) {
    refreshOption(options); if (!Array.isArray(values)) fail('invalid');
    await flush();
    const messages = current().messages, ids = values.map(value => messages[indexOf(value, messages)].id);
    if (new Set(ids).size !== ids.length) fail('invalid');
    await enqueue({type: 'messages.delete', ids, refresh: options.refresh ?? 'affected'});
  }
  async function rotateChatMessages(begin, middle, end, options = {}) {
    refreshOption(options); await flush();
    const messages = current().messages;
    const indices = [begin, middle, end].map(value => indexOf(value, messages, true));
    if (indices[0] > indices[1] || indices[1] > indices[2]) fail('invalid');
    await enqueue({type: 'messages.rotate', beginId: messages[indices[0]]?.id ?? null,
      middleId: messages[indices[1]]?.id ?? null, endId: messages[indices[2]]?.id ?? null, refresh: options.refresh ?? 'affected'});
  }
  const scopeKey = selected => selected.scope === 'script' || selected.scope === 'extension'
    ? `${selected.scope}:${selected.scopeId}` : selected.scope;
  const initialCharacter = characterOwner(committed);
  const checkScript = (selected, snapshot) => {
    if (selected.scope !== 'script') return;
    if (!initialCharacter || characterOwner(snapshot) !== initialCharacter) fail('stale_context');
    const key = scopeKey(selected);
    if (!own(snapshot.variables, key)) fail('not_found');
    if (snapshot.scopeOwners?.[key] !== `script:${initialCharacter}:${selected.scopeId}`) fail('stale_context');
  };
  const provisionExtension = selected => {
    const key = scopeKey(selected), snapshot = current();
    if (own(snapshot.variables, key)) return;
    committed = {...committed, variables: {...committed.variables, [key]: {}},
      scopeRevisions: {...committed.scopeRevisions, [key]: 0}, scopeOwners: {...committed.scopeOwners, [key]: key}};
    state = {...state, variables: {...state.variables, [key]: {}},
      scopeRevisions: {...state.scopeRevisions, [key]: 0}, scopeOwners: {...state.scopeOwners, [key]: key}};
    extensionBaselines.add(key);
  };
  const target = (option = {type: 'chat'}) => {
    record(option); const snapshot = current(), scope = option.type;
    const allowed = {chat: ['type'], character: ['type'], preset: ['type'], global: ['type'],
      message: ['type', 'message_id', 'swipe_id'], script: ['type', 'script_id'], extension: ['type', 'extension_id']}[scope];
    if (!allowed || Object.keys(option).some(key => !allowed.includes(key))) fail('invalid');
    if (scope === 'message') {
      let value = option.message_id ?? 'latest';
      if (value === 'latest') {
        value = snapshot.messages.findLastIndex(message => !message.hidden && message.role !== 'system');
        if (value < 0) fail('not_found');
      }
      const index = indexOf(value, snapshot.messages), message = snapshot.messages[index];
      const swipeIndex = option.swipe_id ?? message.swipeIndex;
      if (!Number.isSafeInteger(swipeIndex) || swipeIndex < 0 || swipeIndex >= message.swipes.length) fail('invalid');
      return {scope, messageId: message.id, swipeIndex};
    }
    const scopeId = scope === 'script' ? option.script_id ?? window.__nyxBackgroundScriptId
      : scope === 'extension' ? option.extension_id : undefined;
    if (['script', 'extension'].includes(scope) && (typeof scopeId !== 'string' || !scopeId.trim() ||
        scopeId.length > 128 || /[\x00-\x1f\x7f]/.test(scopeId))) fail('invalid');
    const selected = {scope, ...(scopeId ? {scopeId} : {})};
    checkScript(selected, snapshot);
    if (scope === 'extension') provisionExtension(selected);
    return selected;
  };
  const readVariables = (selected, visible = false) => {
    const snapshot = current();
    checkScript(selected, snapshot);
    if (selected.scope === 'message') {
      const message = snapshot.messages.find(item => item.id === selected.messageId);
      if (!message || !message.variables[selected.swipeIndex]) fail('stale_context');
      return record(visible ? visibleVariables(message, selected.swipeIndex) : message.variables[selected.swipeIndex]);
    }
    const key = scopeKey(selected);
    if (!own(snapshot.variables, key)) fail('not_found');
    return record(snapshot.variables[key]);
  };
  const parseVariables = (scope, values, snapshot = current()) => clone(record(schemaConsumer
    ? schemaConsumer.parse(scope, clone(record(values)), snapshot) : values));
  function replaceAt(values, selected) {
    const before = clone(readVariables(selected)), snapshot = current(), pin = pinScope(selected, snapshot);
    const safe = parseVariables(selected.scope, record(values), snapshot), key = scopeKey(selected);
    if (!matchesScope(pin, current()) || JSON.stringify(readVariables(selected)) !== JSON.stringify(before)) fail('conflict');
    if (JSON.stringify(before) === JSON.stringify(safe) && (!extensionBaselines.has(key) || writes.some(item => item.pin?.key === key))) return clone(safe);
    const revision = snapshot.scopeRevisions?.[key];
    const owned = ['preset', 'script', 'extension'].includes(selected.scope) ||
      (selected.scope === 'character' && pin.owner != null);
    enqueue({type: 'variables.replace', ...selected, values: safe,
      ...(revision === undefined ? {} : {expectedScopeRevision: revision}),
      ...(owned ? {expectedScopeOwner: pin.owner} : {}),
      ...(selected.scope === 'preset' ? {expectedPresetCatalogRevision: snapshot.presetCatalogRevision} : {})}, snapshot => {
      if (selected.scope === 'message') {
        const message = snapshot.messages.find(item => item.id === selected.messageId);
        if (!message || !message.variables[selected.swipeIndex]) fail('stale_context');
        message.variables[selected.swipeIndex] = clone(safe);
      } else snapshot.variables[key] = clone(safe);
    }, snapshot => {
      const value = selected.scope === 'message'
        ? snapshot.messages.find(item => item.id === selected.messageId)?.variables?.[selected.swipeIndex]
        : snapshot.variables[key];
      return JSON.stringify(value) === JSON.stringify(before);
    }, pin);
    return clone(safe);
  }
  function updateVariablesWith(updater, option) {
    if (typeof updater !== 'function') fail('invalid');
    const selected = target(option), before = clone(readVariables(selected)), pin = pinScope(selected);
    const result = updater(clone(before));
    const commit = value => {
      live();
      if (!matchesScope(pin, current()) || JSON.stringify(readVariables(selected)) !== JSON.stringify(before)) fail('conflict');
      return replaceAt(record(value), selected);
    };
    return result && typeof result.then === 'function' ? result.then(commit) : commit(result);
  }
  function merge(left, right, defaults = false) {
    for (const [key, value] of Object.entries(record(right))) {
      if (['__proto__', 'prototype', 'constructor'].includes(key)) fail('invalid');
      if (value && typeof value === 'object' && !Array.isArray(value)) {
        const base = left[key] && typeof left[key] === 'object' && !Array.isArray(left[key]) ? left[key] : {};
        if (!defaults || left[key] === undefined || typeof left[key] === 'object') left[key] = merge(base, value, defaults);
      } else if (!defaults || left[key] === undefined) left[key] = clone(value);
    }
    return left;
  }
  function deleteVariable(path, option) {
    if (typeof path !== 'string' || !path) fail('invalid');
    const selected = target(option), values = clone(readVariables(selected));
    const parts = path.replace(/\[(?:"([^"\\]*)"|'([^'\\]*)'|(\d+))\]/g, (_, a, b, c) => `.${a ?? b ?? c}`).split('.').filter(Boolean);
    if (parts.some(key => ['__proto__', 'prototype', 'constructor'].includes(key))) fail('invalid');
    let parent = values;
    for (const part of parts.slice(0, -1)) { parent = parent?.[part]; if (!parent || typeof parent !== 'object') break; }
    const occurred = !!parent && typeof parent === 'object' && own(parent, parts.at(-1));
    let result = values;
    if (occurred) { delete parent[parts.at(-1)]; result = replaceAt(values, selected); }
    return {variables: clone(result), delete_occurred: occurred};
  }
  const api = {
    getChatMessages, setChatMessages, createChatMessages, deleteChatMessages, rotateChatMessages,
    setChatMessage(fields, messageId, options = {}) {
      return setChatMessages([{...(typeof fields === 'string' ? {message: fields} : record(fields)), message_id: messageId}], options);
    },
    getLastMessageId() { return current().messages.length - 1; },
    getVariables(option) { return clone(readVariables(target(option), true)); },
    getAllVariables() {
      const snapshot = current(), values = {};
      const assign = table => {
        for (const [key, value] of Object.entries(record(table))) {
          if (['__proto__', 'prototype', 'constructor'].includes(key)) fail('invalid');
          values[key] = clone(value);
        }
      };
      for (const scope of ['global', 'character']) if (own(snapshot.variables, scope)) assign(snapshot.variables[scope]);
      const scriptId = window.__nyxBackgroundScriptId;
      if (typeof scriptId === 'string' && scriptId && own(snapshot.variables, `script:${scriptId}`)) {
        assign(readVariables(target({type: 'script'})));
      }
      if (own(snapshot.variables, 'chat')) assign(snapshot.variables.chat);
      if (!(typeof scriptId === 'string' && scriptId) && window.__nyxCardMessageIndex != null) {
        const last = indexOf(window.__nyxCardMessageIndex, snapshot.messages);
        for (const message of snapshot.messages.slice(0, last + 1)) assign(visibleVariables(message, message.swipeIndex));
      }
      return values;
    },
    replaceVariables(values, option) { replaceAt(values, target(option)); },
    updateVariablesWith,
    insertOrAssignVariables(values, option) { return updateVariablesWith(before => merge(before, values), option); },
    insertVariables(values, option) { return updateVariablesWith(before => merge(before, values, true), option); },
    deleteVariable,
    getCurrentCharacterName() { return current().context.characterName ?? fail('not_found'); },
    getCurrentCharacterId() { return current().context.characterId ?? fail('not_found'); },
    getCurrentPersonaName() { return current().context.personaName ?? null; },
    getCurrentPersonaId() { return current().context.personaId ?? null; },
    getCharAvatarPath() { return current().context.characterAvatar ?? fail('not_found'); },
    getPersonaAvatarPath() { return current().context.personaAvatar ?? null; },
    getCharData() { return clone(current().context.characterData ?? fail('not_found')); },
    getChatHistoryBrief() { return clone(current().context.chatHistory ?? fail('not_found')); },
    getChatHistoryDetail(id) { return request('history.read', {id}); },
  };
  return {api, readSnapshot: current, updateSnapshot, mergeSnapshot, flush,
    attachSchemaConsumer(consumer) {
      live();
      if (!consumer || typeof consumer.parse !== 'function' || typeof consumer.sync !== 'function') fail('invalid');
      consumer.sync(committed); schemaConsumer = consumer;
    },
    commitSettings(values) {
      const next = clone(record(values));
      enqueue({type: 'settings.worldbook', values: next}, snapshot => {
        snapshot.settings = {...snapshot.settings, worldbook: {...snapshot.settings?.worldbook,
          overrides: {...snapshot.settings?.worldbook?.overrides, ...next},
          effective: {...snapshot.settings?.worldbook?.effective, ...next}}};
      });
    },
    get fault() { return fault; }, dispose() { closed = true; writes.length = 0; }};
}
