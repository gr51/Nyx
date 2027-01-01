// 将酒馆 JSONL 转为通用消息草稿，并按稳定候选身份合并导出字段。
import {
  parseChatJson, jsonNode, jsonObject, jsonArray, field, scalar,
  renderJson, sameJson, mergeJson,
} from './chat_json.js';

const pluginId = 'nyx-tavern-format';
const maxText = 512 * 1024;
const maxBytes = 8 * 1024 * 1024;
const maxDraftBytes = 16 * 1024 * 1024;
const maxLineBytes = 2 * 1024 * 1024;
const maxLines = 4096;
const maxMessages = 2049;
const maxSwipes = 128;
const windowSize = 16;

function object(node) {
  return node?.kind === 'object';
}

function items(node) {
  return node?.kind === 'array' ? node.items : [];
}

function value(node, key) {
  return scalar(field(node, key));
}

function nullable(node, kind) {
  return node === undefined || node.kind === 'null' || node.kind === kind;
}

function messageText(text) {
  if (typeof text !== 'string' || text.includes('\0') || text.length > maxText) {
    throw new Error('invalid_message_text');
  }
  return text;
}

function validateHeader(header) {
  if (!object(header) || !object(field(header, 'chat_metadata'))) {
    throw new Error('invalid_chat_header');
  }
  for (const key of ['user_name', 'character_name']) {
    const name = field(header, key);
    if (!nullable(name, 'string') || (name?.kind === 'string' && name.value.length > 4096)) {
      throw new Error('invalid_chat_name');
    }
  }
}

function validateMessage(row) {
  if (!object(row)) throw new Error('invalid_chat_message');
  messageText(value(row, 'mes'));
  const name = field(row, 'name');
  if (!nullable(name, 'string') || (name?.kind === 'string' && name.value.length > 4096)) {
    throw new Error('invalid_chat_name');
  }
  for (const key of ['is_user', 'is_system', 'is_hidden']) {
    if (!nullable(field(row, key), 'boolean')) throw new Error('invalid_chat_flag');
  }
  if (!nullable(field(row, 'extra'), 'object')) throw new Error('invalid_chat_extra');
  for (const key of ['swipes', 'variables', 'swipe_info']) {
    const array = field(row, key);
    if (!nullable(array, 'array') || items(array).length > maxSwipes) {
      throw new Error('invalid_chat_slots');
    }
  }
  for (const text of items(field(row, 'swipes'))) messageText(scalar(text));
  for (const info of items(field(row, 'swipe_info'))) {
    if (!nullable(info, 'object')) throw new Error('invalid_chat_info');
  }
  const selection = field(row, 'swipe_id');
  if (!nullable(selection, 'number') || (selection?.kind === 'number' &&
      (!Number.isInteger(scalar(selection)) || scalar(selection) < 0 || scalar(selection) >= maxSwipes))) {
    throw new Error('invalid_chat_selection');
  }
}

function candidateWindow(row) {
  const raw = items(field(row, 'swipes'));
  const sourceSelection = value(row, 'swipe_id') ?? 0;
  const hasSelection = field(row, 'swipes')?.kind === 'array' && sourceSelection < raw.length;
  const start = hasSelection && sourceSelection >= windowSize ? sourceSelection - windowSize + 1 : 0;
  const indices = hasSelection
    ? Array.from({length: Math.min(windowSize, raw.length - start)}, (_, index) => start + index)
    : [sourceSelection];
  const selected = hasSelection ? sourceSelection - start : 0;
  function slots(key) {
    const original = items(field(row, key));
    return indices.map(index => object(original[index]) ? original[index] : jsonObject());
  }
  const info = items(field(row, 'swipe_info'));
  return {
    hasSelection, start, indices, selected, sourceCount: raw.length,
    texts: indices.map((source, index) => index === selected ? field(row, 'mes') : raw[source]),
    variables: slots('variables'), info: slots('swipe_info'),
    infoState: indices.map(index => index >= info.length ? 'absent' : info[index].kind === 'null' ? 'null' : 'object'),
  };
}

function messageRole(row) {
  if (value(row, 'is_user') === true) return 'user';
  const selected = items(field(row, 'swipe_info'))[value(row, 'swipe_id') ?? 0];
  const extra = object(selected) ? selected : field(row, 'extra');
  return ['narrator', 'comment'].includes(value(extra, 'type')) ? 'system' : 'assistant';
}

function objectState(node) {
  return node === undefined ? 'absent' : node.kind === 'null' ? 'null' : 'object';
}

function projectMessage(row, header, index) {
  validateMessage(row);
  const window = candidateWindow(row);
  const role = messageRole(row);
  const fields = jsonObject([
    ['id', jsonNode(`import-${index}`)], ['role', jsonNode(role)],
    ['hidden', jsonNode(value(row, 'is_system') === true || value(row, 'is_hidden') === true)],
    ['text', field(row, 'mes')], ['swipes', jsonArray(window.texts)],
    ['swipeId', jsonNode(window.selected)], ['variables', jsonArray(window.variables)],
    ['swipeInfo', jsonArray(window.info)],
    ['extra', object(field(row, 'extra')) ? field(row, 'extra') : jsonObject()],
    ['candidateStatus', jsonNode(window.texts.map(text => scalar(text).trim() ? 'complete' : 'stopped'))],
    ['candidateFailure', jsonNode(window.texts.map(() => null))],
    ['provenance', jsonNode({
      data: row.raw,
      extraState: objectState(field(row, 'extra')),
      swipeInfoState: window.infoState,
    })],
  ]);
  const name = value(row, 'name') ?? (role === 'user' ? value(header, 'user_name') ?? '' : undefined);
  if (name !== undefined) fields.fields.set('name', jsonNode(name));
  const date = value(row, 'send_date');
  if (typeof date === 'string' && date.length <= 64 && Number.isFinite(Date.parse(date))) {
    fields.fields.set('createdAt', jsonNode(new Date(date).toISOString()));
  }
  return fields;
}

export function decodeChat(input) {
  if (!input) return null;
  const bytes = input instanceof Uint8Array ? input : new Uint8Array(input);
  if (!bytes.length || bytes.length > maxBytes) return null;
  const decoder = new TextDecoder('utf-8', {fatal: true});
  const rows = [];
  let start = 0;
  let lineNumber = 0;
  for (let end = 0; end <= bytes.length; end++) {
    if (end < bytes.length && bytes[end] !== 10) continue;
    if (end === bytes.length && start === end) break;
    if (++lineNumber > maxLines || end - start > maxLineBytes) return null;
    const source = decoder.decode(bytes.subarray(start, end));
    start = end + 1;
    if (!source.trim()) continue;
    rows.push(parseChatJson(source));
    if (rows.length > maxMessages + 1) return null;
  }
  if (rows.length < 2) return null;
  const [header, ...sourceMessages] = rows;
  validateHeader(header);
  const metadata = jsonObject(field(header, 'chat_metadata').fields);
  if (!object(field(metadata, 'variables'))) metadata.fields.set('variables', jsonObject());
  const messages = sourceMessages.map((row, index) => projectMessage(row, header, index));
  const first = messages[0];
  const isOpening = value(first, 'role') === 'assistant' && value(first, 'text').trim() &&
    value(first, 'text').length <= 64 * 1024;
  if (isOpening) first.fields.set('isOpening', jsonNode(true));
  const links = [];
  for (let index = 0; index + 1 < messages.length; index++) {
    const user = messages[index];
    const assistant = messages[index + 1];
    if (value(user, 'role') !== 'user' || value(assistant, 'role') !== 'assistant' ||
        !value(user, 'text').trim() || !value(assistant, 'text').trim()) continue;
    links.push({
      userMessageId: value(user, 'id'), assistantMessageId: value(assistant, 'id'),
      userVisibility: value(user, 'hidden') ? 'hidden' : 'visible',
      assistantVisibility: value(assistant, 'hidden') ? 'hidden' : 'visible',
    });
    index++;
  }
  const draft = jsonObject([
    ['format', jsonNode('nyx-chat-import')], ['version', jsonNode(1)],
    ['metadata', metadata], ['messages', jsonArray(messages)],
    ['openingVisibility', jsonNode(isOpening && value(first, 'hidden') ? 'hidden' : 'visible')],
    ['turnLinks', jsonNode(links)], ['provenance', jsonNode({data: header.raw})],
  ]);
  const output = new TextEncoder().encode(renderJson(draft, true));
  if (output.length > maxDraftBytes) throw new Error('chat_draft_limit');
  return output;
}

function sourceOf(value) {
  return value?.kind === 'plugin-import' && value.version === 1 &&
    value.pluginId === pluginId ? value : undefined;
}

function documentJson(text, fallback) {
  const node = typeof text === 'string'
    ? parseChatJson(text, {maxNodes: 262144}) : jsonNode(fallback);
  if (!object(node)) throw new Error('invalid_chat_document');
  return node;
}

function legacySource(source) {
  if (source?.format !== 'sillyTavern') return undefined;
  if (typeof source.json !== 'string') throw new Error('invalid_chat_source');
  return documentJson(source.json);
}

function finish(original, current) {
  return sameJson(original, current) ? original : current;
}

function setField(node, key, value) {
  if (value === undefined) node.fields.delete(key);
  else node.fields.set(key, value);
}

function exportName(settings, key) {
  const name = settings?.[key];
  if (name === undefined || name === '') return undefined;
  if (typeof name !== 'string' || name.length > 4096 || name.includes('\0')) {
    throw new Error('invalid_chat_name');
  }
  return name;
}

function exportHeader(conversation, names) {
  const metadata = documentJson(conversation.metadataJson, conversation.metadata ?? {});
  const source = sourceOf(conversation.provenance);
  const original = source ? documentJson(source.data) : legacySource(conversation.source);
  const header = original ? jsonObject(original.fields) : jsonNode({
    user_name: conversation.userName ?? '',
    character_name: conversation.characterName ?? '',
    create_date: conversation.createdAt,
    chat_metadata: {},
  });
  if (source) {
    validateHeader(original);
    header.fields.set('chat_metadata', mergeJson(
      field(original, 'chat_metadata'), documentJson(source.baselineJson), metadata));
  } else if (!original) {
    header.fields.set('chat_metadata', metadata);
  }
  if (names.user !== undefined) header.fields.set('user_name', jsonNode(names.user));
  if (names.character !== undefined) header.fields.set('character_name', jsonNode(names.character));
  validateHeader(header);
  return original ? finish(original, header) : header;
}

function currentMessage(message) {
  const texts = message.swipes;
  const ids = message.candidateIds;
  const selected = message.swipeIndex ?? message.swipeId;
  if (!Array.isArray(texts) || !texts.length || texts.length > windowSize ||
      !Array.isArray(ids) || ids.length !== texts.length ||
      new Set(ids).size !== ids.length ||
      ids.some(id => typeof id !== 'string' || id.length > 224 || !/^candidate-[a-z0-9-]+$/.test(id)) ||
      !Number.isInteger(selected) || selected < 0 || selected >= texts.length ||
      !['user', 'assistant', 'system'].includes(message.role) ||
      typeof message.hidden !== 'boolean' ||
      messageText(message.text) !== texts[selected]) {
    throw new Error('invalid_chat_document');
  }
  texts.forEach(messageText);
  const data = documentJson(message.dataJson, {
    extra: message.extra ?? {}, variables: message.variables, swipeInfo: message.swipeInfo,
  });
  for (const key of ['variables', 'swipeInfo']) {
    const slots = field(data, key);
    if (slots?.kind !== 'array' || slots.items.length !== texts.length ||
        slots.items.some(slot => !object(slot))) throw new Error('invalid_chat_document');
  }
  if (!object(field(data, 'extra'))) throw new Error('invalid_chat_document');
  return {message, texts, ids, selected, data};
}

function mergedSlot(key, current, index, source, baseline, window) {
  const oldIndex = source.candidateIds.indexOf(current.ids[index]);
  const original = oldIndex < 0 ? undefined : items(field(window.row, key))[window.indices[oldIndex]];
  const before = oldIndex < 0 ? undefined : items(field(baseline, key === 'swipe_info' ? 'swipeInfo' : key))[oldIndex];
  const after = items(field(current.data, key === 'swipe_info' ? 'swipeInfo' : key))[index];
  if (key === 'variables') {
    return {node: oldIndex < 0 ? after.fields.size ? after : undefined : mergeJson(original, before, after)};
  }
  const state = after.fields.size ? 'object' : source.swipeInfoState?.[current.ids[index]] ?? objectState(original);
  if (!['absent', 'null', 'object'].includes(state)) throw new Error('invalid_chat_source');
  return {
    node: state === 'absent' ? undefined : state === 'null'
      ? original?.kind === 'null' ? original : jsonNode(null)
      : object(original) && oldIndex >= 0 ? mergeJson(original, before, after) : after,
    removed: state === 'absent' && original !== undefined,
  };
}

function mergeSlotArray(key, row, current, source, baseline, window, structural) {
  const original = field(row, key);
  const slots = items(original);
  const start = window.hasSelection ? window.start : window.indices[0];
  const count = window.indices.length;
  const updates = current.ids.map((_, index) => mergedSlot(key, current, index, source, baseline, window));
  const result = structural ? slots.slice(0, start) : [...slots];
  const removals = [];
  if (structural) {
    while (result.length < start) result.push(undefined);
    result.push(...updates.map(update => update.node), ...slots.slice(start + count));
  } else {
    for (let index = 0; index < updates.length; index++) {
      const target = window.indices[index];
      if (updates[index].node === undefined && target >= result.length) continue;
      while (result.length <= target) result.push(undefined);
      result[target] = updates[index].node;
    }
  }
  for (let index = 0; index < updates.length; index++) {
    if (updates[index].removed) removals.push(structural ? start + index : window.indices[index]);
  }
  while (result.length && result[result.length - 1] === undefined) result.pop();
  if (removals.some(index => index < result.length - 1)) throw new Error('unsupported_chat_info_removal');
  if (result.length > maxSwipes) throw new Error('chat_candidate_limit');
  if (!result.length && original?.kind !== 'array') return original;
  return finish(original, jsonArray(result.map(slot => slot ?? jsonNode(null))));
}

function mergeCandidates(row, current, source, baseline) {
  const window = {...candidateWindow(row), row};
  if (!Array.isArray(source.candidateIds) || source.candidateIds.length !== window.indices.length ||
      new Set(source.candidateIds).size !== source.candidateIds.length) throw new Error('invalid_chat_source');
  for (const key of ['variables', 'swipeInfo']) {
    if (items(field(baseline, key)).length !== source.candidateIds.length) throw new Error('invalid_chat_source');
  }
  const structural = current.ids.length !== source.candidateIds.length ||
    current.ids.some((id, index) => id !== source.candidateIds[index]);
  const result = jsonObject(row.fields);
  const start = window.hasSelection ? window.start : window.indices[0];
  const swipes = items(field(row, 'swipes'));
  function text(index) {
    const oldIndex = source.candidateIds.indexOf(current.ids[index]);
    return oldIndex >= 0 && current.texts[index] === scalar(window.texts[oldIndex]) && window.hasSelection
      ? swipes[window.indices[oldIndex]] : jsonNode(current.texts[index]);
  }
  if (structural) {
    const replacement = swipes.slice(0, start);
    while (replacement.length < start) replacement.push(jsonNode(''));
    replacement.push(...current.ids.map((_, index) => text(index)),
      ...swipes.slice(start + (window.hasSelection ? window.indices.length : 0)));
    if (replacement.length > maxSwipes) throw new Error('chat_candidate_limit');
    result.fields.set('swipes', jsonArray(replacement));
  } else if (window.hasSelection) {
    const replacement = [...swipes];
    for (let index = 0; index < current.texts.length; index++) replacement[window.indices[index]] = text(index);
    result.fields.set('swipes', finish(field(row, 'swipes'), jsonArray(replacement)));
  }
  if (structural || current.selected !== window.selected) {
    result.fields.set('swipe_id', jsonNode(start + current.selected));
  }
  if (structural || current.selected !== window.selected || current.message.text !== value(row, 'mes')) {
    result.fields.set('mes', jsonNode(current.message.text));
  }
  for (const key of ['variables', 'swipe_info']) {
    setField(result, key, mergeSlotArray(key, row, current, source, baseline, window, structural));
  }
  return result;
}

function applyRole(row, role) {
  row.fields.set('is_user', jsonNode(role === 'user'));
  if (role === 'user') return;
  const selected = value(row, 'swipe_id') ?? 0;
  const info = items(field(row, 'swipe_info'));
  const hasInfo = object(info[selected]);
  const original = hasInfo ? info[selected] : field(row, 'extra');
  const extra = jsonObject(object(original) ? original.fields : []);
  if (role === 'system') {
    if (!['narrator', 'comment'].includes(value(extra, 'type'))) extra.fields.set('type', jsonNode('narrator'));
  } else if (['narrator', 'comment'].includes(value(extra, 'type'))) {
    extra.fields.delete('type');
  }
  if (sameJson(original, extra) || (!object(original) && !extra.fields.size)) return;
  if (hasInfo) {
    const replacement = [...info];
    replacement[selected] = extra;
    row.fields.set('swipe_info', jsonArray(replacement));
  } else {
    row.fields.set('extra', extra);
  }
}

function sourcedMessage(current, source) {
  const row = documentJson(source.data);
  validateMessage(row);
  const baseline = documentJson(source.baselineJson);
  const result = mergeCandidates(row, current, source, baseline);
  const after = field(current.data, 'extra');
  const state = after.fields.size ? 'object' : source.extraState ?? objectState(field(row, 'extra'));
  if (!['absent', 'null', 'object'].includes(state)) throw new Error('invalid_chat_source');
  setField(result, 'extra', state === 'absent' ? undefined : state === 'null' ? jsonNode(null)
    : object(field(row, 'extra')) ? mergeJson(field(row, 'extra'), field(baseline, 'extra'), after) : after);
  const message = current.message;
  if (message.name !== source.name) result.fields.set('name', jsonNode(message.name));
  if (message.createdAt !== source.createdAt) result.fields.set('send_date', jsonNode(message.createdAt));
  if (message.hidden !== (value(row, 'is_system') === true || value(row, 'is_hidden') === true)) {
    result.fields.set('is_system', jsonNode(message.hidden));
    if (row.fields.has('is_hidden')) result.fields.set('is_hidden', jsonNode(message.hidden));
  }
  if (message.role !== messageRole(row)) applyRole(result, message.role);
  return finish(row, result);
}

function nativeMessage(current, conversation) {
  const message = current.message;
  const result = jsonObject([
    ['name', jsonNode(message.name || (message.role === 'user' ? conversation.userName ?? '' : ''))],
    ['is_user', jsonNode(message.role === 'user')], ['is_system', jsonNode(message.hidden)],
    ['send_date', jsonNode(message.createdAt)], ['mes', jsonNode(message.text)],
    ['swipes', jsonNode(current.texts)], ['swipe_id', jsonNode(current.selected)],
    ['variables', field(current.data, 'variables')], ['swipe_info', field(current.data, 'swipeInfo')],
    ['extra', field(current.data, 'extra')],
  ]);
  applyRole(result, message.role);
  return result;
}

export function encodeChat(conversation, settings = {}) {
  if (!conversation || !Array.isArray(conversation.messages) || conversation.messages.length > maxMessages) {
    throw new Error('invalid_chat_document');
  }
  const names = {
    user: exportName(settings, 'exportUserName'),
    character: exportName(settings, 'exportCharacterName'),
  };
  const encoder = new TextEncoder();
  const lines = [];
  let length = 0;
  function append(row) {
    const bytes = encoder.encode(renderJson(row) + '\n');
    if (bytes.length > maxLineBytes + 1 || length + bytes.length > maxBytes) throw new Error('chat_export_limit');
    lines.push(bytes);
    length += bytes.length;
  }
  append(exportHeader(conversation, names));
  for (const message of conversation.messages) {
    const source = sourceOf(message.provenance);
    const legacy = legacySource(message.source);
    let row = source ? sourcedMessage(currentMessage(message), source)
      : legacy ?? nativeMessage(currentMessage(message), conversation);
    const name = messageRole(row) === 'user' ? names.user : messageRole(row) === 'assistant' ? names.character : undefined;
    if (name !== undefined) {
      const renamed = jsonObject(row.fields);
      renamed.fields.set('name', jsonNode(name));
      row = finish(row, renamed);
    }
    validateMessage(row);
    append(row);
  }
  const output = new Uint8Array(length);
  let offset = 0;
  for (const line of lines) {
    output.set(line, offset);
    offset += line.length;
  }
  return output;
}
