// 在插件内双向映射酒馆资源 DTO，保留公开原文、稳定身份与 CAS 修订。
import {fail, own, object, isObject, keys, text, integer, documentBytes} from './protocol.js';

const copy = value => JSON.parse(JSON.stringify(value));
const bool = value => { if (typeof value !== 'boolean') fail('invalid'); return value; };
const choice = (value, values) => { if (!values.includes(value)) fail('invalid'); return value; };
const list = (value, max = 1000) => { if (!Array.isArray(value) || value.length > max) fail('invalid'); return value; };
const strings = (value, max = 64, length = 256) => list(value, max).map(item => text(item, length));
const parse = value => { try { return object(JSON.parse(value.replace(/^﻿/, ''))); } catch (_) { fail('invalid_response'); } };
const validId = value => typeof value === 'string' && /^[a-zA-Z0-9][a-zA-Z0-9_-]{0,95}$/.test(value);
const label = value => { text(value, 65536, false); if (/[\x00-\x1f\x7f]/.test(value)) fail('invalid'); return value; };
function freshId(wanted, used) {
  let id = validId(wanted) ? wanted : 'helper_prompt', index = 0;
  while (used.has(id)) id = `helper_prompt_${++index}`;
  used.add(id);
  return id;
}
export function characterFields(document) {
  object(document);
  if (document.format === 'nyxcard') return isObject(document.card) ? document.card : {};
  if (['chara_card_v2', 'chara_card_v3'].includes(document.spec)) return isObject(document.data) ? document.data : {};
  return document;
}
export function characterDto(document, details = {}) {
  const raw = characterFields(document);
  const result = {version: text(raw.character_version ?? ''), creator: text(raw.creator ?? ''),
    creator_notes: text(raw.creator_notes ?? raw.creatorcomment ?? ''), description: text(raw.description ?? ''),
    personality: text(raw.personality ?? ''), scenario: text(raw.scenario ?? ''),
    first_messages: raw.first_messages != null ? strings(raw.first_messages, 1000, 16 * 1024 * 1024)
      : [text(raw.first_mes ?? '', 16 * 1024 * 1024), ...strings(raw.alternate_greetings ?? [], 1000, 16 * 1024 * 1024)],
    extensions: copy(raw.extensions ?? {})};
  if (raw.avatar != null) result.avatar = raw.avatar;
  if (raw.avatarPath != null || details.avatarPath != null) result.avatar_path = details.avatarPath ?? raw.avatarPath;
  if (own(details, 'worldbook')) result.worldbook = details.worldbook;
  if (own(raw, 'name')) result.name = raw.name;
  if (Array.isArray(result.extensions.regex_scripts)) result.extensions.regex_scripts = result.extensions.regex_scripts.map(regexFromSource);
  return result;
}
export function avatarBytes(value) {
  if (value instanceof Uint8Array) {
    if (!value.length) fail('invalid');
    return value;
  }
  if (Array.isArray(value)) {
    if (!value.length || value.some(byte => !Number.isInteger(byte) || byte < 0 || byte > 255)) fail('invalid');
    return new Uint8Array(value);
  }
  if (typeof value === 'string') {
    if (!/^data:/i.test(value)) return null;
    const match = /^data:image\/(?:png|jpeg|jpg|webp);base64,([A-Za-z0-9+/=\s]+)$/i.exec(value);
    if (!match) fail('invalid');
    const cleaned = match[1].replace(/\s+/g, '');
    if (!cleaned) fail('limit');
    let binary;
    try { binary = globalThis.atob(cleaned); } catch (_) { fail('invalid'); }
    if (!binary.length) fail('limit');
    const bytes = new Uint8Array(binary.length);
    for (let index = 0; index < binary.length; index++) bytes[index] = binary.charCodeAt(index);
    return bytes;
  }
  fail('invalid');
}
export function characterPortraitBytes(document, dto, details = {}) {
  if (!own(dto, 'avatar')) return null;
  const raw = document ? characterFields(document) : {};
  const existingPath = details.avatarPath ?? raw.avatarPath ?? null;
  if (dto.avatar === raw.avatar || (existingPath != null && dto.avatar === existingPath)) return null;
  if (dto.avatar == null) {
    if (raw.avatar == null && existingPath == null) return null;
    fail('unavailable');
  }
  const bytes = avatarBytes(dto.avatar);
  if (!bytes) fail('unavailable');
  return bytes;
}
export function characterInput(document, dto, details = {}) {
  keys(dto, ['name', 'avatar', 'avatar_path', 'version', 'creator', 'creator_notes', 'description', 'personality', 'scenario',
    'first_messages', 'worldbook', 'extensions']);
  const result = copy(document), raw = characterFields(result);
  const existingPath = details.avatarPath ?? raw.avatarPath ?? null;
  if (own(dto, 'avatar_path') && dto.avatar_path !== existingPath) fail('unavailable');
  if (own(dto, 'avatar') && dto.avatar !== raw.avatar && (existingPath == null || dto.avatar !== existingPath)) {
    if (dto.avatar == null) {
      if (raw.avatar != null || existingPath != null) fail('unavailable');
    } else if (!avatarBytes(dto.avatar)) {
      fail('unavailable');
    }
  }
  const names = {version: 'character_version', creator: 'creator', creator_notes: 'creator_notes',
    name: 'name', description: 'description', personality: 'personality', scenario: 'scenario'};
  for (const [field, target] of Object.entries(names)) if (own(dto, field)) {
    raw[target] = text(dto[field], 16 * 1024 * 1024);
    if (raw !== result && own(result, target)) result[target] = raw[target];
  }
  if (own(dto, 'first_messages')) {
    const messages = strings(dto.first_messages, 1000, 16 * 1024 * 1024);
    raw.first_mes = messages[0] ?? '';
    raw.alternate_greetings = messages.slice(1);
    for (const field of ['first_mes', 'alternate_greetings']) if (raw !== result && own(result, field)) result[field] = raw[field];
  }
  if (own(dto, 'extensions')) {
    const extensions = copy(object(dto.extensions));
    if (own(extensions, 'regex_scripts')) extensions.regex_scripts = list(extensions.regex_scripts, 128)
      .map(item => regexToSource(item, (raw.extensions?.regex_scripts ?? []).find(previous => previous.id === item.id)));
    raw.extensions = {...raw.extensions, ...extensions};
  }
  return result;
}
export function personaDto(raw) {
  if (raw == null) return null;
  object(raw);
  const position = {inPrompt: 0, atDepth: 4, none: 9}[raw.placement], role = {system: 0, user: 1, assistant: 2}[raw.role];
  if (position === undefined || role === undefined) fail('invalid_response');
  return {id: raw.id, avatar_id: raw.avatarId,
    ...(raw.avatarPath != null ? {avatar_path: raw.avatarPath} : {}),
    name: raw.name, description: raw.description,
    title: raw.title ?? '', lorebook: raw.lorebook ?? null,
    connections: Array.isArray(raw.connections) ? copy(raw.connections) : [],
    position, depth: raw.depth, role, is_default: raw.isDefault === true};
}
export async function resolvePersonaAvatar(context, raw, existing = null) {
  if (!own(raw, 'avatar')) return raw;
  const value = raw.avatar;
  const next = {...raw};
  delete next.avatar;
  if (value === null) {
    if (own(raw, 'avatar_id') && raw.avatar_id !== null) fail('invalid');
    next.avatar_id = null;
    return next;
  }
  if (typeof value === 'string' && !/^data:/i.test(value)) {
    if (existing && (value === existing.avatarId || value === existing.avatarPath)) return next;
    fail('unavailable');
  }
  const bytes = avatarBytes(value);
  if (!bytes) fail('invalid');
  const avatarId = await context.call('personas.importAvatar', {bytes});
  if (typeof avatarId !== 'string' || !avatarId) fail('invalid_response');
  if (own(raw, 'avatar_id') && raw.avatar_id != null && raw.avatar_id !== avatarId) fail('invalid');
  next.avatar_id = avatarId;
  return next;
}
export function personaInput(name, raw, existing = null) {
  keys(raw, ['id', 'name', 'avatar', 'avatar_id', 'avatar_path', 'description', 'title', 'lorebook', 'connections', 'position', 'depth', 'role', 'is_default']);
  if (own(raw, 'avatar_path') && raw.avatar_path !== (existing?.avatarPath ?? null)) fail('unavailable');
  const result = {name: text(raw.name ?? name, 96, false)};
  if (own(raw, 'description')) result.description = text(raw.description);
  if (own(raw, 'avatar_id')) result.avatarId = raw.avatar_id == null ? null : text(raw.avatar_id, 256, false);
  if (own(raw, 'title')) result.title = raw.title == null ? '' : text(raw.title, 256);
  if (own(raw, 'lorebook')) result.lorebook = raw.lorebook == null ? null : text(raw.lorebook, 256);
  if (own(raw, 'connections')) {
    result.connections = list(raw.connections, 128).map(item => {
      const entry = keys(object(item), ['type', 'id']);
      return {type: choice(entry.type, ['character', 'group']), id: text(entry.id, 256, false)};
    });
  }
  if (own(raw, 'position')) result.placement = {0: 'inPrompt', 4: 'atDepth', 9: 'none'}[choice(raw.position, [0, 4, 9])];
  if (own(raw, 'role')) result.role = {0: 'system', 1: 'user', 2: 'assistant'}[choice(raw.role, [0, 1, 2])];
  if (own(raw, 'depth')) result.depth = integer(raw.depth, 0, 999);
  if (own(raw, 'is_default')) result.isDefault = bool(raw.is_default);
  return result;
}

const slots = {main: 'main', loreBefore: 'worldInfoBefore', persona: 'personaDescription',
  description: 'charDescription', personality: 'charPersonality', scenario: 'scenario',
  loreAfter: 'worldInfoAfter', examples: 'dialogueExamples', history: 'chatHistory', postHistory: 'jailbreak'};
const slotById = Object.fromEntries(Object.entries(slots).map(([key, value]) => [value, key]));
const systems = ['main', 'nsfw', 'jailbreak', 'enhanceDefinitions'];
const placeholders = Object.values(slots).filter(id => !systems.includes(id));
const samplingNames = {temperature: 'temperature', topP: 'top_p', frequencyPenalty: 'frequency_penalty',
  presencePenalty: 'presence_penalty', maxTokens: 'max_completion_tokens', topK: 'top_k',
  minP: 'min_p', repetitionPenalty: 'repetition_penalty', seed: 'seed', stop: 'stopping_strings'};
const sourceSettings = {max_context: 'openai_max_context', max_completion_tokens: 'openai_max_tokens',
  reply_count: 'n', should_stream: 'stream_openai', character_name_prefix: 'names_behavior',
  wrap_user_messages_in_quotes: 'wrap_in_quotes'};
const settingNames = [...Object.values(samplingNames), 'max_context', 'new_chat_prompt', 'new_example_chat_prompt',
  'squash_system_messages', 'reply_count', 'should_stream', 'top_a', 'reasoning_effort', 'request_thoughts',
  'request_images', 'enable_function_calling', 'enable_web_search', 'allow_sending_images', 'allow_sending_videos',
  'character_name_prefix', 'wrap_user_messages_in_quotes'];
function selectedOrder(root, characterId) {
  const orders = list(root.prompt_order ?? [], 1000);
  for (const owner of [characterId, '100001', '100000']) {
    if (owner == null) continue;
    const found = orders.find(item => String(item.character_id) === String(owner));
    if (found) return found;
  }
  return null;
}
function sourcePrompt(raw, enabled = false) {
  const id = text(raw.identifier, 65536, false);
  const result = {id, name: raw.name ?? id, enabled, role: raw.role ?? 'system'};
  if (!placeholders.includes(id)) result.content = raw.content ?? '';
  if (!systems.includes(id)) result.position = raw.injection_position === 1
    ? {type: 'in_chat', depth: raw.injection_depth ?? 4, order: raw.injection_order ?? 100} : {type: 'relative'};
  const extra = {...raw};
  for (const key of ['identifier', 'name', 'role', 'content', 'injection_position', 'injection_depth', 'injection_order']) delete extra[key];
  if (Object.keys(extra).length) result.extra = extra;
  return result;
}
// 重建归档的投影顺序，用 promptIds 找回不满足原生 ID 语法的原始标识。
function sourceProjection(root, source) {
  const definitions = new Map(), duplicate = new Set();
  for (const raw of root.prompts ?? []) if (typeof raw?.identifier === 'string') {
    if (definitions.has(raw.identifier)) duplicate.add(raw.identifier); else definitions.set(raw.identifier, raw);
  }
  const order = selectedOrder(root, source.characterId), ordered = [], placed = new Set();
  for (const item of order?.order ?? []) if (!placed.has(item.identifier)) { placed.add(item.identifier); ordered.push(item.identifier); }
  for (const id of definitions.keys()) if (!placed.has(id)) ordered.push(id);
  const supported = ordered.filter(id => {
    const raw = definitions.get(id), slot = slotById[id];
    if (slot === 'history') return true;
    if (!slot && (!raw || raw.marker === true || raw.system_prompt === true)) return false;
    if (duplicate.has(id)) return false;
    if (raw?.injection_position != null && ![0, 1].includes(raw.injection_position)) return false;
    if (raw?.injection_position === 1 && ['examples', 'history'].includes(slot)) return false;
    if (raw?.role != null && !['system', 'user', 'assistant'].includes(raw.role)) return false;
    if (raw?.content != null && typeof raw.content !== 'string') return false;
    if (placeholders.includes(id) && raw?.content) return false;
    if (systems.includes(id) && raw?.marker === true) return false;
    if (['injection_depth', 'injection_order'].some(key => raw?.[key] != null &&
      (!Number.isInteger(raw[key]) || raw[key] < 0 || raw[key] > (key === 'injection_depth' ? 999 : 9999)))) return false;
    if (['forbid_overrides', 'marker', 'system_prompt'].some(key => raw?.[key] != null && typeof raw[key] !== 'boolean')) return false;
    const triggers = raw?.injection_trigger;
    return triggers == null || Array.isArray(triggers) && (triggers.length === 0 ||
      triggers.some(mode => (source.bindingVersion === 'generationModes'
        ? ['normal', 'regenerate', 'continue', 'impersonate'] : ['normal']).includes(mode)));
  });
  if (!supported.includes('chatHistory')) {
    const closing = supported.indexOf('jailbreak');
    supported.splice(closing < 0 ? supported.length : closing, 0, 'chatHistory');
  }
  if (source.promptIds != null && source.promptIds.length !== supported.length) fail('invalid_response');
  return {definitions, order, supported,
    identifiers: new Map((source.promptIds ?? supported).map((id, index) => [id, supported[index]]))};
}
export function presetDto(document) {
  if (!document) fail('unavailable');
  const raw = object(document.content), source = raw.sourceArchive ?? raw.stSource;
  const root = source ? parse(source.document) : null;
  const projection = source ? sourceProjection(root, source) : null;
  const settings = {};
  for (const key of settingNames) if (root && own(root, sourceSettings[key] ?? key)) settings[key] = copy(root[sourceSettings[key] ?? key]);
  if (typeof settings.character_name_prefix === 'number') {
    const prefix = ['none', 'default', 'content', 'completion'][settings.character_name_prefix];
    if (prefix === undefined) delete settings.character_name_prefix; else settings.character_name_prefix = prefix;
  }
  for (const [sourceName, target] of Object.entries(samplingNames)) {
    const value = {...raw.sampling, ...raw.samplingExtra}[sourceName];
    if (value != null) settings[target] = copy(value);
  }
  if (raw.contextTokens != null) settings.max_context = raw.contextTokens;
  settings.new_chat_prompt = raw.newChatPrompt;
  settings.new_example_chat_prompt = raw.newExampleChatPrompt;
  settings.squash_system_messages = raw.squashSystemMessages;
  const used = new Set(), active = [], unused = [];
  const orderIds = new Set((projection?.order?.order ?? []).map(item => item.identifier));
  for (const prompt of raw.prompts) {
    const id = projection?.identifiers.get(prompt.id) ?? slots[prompt.slot] ?? prompt.id;
    used.add(id);
    const original = projection?.definitions.get(id), dto = original ? sourcePrompt(original) : {id};
    Object.assign(dto, {name: prompt.name, enabled: prompt.enabled, role: prompt.role});
    if (!placeholders.includes(id)) dto.content = prompt.content;
    if (!systems.includes(id)) dto.position = prompt.depth == null ? {type: 'relative'}
      : {type: 'in_chat', depth: prompt.depth, order: prompt.order};
    dto.extra = {...dto.extra, forbid_overrides: !prompt.cardOverride, nyx_id: prompt.id};
    (projection && !orderIds.has(id) && id !== 'chatHistory' ? unused : active).push(dto);
  }
  for (const [id, definition] of projection?.definitions ?? []) if (!used.has(id)) {
    const supported = !projection || projection.supported.includes(id);
    const enabled = projection.order?.order?.find(item => item.identifier === id)?.enabled !== false;
    (supported && orderIds.has(id) ? active : unused).push(sourcePrompt(definition, supported && orderIds.has(id) && enabled));
  }
  return {id: raw.id, name: raw.name, settings, prompts: active, prompts_unused: unused,
    extensions: copy(root?.extensions ?? {})};
}
function promptDocument(dto, previous = {}) {
  keys(dto, ['id', 'name', 'enabled', 'role', 'content', 'position', 'extra']);
  const id = text(dto.id, 65536, false), extra = object(dto.extra ?? {});
  const raw = {...previous, ...extra, identifier: id, name: label(dto.name),
    role: choice(dto.role, ['system', 'user', 'assistant']), content: text(dto.content ?? '', 32768),
    system_prompt: !!slotById[id], marker: placeholders.includes(id)};
  delete raw.nyx_id;
  bool(dto.enabled);
  if (placeholders.includes(id) && raw.content) fail('invalid');
  raw.forbid_overrides = bool(extra.forbid_overrides ?? false);
  if (dto.position != null) {
    const position = keys(dto.position, ['type', 'depth', 'order']);
    choice(position.type, ['relative', 'in_chat']);
    raw.injection_position = position.type === 'in_chat' ? 1 : 0;
    if (position.type === 'in_chat') {
      raw.injection_depth = integer(position.depth, 0, 999);
      raw.injection_order = integer(position.order, 0, 9999);
    } else { delete raw.injection_depth; raw.injection_order = previous.injection_order ?? 100; }
  } else raw.injection_position = 0;
  return raw;
}
export function presetInput(dto, original) {
  keys(dto, ['id', 'name', 'settings', 'prompts', 'prompts_unused', 'extensions']);
  const before = original ? presetDto({content: original}) : null;
  const input = {...before, ...dto, settings: {...before?.settings, ...dto.settings}};
  if (!original && !own(dto, 'prompts')) {
    if (Object.keys(dto).some(key => !['id', 'name'].includes(key))) fail('invalid');
    return own(dto, 'name') ? {name: label(dto.name)} : {};
  }
  const source = original?.sourceArchive ?? original?.stSource;
  const root = source ? parse(source.document) : {prompts: [], prompt_order: []};
  const old = new Map(root.prompts.filter(value => typeof value?.identifier === 'string').map(value => [value.identifier, value]));
  const previousProjection = source ? sourceProjection(root, source) : null;
  const sourceIdentifier = prompt => previousProjection?.identifiers.get(prompt.id) ?? prompt.id;
  const active = list(input.prompts, 256), unused = list(input.prompts_unused ?? [], 256), ids = new Set();
  const activeSourceIds = active.map(prompt => sourceIdentifier(prompt));
  const unusedSourceIds = unused.map(prompt => sourceIdentifier(prompt));
  const definitions = [...active, ...unused].map((prompt, index) => {
    const identifier = index < active.length ? activeSourceIds[index] : unusedSourceIds[index - active.length];
    if (ids.has(identifier)) fail('invalid'); ids.add(identifier);
    return promptDocument({...prompt, id: identifier}, old.get(identifier));
  });
  const previousIds = new Map();
  for (const prompt of original?.prompts ?? []) previousIds.set(sourceIdentifier(prompt), prompt.id);
  const owner = selectedOrder(root, source?.characterId), targetOwner = source?.characterId ?? owner?.character_id ?? 100001;
  const orders = copy(root.prompt_order ?? []), target = orders.find(item => String(item.character_id) === String(targetOwner));
  const nextOrder = { ...owner, character_id: targetOwner, order: activeSourceIds.map((identifier, index) => ({
    ...(owner?.order ?? []).find(item => item.identifier === identifier), identifier, enabled: active[index].enabled}))};
  if (target) orders[orders.indexOf(target)] = nextOrder; else orders.push(nextOrder);
  // 其他角色顺序仍引用的定义留在归档，不能因当前角色删条目而丢失。
  const referenced = new Set(orders.filter(item => String(item.character_id) !== String(targetOwner)).flatMap(item => item.order.map(row => row.identifier)));
  root.prompts = [...definitions, ...root.prompts.filter(raw => !ids.has(raw.identifier) && (referenced.has(raw.identifier) || typeof raw.identifier !== 'string'))];
  root.prompt_order = orders;
  const settings = keys(input.settings ?? {}, [...settingNames, 'stop']);
  for (const [key, value] of Object.entries(settings)) {
    const targetKey = sourceSettings[key] ?? (key === 'stop' ? 'stopping_strings' : key);
    root[targetKey] = key === 'character_name_prefix' ? ['none', 'default', 'content', 'completion'].indexOf(value) : copy(value);
    if (key === 'character_name_prefix' && root[targetKey] < 0) fail('invalid');
  }
  if (own(input, 'extensions')) root.extensions = copy(object(input.extensions));
  const used = new Set(), prompts = [];
  const temporarySource = {characterId: source?.characterId ?? null, bindingVersion: 'generationModes'};
  const projection = source ? sourceProjection(root, temporarySource) : null;
  const nativeIdentifiers = source ? projection.supported : [...activeSourceIds, ...unusedSourceIds];
  for (const identifier of nativeIdentifiers) {
    const index = activeSourceIds.indexOf(identifier), unusedIndex = unusedSourceIds.indexOf(identifier);
    const dtoPrompt = index >= 0 ? active[index] : unusedIndex >= 0 ? unused[unusedIndex] : null;
    const raw = projection?.definitions.get(identifier) ?? (dtoPrompt ? promptDocument({...dtoPrompt, id: identifier}, old.get(identifier)) : {identifier, name: identifier});
    const slot = slotById[identifier] ?? null;
    const id = freshId(previousIds.get(identifier) ?? identifier, used);
    const activePrompt = index >= 0 ? active[index] : null;
    const prompt = {id, name: raw.name ?? identifier, slot, role: raw.role ?? 'system', content: placeholders.includes(identifier) ? '' : raw.content ?? '',
      enabled: identifier === 'chatHistory' || !!activePrompt?.enabled,
      depth: raw.injection_position === 1 ? raw.injection_depth ?? 4 : null,
      order: raw.injection_order ?? 100, cardOverride: raw.forbid_overrides !== true};
    if (raw.injection_trigger?.length && identifier !== 'chatHistory') {
      const modes = {normal: 'normal', regenerate: 'regenerate', continue: 'continueReply', impersonate: 'impersonate'};
      const triggers = [...new Set(strings(raw.injection_trigger).filter(mode => own(modes, mode)).map(mode => modes[mode]))];
      if (triggers.length) prompt.generationTriggers = triggers;
    }
    if (dtoPrompt?.enabled === false && identifier === 'chatHistory') fail('invalid');
    prompts.push(prompt);
  }
  if (!prompts.some(prompt => prompt.slot === 'history' && prompt.enabled)) fail('invalid');
  const sampling = {...original?.sampling}, extra = {...original?.samplingExtra};
  for (const [target, key] of Object.entries(samplingNames)) if (own(settings, key) || key === 'stopping_strings' && own(settings, 'stop')) {
    let value = settings[key] ?? settings.stop;
    if (target === 'stop') value = strings(value, 32, 256);
    else if (typeof value !== 'number' || !Number.isFinite(value)) fail('invalid');
    if (target === 'seed' && value === -1) value = null;
    if (['topK', 'minP', 'repetitionPenalty', 'seed', 'stop'].includes(target)) {
      if (value == null) delete extra[target]; else extra[target] = value;
    } else sampling[target] = value;
  }
  for (const key of ['temperature', 'topP', 'frequencyPenalty', 'presencePenalty', 'maxTokens']) if (!own(sampling, key)) sampling[key] = null;
  const patch = {prompts, sampling,
    contextTokens: settings.max_context ?? original?.contextTokens ?? null,
    newChatPrompt: text(settings.new_chat_prompt ?? original?.newChatPrompt ?? '', 512),
    newExampleChatPrompt: text(settings.new_example_chat_prompt ?? original?.newExampleChatPrompt ?? '', 512),
    squashSystemMessages: bool(settings.squash_system_messages ?? original?.squashSystemMessages ?? true)};
  if (Object.keys(extra).length) patch.samplingExtra = extra;
  const preserved = Object.fromEntries(Object.entries(original ?? {}).filter(([key]) => !['id', 'revision'].includes(key)));
  if (!Object.keys(extra).length) delete preserved.samplingExtra;
  Object.assign(preserved, patch);
  if (own(dto, 'name')) preserved.name = label(dto.name);
  if (source) {
    preserved.sourceArchive = {document: JSON.stringify(root), ...temporarySource, promptIds: prompts.map(prompt => prompt.id)};
    delete preserved.stSource;
    sourceProjection(root, preserved.sourceArchive);
  } else {
    delete preserved.sourceArchive;
    delete preserved.stSource;
  }
  return preserved;
}

function worldbookUids(entries) {
  const used = new Set();
  const ids = entries.map(entry => {
    const compatibility = entry.compatibility ?? {}, raw = compatibility.document ? parse(compatibility.document) : {};
    const key = compatibility.sourceKey;
    const uid = raw.uid ?? raw.id ?? (typeof key === 'string' && /^\d+$/.test(key) ? Number(key) : null);
    if (uid == null) return null;
    integer(uid);
    if (used.has(uid)) fail('conflict');
    used.add(uid);
    return uid;
  });
  let next = 0;
  return ids.map(uid => {
    if (uid != null) return uid;
    while (used.has(next)) next++;
    used.add(next);
    return next++;
  });
}
const positionNames = {beforeCharacter: 'before_character_definition', afterCharacter: 'after_character_definition',
  examplesTop: 'before_example_messages', examplesBottom: 'after_example_messages', atDepth: 'at_depth'};
const externalPositions = {beforeAuthorNote: 'before_author_note', afterAuthorNote: 'after_author_note', outlet: 'outlet'};
const logicNames = {andAny: 'and_any', andAll: 'and_all', notAny: 'not_any', notAll: 'not_all'};
const reverse = value => Object.fromEntries(Object.entries(value).map(([key, item]) => [item, key]));
export function worldbookDto(document) {
  const book = object(document.content), uids = worldbookUids(book.entries);
  return book.entries.map((entry, index) => {
    const compatibility = entry.compatibility ?? {}, source = compatibility.document ? parse(compatibility.document) : {};
    const position = compatibility.position == null ? positionNames[entry.position] : externalPositions[compatibility.position];
    if (!position) fail('unavailable');
    const extra = {...source};
    for (const field of ['uid', 'id', 'comment', 'name', 'disable', 'enabled', 'key', 'keys', 'keysecondary',
      'secondary_keys', 'constant', 'selective', 'selectiveLogic', 'scanDepth', 'position', 'depth', 'role', 'order',
      'content', 'probability', 'useProbability', 'excludeRecursion', 'preventRecursion', 'delayUntilRecursion',
      'sticky', 'cooldown', 'delay', 'vectorized']) delete extra[field];
    Object.assign(extra, {caseSensitive: entry.caseSensitive, matchWholeWords: entry.matchWholeWords,
      group: entry.group, groupOverride: entry.groupOverride, groupWeight: entry.groupWeight,
      useProbability: compatibility.useProbability !== false,
      ignoreBudget: entry.ignoreBudget, useGroupScoring: compatibility.useGroupScoring,
      automationId: compatibility.automationId, outletName: compatibility.outletName});
    return {uid: uids[index], name: entry.name, enabled: entry.enabled,
      strategy: {type: entry.constant ? 'constant' : compatibility.vectorized ? 'vectorized' : 'selective',
        keys: entry.keys, keys_secondary: {logic: logicNames[entry.logic], keys: entry.secondaryKeys},
        scan_depth: entry.scanDepth ?? 'same_as_global'},
      position: {type: position, role: entry.role, depth: entry.depth, order: entry.order},
      content: entry.content, probability: compatibility.useProbability !== false ? entry.probability : 100,
      recursion: {prevent_incoming: entry.excludeRecursion, prevent_outgoing: entry.preventRecursion,
        delay_until: entry.delayUntilRecursion ? compatibility.recursionDelayLevel ?? 1 : null},
      effect: {sticky: entry.sticky > 0 ? entry.sticky : null, cooldown: entry.cooldown > 0 ? entry.cooldown : null,
        delay: entry.delay > 0 ? entry.delay : null}, extra};
  });
}
function blankWorldbookEntry(id) {
  return {id, name: '', keys: [], secondaryKeys: [], logic: 'andAny', content: '', constant: false,
    enabled: true, order: 100, position: 'beforeCharacter', depth: 4, role: 'system', probability: 100,
    caseSensitive: null, matchWholeWords: null, scanDepth: null, excludeRecursion: false, preventRecursion: false,
    delayUntilRecursion: false, sticky: null, cooldown: null, delay: null, ignoreBudget: false,
    group: '', groupOverride: false, groupWeight: 100,
    compatibility: {document: null, sourceKey: null, position: null, recursionDelayLevel: null,
      useProbability: true, matchSources: [], automationId: '', vectorized: false, useGroupScoring: false,
      characterFilter: null, generationTypeFilter: false, triggers: [], outletName: '', outletNameExact: true}};
}
export function worldbookInput(entries, original = {entries: []}) {
  list(entries, 1000);
  const previousUids = worldbookUids(original.entries), byUid = new Map(previousUids.map((uid, index) => [uid, original.entries[index]]));
  const assigned = new Set(), reserved = new Set([...previousUids, ...entries.filter(row => row.uid != null).map(row => integer(row.uid))]);
  const ids = new Set(original.entries.map(entry => entry.id));
  let nextUid = 0;
  return entries.map(dto => {
    keys(dto, ['uid', 'name', 'enabled', 'strategy', 'position', 'content', 'probability', 'recursion', 'effect', 'extra']);
    let uid = dto.uid;
    if (uid == null) { while (reserved.has(nextUid)) nextUid++; uid = nextUid++; reserved.add(uid); }
    if (assigned.has(uid)) fail('invalid'); assigned.add(uid);
    const previous = byUid.get(uid), raw = copy(previous ?? blankWorldbookEntry(freshId(`helper_entry_${uid}`, ids)));
    const compatibility = raw.compatibility;
    const source = compatibility.document ? parse(compatibility.document) : {};
    if (own(dto, 'name')) raw.name = text(dto.name, 65536);
    if (own(dto, 'content')) raw.content = text(dto.content, 32768);
    if (own(dto, 'enabled')) raw.enabled = bool(dto.enabled);
    if (own(dto, 'strategy')) {
      const strategy = keys(dto.strategy, ['type', 'keys', 'keys_secondary', 'scan_depth']);
      if (own(strategy, 'type')) {
        choice(strategy.type, ['constant', 'selective', 'vectorized']);
        raw.constant = strategy.type === 'constant'; compatibility.vectorized = strategy.type === 'vectorized';
      }
      if (own(strategy, 'keys')) raw.keys = strings(strategy.keys);
      if (own(strategy, 'keys_secondary')) {
        const secondary = keys(strategy.keys_secondary, ['logic', 'keys']);
        if (own(secondary, 'logic')) raw.logic = reverse(logicNames)[choice(secondary.logic, Object.values(logicNames))];
        if (own(secondary, 'keys')) raw.secondaryKeys = strings(secondary.keys);
      }
      if (own(strategy, 'scan_depth')) raw.scanDepth = strategy.scan_depth === 'same_as_global' ? null : integer(strategy.scan_depth, 0, 1000);
    }
    if (own(dto, 'position')) {
      const position = keys(dto.position, ['type', 'role', 'depth', 'order']);
      if (own(position, 'type')) {
        choice(position.type, [...Object.values(positionNames), ...Object.values(externalPositions)]);
        compatibility.position = reverse(externalPositions)[position.type] ?? null;
        raw.position = reverse(positionNames)[position.type] ?? 'beforeCharacter';
      }
      if (own(position, 'role')) raw.role = choice(position.role, ['system', 'assistant', 'user']);
      if (own(position, 'depth')) raw.depth = integer(position.depth, 0, 999);
      if (own(position, 'order')) raw.order = integer(position.order, 0, 99999);
    }
    if (own(dto, 'probability')) { raw.probability = integer(dto.probability, 0, 100); compatibility.useProbability = true; }
    if (own(dto, 'recursion')) {
      const recursion = keys(dto.recursion, ['prevent_incoming', 'prevent_outgoing', 'delay_until']);
      if (own(recursion, 'prevent_incoming')) raw.excludeRecursion = bool(recursion.prevent_incoming);
      if (own(recursion, 'prevent_outgoing')) raw.preventRecursion = bool(recursion.prevent_outgoing);
      if (own(recursion, 'delay_until')) {
        raw.delayUntilRecursion = recursion.delay_until != null;
        compatibility.recursionDelayLevel = recursion.delay_until == null ? null : integer(recursion.delay_until, 0, 10000);
      }
    }
    if (own(dto, 'effect')) for (const [field, value] of Object.entries(keys(dto.effect, ['sticky', 'cooldown', 'delay']))) {
      raw[field] = value == null ? null : integer(value, 0, 10000);
    }
    if (own(dto, 'extra')) {
      const extra = object(dto.extra);
      Object.assign(source, copy(extra));
      for (const field of ['caseSensitive', 'matchWholeWords']) if (own(extra, field)) raw[field] = extra[field] == null ? null : bool(extra[field]);
      for (const field of ['ignoreBudget', 'groupOverride']) if (own(extra, field)) raw[field] = bool(extra[field]);
      if (own(extra, 'group')) raw.group = text(extra.group);
      if (own(extra, 'groupWeight')) raw.groupWeight = integer(extra.groupWeight, 0, 10000);
      if (own(extra, 'useGroupScoring')) compatibility.useGroupScoring = bool(extra.useGroupScoring);
      for (const field of ['automationId', 'outletName']) if (own(extra, field)) compatibility[field] = text(extra[field]);
      if (own(extra, 'triggers')) { compatibility.triggers = strings(extra.triggers); compatibility.generationTypeFilter = compatibility.triggers.length > 0; }
    }
    const positionCode = compatibility.position == null
      ? {beforeCharacter: 0, afterCharacter: 1, atDepth: 4, examplesTop: 5, examplesBottom: 6}[raw.position]
      : {beforeAuthorNote: 2, afterAuthorNote: 3, outlet: 7}[compatibility.position];
    // 将标准字段同步回来源，未知字段和原卡的 extensions 仍原样保留。
    Object.assign(source, {uid, comment: raw.name, content: raw.content, disable: !raw.enabled,
      key: raw.keys, keysecondary: raw.secondaryKeys, constant: raw.constant, vectorized: compatibility.vectorized,
      selective: true, selectiveLogic: {andAny: 0, notAll: 1, notAny: 2, andAll: 3}[raw.logic],
      scanDepth: raw.scanDepth, position: positionCode, depth: raw.depth, order: raw.order,
      role: {system: 0, user: 1, assistant: 2}[raw.role], probability: raw.probability,
      useProbability: compatibility.useProbability, excludeRecursion: raw.excludeRecursion,
      preventRecursion: raw.preventRecursion, delayUntilRecursion: raw.delayUntilRecursion ? compatibility.recursionDelayLevel ?? 1 : false,
      sticky: raw.sticky, cooldown: raw.cooldown, delay: raw.delay});
    compatibility.document = JSON.stringify(source); compatibility.sourceKey ??= String(uid);
    return raw;
  });
}

const regexSources = {user_input: 'userInput', ai_output: 'aiOutput', slash_command: 'slashCommand', world_info: 'worldInfo', reasoning: 'reasoning'};
const regexCodes = {user_input: 1, ai_output: 2, slash_command: 3, world_info: 5, reasoning: 6};
export function regexDto(document) {
  const raw = object(document.content);
  return {id: raw.id, script_name: raw.name, enabled: raw.enabled, find_regex: raw.pattern,
    replace_string: raw.replacement, trim_strings: copy(raw.trim),
    source: Object.fromEntries(Object.entries(regexSources).map(([key, value]) => [key, raw.scriptPlacements.includes(value)])),
    destination: {display: ['display', 'displayAndPrompt'].includes(raw.scope), prompt: ['prompt', 'displayAndPrompt'].includes(raw.scope)},
    run_on_edit: raw.runOnEdit, min_depth: raw.minDepth, max_depth: raw.maxDepth};
}
export function regexFromSource(raw) {
  object(raw);
  if (own(raw, 'find_regex')) return copy(raw);
  if (typeof raw.id !== 'string' || !raw.id) fail('invalid_response');
  return {id: raw.id, script_name: text(raw.scriptName ?? raw.name, 65536, false), enabled: raw.disabled !== true,
    find_regex: text(raw.findRegex, 4096, false), replace_string: text(raw.replaceString ?? '', 512 * 1024),
    trim_strings: strings(raw.trimStrings ?? [], 32),
    source: Object.fromEntries(Object.entries(regexCodes).map(([key, code]) => [key, (raw.placement ?? []).includes(code)])),
    destination: {display: raw.markdownOnly === true, prompt: raw.promptOnly === true},
    run_on_edit: raw.runOnEdit !== false, min_depth: raw.minDepth ?? null, max_depth: raw.maxDepth ?? null};
}
export function regexToSource(dto, original = {}) {
  keys(dto, ['id', 'script_name', 'enabled', 'scope', 'find_regex', 'replace_string', 'trim_strings',
    'source', 'destination', 'run_on_edit', 'min_depth', 'max_depth']);
  const source = keys(dto.source, Object.keys(regexSources)), destination = keys(dto.destination, ['display', 'prompt']);
  for (const field of Object.keys(regexSources)) bool(source[field]);
  const min = dto.min_depth == null ? null : integer(dto.min_depth, 0, 9999), max = dto.max_depth == null ? null : integer(dto.max_depth, 0, 9999);
  if (min != null && max != null && min > max) fail('invalid');
  return {...copy(original), id: text(dto.id, 256, false), scriptName: label(dto.script_name), disabled: !bool(dto.enabled),
    findRegex: text(dto.find_regex, 4096, false), replaceString: text(dto.replace_string, 512 * 1024),
    trimStrings: strings(dto.trim_strings, 32), placement: Object.entries(regexCodes).filter(([key]) => source[key]).map(([, code]) => code),
    markdownOnly: bool(destination.display), promptOnly: bool(destination.prompt), runOnEdit: bool(dto.run_on_edit), minDepth: min, maxDepth: max};
}
export function regexInput(dto, original, type = 'global') {
  const archived = original?.scriptSource ? parse(original.scriptSource.document) : {};
  const source = regexToSource(dto, archived);
  const placements = Object.entries(regexSources).filter(([key]) => dto.source[key]).map(([, value]) => value);
  return {name: source.scriptName, pattern: source.findRegex, replacement: source.replaceString, trim: source.trimStrings,
    placements, scriptPlacements: placements, scriptType: original?.scriptType ?? type,
    scriptSource: {document: JSON.stringify(source), fallbackName: source.scriptName},
    scope: source.markdownOnly ? source.promptOnly ? 'displayAndPrompt' : 'display' : source.promptOnly ? 'prompt' : 'message',
    enabled: !source.disabled, runOnEdit: source.runOnEdit, literalReplacement: original?.literalReplacement ?? false,
    macros: original?.macros ?? 'none', minDepth: source.minDepth, maxDepth: source.maxDepth};
}

export function resourceExpected(document) {
  return {id: document.content.id, revision: document.content.revision,
    catalogRevision: document.catalogRevision, scope: document.scope};
}
export function assertExpected(document, expected) {
  object(expected);
  if (document.content.id !== expected.id || document.content.revision !== expected.revision ||
      document.catalogRevision !== expected.catalogRevision || expected.scope != null && document.scope !== expected.scope) fail('conflict');
}
export async function resourceByName(context, kind, name, scope = 'session', required = true) {
  text(name, 256, false);
  const rows = await context.call('resources.list', {kind, scope});
  const exact = rows.filter(item => item.id === name), matches = exact.length ? exact : rows.filter(item => item.name === name);
  let chosen = matches[0] ?? null;
  if (matches.length > 1) {
    chosen = null;
    if (kind === 'worldbook') {
      const [selection, bindings] = await Promise.all([
        context.document('resources.selection').catch(() => null),
        context.document('resources.bindings').catch(() => null),
      ]);
      const preferred = [];
      const pushId = id => { if (typeof id === 'string' && id && !preferred.includes(id)) preferred.push(id); };
      pushId(selection?.characterWorldbookId);
      for (const id of selection?.characterAdditionalWorldbookIds ?? []) pushId(id);
      for (const id of selection?.worldbookIds ?? []) pushId(id);
      for (const id of bindings?.defaultWorldbookIds ?? []) pushId(id);
      for (const id of preferred) {
        const hit = matches.find(item => item.id === id);
        if (hit) { chosen = hit; break; }
      }
    }
    if (!chosen) {
      console.error('[TavernHelper cas] duplicate kind=' + kind + ' name=' + name + ' scope=' + scope +
        ' ids=' + JSON.stringify(matches.map(item => item.id)));
      fail('conflict');
    }
  }
  if (!chosen) { if (required) fail('not_found'); return null; }
  const cache = context.resourceDocCache;
  const inflight = context.resourceDocInflight;
  const rev = chosen.revision;
  const cacheKey = rev != null ? `${kind}:${chosen.id}:${rev}` : null;
  if (cache && cacheKey) {
    const hit = cache.get(cacheKey);
    if (hit && hit.scope === scope) return hit;
  }
  const inflightKey = cacheKey ? `${scope}:${cacheKey}` : null;
  if (inflight && inflightKey && inflight.has(inflightKey)) {
    const shared = await inflight.get(inflightKey);
    if (!shared && required) fail('not_found');
    return shared;
  }
  const task = (async () => {
    const document = await context.document('resources.get', {kind, id: chosen.id, scope});
    if (document && cache && document.content?.revision != null) {
      const prefix = `${kind}:${chosen.id}:`;
      const storedKey = `${prefix}${document.content.revision}`;
      for (const existing of cache.keys()) {
        if (existing !== storedKey && existing.startsWith(prefix)) cache.delete(existing);
      }
      cache.set(storedKey, document);
    }
    return document;
  })();
  if (inflight && inflightKey) inflight.set(inflightKey, task);
  let document;
  try {
    document = await task;
  } finally {
    if (inflight && inflightKey && inflight.get(inflightKey) === task) inflight.delete(inflightKey);
  }
  if (!document && required) fail('not_found');
  return document;
}
export async function replaceWorldbook(context, name, entries, expected) {
  const document = await resourceByName(context, 'worldbook', name, expected?.scope ?? 'session');
  assertExpected(document, expected);
  return context.document('resources.update', {kind: 'worldbook', scope: document.scope, id: document.content.id,
    contentBytes: documentBytes({entries: worldbookInput(entries, document.content)}), expectedRevision: expected.revision,
    expectedCatalogRevision: expected.catalogRevision});
}
