// 在公开会话沙箱内发布酒馆助手兼容入口，消息读写映射到宿主 SDK，调用保持逐请求租约。
import {installAuthorScope} from './author-scope.js';

function installHelper(installScope) {
  const fail = code => { throw Object.assign(new Error(code), {code}); };
  const transport = window.NyxSandbox;
  if (!transport || typeof transport.request !== 'function') fail('unsupported');
  const chatSdk = window.Nyx?.chat;
  const variablesSdk = window.Nyx?.variables;
  const regexSdk = window.Nyx?.regex;
  const presetSdk = window.Nyx?.preset;
  const resourcesSdk = window.Nyx?.resources;
  const audioStorage = window.Nyx?.storage;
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
  let temporaryMessageSequence = 0;
  const variableSchemas = new Map();
  const buttonListeners = new Set();
  let lastButtonEvent = null;
  const hasOwn = (value, key) => Object.prototype.hasOwnProperty.call(value, key);
  const exactOptions = (options, allowed) => {
    record(options);
    const prototype = Object.getPrototypeOf(options);
    if (prototype !== null && prototype !== Object.prototype ||
        Reflect.ownKeys(options).some(key => !allowed.includes(key))) fail('invalid');
    return options;
  };
  const textValue = (value, maximum, allowEmpty = false) => {
    if (typeof value !== 'string' || !allowEmpty && !value || value.length > maximum || value.includes('\0')) fail('invalid');
    return value;
  };
  const resourceName = value => {
    textValue(value, 256);
    if (!value.trim() || /[\x00-\x1f\x7f]/.test(value)) fail('invalid');
    return value;
  };
  const importRaw = async (kind, args) => {
    check();
    if (args.length !== 2) fail('invalid');
    const [fileName, content] = args;
    textValue(fileName, 512);
    if (!fileName.trim() || /[\x00-\x1f\x7f]/.test(fileName)) fail('invalid');
    const maximum = 16 * 1024 * 1024;
    if (typeof content !== 'string' && !(content instanceof Uint8Array) || !content.length || content.length > maximum) fail('invalid');
    if (typeof window.Nyx?.resources?.importRaw !== 'function' ||
        typeof content === 'string' && typeof TextEncoder !== 'function') fail('unsupported');
    const bytes = typeof content === 'string' ? new TextEncoder().encode(content) : new Uint8Array(content);
    if (bytes.length > maximum) fail('invalid');
    const receipt = await window.Nyx.resources.importRaw(kind, fileName, bytes);
    check();
    return record(receipt);
  };
  const substituteMacros = async (...args) => {
    check();
    if (args.length !== 1) fail('invalid');
    const text = textValue(args[0], 65536, true);
    const result = await request('macro.expand', {text});
    if (typeof result !== 'string') fail('invalid');
    return result;
  };
  const requirePresetSdk = (...methods) => {
    check();
    if (!presetSdk || methods.some(method => typeof presetSdk[method] !== 'function')) fail('unsupported');
  };
  const jsonRecord = value => {
    record(value);
    const active = new Set();
    let nodes = 0;
    const validate = (item, depth) => {
      if (++nodes > 8000 || depth > 24) fail('invalid');
      if (item === null || typeof item === 'string' || typeof item === 'boolean') return;
      if (typeof item === 'number') {
        if (!Number.isFinite(item) || Number.isInteger(item) && !Number.isSafeInteger(item)) fail('invalid');
        return;
      }
      if (!item || typeof item !== 'object' || active.has(item)) fail('invalid');
      const array = Array.isArray(item), keys = Reflect.ownKeys(item);
      if (array) {
        if (keys.length !== item.length + 1 || keys.some(key => typeof key !== 'string' ||
            key !== 'length' && (!/^(0|[1-9]\d*)$/.test(key) || Number(key) >= item.length))) fail('invalid');
      } else exactOptions(item, Object.keys(item));
      active.add(item);
      for (const key of keys) {
        if (array && key === 'length') continue;
        const descriptor = Object.getOwnPropertyDescriptor(item, key);
        if (!descriptor.enumerable || !hasOwn(descriptor, 'value') ||
            ['__proto__', 'prototype', 'constructor'].includes(key)) fail('invalid');
        validate(descriptor.value, depth + 1);
      }
      active.delete(item);
    };
    validate(value, 0);
    return clone(value);
  };
  const presetContent = (value, name) => {
    value = jsonRecord(value);
    if (hasOwn(value, 'name')) {
      resourceName(value.name);
      if (name !== undefined && name !== 'in_use' && value.name !== name) fail('invalid');
    }
    if (hasOwn(value, 'revision') && (!Number.isSafeInteger(value.revision) || value.revision < 0)) fail('invalid');
    return value;
  };
  const presetCatalog = async (...methods) => {
    requirePresetSdk('catalog', ...methods);
    const catalog = await presetSdk.catalog();
    check();
    if (catalog == null) return null;
    record(catalog);
    if (catalog.revision == null || catalog.items == null) return null;
    if (!Number.isSafeInteger(catalog.revision) || catalog.revision < 0 || !Array.isArray(catalog.items)) fail('invalid');
    const snapshot = presetContent(catalog);
    for (const item of snapshot.items) {
      record(item);
      if (item.name == null || item.id == null || item.revision == null) return null;
      resourceName(item.name);
      textValue(item.id, 256);
      if (!Number.isSafeInteger(item.revision) || item.revision < 0) fail('invalid');
    }
    return snapshot;
  };
  const presetRequest = async (method, name) => {
    try { return (await request(method, {name: resourceName(name)})) ?? null; }
    catch (error) {
      if (error?.code === 'not_found' || error?.code === 'resource_not_found') return null;
      throw error;
    }
  };
  const readPreset = async (name = 'in_use') => {
    const value = await presetRequest('preset.get', name);
    return value == null ? null : presetContent(value);
  };
  const presetPromptKind = async args => {
    check();
    let name = 'in_use', id;
    if (args.length === 1) {
      const prompt = jsonRecord(args[0]);
      if (!hasOwn(prompt, 'id')) fail('invalid');
      id = textValue(prompt.id, 65536);
    } else if (args.length === 2) {
      name = resourceName(args[0]);
      id = textValue(args[1], 65536);
    } else fail('invalid');
    let preset;
    try { preset = await readPreset(name); }
    catch (error) {
      if (error?.code === 'unavailable') return null;
      throw error;
    }
    if (preset == null) return null;
    let field = null;
    for (const key of ['prompts', 'fields']) {
      if (!hasOwn(preset, key)) continue;
      const fields = preset[key];
      const matches = Array.isArray(fields)
        ? fields.map(record).filter(prompt => prompt.id === id || prompt.identifier === id)
        : hasOwn(record(fields), id) ? [record(fields[id])] : [];
      if (matches.length > 1 || field !== null && matches.length) fail('conflict');
      if (matches.length) field = matches[0];
    }
    if (field == null) return null;
    const extra = hasOwn(field, 'extra') ? record(field.extra) : {};
    for (const source of [field, extra]) {
      if (hasOwn(source, 'marker') && typeof source.marker !== 'boolean') fail('invalid');
    }
    if (hasOwn(field, 'role') && !['system', 'user', 'assistant'].includes(field.role)) fail('invalid');
    const marker = hasOwn(field, 'marker') ? field.marker : extra.marker;
    return marker === true ? 'placeholder' : field.role === 'system' ? 'system' : 'normal';
  };
  const presetTarget = async (catalog, name) => {
    if (!catalog) return null;
    if (name === 'in_use') {
      const current = await readPreset(name);
      if (current?.name == null) return null;
      name = resourceName(current.name);
    }
    const matches = catalog.items.filter(item => item.name === name);
    if (matches.length > 1) fail('conflict');
    return matches[0] ?? null;
  };
  const writePreset = async (method, name, preset, revision) => {
    requirePresetSdk(method);
    if (hasOwn(preset, 'name') && preset.name !== name) fail('invalid');
    const result = method === 'update' ? await presetSdk.update(name, preset, revision) : await presetSdk.create(name, preset);
    check();
    return result == null ? null : record(result);
  };
  const selectPreset = async args => {
    check();
    if (args.length !== 1) fail('invalid');
    return presetRequest('preset.session', args[0]);
  };
  const worldbookNames = value => {
    const names = Array.isArray(value) ? value : record(value).names;
    if (!Array.isArray(names)) fail('invalid_response');
    return Array.from(names, resourceName);
  };
  const worldbookCatalog = async () => {
    const result = await request('worldbook.names');
    let names = worldbookNames(result);
    let catalogRevision = Array.isArray(result) ? undefined : result.catalogRevision;
    if (catalogRevision == null) {
      const snapshot = record(await request('resource.snapshot'));
      const catalog = record(record(snapshot.catalog).global);
      catalogRevision = catalog.catalogRevision ?? catalog.revision;
      if (!Array.isArray(catalog.resources)) fail('invalid_response');
      names = Array.from(catalog.resources, record).filter(item => item.kind === 'worldbook')
        .map(item => resourceName(item.name));
    }
    if (!Number.isSafeInteger(catalogRevision) || catalogRevision < 0) fail('invalid_response');
    return {names, catalogRevision};
  };
  const worldbookEntries = entries => {
    if (!Array.isArray(entries) || entries.length > 1000) fail('invalid');
    return Array.from(entries, jsonRecord);
  };
  const readWorldbookForWrite = async name => {
    resourceName(name);
    const catalog = await worldbookCatalog();
    if (!catalog.names.includes(name)) fail('not_found');
    const current = record(await request('worldbook.get', {name}));
    return {catalog, entries: worldbookEntries(current.entries)};
  };
  const writeWorldbook = (method, name, entries, catalog) => request(method, {
    name, entries, expectedCatalogRevision: catalog.catalogRevision,
  });
  const resourceData = async (method, name = 'current') => {
    try {
      const result = await request(method, {name});
      if (result == null) return null;
      record(result);
      if (!hasOwn(result, 'dto')) return result;
      const data = record(result.dto);
      return {...data, id: data.id ?? result.expected?.characterId ?? null};
    } catch (error) {
      if (error?.code === 'not_found' || error?.code === 'conflict') return null;
      throw error;
    }
  };
  const currentResourceValue = async (args, method, fields) => {
    check();
    if (args.length) fail('invalid');
    const data = await resourceData(method);
    for (const field of fields) if (data?.[field] != null) return textValue(data[field], 65536);
    return null;
  };
  const resourceAvatarPath = async (args, method) => {
    check();
    if (args.length > 1) fail('invalid');
    const data = await resourceData(method, resourceName(args[0] === undefined ? 'current' : args[0]));
    for (const field of ['avatar_path', 'avatarPath']) {
      if (data?.[field] != null) return textValue(data[field], 65536, true) || null;
    }
    if (data?.avatar == null) return null;
    const avatar = textValue(data.avatar, 65536, true);
    return /[\\/]|^[a-z][a-z\d+.-]*:/i.test(avatar) ? avatar : null;
  };
  const resourceContent = (kind, value, update = false) => {
    const content = jsonRecord(value), character = kind === 'character';
    const allowed = character ? ['name', 'description', 'personality', 'scenario', 'first_messages']
      : ['name', 'avatar_id', 'description', 'position', 'depth', 'role', 'is_default'];
    if (Object.keys(content).some(key => !allowed.includes(key))) fail('unsupported');
    if (hasOwn(content, 'name')) {
      resourceName(content.name);
      if (!character && content.name.length > 96) fail('invalid');
    }
    for (const field of character ? ['description', 'personality', 'scenario'] : ['description']) {
      if (hasOwn(content, field)) textValue(content[field], 65536, true);
    }
    if (character && hasOwn(content, 'first_messages')) {
      if (!Array.isArray(content.first_messages)) fail('invalid');
      for (const message of content.first_messages) textValue(message, 65536, true);
      if (update || content.first_messages.length > 1) fail('unsupported');
    }
    if (!character) {
      if (hasOwn(content, 'avatar_id') && content.avatar_id !== null) textValue(content.avatar_id, 256);
      if (hasOwn(content, 'position') && ![0, 4, 9].includes(content.position) ||
          hasOwn(content, 'role') && ![0, 1, 2].includes(content.role) ||
          hasOwn(content, 'depth') && (!Number.isSafeInteger(content.depth) || content.depth < 0 || content.depth > 999) ||
          hasOwn(content, 'is_default') && typeof content.is_default !== 'boolean') fail('invalid');
    }
    return content;
  };
  const resourceCatalog = async kind => {
    let result;
    try { result = await request(`${kind}.catalog`); }
    catch (error) {
      check();
      if (error?.code === 'not_found' || error?.code === 'resource_not_found') return null;
      throw error;
    }
    if (result == null) return null;
    const catalog = kind === 'character' ? {items: result} : record(result);
    if (catalog.items == null || kind === 'persona' && catalog.revision == null) return null;
    if (!Array.isArray(catalog.items) || kind === 'persona' &&
        (!Number.isSafeInteger(catalog.revision) || catalog.revision < 0)) fail('invalid');
    const snapshot = jsonRecord(catalog);
    for (const item of snapshot.items) {
      record(item);
      if (item.id == null || item.name == null) return null;
      textValue(item.id, 256);
      resourceName(item.name);
      if (kind === 'persona' && item.avatar_id != null) textValue(item.avatar_id, 256);
    }
    return snapshot;
  };
  const resourceTarget = async (kind, catalog, name) => {
    if (name === 'current') {
      const current = await resourceData(`${kind}.get`);
      name = current?.id ?? current?.avatar_id ?? current?.name;
      if (name == null) return null;
      resourceName(name);
    }
    const matches = catalog.items.filter(item => item.id === name || item.name === name ||
      kind === 'persona' && item.avatar_id === name);
    if (matches.length > 1) fail('unsupported');
    return matches[0] ?? null;
  };
  const personaWriteTarget = async args => {
    check();
    if (args.length !== 2) fail('invalid');
    const [name, value] = args;
    resourceName(name);
    if (name.length > 96) fail('invalid');
    const persona = resourceContent('persona', value), catalog = await resourceCatalog('persona');
    if (!catalog) return null;
    return {name, persona, catalog, current: await resourceTarget('persona', catalog, name)};
  };
  const regexSources = {user_input: 'userInput', ai_output: 'aiOutput', slash_command: 'slashCommand',
    world_info: 'worldInfo', reasoning: 'reasoning'};
  const regexCodes = {user_input: 1, ai_output: 2, slash_command: 3, world_info: 5, reasoning: 6};
  const regexOptions = (value, read = false) => {
    const option = exactOptions(value === undefined ? {} : value, ['type', 'scope', 'name', ...(read ? ['enable_state'] : [])]);
    if (option.type !== undefined && !['global', 'character', 'preset'].includes(option.type) ||
        option.scope !== undefined && !['all', 'global', 'character'].includes(option.scope) ||
        option.type !== undefined && option.scope !== undefined && option.type !== option.scope) fail('invalid');
    if (option.name !== undefined) resourceName(option.name);
    const enableState = option.enable_state === undefined ? 'all' : option.enable_state;
    if (!['all', 'enabled', 'disabled'].includes(enableState)) fail('invalid');
    if (!['all', 'global'].includes(option.type ?? option.scope ?? 'global') || option.name !== undefined) fail('unsupported');
    return {legacy: option.scope !== undefined, enableState};
  };
  const tavernRegexes = value => {
    if (!Array.isArray(value) || value.length > 128) fail('invalid');
    const ids = new Set();
    return Array.from(value, rule => {
      exactOptions(rule, ['id', 'script_name', 'enabled', 'scope', 'find_regex', 'replace_string', 'trim_strings',
        'source', 'destination', 'run_on_edit', 'min_depth', 'max_depth']);
      textValue(rule.id, 96);
      if (!/^[A-Za-z0-9][A-Za-z0-9_-]{0,95}$/.test(rule.id) || ids.has(rule.id)) fail('invalid');
      ids.add(rule.id);
      textValue(rule.script_name, 65536);
      if (!rule.script_name.trim() || /[\x00-\x1f\x7f]/.test(rule.script_name)) fail('invalid');
      textValue(rule.find_regex, 4096);
      textValue(rule.replace_string, 512 * 1024, true);
      if (!Array.isArray(rule.trim_strings) || rule.trim_strings.length > 32) fail('invalid');
      Array.from(rule.trim_strings, item => textValue(item, 256, true));
      exactOptions(rule.source, Object.keys(regexSources));
      exactOptions(rule.destination, ['display', 'prompt']);
      if (Object.keys(regexSources).some(key => typeof rule.source[key] !== 'boolean') ||
          typeof rule.destination.display !== 'boolean' || typeof rule.destination.prompt !== 'boolean' ||
          typeof rule.enabled !== 'boolean' || typeof rule.run_on_edit !== 'boolean') fail('invalid');
      for (const depth of [rule.min_depth, rule.max_depth]) {
        if (depth !== null && (!Number.isSafeInteger(depth) || depth < 0 || depth > 9999)) fail('invalid');
      }
      if (rule.min_depth !== null && rule.max_depth !== null && rule.min_depth > rule.max_depth ||
          rule.scope !== undefined && !['global', 'character'].includes(rule.scope)) fail('invalid');
      if (rule.scope === 'character') fail('unsupported');
      return clone(rule);
    });
  };
  const outputRegexes = (rules, legacy = false) => tavernRegexes(rules.map(rule => {
    record(rule);
    const placements = rule.scriptPlacements;
    if (!Array.isArray(placements) || placements.length > 5 || new Set(placements).size !== placements.length ||
        Array.from(placements).some(value => !Object.values(regexSources).includes(value)) ||
        !['message', 'display', 'prompt', 'displayAndPrompt'].includes(rule.scope)) fail('invalid');
    return {id: rule.id, script_name: rule.name, enabled: rule.enabled, ...(legacy ? {scope: 'global'} : {}),
      find_regex: rule.pattern, replace_string: rule.replacement, trim_strings: rule.trim,
      source: Object.fromEntries(Object.entries(regexSources).map(([key, value]) => [key, placements.includes(value)])),
      destination: {display: ['display', 'displayAndPrompt'].includes(rule.scope), prompt: ['prompt', 'displayAndPrompt'].includes(rule.scope)},
      run_on_edit: rule.runOnEdit, min_depth: rule.minDepth, max_depth: rule.maxDepth};
  }));
  const regexSnapshot = async (write = false) => {
    check();
    if (!regexSdk || typeof regexSdk.list !== 'function' || write && typeof regexSdk.replace !== 'function') fail('unsupported');
    const snapshot = record(await regexSdk.list());
    check();
    if (!Number.isSafeInteger(snapshot.revision) || snapshot.revision < 0 ||
        !Array.isArray(snapshot.rules) || snapshot.rules.length > 128) fail('invalid');
    outputRegexes(snapshot.rules);
    return {revision: snapshot.revision, rules: clone(snapshot.rules)};
  };
  const inputRegexes = (rules, snapshot) => rules.map(rule => {
    const previous = snapshot.rules.find(item => item.id === rule.id);
    let source = {};
    if (previous?.scriptSource != null) {
      const document = textValue(record(previous.scriptSource).document, 1024 * 1024);
      try { source = record(JSON.parse(document)); } catch (_) { fail('invalid'); }
    }
    Object.assign(source, {id: rule.id, scriptName: rule.script_name, disabled: !rule.enabled,
      findRegex: rule.find_regex, replaceString: rule.replace_string, trimStrings: [...rule.trim_strings],
      placement: Object.entries(regexCodes).filter(([key]) => rule.source[key]).map(([, value]) => value),
      markdownOnly: rule.destination.display, promptOnly: rule.destination.prompt, runOnEdit: rule.run_on_edit,
      minDepth: rule.min_depth, maxDepth: rule.max_depth});
    const placements = Object.entries(regexSources).filter(([key]) => rule.source[key]).map(([, value]) => value);
    return {...previous, id: rule.id, revision: previous?.revision ?? 0, name: rule.script_name,
      pattern: rule.find_regex, replacement: rule.replace_string, trim: [...rule.trim_strings], placements, scriptPlacements: [...placements],
      scriptType: previous?.scriptType ?? 'global', scriptSource: {document: JSON.stringify(source), fallbackName: rule.script_name},
      scope: rule.destination.display ? rule.destination.prompt ? 'displayAndPrompt' : 'display' : rule.destination.prompt ? 'prompt' : 'message',
      enabled: rule.enabled, runOnEdit: rule.run_on_edit, literalReplacement: previous?.literalReplacement ?? false,
      macros: previous?.macros ?? 'none', minDepth: rule.min_depth, maxDepth: rule.max_depth};
  });
  const formatRegexText = async (text, source, destination, depth) => {
    check();
    try {
      const snapshot = await regexSnapshot();
      let result = text;
      for (const rule of snapshot.rules) {
        if (!rule.enabled || rule.scriptType === 'unknown' || !rule.scriptPlacements.includes(regexSources[source]) ||
            rule.scope !== destination && rule.scope !== 'displayAndPrompt' ||
            depth !== undefined && (rule.minDepth !== null && depth < rule.minDepth ||
              rule.maxDepth !== null && depth > rule.maxDepth)) continue;
        if (rule.scriptType !== undefined && !['global', 'preset', 'scoped'].includes(rule.scriptType) ||
            rule.literalReplacement !== undefined && typeof rule.literalReplacement !== 'boolean' ||
            rule.macros !== undefined && !['none', 'raw', 'escaped'].includes(rule.macros)) return text;
        const template = rule.literalReplacement ? rule.replacement : rule.replacement.replace(/\{\{match\}\}/gi, '$0');
        if ((rule.macros === 'raw' || rule.macros === 'escaped') && rule.pattern.includes('{{') ||
            !rule.literalReplacement && (template.includes('{{') || rule.trim.some(trim => trim.includes('{{')))) return text;
        const close = rule.pattern.lastIndexOf('/');
        const delimited = rule.pattern.startsWith('/') && close >= 2;
        const pattern = delimited ? rule.pattern.slice(1, close) : rule.pattern;
        const flags = delimited ? rule.pattern.slice(close + 1) : '';
        if (!/^[gimsu]*$/.test(flags)) return text;
        let length = result.length;
        result = result.replace(new RegExp(pattern, flags), (...captures) => {
          const named = typeof captures[captures.length - 1] === 'object' ? captures[captures.length - 1] : null;
          const count = captures.length - (named ? 3 : 2);
          let pieceLength = template.length;
          const replacement = rule.literalReplacement ? template : template.replace(/\$(\d+)|\$<([^>]+)>/g, (reference, number, name) => {
            let captured = number !== undefined ? Number(number) < count ? captures[Number(number)] : ''
              : named && hasOwn(named, name) ? named[name] : '';
            if (typeof captured !== 'string') captured = '';
            for (const trim of rule.trim) if (trim) captured = captured.split(trim).join('');
            pieceLength += captured.length - reference.length;
            if (pieceLength > 1024 * 1024) fail('unsupported');
            return captured;
          });
          length += replacement.length - captures[0].length;
          if (length > 1024 * 1024) fail('unsupported');
          return replacement;
        });
      }
      return result;
    } catch (_) {
      check();
      return text;
    }
  };
  const formatTavernRegex = async (...args) => {
    check();
    if (args.length < 3 || args.length > 4) fail('invalid');
    const text = textValue(args[0], 65536, true), source = args[1], destination = args[2];
    const option = exactOptions(args[3] === undefined ? {} : args[3], ['depth', 'character_name']);
    if (!Object.keys(regexSources).includes(source) || !['display', 'prompt'].includes(destination) ||
        option.depth !== undefined && (!Number.isSafeInteger(option.depth) || option.depth < 0)) fail('invalid');
    if (option.character_name !== undefined) {
      textValue(option.character_name, 512);
      return text;
    }
    return formatRegexText(text, source, destination, option.depth);
  };
  const formatDisplayedMessage = async (...args) => {
    check();
    if (args.length < 1 || args.length > 2) fail('invalid');
    const text = textValue(args[0], 65536, true);
    const option = exactOptions(args[1] === undefined ? {} : args[1], ['message_id']);
    const target = option.message_id === undefined ? 'last' : option.message_id;
    if (!['last', 'last_user', 'last_char'].includes(target) && !Number.isSafeInteger(target)) fail('invalid');
    let messages;
    try { messages = await chatSnapshot(); }
    catch (_) { check(); return text; }
    if (!messages.length) {
      if (Number.isSafeInteger(target)) fail('invalid');
      return text;
    }
    const index = target === 'last' ? messages.length - 1 : target === 'last_user' || target === 'last_char'
      ? messages.map(message => message.role).lastIndexOf(target === 'last_user' ? 'user' : 'assistant')
      : messageIndex(target, messages.length);
    if (index < 0 || messages[index].role === 'system') return text;
    return formatRegexText(text, messages[index].role === 'user' ? 'user_input' : 'ai_output', 'display', messages.length - index - 1);
  };
  const messageList = value => {
    if (!Array.isArray(value) || value.length > 1024) fail('invalid');
    return Array.from(value);
  };
  const requireChatSdk = (...methods) => {
    check();
    if (!chatSdk || methods.some(name => typeof chatSdk[name] !== 'function')) fail('unsupported');
  };
  const chatSnapshot = async (...methods) => {
    requireChatSdk('readMessages', ...methods);
    const messages = await chatSdk.readMessages(1024);
    check();
    if (!Array.isArray(messages)) fail('invalid');
    if (messages.length >= 1024) fail('unsupported');
    const ids = new Set();
    for (const message of messages) {
      record(message);
      if (typeof message.id !== 'string' || !/^[A-Za-z0-9_.:-]{1,128}$/.test(message.id) || ids.has(message.id) ||
          !['system', 'assistant', 'user'].includes(message.role) || typeof message.text !== 'string' ||
          message.text.length > 65536 || !Number.isSafeInteger(message.swipeIndex) || message.swipeIndex < 0 ||
          message.swipeIndex > 63 || typeof message.hidden !== 'boolean' || !Array.isArray(message.swipes) ||
          message.swipes.length > 64 || Array.from(message.swipes).some(text => typeof text !== 'string' || text.length > 65536)) fail('invalid');
      const swipes = message.swipes.length ? message.swipes : [message.text];
      if (message.swipeIndex >= swipes.length) fail('invalid');
      ids.add(message.id);
    }
    return messages;
  };
  const chatHistory = async (args, brief) => {
    check();
    if (args.length > 1) fail('invalid');
    const index = args[0];
    if (index !== undefined && (!Number.isSafeInteger(index) || index < 0)) fail('invalid');
    const messages = await chatSnapshot();
    if (index !== undefined && index >= messages.length) fail('invalid');
    const output = (message, index) => brief
      ? {index, role: message.role, text: Array.from(message.text).slice(0, 200).join('')}
      : clone(message);
    return index === undefined ? messages.map(output) : output(messages[index], index);
  };
  const variableOptions = value => {
    const option = exactOptions(value === undefined ? {} : value, ['type']);
    const type = option.type === undefined ? 'chat' : option.type;
    if (!['global', 'character', 'chat', 'message', 'swipe'].includes(type)) fail('invalid');
    return {type};
  };
  const requireVariablesSdk = (...methods) => {
    check();
    if (!variablesSdk || methods.some(method => typeof variablesSdk[method] !== 'function')) fail('unsupported');
  };
  const outputMessage = (message, index, includeSwipes) => {
    const result = {
      message_id: index,
      role: message.role,
      is_hidden: message.hidden,
      swipe_id: message.swipeIndex,
      swipes: message.swipes.length ? [...message.swipes] : [message.text],
    };
    if (!includeSwipes) result.message = message.text;
    return result;
  };
  const messageIndex = (value, length, boundary = false) => {
    if (!Number.isSafeInteger(value)) fail('invalid');
    const index = value < 0 ? length + value : value;
    if (index < 0 || index > length || (!boundary && index === length)) fail('invalid');
    return index;
  };
  const queryRange = (value, length) => {
    if (typeof value !== 'string' && !Number.isSafeInteger(value)) fail('invalid');
    const text = String(value).replace(/\{\{lastMessageId\}\}/gi, String(length - 1)).trim();
    const match = /^(-?\d+)(?:\s*-\s*(-?\d+))?$/.exec(text);
    if (!match) fail('invalid');
    const raw = [Number(match[1]), Number(match[2] ?? match[1])];
    if (raw.some(index => !Number.isSafeInteger(index))) fail('invalid');
    if (!length) return null;
    const bounds = raw.map(index => index < 0 ? length + index : index).sort((left, right) => left - right);
    if (bounds[1] < 0 || bounds[0] >= length) return null;
    return [Math.max(0, bounds[0]), Math.min(length - 1, bounds[1])];
  };
  const temporaryMessageId = () => `th-${Date.now().toString(36)}-${++temporaryMessageSequence}`;
  const setMessagePatch = (patch, message) => {
    const unsupportedFields = ['name', 'data', 'extra', 'swipes_data', 'swipes_info'];
    const allowed = ['message_id', 'message', 'role', 'is_hidden', 'swipe_id', 'swipes'];
    exactOptions(patch, [...allowed, ...unsupportedFields]);
    if (Object.keys(patch).some(key => unsupportedFields.includes(key))) fail('unsupported');
    if (hasOwn(patch, 'role')) {
      if (!['system', 'assistant', 'user'].includes(patch.role)) fail('invalid');
      if (patch.role !== message.role) fail('unsupported');
    }
    if (hasOwn(patch, 'is_hidden') && typeof patch.is_hidden !== 'boolean') fail('invalid');
    if (hasOwn(patch, 'message') && (typeof patch.message !== 'string' || patch.message.length > 65536)) fail('invalid');
    let swipes = message.swipes.length ? [...message.swipes] : [message.text];
    if (hasOwn(patch, 'swipes')) {
      if (!Array.isArray(patch.swipes) || patch.swipes.length < 1 || patch.swipes.length > 64 ||
          Array.from(patch.swipes).some(text => typeof text !== 'string' || text.length > 65536)) fail('invalid');
      swipes = [...patch.swipes];
    }
    const swipeIndex = hasOwn(patch, 'swipe_id') ? patch.swipe_id : message.swipeIndex;
    if (!Number.isSafeInteger(swipeIndex) || swipeIndex < 0 || swipeIndex >= swipes.length) fail('invalid');
    if (hasOwn(patch, 'message')) swipes[swipeIndex] = patch.message;
    return {
      ...message,
      text: swipes[swipeIndex],
      swipeIndex,
      hidden: hasOwn(patch, 'is_hidden') ? patch.is_hidden : message.hidden,
      swipes,
    };
  };
  const requireRefresh = options => {
    if (hasOwn(options, 'refresh') && options.refresh !== undefined &&
        !['none', 'affected', 'all'].includes(options.refresh)) fail('invalid');
    if ((options.refresh === undefined ? 'affected' : options.refresh) !== 'affected') fail('unsupported');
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
    'persona.get', 'persona.catalog', 'persona.create', 'persona.update', 'persona.delete', 'persona.session', 'persona.default.set',
    'preset.get', 'preset.names', 'preset.session', 'worldbook.names', 'worldbook.get', 'worldbook.replace',
    'worldbook.create', 'worldbook.upsert', 'worldbook.delete',
    'worldbook.bindings', 'worldbook.bindChat', 'script.read', 'script.info', 'script.replace',
    'display.message', 'models.list', 'macro.expand', 'draft.set', 'ui.popup', 'ui.notice', 'ui.clear',
    'file.read', 'file.write', 'file.delete', 'packages.list',
  ]);
  const fileKey = name => {
    if (typeof name !== 'string' || !name || name.length > 104) fail('invalid');
    return 'tavern-file.' + Array.from(new TextEncoder().encode(name))
      .map(byte => byte.toString(16).padStart(2, '0')).join('');
  };
  const audioModes = ['repeat_one', 'repeat_all', 'shuffle', 'play_one_and_stop'];
  const defaultAudioSettings = {enabled: true, mode: 'repeat_all', muted: false, volume: 100};
  const audioFileLimit = 8 * 1024 * 1024;
  let audioQueue = Promise.resolve(), audioElement = null, selectedAudio = null, audioRevision = 0, audioIntent = null;
  const audioArguments = (args, minimum, maximum = minimum) => {
    check();
    if (args.length < minimum || args.length > maximum || !['bgm', 'ambient'].includes(args[0])) fail('invalid');
    return args[0];
  };
  const audioUrl = value => {
    textValue(value, typeof value === 'string' && /^data:audio\//i.test(value)
      ? Math.ceil(audioFileLimit / 3) * 4 + 256 : 1024 * 1024);
    if (value !== value.trim() || /[\x00-\x1f\x7f]/.test(value)) fail('invalid');
    if (typeof URL !== 'function') fail('unsupported');
    let parsed;
    try { parsed = new URL(value); } catch (_) { fail('invalid'); }
    if (!['http:', 'https:', 'blob:', 'data:'].includes(parsed.protocol) ||
        parsed.protocol === 'data:' && !/^data:audio\/[a-z\d.+-]+(?:;[^,]*)?,.+$/i.test(value)) fail('unsupported');
    return value;
  };
  const audioItem = value => {
    const item = exactOptions(jsonRecord(value), ['title', 'url']);
    const url = audioUrl(item.url);
    const title = hasOwn(item, 'title') ? textValue(item.title, 512, true)
      : /^https?:/i.test(url) ? new URL(url).pathname.split('/').filter(Boolean).at(-1) ?? '' : '';
    textValue(title, 512, true);
    return {title, url};
  };
  const audioList = value => {
    if (!Array.isArray(value) || value.length > 256) fail('invalid');
    return jsonRecord({items: value}).items.map(audioItem);
  };
  const audioSettings = (value, partial = false) => {
    const settings = exactOptions(jsonRecord(value), ['enabled', 'mode', 'muted', 'volume']);
    if (!partial && Object.keys(defaultAudioSettings).some(key => !hasOwn(settings, key)) ||
        hasOwn(settings, 'enabled') && typeof settings.enabled !== 'boolean' ||
        hasOwn(settings, 'muted') && typeof settings.muted !== 'boolean' ||
        hasOwn(settings, 'mode') && !audioModes.includes(settings.mode) ||
        hasOwn(settings, 'volume') && (typeof settings.volume !== 'number' ||
          !Number.isFinite(settings.volume) || settings.volume < 0 || settings.volume > 100)) fail('invalid');
    return settings;
  };
  const withAudioStorage = action => {
    const operation = audioQueue.then(() => { check(); return action(); });
    audioQueue = operation.catch(() => {});
    return operation;
  };
  const readAudioStore = async key => {
    check();
    if (!audioStorage || typeof audioStorage.get !== 'function') fail('unsupported');
    const raw = await audioStorage.get(key);
    check();
    if (raw == null) return {};
    if (typeof raw !== 'string') return null;
    try {
      const data = exactOptions(jsonRecord(JSON.parse(raw)), ['bgm', 'ambient']);
      for (const type of Object.keys(data)) data[type] = key === 'audio.list' ? audioList(data[type]) : audioSettings(data[type]);
      return data;
    } catch (_) { return null; }
  };
  const writeAudioStore = async (key, data) => {
    check();
    if (!audioStorage || typeof audioStorage.set !== 'function') fail('unsupported');
    await audioStorage.set(key, JSON.stringify(data));
    check();
  };
  const releaseAudio = () => {
    const element = audioElement;
    audioElement = null;
    if (!element) return;
    element.onended = null;
    element.pause();
    element.removeAttribute('src');
    element.load();
  };
  const applyAudioSettings = settings => {
    if (!audioElement) return;
    audioElement.volume = settings.volume / 100;
    audioElement.muted = settings.muted;
    audioElement.loop = settings.mode === 'repeat_one';
    if (!settings.enabled) audioElement.pause();
  };
  const audioSelection = async type => {
    const lists = await readAudioStore('audio.list'), settings = await readAudioStore('audio.settings');
    return lists && settings ? {list: lists[type] ?? [], settings: settings[type] ?? {...defaultAudioSettings}} : null;
  };
  const startAudio = async (type, item, settings, revision) => {
    check();
    if (revision !== audioRevision) return false;
    if (typeof Audio !== 'function') fail('unsupported');
    if (selectedAudio?.type !== type || selectedAudio.item.url !== item.url) releaseAudio();
    selectedAudio = {type, item, settings, revision};
    if (!settings.enabled) { applyAudioSettings(settings); return false; }
    if (!audioElement) {
      try { audioElement = new Audio(item.url); } catch (_) { fail('unsupported'); }
      const element = audioElement;
      element.onended = () => {
        if (closed || audioElement !== element || selectedAudio.revision !== audioRevision ||
            selectedAudio.settings.mode === 'play_one_and_stop') return;
        const nextRevision = audioRevision;
        withAudioStorage(() => audioSelection(type)).then(state => {
          if (closed || !state || audioElement !== element || nextRevision !== audioRevision || !state.list.length) return false;
          const current = state.list.findIndex(entry => entry.url === selectedAudio.item.url);
          if (current < 0) return false;
          const index = state.settings.mode === 'shuffle' && state.list.length > 1
            ? (current + 1 + Math.floor(Math.random() * (state.list.length - 1))) % state.list.length
            : state.settings.mode === 'repeat_one' ? current : (current + 1) % state.list.length;
          if (state.settings.mode === 'play_one_and_stop') return false;
          return startAudio(type, state.list[index], state.settings, nextRevision);
        }).catch(() => {});
      };
    }
    const element = audioElement;
    applyAudioSettings(settings);
    if (element.ended) element.currentTime = 0;
    try { await element.play(); }
    catch (error) {
      check();
      if (revision !== audioRevision || audioElement !== element) return false;
      if (error?.name === 'NotSupportedError') fail('unsupported');
      return false;
    }
    check();
    return revision === audioRevision && audioElement === element && !element.paused && !element.ended;
  };
  const changeAudioList = (type, values, replace) => withAudioStorage(async () => {
    const data = await readAudioStore('audio.list');
    if (!data) return false;
    const next = replace ? values : [...(data[type] ?? [])];
    let added = replace;
    if (!replace) for (const item of values) {
      if (next.some(previous => previous.url === item.url || item.title && previous.title === item.title)) continue;
      next.push(item);
      added = true;
    }
    if (next.length > 256) fail('invalid');
    if (!added) return false;
    await writeAudioStore('audio.list', {...data, [type]: next});
    if (replace) {
      if (audioIntent === type) audioRevision++;
      if (selectedAudio?.type === type) { releaseAudio(); selectedAudio = null; }
    }
    return true;
  });
  const setAudioSettings = (type, patch) => withAudioStorage(async () => {
    const data = await readAudioStore('audio.settings');
    if (!data) return false;
    const settings = {...defaultAudioSettings, ...data[type], ...patch};
    await writeAudioStore('audio.settings', {...data, [type]: settings});
    if (!settings.enabled && audioIntent === type) audioRevision++;
    if (selectedAudio?.type === type) { selectedAudio.settings = settings; applyAudioSettings(settings); }
    return true;
  });
  const api = {
    ...author.api,
    getTavernHelperVersion: () => { check(); return '1.0.0'; },
    getTavernHelperExtensionId: () => { check(); return 'nyx-tavern-helper'; },
    getCharacter: (name = 'current') => request('character.get', {name}),
    getCharData: async (...args) => {
      check();
      if (args.length > 1) fail('invalid');
      const name = resourceName(args[0] === undefined ? 'current' : args[0]);
      try {
        const result = await request('character.get', {name});
        if (result == null) return null;
        const data = hasOwn(record(result), 'dto') ? result.dto : result;
        return data == null ? null : clone(record(data));
      } catch (error) {
        check();
        if (error?.code === 'not_found' || error?.code === 'resource_not_found') return null;
        throw error;
      }
    },
    getCharacterNames: async () => (await request('character.catalog')).map(item => item.name),
    getCharacterIds: async () => (await request('character.catalog')).map(item => `${item.id}.png`),
    importRawCharacter: (...args) => importRaw('character', args),
    importRawPreset: (...args) => importRaw('preset', args),
    importRawWorldbook: (...args) => importRaw('worldbook', args),
    importRawChat: (...args) => importRaw('chat', args),
    getCurrentCharacterName: (...args) => currentResourceValue(args, 'character.get', ['name']),
    getCurrentCharacterId: (...args) => currentResourceValue(args, 'character.get', ['id', 'avatar']),
    getCharAvatarPath: (...args) => resourceAvatarPath(args, 'character.get'),
    createCharacter: async (name, character = {}) => {
      const receipt = await request('character.create', {name, character});
      if (typeof receipt?.created !== 'boolean') fail('invalid_response');
      return receipt.created;
    },
    createOrReplaceCharacter: async (...args) => {
      check();
      if (args.length !== 2) fail('invalid');
      const [name, value] = args;
      resourceName(name);
      const character = resourceContent('character', value), catalog = await resourceCatalog('character');
      if (!catalog) return null;
      const current = await resourceTarget('character', catalog, name);
      if (name === 'current' && !current) return null;
      if (current) resourceContent('character', character, true);
      else if (hasOwn(character, 'name') && character.name !== name) fail('invalid');
      const receipt = await request(current ? 'character.update' : 'character.create', {name: current?.id ?? name, character});
      if (receipt == null || record(receipt).created == null) return null;
      if (typeof receipt.created !== 'boolean') fail('invalid');
      return receipt.created;
    },
    updateCharacterWith: async (...args) => {
      check();
      if (args.length !== 2 || typeof args[1] !== 'function') fail('invalid');
      const [name, updater] = args;
      resourceName(name);
      const catalog = await resourceCatalog('character');
      if (!catalog) return null;
      const current = await resourceTarget('character', catalog, name);
      if (!current) return null;
      const previous = await api.getCharData(current.id);
      if (previous == null) return null;
      const next = jsonRecord(updater(clone(previous)));
      check();
      const changed = Object.fromEntries(Object.entries(next).filter(([key, value]) =>
        !hasOwn(previous, key) || JSON.stringify(value) !== JSON.stringify(previous[key])));
      const character = resourceContent('character', changed, true);
      const receipt = await request('character.update', {name: current.id, character});
      if (receipt == null || record(receipt).created == null) return null;
      if (receipt.created !== false) fail('invalid');
      return clone(next);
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
    getCurrentPersonaName: (...args) => currentResourceValue(args, 'persona.get', ['name']),
    getCurrentPersonaId: (...args) => currentResourceValue(args, 'persona.get', ['avatar_id', 'avatarId']),
    getPersonaAvatarPath: (...args) => resourceAvatarPath(args, 'persona.get'),
    createPersona: async (...args) => {
      const target = await personaWriteTarget(args);
      if (!target) return null;
      const {name, persona, catalog, current} = target;
      if (current) return false;
      if (name === 'current') return null;
      if (hasOwn(persona, 'name') && persona.name !== name) fail('invalid');
      const result = await request('persona.create', {name, persona, expectedRevision: catalog.revision});
      if (result == null) return null;
      if (typeof result !== 'boolean') fail('invalid');
      return result;
    },
    createOrReplacePersona: async (...args) => {
      const target = await personaWriteTarget(args);
      if (!target) return null;
      const {name, persona, catalog, current} = target;
      if (name === 'current' && !current) return null;
      if (!current && hasOwn(persona, 'name') && persona.name !== name) fail('invalid');
      const result = await request(current ? 'persona.update' : 'persona.create', {
        name: current?.id ?? name, persona: {...(current ? {name: current.name} : {}), ...persona},
        expectedRevision: catalog.revision,
      });
      if (result == null) return null;
      if (typeof result !== 'boolean') fail('invalid');
      return result && !current;
    },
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
    setDefaultPersona: async (name = null) => {
      check();
      if (name !== null) resourceName(name);
      const catalog = await resourceCatalog('persona');
      if (!catalog) return null;
      const current = name === null ? null : await resourceTarget('persona', catalog, name);
      if (name !== null && !current) fail('not_found');
      await request('persona.default.set', {name: current?.id ?? null, expectedRevision: catalog.revision});
    },
    getPreset: readPreset,
    getLoadedPresetName: async () => (await readPreset())?.name ?? null,
    getPresetCatalog: async () => (await presetCatalog())?.items ?? [],
    getPresetNames: async (...args) => {
      check();
      if (args.length) fail('invalid');
      const names = await request('preset.names');
      if (names == null) return null;
      if (!Array.isArray(names)) fail('invalid');
      return Array.from(names, resourceName);
    },
    isPresetNormalPrompt: async (...args) => await presetPromptKind(args) === 'normal',
    isPresetPlaceholderPrompt: async (...args) => await presetPromptKind(args) === 'placeholder',
    isPresetSystemPrompt: async (...args) => await presetPromptKind(args) === 'system',
    createPreset: async (name, preset) => {
      check();
      resourceName(name);
      const content = presetContent(preset, name);
      const catalog = await presetCatalog('create');
      if (!catalog) return null;
      if (name === 'in_use' || await presetTarget(catalog, name)) return false;
      return await writePreset('create', name, content) == null ? null : true;
    },
    createOrReplacePreset: async (name, preset) => {
      check();
      resourceName(name);
      const content = presetContent(preset, name), catalog = await presetCatalog();
      if (!catalog) return null;
      const current = await presetTarget(catalog, name);
      if (name === 'in_use' && !current) return null;
      const result = await writePreset(current ? 'update' : 'create', current?.name ?? name, content, catalog.revision);
      return result == null ? null : !current;
    },
    replacePreset: async (name, preset) => {
      check();
      resourceName(name);
      const content = presetContent(preset, name), catalog = await presetCatalog('update');
      const current = await presetTarget(catalog, name);
      if (!current) return null;
      if (await writePreset('update', current.name, content, catalog.revision) == null) return null;
    },
    updatePresetWith: async (name, updater) => {
      check();
      resourceName(name);
      if (typeof updater !== 'function') fail('invalid');
      const catalog = await presetCatalog('update'), current = await presetTarget(catalog, name);
      if (!current) return null;
      const previous = await readPreset(current.name);
      if (!previous) return null;
      const next = await updater(previous);
      check();
      const content = presetContent(next, current.name);
      return await writePreset('update', current.name, content, catalog.revision) == null ? null : clone(content);
    },
    deletePreset: async name => {
      check();
      resourceName(name);
      if (name === 'in_use') fail('invalid');
      const catalog = await presetCatalog('delete'), current = await presetTarget(catalog, name);
      if (!catalog) return null;
      if (!current) return false;
      const result = await presetSdk.delete(current.name);
      check();
      if (result == null) return null;
      if (typeof result !== 'boolean') fail('invalid');
      return result;
    },
    renamePreset: async (name, nextName) => {
      check();
      resourceName(name);
      resourceName(nextName);
      if (name === 'in_use' || nextName === 'in_use') fail('invalid');
      const catalog = await presetCatalog('update'), current = await presetTarget(catalog, name);
      if (!catalog) return null;
      if (!current) return false;
      if (name === nextName) return true;
      if (await presetTarget(catalog, nextName)) return false;
      const previous = await readPreset(name);
      if (!previous) return null;
      const content = presetContent({...previous, name: nextName});
      const result = await presetSdk.update(name, content, catalog.revision);
      check();
      if (result == null) return null;
      record(result);
      return true;
    },
    setDefaultPreset: (...args) => selectPreset(args),
    setPreset: (...args) => selectPreset(args),
    loadPreset: (...args) => selectPreset(args),
    getWorldbook: async name => (await request('worldbook.get', {name})).entries,
    createWorldbook: async (name, entries = []) => {
      check();
      resourceName(name);
      const next = worldbookEntries(entries), catalog = await worldbookCatalog();
      if (catalog.names.includes(name)) return false;
      await writeWorldbook('worldbook.create', name, next, catalog);
      return true;
    },
    createOrReplaceWorldbook: async (name, entries = []) => {
      check();
      resourceName(name);
      const next = worldbookEntries(entries), catalog = await worldbookCatalog();
      await writeWorldbook('worldbook.upsert', name, next, catalog);
      return !catalog.names.includes(name);
    },
    replaceWorldbook: async (name, entries) => {
      check();
      resourceName(name);
      const next = worldbookEntries(entries), catalog = await worldbookCatalog();
      if (!catalog.names.includes(name)) fail('not_found');
      await writeWorldbook('worldbook.upsert', name, next, catalog);
    },
    updateWorldbookWith: async (name, updater) => {
      if (typeof updater !== 'function') fail('invalid');
      const current = await readWorldbookForWrite(name);
      const next = worldbookEntries(await updater(clone(current.entries)));
      await writeWorldbook('worldbook.upsert', name, next, current.catalog);
      return clone(next);
    },
    deleteWorldbook: async name => {
      check();
      resourceName(name);
      const catalog = await worldbookCatalog();
      const result = await request('worldbook.delete', {name, expectedCatalogRevision: catalog.catalogRevision});
      if (typeof result !== 'boolean') fail('invalid_response');
      return result;
    },
    createWorldbookEntries: async (name, entries) => {
      const added = worldbookEntries(entries), current = await readWorldbookForWrite(name);
      const reserved = new Set(current.entries.map(entry => entry.uid));
      let nextUid = 0;
      const newEntries = added.map(entry => {
        while (reserved.has(nextUid)) nextUid++;
        const uid = nextUid++;
        reserved.add(uid);
        return {...entry, uid};
      });
      const worldbook = [...current.entries, ...newEntries];
      await writeWorldbook('worldbook.upsert', name, worldbook, current.catalog);
      return {worldbook: clone(worldbook), new_entries: clone(newEntries)};
    },
    deleteWorldbookEntries: async (name, predicate) => {
      if (typeof predicate !== 'function') fail('invalid');
      const current = await readWorldbookForWrite(name), worldbook = [], deletedEntries = [];
      for (const entry of current.entries) {
        const remove = predicate(clone(entry));
        if (typeof remove !== 'boolean') fail('invalid');
        (remove ? deletedEntries : worldbook).push(entry);
      }
      if (deletedEntries.length) await writeWorldbook('worldbook.upsert', name, worldbook, current.catalog);
      return {worldbook: clone(worldbook), deleted_entries: clone(deletedEntries)};
    },
    rebindChatWorldbook: async (chat = 'current', name) => {
      currentScope(chat);
      await request('worldbook.bindChat', {name});
    },
    getTavernRegexes: async (...args) => {
      check();
      if (args.length > 1) fail('invalid');
      const option = regexOptions(args[0], true);
      const snapshot = await regexSnapshot();
      return outputRegexes(snapshot.rules, option.legacy)
        .filter(rule => option.enableState === 'all' || rule.enabled === (option.enableState === 'enabled'));
    },
    isCharacterTavernRegexesEnabled: (...args) => {
      check();
      if (args.length) fail('invalid');
      return false;
    },
    replaceTavernRegexes: async (...args) => {
      check();
      if (args.length < 1 || args.length > 2) fail('invalid');
      regexOptions(args[1]);
      const rules = tavernRegexes(args[0]), snapshot = await regexSnapshot(true);
      await regexSdk.replace(inputRegexes(rules, snapshot), snapshot.revision);
      check();
    },
    updateTavernRegexesWith: async (...args) => {
      check();
      if (args.length < 1 || args.length > 2 || typeof args[0] !== 'function') fail('invalid');
      const option = regexOptions(args[1]), snapshot = await regexSnapshot(true);
      const next = await args[0](outputRegexes(snapshot.rules, option.legacy));
      check();
      const rules = inputRegexes(tavernRegexes(next), snapshot);
      await regexSdk.replace(rules, snapshot.revision);
      check();
      return outputRegexes(rules, option.legacy);
    },
    formatAsDisplayedMessage: formatDisplayedMessage,
    formatAsTavernRegexedString: formatTavernRegex,
    substitudeMacros: substituteMacros,
    substituteMacros,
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
    getChatHistoryBrief: (...args) => chatHistory(args, true),
    getChatHistoryDetail: (...args) => chatHistory(args, false),
    getChatMessages: async (...args) => {
      if (args.length < 1 || args.length > 2) fail('invalid');
      const options = exactOptions(args[1] === undefined ? {} : args[1], ['role', 'hide_state', 'include_swipes']);
      const role = options.role === undefined ? 'all' : options.role;
      const hideState = options.hide_state === undefined ? 'all' : options.hide_state;
      const includeSwipes = options.include_swipes === undefined ? false : options.include_swipes;
      if (!['all', 'system', 'assistant', 'user'].includes(role) ||
          !['all', 'hidden', 'unhidden'].includes(hideState) || typeof includeSwipes !== 'boolean') fail('invalid');
      const messages = await chatSnapshot(), bounds = queryRange(args[0], messages.length);
      if (!bounds) return [];
      const result = [];
      for (let index = bounds[0]; index <= bounds[1]; index++) {
        const message = messages[index];
        if (role !== 'all' && role !== message.role ||
            hideState === 'hidden' && !message.hidden || hideState === 'unhidden' && message.hidden) continue;
        result.push(outputMessage(message, index, includeSwipes));
      }
      return result;
    },
    getLastMessageId: async (...args) => {
      if (args.length) fail('invalid');
      return (await chatSnapshot()).length - 1;
    },
    setChatMessages: async (...args) => {
      if (args.length < 1 || args.length > 2) fail('invalid');
      const changes = messageList(args[0]), options = exactOptions(args[1] === undefined ? {} : args[1], ['refresh']);
      requireRefresh(options);
      const messages = await chatSnapshot('updateMessage'), seen = new Set();
      const updates = changes.map(patch => {
        record(patch);
        const index = messageIndex(patch.message_id, messages.length);
        if (seen.has(index)) fail('invalid');
        seen.add(index);
        return {message: messages[index], next: setMessagePatch(patch, messages[index])};
      });
      for (const update of updates) {
        await chatSdk.updateMessage(update.message.id, update.next);
        check();
      }
    },
    setChatMessage: async (...args) => {
      if (args.length < 2 || args.length > 3) fail('invalid');
      const fields = typeof args[0] === 'string' ? {message: args[0]} : record(args[0]);
      const options = exactOptions(args[2] === undefined ? {} : args[2], ['swipe_id', 'refresh']);
      const swipeId = options.swipe_id === undefined ? 'current' : options.swipe_id;
      if (swipeId !== 'current' && (!Number.isSafeInteger(swipeId) || swipeId < 0 || swipeId > 63)) fail('invalid');
      const refresh = options.refresh === undefined ? 'display_and_render_current' : options.refresh;
      if (!['none', 'display_current', 'display_and_render_current', 'all'].includes(refresh)) fail('invalid');
      if (refresh === 'none' || refresh === 'all') fail('unsupported');
      exactOptions(fields, ['message_id', 'message', 'role', 'is_hidden', 'swipe_id', 'swipes',
        'name', 'data', 'extra', 'swipes_data', 'swipes_info']);
      if (hasOwn(fields, 'message_id') && fields.message_id !== args[1] ||
          swipeId !== 'current' && hasOwn(fields, 'swipe_id') && fields.swipe_id !== swipeId) fail('invalid');
      const patch = {...fields, message_id: args[1]};
      if (swipeId !== 'current') patch.swipe_id = swipeId;
      await api.setChatMessages([patch]);
    },
    createChatMessages: async (...args) => {
      if (args.length < 1 || args.length > 2) fail('invalid');
      const values = messageList(args[0]), options = exactOptions(args[1] === undefined ? {} : args[1], ['insert_before', 'insert_at', 'refresh']);
      requireRefresh(options);
      if (options.insert_before !== undefined && options.insert_at !== undefined &&
          options.insert_before !== options.insert_at) fail('invalid');
      const position = options.insert_before !== undefined ? options.insert_before
        : options.insert_at === undefined ? 'end' : options.insert_at;
      if (position !== 'end' && !Number.isSafeInteger(position)) fail('invalid');
      const messages = await chatSnapshot('insertMessage');
      const beforeIndex = position === 'end' ? messages.length : messageIndex(position, messages.length, true);
      const inserts = values.map(value => {
        exactOptions(value, ['role', 'is_hidden', 'message', 'name', 'data', 'extra']);
        if (hasOwn(value, 'name') || hasOwn(value, 'data') || hasOwn(value, 'extra')) fail('unsupported');
        if (Object.keys(value).some(key => !['role', 'is_hidden', 'message'].includes(key)) ||
            !['system', 'assistant', 'user'].includes(value.role) || typeof value.message !== 'string' ||
            value.message.length > 65536 || hasOwn(value, 'is_hidden') && typeof value.is_hidden !== 'boolean') fail('invalid');
        return {
          id: temporaryMessageId(), role: value.role, text: value.message,
          swipeIndex: 0, hidden: value.is_hidden ?? false, swipes: [value.message],
        };
      });
      for (let offset = inserts.length - 1; offset >= 0; offset--) {
        await chatSdk.insertMessage(inserts[offset], beforeIndex);
        check();
      }
    },
    deleteChatMessages: async (...args) => {
      if (args.length < 1 || args.length > 2) fail('invalid');
      const indices = messageList(args[0]), options = exactOptions(args[1] === undefined ? {} : args[1], ['refresh']);
      requireRefresh(options);
      const messages = await chatSnapshot('deleteMessage'), seen = new Set();
      const ids = indices.map(value => {
        const index = messageIndex(value, messages.length);
        if (seen.has(index)) fail('invalid');
        seen.add(index);
        return messages[index].id;
      });
      for (const id of ids) {
        await chatSdk.deleteMessage(id);
        check();
      }
    },
    rotateChatMessages: async (...args) => {
      if (args.length < 3 || args.length > 4) fail('invalid');
      const withOffset = typeof args[2] === 'object' && args[2] !== null;
      if (withOffset && args.length !== 3) fail('invalid');
      const options = exactOptions(withOffset ? args[2] : args[3] === undefined ? {} : args[3],
        withOffset ? ['by', 'refresh'] : ['refresh']);
      requireRefresh(options);
      if (withOffset && !Number.isSafeInteger(options.by)) fail('invalid');
      const messages = await chatSnapshot('deleteMessage', 'insertMessage');
      const begin = messageIndex(args[0], messages.length, true);
      const end = messageIndex(args[withOffset ? 1 : 2], messages.length, true);
      const middle = withOffset ? begin : messageIndex(args[1], messages.length, true);
      if (begin > middle || middle > end) fail('invalid');
      const length = end - begin;
      if (length < 2) return;
      const by = withOffset ? options.by : begin - middle;
      const offset = ((by % length) + length) % length;
      if (!offset) return;
      const selected = messages.slice(begin, end);
      const moved = [...selected.slice(length - offset), ...selected.slice(0, length - offset)];
      if (moved.some(message => message.toolCalls?.length || message.toolCallId != null ||
          message.toolName != null || message.providerParts?.length)) fail('unsupported');
      for (const message of selected) {
        await chatSdk.deleteMessage(message.id);
        check();
      }
      for (let offset = 0; offset < moved.length; offset++) {
        const message = moved[offset];
        await chatSdk.insertMessage(message, begin + offset);
        check();
      }
    },
    getScriptButtons: async () => {
      check();
      const raw = await window.Nyx.storage.get('script.buttons');
      const list = raw ? JSON.parse(raw) : [];
      return Array.isArray(list) ? list : [];
    },
    replaceScriptButtons: async (...args) => {
      check();
      if (args.length !== 1 || !Array.isArray(args[0]) || args[0].length > 64) fail('invalid');
      const list = args[0].map(item => {
        record(item);
        const name = textValue(item.name, 64);
        return {name, visible: item.visible !== false};
      });
      await window.Nyx.storage.set('script.buttons', JSON.stringify(list));
      return true;
    },
    appendScriptButtons: async (...args) => {
      check();
      if (args.length !== 1 || !Array.isArray(args[0])) fail('invalid');
      const current = await api.getScriptButtons();
      const names = new Set(current.map(item => item.name));
      const merged = [...current];
      for (const item of args[0]) {
        record(item);
        const name = textValue(item.name, 64);
        if (names.has(name)) continue;
        names.add(name);
        merged.push({name, visible: item.visible !== false});
      }
      if (merged.length > 64) fail('invalid');
      await window.Nyx.storage.set('script.buttons', JSON.stringify(merged));
      return true;
    },
    updateScriptButtonsWith: async (...args) => {
      check();
      if (args.length !== 1 || typeof args[0] !== 'function') fail('invalid');
      const next = args[0](await api.getScriptButtons());
      if (!Array.isArray(next)) fail('invalid');
      return api.replaceScriptButtons(next);
    },
    getAllEnabledScriptButtons: async () => (await api.getScriptButtons()).filter(item => item.visible !== false),
    eventOnButton: (...args) => {
      check();
      if (args.length < 1 || args.length > 2) fail('invalid');
      const callback = args.at(-1);
      if (typeof callback !== 'function') fail('invalid');
      buttonListeners.add(callback);
      return () => buttonListeners.delete(callback);
    },
    getButtonEvent: () => {
      check();
      return lastButtonEvent;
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
      const {type} = variableOptions(options);
      requireVariablesSdk('readScope');
      const values = await variablesSdk.readScope(type);
      check();
      return record(values);
    },
    getAllVariables: async (...args) => {
      check();
      if (args.length) fail('invalid');
      requireVariablesSdk('readScope');
      const scopes = ['global', 'character', 'chat'];
      if (Number.isSafeInteger(window.__nyxCardMessageIndex) && window.__nyxCardMessageIndex >= 0) scopes.push('message', 'swipe');
      let values = null;
      for (const scope of scopes) {
        let current;
        try { current = await variablesSdk.readScope(scope); }
        catch (error) {
          check();
          if (error?.code === 'not_found' || error?.code === 'resource_not_found') continue;
          throw error;
        }
        check();
        if (current != null) values = {...values, ...jsonRecord(current)};
      }
      return values;
    },
    registerMacroLike: async (...args) => {
      check();
      if (args.length !== 2 || typeof args[0] !== 'string' || typeof args[1] !== 'string') fail('invalid');
      await window.Nyx.macros.register(args[0], args[1]);
      return true;
    },
    unregisterMacroLike: async (...args) => {
      check();
      if (args.length !== 1 || typeof args[0] !== 'string') fail('invalid');
      await window.Nyx.macros.unregister(args[0]);
      return true;
    },
    registerVariableSchema: (...args) => {
      check();
      if (args.length !== 2) fail('invalid');
      const key = resourceName(args[0]);
      const schema = jsonRecord(args[1]);
      variableSchemas.set(key, schema);
      return true;
    },
    unregisterVariableSchema: (...args) => {
      check();
      if (args.length !== 1) fail('invalid');
      return variableSchemas.delete(resourceName(args[0]));
    },
    getVariableSchemas: () => {
      check();
      return Object.fromEntries(variableSchemas);
    },
    replaceVariables: async (values, options) => {
      check();
      record(values);
      const {type} = variableOptions(options);
      requireVariablesSdk('replaceScope');
      await variablesSdk.replaceScope(type, values);
      check();
      return true;
    },
    updateVariablesWith: async (...args) => {
      check();
      if (args.length < 1 || args.length > 2 || typeof args[0] !== 'function') fail('invalid');
      const option = variableOptions(args[1]);
      requireVariablesSdk('readScope', 'replaceScope');
      const current = await api.getVariables(option);
      check();
      const next = record(await args[0](clone(current)));
      check();
      await api.replaceVariables(next, option);
      return clone(next);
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
    getWorldbookNames: async () => worldbookNames(await request('worldbook.names')),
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
    getExtensionStatus: async (...args) => {
      check();
      if (args.length !== 1) fail('invalid');
      const id = resourceName(args[0]), items = await request('packages.list');
      if (items == null) return null;
      if (!Array.isArray(items)) fail('invalid');
      const matches = items.map(record).filter(item => item.id === id);
      if (matches.length > 1) fail('unsupported');
      return matches.length ? jsonRecord(matches[0]) : null;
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
    getAudioList: (...args) => {
      const type = audioArguments(args, 1);
      return withAudioStorage(async () => (await readAudioStore('audio.list'))?.[type] ?? null);
    },
    replaceAudioList: (...args) => {
      const type = audioArguments(args, 2);
      return changeAudioList(type, audioList(args[1]), true);
    },
    appendAudioList: (...args) => {
      const type = audioArguments(args, 2);
      return changeAudioList(type, audioList(args[1]), false);
    },
    getAudioSettings: (...args) => {
      const type = audioArguments(args, 1);
      return withAudioStorage(async () => (await readAudioStore('audio.settings'))?.[type] ?? null);
    },
    setAudioSettings: (...args) => {
      const type = audioArguments(args, 2);
      return setAudioSettings(type, audioSettings(args[1], true));
    },
    getCurrentAudio: (...args) => {
      const type = audioArguments(args, 1);
      if (selectedAudio?.type !== type || typeof selectedAudio.item.url !== 'string') return null;
      const element = audioElement;
      return {src: selectedAudio.item.url, title: selectedAudio.item.title,
        playing: !!element && !element.paused && !element.ended,
        progress: element && Number.isFinite(element.duration) && element.duration > 0 && Number.isFinite(element.currentTime)
          ? Math.max(0, Math.min(100, element.currentTime / element.duration * 100)) : 0};
    },
    playAudio: async (...args) => {
      const type = audioArguments(args, 2), item = audioItem(args[1]);
      if (typeof Audio !== 'function') fail('unsupported');
      const revision = ++audioRevision;
      audioIntent = type;
      const state = await withAudioStorage(async () => {
        const data = await readAudioStore('audio.list'), settings = await readAudioStore('audio.settings');
        if (!data || !settings) return null;
        const list = data[type] ?? [], previous = list.find(entry => entry.url === item.url || item.title && entry.title === item.title);
        if (!previous) {
          if (list.length >= 256) fail('invalid');
          await writeAudioStore('audio.list', {...data, [type]: [...list, item]});
        }
        return {item: previous ?? item, settings: settings[type] ?? {...defaultAudioSettings}};
      });
      return state ? startAudio(type, state.item, state.settings, revision) : false;
    },
    pauseAudio: (...args) => {
      const type = audioArguments(args, 1);
      if (audioIntent === type) audioRevision++;
      if (selectedAudio?.type !== type || !audioElement) return false;
      audioElement.pause();
      return true;
    },
    audioEnable: (...args) => {
      const type = audioArguments(args, 1, 2), enabled = args.length === 1 ? true : args[1];
      if (typeof enabled !== 'boolean') fail('invalid');
      return setAudioSettings(type, {enabled});
    },
    audioMode: (...args) => {
      const type = audioArguments(args, 2);
      if (!audioModes.includes(args[1])) fail('invalid');
      return setAudioSettings(type, {mode: args[1]});
    },
    audioSelect: async (...args) => {
      const type = audioArguments(args, 2), index = args[1];
      if (!Number.isSafeInteger(index) || index < 0 || index >= 256) fail('invalid');
      const revision = ++audioRevision;
      audioIntent = type;
      const state = await withAudioStorage(() => audioSelection(type));
      check();
      if (!state || !state.list[index] || revision !== audioRevision) return false;
      const playing = selectedAudio?.type === type && !!audioElement && !audioElement.paused && !audioElement.ended;
      const item = state.list[index];
      releaseAudio();
      selectedAudio = {type, item, settings: state.settings, revision};
      return playing ? startAudio(type, item, state.settings, revision) : true;
    },
    audioPlay: async (...args) => {
      const type = audioArguments(args, 1);
      if (selectedAudio?.type !== type) return false;
      if (typeof Audio !== 'function') fail('unsupported');
      const item = selectedAudio.item, revision = ++audioRevision;
      audioIntent = type;
      const state = await withAudioStorage(() => audioSelection(type));
      if (!state || !state.list.some(entry => entry.url === item.url)) return false;
      return startAudio(type, item, state.settings, revision);
    },
    audioImport: async (...args) => {
      const type = audioArguments(args, 2), value = args[1];
      if (typeof value !== 'string' || /^[a-z][a-z\d+.-]*:/i.test(value) && !/^[a-z]:[\\/]/i.test(value)) {
        const url = audioUrl(textValue(value, 1024 * 1024));
        return changeAudioList(type, [audioItem({url})], false);
      }
      try {
        const file = await request('file.read', {path: value}), bytes = file?.bytes;
        if (!Array.isArray(bytes) && !(bytes instanceof Uint8Array) || !bytes.length || bytes.length > audioFileLimit ||
            bytes.some(byte => !Number.isInteger(byte) || byte < 0 || byte > 255)) return false;
        const chunks = [];
        for (let offset = 0; offset < bytes.length; offset += 32768) {
          chunks.push(String.fromCharCode(...bytes.slice(offset, offset + 32768)));
        }
        const mimeType = typeof file.mimeType === 'string' && /^audio\/[a-z\d.+-]+$/i.test(file.mimeType)
          ? file.mimeType : 'audio/mpeg';
        const url = `data:${mimeType};base64,${btoa(chunks.join(''))}`;
        return await changeAudioList(type, [audioItem({url})], false);
      } catch (_) { return false; }
    },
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
  const missing = `getVariables getAllVariables replaceVariables insertOrAssignVariables insertVariables updateVariablesWith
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
updateScriptButtonsWith getButtonEvent eventOnButton getAllEnabledScriptButtons
getTavernFile uploadTavernFile deleteTavernFile`.trim().split(/\s+/);
  for (const name of missing) if (!(name in api)) api[name] = unsupported;
  api.getNyxCapabilities = () => { check(); return capabilities; };
  api.getNyxCapabilityDetails = (...args) => {
    check();
    if (args.length) fail('invalid');
    return capabilityDetails;
  };
  api.getNyxBridgeState = () => { check(); return Object.freeze({lifecycle: 'ready', capabilities}); };
  const capabilities = Object.freeze(Object.fromEntries(Object.keys(api).map(name =>
    [name, api[name] === unsupported || name === 'registerVariableSchema' ||
      name === 'getAllVariables' && typeof variablesSdk?.readScope !== 'function' ? 'unsupported' : 'partial'])));
  const capabilityDetails = Object.freeze(Object.fromEntries(Object.entries(capabilities).map(([name, status]) =>
    [name, Object.freeze({available: status !== 'unsupported', status})])));
  const nyx = Object.freeze({
    apiVersion: '1.0.0',
    resources: resourcesSdk,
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
    audioRevision++;
    releaseAudio();
    selectedAudio = null;
    author.dispose();
    window.removeEventListener('pagehide', close);
    window.removeEventListener('unload', close);
  };
  window.addEventListener('pagehide', close, {once: true});
  window.addEventListener('unload', close, {once: true});
}

export const helperBridgeScript = `;(${installHelper.toString()})(${installAuthorScope.toString()});`;
