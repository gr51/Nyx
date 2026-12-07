// 用请求作用域 SDK 实现助手公共分发，所有完整文档经分页传输且不调用原生兼容宿主。
import {fail, keys, object, text, integer, decodeDocument, documentBytes} from './protocol.js';
import {resourceOperation} from './resource-dispatch.js';
import {createTransfers} from './transfer.js';
import {createPresetVariables} from './preset-variables.js';
import {helperEntry, flatten} from './script-documents.js';
import {createScopedVariables, prepareScriptVariables} from './scoped-variables.js';

const maxDocument = 16 * 1024 * 1024;
function validateDocument(value) {
  let nodes = 0;
  const active = new Set();
  const walk = (entry, depth) => {
    if (++nodes > 1000000 || depth > 64) fail('limit');
    if (entry == null || typeof entry === 'string' || typeof entry === 'boolean') return;
    if (typeof entry === 'number') { if (!Number.isFinite(entry)) fail('invalid'); return; }
    if (!entry || typeof entry !== 'object' || active.has(entry)) fail('invalid');
    active.add(entry);
    if (Array.isArray(entry)) entry.forEach(item => walk(item, depth + 1));
    else for (const [key, item] of Object.entries(entry)) {
      if (['__proto__', 'prototype', 'constructor'].includes(key)) fail('invalid');
      walk(item, depth + 1);
    }
    active.delete(entry);
  };
  walk(value, 0);
  if (new TextEncoder().encode(JSON.stringify(value)).length > maxDocument) fail('limit');
  return value;
}
async function scriptsSnapshot(context) {
  const document = await context.document('characters.documents.read', {idOrName: 'current'});
  const settings = document?.content ? helperEntry(document.content) : null;
  const trees = settings?.trees ?? [];
  return {scriptTrees: {character: trees}, scripts: flatten(trees)};
}
async function replaceScripts(context, envelope, method, args) {
  const sourceId = envelope.backgroundScriptId;
  if (typeof sourceId !== 'string' || !sourceId) fail('not_found');
  const document = await context.document('characters.documents.read', {idOrName: 'current'});
  if (!document?.content) fail('not_found');
  const before = helperEntry(document.content), inventory = flatten(before?.trees ?? []);
  if (!inventory.some(item => item.id === sourceId)) fail('not_found');
  const next = JSON.parse(JSON.stringify(document.content)), settings = helperEntry(next, true);
  if (method === 'scripts.replace') {
    keys(args, ['type', 'expected', 'trees']);
    if (args.type !== 'character') fail('unavailable');
    if (JSON.stringify(args.expected) !== JSON.stringify(before.trees)) fail('conflict');
    flatten(args.trees); settings.write(validateDocument(args.trees));
  } else {
    keys(args, ['expected', 'buttons']);
    const current = inventory.find(item => item.id === sourceId);
    if (JSON.stringify(args.expected) !== JSON.stringify(current.button ?? {enabled: false, buttons: []})) fail('conflict');
    const change = trees => {
      for (const entry of trees) {
        if (entry.type === 'folder') change(entry.scripts);
        else if (entry.id === sourceId) entry.button = {...entry.button ?? {enabled: false}, buttons: args.buttons};
      }
    };
    change(settings.trees); flatten(settings.trees);
  }
  await prepareScriptVariables(document.characterId, before?.trees ?? [], settings.trees);
  await context.document('characters.documents.replace', {characterId: document.characterId,
    contentBytes: documentBytes(validateDocument(next)), expectedBytes: documentBytes(document.content)});
  return {ok: true};
}
export async function preloadHelper(nyx, isCurrent = () => true, presetVariables = createPresetVariables(), scopedVariables = createScopedVariables()) {
  const check = () => { if (!isCurrent()) fail('stale_context'); };
  const context = {check, call: async (operation, args = {}) => { check(); const value = await nyx.call(operation, args); check(); return value; },
    document: async (operation, args = {}) => {
      check(); const value = await nyx.call(operation, args); check();
      if (value instanceof Uint8Array || Array.isArray(value)) {
        try { return JSON.parse(new TextDecoder('utf-8', {fatal: true}).decode(new Uint8Array(value))); } catch (_) { fail('invalid_response'); }
      }
      return value;
    }};
  const snapshot = await context.document('conversation.snapshot');
  const resources = await resourceOperation(context, {}, 'resource.snapshot', {});
  if (!resources.handled) fail('unavailable');
  const providers = await context.call('models.providers');
  const packages = await context.call('packages.list');
  const preset = await presetVariables.snapshot(context, snapshot);
  const current = await scopedVariables.snapshot(context, preset);
  check();
  return validateDocument({...current, resources: resources.value, providers, packages});
}
function requestContext(request, signal, isLive) {
  if (typeof request.call !== 'function') fail('unavailable');
  const check = () => { if (!isLive() || signal?.aborted) fail('stale_context'); };
  const call = (operation, args = {}) => {
    check();
    const task = request.call(operation, args);
    const cancel = () => Promise.resolve(task.cancel?.());
    const abort = () => { cancel().catch(() => {}); };
    signal?.addEventListener('abort', abort, {once: true});
    const result = Promise.resolve(task).then(value => { check(); return value; })
      .finally(() => signal?.removeEventListener('abort', abort));
    Object.defineProperty(result, 'cancel', {value: cancel});
    return result;
  };
  return {check, call, document: async (operation, args = {}) => decodeDocument(await call(operation, args))};
}
export function createPublicDispatcher(isLive) {
  const transfers = createTransfers(), generations = new Map(), presetVariables = createPresetVariables(), scopedVariables = createScopedVariables();
  const snapshot = async context => scopedVariables.snapshot(context, await presetVariables.snapshot(context));
  let pending = 0, closed = false;
  const current = () => !closed && isLive();
  const dispatch = async (context, envelope, method, args) => {
    const {call, document} = context;
    switch (method) {
      case 'state.read':
        keys(args, []); return snapshot(context);
      case 'state.commit': {
        keys(args, ['expectedRevision', 'operationId', 'change']);
        const change = validateDocument(object(args.change));
        let receipt;
        if (change.type === 'variables.replace' && change.scope === 'preset') receipt = await presetVariables.commit(context, args);
        else if (change.type === 'variables.replace' && ['script', 'extension'].includes(change.scope)) receipt = await scopedVariables.commit(context, args);
        else receipt = object(await document('conversation.commit', {expectedRevision: integer(args.expectedRevision),
          operationId: text(args.operationId, 128, false), changeBytes: documentBytes(change)}));
        const current = await snapshot(context);
        return {...receipt, revision: current.revision, snapshot: current};
      }
      case 'history.read':
        keys(args, ['id']); return document('conversation.history.read', {id: text(args.id, 256, false)});
      case 'scripts.snapshot': keys(args, []); return scriptsSnapshot(context);
      case 'scripts.replace': case 'script.buttons': return replaceScripts(context, envelope, method, args);
      case 'context.read': keys(args, []); return snapshot(context);
      case 'chat.turn': {
        keys(args, []);
        const turn = await call('chat.turn');
        if (turn === null) return null;
        keys(turn, ['userText', 'generationMode', 'messageCount']);
        if (!['normal', 'regenerate', 'continue', 'impersonate'].includes(turn.generationMode)) fail('invalid_response');
        return Object.freeze({userText: text(turn.userText), generationMode: turn.generationMode,
          messageCount: integer(turn.messageCount)});
      }
      case 'resources.replaceCollection': {
        keys(args, ['kind', 'scope', 'items', 'expectedCatalogRevision']);
        if (args.kind !== 'regex' || args.scope !== 'global' || !Array.isArray(args.items) || args.items.length > 128) fail('invalid');
        for (const item of args.items) object(item);
        return document('resources.replaceCollection', {kind: 'regex', scope: 'global',
          itemsBytes: documentBytes(args.items), expectedCatalogRevision: integer(args.expectedCatalogRevision)});
      }
      case 'display.message': keys(args, ['index']); return document('display.message', {index: integer(args.index, 0, 4095)});
      case 'display.refresh': keys(args, ['index']); return document('display.refresh', {index: integer(args.index, 0, 4095)});
      case 'regex.format': {
        keys(args, ['text', 'source', 'destination', 'depth', 'characterName']);
        const result = object(await call('display.format', args));
        return text(result.text, 1024 * 1024);
      }
      case 'imports.raw': {
        keys(args, ['kind', 'name', 'bytes', 'mimeType', 'scope']);
        if (!['character', 'chat', 'preset', 'worldbook', 'regex'].includes(args.kind) ||
            !['session', 'global'].includes(args.scope ?? 'session')) fail('invalid');
        if (!Array.isArray(args.bytes) || !args.bytes.length || args.bytes.length > maxDocument ||
            args.bytes.some(byte => !Number.isInteger(byte) || byte < 0 || byte > 255)) fail('invalid');
        return document('imports.raw', {...args, name: text(args.name, 512, false), bytes: new Uint8Array(args.bytes)});
      }
      case 'models.list':
        keys(args, ['apiurl', 'key']); return call('models.list', {baseUrl: text(args.apiurl, 2048, false), apiKey: text(args.key ?? '', 4096)});
      case 'draft.set': keys(args, ['text']); await call('chat.setDraft', {text: text(args.text)}); return null;
      case 'ui.popup': return call('ui.popup', keys(args, ['kind', 'title', 'message', 'defaultValue', 'confirmLabel', 'cancelLabel', 'multiline', 'customButtons']));
      case 'ui.notice': return call('ui.notify', keys(args, ['kind', 'title', 'message', 'durationMs', 'id']));
      case 'ui.clear': return call('ui.clearNotices', keys(args, ['id']));
      case 'file.read': keys(args, ['path']); return call('files.read', {path: text(args.path, 240, false)});
      case 'file.write': {
        keys(args, ['path', 'bytes', 'mimeType']);
        if (!Array.isArray(args.bytes) || args.bytes.length > maxDocument || args.bytes.some(byte => !Number.isInteger(byte) || byte < 0 || byte > 255)) fail('invalid');
        return call('files.write', {path: text(args.path, 240, false), bytes: new Uint8Array(args.bytes), mimeType: text(args.mimeType ?? 'application/octet-stream', 128, false)});
      }
      case 'file.delete': keys(args, ['path']); return call('files.delete', {path: text(args.path, 240, false)});
      case 'packages.list': keys(args, []); return call('packages.list');
      case 'packages.install':
        keys(args, ['url']); return call('packages.install', {url: text(args.url, 2048, false)});
      case 'packages.remove': keys(args, ['id']); return call('packages.remove', {id: text(args.id, 96, false)});
      case 'packages.update':
        keys(args, ['id', 'reinstall']);
        if (args.reinstall != null && typeof args.reinstall !== 'boolean') fail('invalid');
        return call('packages.update', {id: text(args.id, 96, false), reinstall: args.reinstall === true});
      case 'generation.run': {
        keys(args, ['id', 'mode', 'prompt', 'request', 'stream', 'detailed']);
        const id = text(args.id, 128, false), key = `${envelope.documentId}\0${id}`;
        if (generations.has(key)) fail('conflict');
        let task;
        if (args.mode === 'session') {
          if (args.stream || args.detailed) fail('invalid');
          task = call('generation.request', {prompt: text(args.prompt)});
        } else if (args.mode === 'raw') {
          const input = keys(args.request, ['messages', 'systemPrompt', 'maxTokens', 'jsonSchema', 'tools', 'toolChoice',
            'presetRevision', 'connection', 'image']);
          // 缺少公开连接和多模态 owner 时拒绝，不能把调用方明确选项静默丢弃。
          if (input.connection || input.image != null) fail('unavailable');
          const raw = {...input}; delete raw.presetRevision;
          const operation = args.detailed ? 'generation.requestRawDetailed' : 'generation.requestRaw';
          if (args.stream) fail('unavailable');
          task = call(operation, {request: raw});
        } else fail('invalid');
        generations.set(key, task);
        try { return await task; } finally { if (generations.get(key) === task) generations.delete(key); }
      }
      case 'generation.cancel': {
        keys(args, ['id']);
        const key = `${envelope.documentId}\0${text(args.id, 128, false)}`, task = generations.get(key);
        if (!task) return false;
        await task.cancel?.(); return true;
      }
      default: {
        const result = await resourceOperation(context, envelope, method, args);
        if (result.handled) return result.value;
        fail('unavailable');
      }
    }
  };
  const handler = async (request, signal) => {
    if (pending >= 12) fail('busy');
    pending++;
    try {
      const context = requestContext(request, signal, current), envelope = object(request.message);
      if (envelope.method !== 'sandbox.message') fail('invalid');
      const payload = keys(object(object(envelope.params).message), ['method', 'params']);
      const method = text(payload.method, 128, false), args = object(payload.params ?? {});
      const result = await transfers.dispatch(context, envelope, method, args, dispatch);
      context.check(); return result;
    } finally { pending--; }
  };
  return {handle: handler,
    preload(nyx, isCurrent = () => true) {
      return preloadHelper(nyx, () => current() && isCurrent(), presetVariables, scopedVariables);
    },
    dispose() {
      if (closed) return;
      closed = true;
      transfers.dispose();
      presetVariables.dispose();
      scopedVariables.dispose();
      for (const task of generations.values()) Promise.resolve(task.cancel?.()).catch(() => {});
      generations.clear();
    }};
}
