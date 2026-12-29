// 用请求作用域 SDK 实现助手公共分发，所有完整文档经分页传输且不调用原生兼容宿主。
import {fail, keys, object, text, integer, decodeDocument, documentBytes} from './protocol.js';
import {resourceOperation} from './resource-dispatch.js';
import {createTransfers} from './transfer.js';
import {createPresetVariables} from './preset-variables.js';
import {helperEntry, flatten} from './script-documents.js';
import {createScopedVariables, prepareScriptVariables} from './scoped-variables.js';
import {createCharacterDocuments, extensionDocumentFields} from './character-documents.js';

const maxDocument = 16 * 1024 * 1024;
async function scriptsSnapshot(context) {
  const document = await (context.characterExtensions ?? context.characterDocument)('current');
  const settings = document?.content ? helperEntry(document.content) : null;
  const trees = settings?.trees ?? [];
  return {scriptTrees: {character: trees}, scripts: flatten(trees)};
}
async function replaceScripts(context, envelope, method, args) {
  const sourceId = envelope.backgroundScriptId;
  if (typeof sourceId !== 'string' || !sourceId) fail('not_found');
  const document = await context.characterDocument('current');
  if (!document?.content) fail('not_found');
  const before = helperEntry(document.content), inventory = flatten(before?.trees ?? []);
  if (!inventory.some(item => item.id === sourceId)) fail('not_found');
  const next = JSON.parse(JSON.stringify(document.content)), settings = helperEntry(next, true);
  if (method === 'scripts.replace') {
    keys(args, ['type', 'expected', 'trees']);
    if (args.type !== 'character') fail('unavailable');
    if (JSON.stringify(args.expected) !== JSON.stringify(before.trees)) fail('conflict');
    flatten(args.trees); settings.write(args.trees);
  } else {
    keys(args, ['expected', 'buttons']);
    const current = inventory.find(item => item.id === sourceId);
    const currentButton = current.button ?? {enabled: false, buttons: []};
    if (JSON.stringify(args.expected) !== JSON.stringify(currentButton)) fail('conflict');
    if (JSON.stringify(currentButton.buttons ?? []) === JSON.stringify(args.buttons)) return {ok: true};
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
    contentBytes: documentBytes(next), expectedBytes: documentBytes(document.content)});
  context.invalidateCharacterDocuments();
  return {ok: true};
}
export async function preloadHelper(nyx, isCurrent = () => true, presetVariables = createPresetVariables(), scopedVariables = createScopedVariables(), characterDocuments = createCharacterDocuments(), resourceDocCache = new Map()) {
  const check = () => { if (!isCurrent()) fail('stale_context'); };
  const inflightDocs = new Map();
  const rawDocument = async (operation, args = {}) => {
    check(); const value = await nyx.call(operation, args); check();
    return decodeDocument(value);
  };
  const dedupedOps = new Set(['resources.selection', 'resources.currentPreset']);
  const context = {check, resourceDocCache, call: async (operation, args = {}) => { check(); const value = await nyx.call(operation, args); check(); return value; },
    document: async (operation, args = {}) => {
      if (dedupedOps.has(operation) && Object.keys(args).length === 0) {
        let task = inflightDocs.get(operation);
        if (!task) {
          task = rawDocument(operation, args).catch(error => {
            if (inflightDocs.get(operation) === task) inflightDocs.delete(operation);
            throw error;
          });
          inflightDocs.set(operation, task);
        }
        return await task;
      }
      return rawDocument(operation, args);
    }};
  context.characterDocument = idOrName => characterDocuments.read(context, idOrName);
  context.characterExtensions = idOrName => characterDocuments.read(context, idOrName, extensionDocumentFields);
  context.invalidateCharacterDocuments = () => characterDocuments.invalidate();
  // 变量快照与资源目录都要读取当前角色扩展，提前发起并复用同一个在途请求。
  const [snapshot, resources, providers, packages] = await Promise.all([
    (async () => {
      for (let attempt = 0; attempt < 5; attempt++) {
        try {
          if (attempt > 0) inflightDocs.clear();
          const base = await context.document('conversation.snapshot');
          const preset = await presetVariables.snapshot(context, base);
          return await scopedVariables.snapshot(context, preset);
        } catch (error) {
          if ((error?.code === 'conflict' || error?.code === 'invalid_state') && attempt < 4) continue;
          throw error;
        }
      }
    })(),
    resourceOperation(context, {}, 'resource.snapshot', {}),
    context.call('models.providers'),
    context.call('packages.list'),
    context.characterExtensions('current'),
  ]);
  if (!resources.handled) fail('unavailable');
  check();
  return {...snapshot, resources: resources.value, providers, packages};
}
function requestContext(request, signal, isLive, characterDocuments, resourceDocCache, resourceDocInflight) {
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
  const context = {check, resourceDocCache, resourceDocInflight, call, document: async (operation, args = {}) => decodeDocument(await call(operation, args))};
  context.characterDocument = idOrName => characterDocuments.read(context, idOrName);
  context.characterExtensions = idOrName => characterDocuments.read(context, idOrName, extensionDocumentFields);
  context.invalidateCharacterDocuments = () => characterDocuments.invalidate();
  return context;
}
export function createPublicDispatcher(isLive, {onScriptsChanged} = {}) {
  const transfers = createTransfers(), generations = new Map(), presetVariables = createPresetVariables(), scopedVariables = createScopedVariables(), characterDocuments = createCharacterDocuments(), resourceDocCache = new Map(), resourceDocInflight = new Map();
  let inflightSnapshot = null, inflightSnapshotGeneration = -1;
  let inflightResourceSnapshot = null;
  let cachedState = null, cachedStateAt = 0;
  let cachedResource = null, cachedResourceAt = 0;
  let stateDirty = false, stateGeneration = 0;
  let resourceDirty = false, resourceGeneration = 0;
  let buttonEventSerial = 0;
  const buttonEvents = [];
  // 缓存失效由宿主事件与本地写入驱动，空闲期间不定时淘汰以消除周期性全量快照卡顿。
  const invalidateStateCache = () => {
    stateGeneration++;
    cachedState = null; cachedStateAt = 0;
    stateDirty = true;
  };
  const invalidateReadCaches = () => {
    invalidateStateCache();
    resourceGeneration++;
    cachedResource = null; cachedResourceAt = 0;
    resourceDirty = true;
  };
  const attachButtonEvents = value => value == null ? value : {
    ...value,
    buttonEventSerial,
    buttonEvents: buttonEvents.slice(),
  };
  const stateSignature = value => value == null ? null : [
    value.revision,
    value.eventCursor,
    value.presetCatalogRevision,
    value.scopeRevisions?.character ?? '',
    value.context?.sessionId,
    value.context?.characterId,
    value.context?.composer?.draftRevision,
    value.context?.generation?.busy,
    value.context?.generation?.completedSerial,
  ].join(':');
  const unchangedResponse = (knownSignature, knownButtonSerial) => {
    const known = Number(knownButtonSerial);
    if (Number.isSafeInteger(known) && buttonEventSerial > known) {
      return {
        unchanged: true,
        signature: knownSignature,
        buttonEventSerial,
        buttonEvents: buttonEvents.filter(entry => entry.serial > known),
      };
    }
    return {unchanged: true, signature: knownSignature};
  };
  const snapshot = async (context, fresh = false, knownSignature = null, knownButtonSerial = null) => {
    const requestGeneration = stateGeneration;
    const cacheValid = !fresh && !stateDirty && cachedState != null;
    if (cacheValid) {
      if (knownSignature != null && knownSignature === stateSignature(cachedState)) {
        context.check();
        return unchangedResponse(knownSignature, knownButtonSerial);
      }
      context.check();
      return attachButtonEvents(cachedState);
    }
    if (inflightSnapshot) {
      const sharedTask = inflightSnapshot;
      const sharedGeneration = inflightSnapshotGeneration;
      try {
        const value = await sharedTask;
        context.check();
        if (requestGeneration !== stateGeneration ||
            sharedGeneration !== stateGeneration) {
          if (inflightSnapshot === sharedTask) inflightSnapshot = null;
          return snapshot(context, fresh, knownSignature, knownButtonSerial);
        }
        if (knownSignature != null && knownSignature === stateSignature(value)) {
          return unchangedResponse(knownSignature, knownButtonSerial);
        }
        return attachButtonEvents(value);
      } catch (error) {
        if (inflightSnapshot === sharedTask) inflightSnapshot = null;
        // 先前的共享读因并发写入产生瞬时冲突时，当前调用自行重抓一次。
        if (error?.code !== 'conflict' && error?.code !== 'resource_conflict' && error?.code !== 'invalid_state') throw error;
      }
    }
    const task = (async () => {
      let lastError;
      let attempt = 0, refreshes = 0;
      while (attempt < 5 && refreshes++ < 20) {
        const generation = stateGeneration;
        try {
          const base = await context.document('conversation.snapshot');
          if (generation !== stateGeneration) continue;
          if (!fresh && cachedState &&
              cachedState.revision === base.revision &&
              cachedState.context?.sessionId === base.context?.sessionId &&
              cachedState.context?.characterId === base.context?.characterId &&
              cachedState.context?.composer?.draftRevision === base.context?.composer?.draftRevision &&
              cachedState.context?.generation?.busy === base.context?.generation?.busy &&
              cachedState.context?.generation?.completedSerial === base.context?.generation?.completedSerial &&
              cachedState.eventCursor === base.eventCursor) {
            const selection = await context.document('resources.selection');
            if (selection?.catalogRevision === cachedState.presetCatalogRevision &&
                selection?.sessionRevision === base.revision) {
              if (generation !== stateGeneration) continue;
              cachedStateAt = Date.now();
              stateDirty = false;
              return cachedState;
            }
          }
          const value = await scopedVariables.snapshot(context, await presetVariables.snapshot(context, base));
          if (generation !== stateGeneration) continue;
          cachedState = value;
          cachedStateAt = Date.now();
          stateDirty = false;
          return value;
        } catch (error) {
          lastError = error;
          if ((error?.code === 'conflict' || error?.code === 'resource_conflict' || error?.code === 'invalid_state') && attempt < 4) {
            attempt++;
            continue;
          }
          throw error;
        }
      }
      throw lastError ?? Object.assign(new Error('state_changed'), {code: 'conflict'});
    })();
    inflightSnapshot = task;
    inflightSnapshotGeneration = stateGeneration;
    try {
      const value = await task;
      context.check();
      if (requestGeneration !== stateGeneration) {
        if (inflightSnapshot === task) {
          inflightSnapshot = null;
          inflightSnapshotGeneration = -1;
        }
        return snapshot(context, fresh, knownSignature, knownButtonSerial);
      }
      if (knownSignature != null && knownSignature === stateSignature(value)) {
        return unchangedResponse(knownSignature, knownButtonSerial);
      }
      return attachButtonEvents(value);
    } finally {
      if (inflightSnapshot === task) {
        inflightSnapshot = null;
        inflightSnapshotGeneration = -1;
      }
    }
  };
  let pending = 0, closed = false;
  const current = () => !closed && isLive();
  const dispatch = async (context, envelope, method, args) => {
    const {call, document} = context;
    switch (method) {
      case 'state.read':
        keys(args, ['signature', 'buttonEventSerial']);
        return snapshot(context, false, args.signature ?? null, args.buttonEventSerial ?? null);
      case 'resource.snapshot': {
        const token = args?.revisionToken;
        if (!resourceDirty && cachedResource) {
          if (token != null && cachedResource.token === token) {
            context.check();
            return cachedResource.unchangedValue;
          }
          if (token == null && cachedResource.fullValue != null) {
            context.check();
            return cachedResource.fullValue;
          }
        }
        if (inflightResourceSnapshot && inflightResourceSnapshot.token === token &&
            inflightResourceSnapshot.generation === resourceGeneration) {
          const value = await inflightResourceSnapshot.promise;
          context.check();
          return value;
        }
        const requestResourceGeneration = resourceGeneration;
        const entry = {token, generation: requestResourceGeneration, promise: null};
        entry.promise = resourceOperation(context, envelope, method, args).then(result => {
          if (!result.handled) fail('unavailable');
          const nextToken = result.value?.revisionToken ?? token;
          const isUnchanged = result.value?.unchanged === true;
          if (requestResourceGeneration === resourceGeneration) {
            cachedResource = {
              token: nextToken,
              unchangedValue: {unchanged: true, revisionToken: nextToken},
              fullValue: isUnchanged ? (cachedResource?.token === nextToken ? cachedResource.fullValue : null) : result.value,
            };
            cachedResourceAt = Date.now();
            resourceDirty = false;
          }
          return result.value;
        });
        inflightResourceSnapshot = entry;
        try { return await entry.promise; } finally { if (inflightResourceSnapshot === entry) inflightResourceSnapshot = null; }
      }
      case 'state.commit': {
        keys(args, ['expectedRevision', 'operationId', 'change']);
        const change = object(args.change);
        if (change.scope === 'preset') invalidateReadCaches();
        else invalidateStateCache();
        let receipt;
        if (change.type === 'variables.replace' && change.scope === 'preset') receipt = await presetVariables.commit(context, args);
        else if (change.type === 'variables.replace' && (['script', 'extension'].includes(change.scope) ||
            (change.scope === 'character' && change.expectedScopeOwner != null))) receipt = await scopedVariables.commit(context, args);
        else {
          let expectedRevision = integer(args.expectedRevision);
          const operationId = text(args.operationId, 128, false);
          let payloadChange = change;
          let lastError;
          for (let attempt = 0; attempt < 5; attempt++) {
            try {
              const changeBytes = documentBytes(payloadChange);
              receipt = object(await document('conversation.commit', {expectedRevision, operationId, changeBytes}));
              lastError = null;
              break;
            } catch (error) {
              lastError = error;
              // 会话资源写入（例如后台脚本更新世界书）会推进 session.revision，但不改变消息或变量本身。
              // 若底层仅因 session.revision 漂移报 invalid_state/conflict，拉取最新快照重试；
              // 同时把非独立所有者作用域（chat/message）的 expectedScopeRevision 同步到最新 revision。
              if ((error?.code !== 'invalid_state' && error?.code !== 'conflict') || attempt >= 4) throw error;
              const latest = await context.document('conversation.snapshot');
              if (!Number.isSafeInteger(latest?.revision) || latest.revision === expectedRevision) throw error;
              if (payloadChange.type === 'variables.replace' && payloadChange.expectedScopeRevision === expectedRevision &&
                  !['preset', 'character', 'script', 'extension'].includes(payloadChange.scope)) {
                payloadChange = {...payloadChange, expectedScopeRevision: latest.revision};
              }
              expectedRevision = latest.revision;
            }
          }
          if (lastError) throw lastError;
        }
        const current = await snapshot(context, true);
        return {...receipt, revision: current.revision, snapshot: current};
      }
      case 'history.read':
        keys(args, ['id']); return document('conversation.history.read', {id: text(args.id, 256, false)});
      case 'scripts.snapshot': keys(args, []); return scriptsSnapshot(context);
      case 'scripts.replace': case 'script.buttons': {
        invalidateReadCaches();
        const result = await replaceScripts(context, envelope, method, args);
        if (typeof onScriptsChanged === 'function') {
          try {
            const updated = await context.characterExtensions('current');
            onScriptsChanged(updated?.content ?? updated);
          } catch (_) {}
        }
        return result;
      }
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
      case 'chat.selectSwipe':
        keys(args, ['messageId', 'swipeIndex']);
        invalidateReadCaches();
        await call('chat.selectSwipe', {messageId: text(args.messageId, 256, false),
          swipeIndex: integer(args.swipeIndex, 0, 4095)});
        return null;
      case 'resources.replaceCollection': {
        keys(args, ['kind', 'scope', 'items', 'expectedCatalogRevision']);
        if (args.kind !== 'regex' || args.scope !== 'global' || !Array.isArray(args.items)) fail('invalid');
        for (const item of args.items) object(item);
        invalidateReadCaches();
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
      case 'chat.sendMessage': keys(args, ['text']); return Boolean(await call('chat.sendMessage', {text: text(args.text)}));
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
        keys(args, ['id', 'mode', 'prompt', 'maxChatHistory', 'request', 'stream', 'detailed']);
        const id = text(args.id, 128, false), key = `${envelope.documentId}\0${id}`;
        if (generations.has(key)) fail('conflict');
        let task;
        if (args.mode === 'session') {
          if (args.detailed) fail('invalid');
          if (args.maxChatHistory != null && (!Number.isSafeInteger(args.maxChatHistory) || args.maxChatHistory < 0)) fail('invalid');
          task = call('generation.request', {
            prompt: text(args.prompt),
            ...(args.maxChatHistory != null ? {maxChatHistory: args.maxChatHistory} : {}),
          });
        } else if (args.mode === 'raw') {
          const input = keys(args.request, ['messages', 'systemPrompt', 'maxTokens', 'jsonSchema', 'tools', 'toolChoice',
            'presetRevision', 'connection', 'image']);
          // 缺少公开连接和多模态 owner 时拒绝，不能把调用方明确选项静默丢弃。
          if (input.connection || input.image != null) fail('unavailable');
          const raw = {...input}; delete raw.presetRevision;
          // stream 是调用方的增量展示要求；宿主原始生成按完整结果返回，
          // 由调用方在完成后一次性渲染，不能因此拒绝整次生成。
          const operation = args.detailed ? 'generation.requestRawDetailed' : 'generation.requestRaw';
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
        if (/(?:create|upsert|replace|update|delete|rename|session|default|bind)/.test(method)) invalidateReadCaches();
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
      const context = requestContext(request, signal, current, characterDocuments, resourceDocCache, resourceDocInflight), envelope = object(request.message);
      if (envelope.method !== 'sandbox.message') fail('invalid');
      const payload = keys(object(object(envelope.params).message), ['method', 'params']);
      const method = text(payload.method, 128, false), args = object(payload.params ?? {});
      const result = await transfers.dispatch(context, envelope, method, args, dispatch);
      context.check(); return result;
    } finally { pending--; }
  };
  return {handle: handler,
    invalidateState() {
      invalidateStateCache();
    },
    invalidate() {
      invalidateReadCaches();
    },
    recordButtonPress(events) {
      if (!Array.isArray(events) || !events.length) return buttonEventSerial;
      for (const event of events) {
        if (typeof event !== 'string' || !event) continue;
        buttonEventSerial += 1;
        buttonEvents.push({serial: buttonEventSerial, event});
        if (buttonEvents.length > 32) buttonEvents.shift();
      }
      return buttonEventSerial;
    },
    preload(nyx, isCurrent = () => true) {
      const generation = stateGeneration;
      return preloadHelper(nyx, () => current() && isCurrent(), presetVariables, scopedVariables, characterDocuments, resourceDocCache)
        .then(seed => {
          const {resources, providers, packages, ...stateSeed} = seed;
          if (generation === stateGeneration) {
            stateDirty = false;
            cachedState = stateSeed;
            cachedStateAt = Date.now();
            resourceDirty = false;
            if (resources?.revisionToken != null) {
              cachedResource = {
                token: resources.revisionToken,
                unchangedValue: {unchanged: true, revisionToken: resources.revisionToken},
                fullValue: resources,
              };
              cachedResourceAt = Date.now();
            }
          }
          return {...seed, buttonEventSerial, buttonEvents: buttonEvents.slice()};
        });
    },
    readCharacterDocument(nyx, isCurrent = () => true, idOrName = 'current', fields = null) {
      const check = () => { if (!current() || !isCurrent()) fail('stale_context'); };
      const context = {
        check,
        document: async (operation, args = {}) => {
          check(); const value = await nyx.call(operation, args); check();
          return decodeDocument(value);
        },
      };
      return characterDocuments.read(context, idOrName, fields);
    },
    dispose() {
      if (closed) return;
      closed = true;
      invalidateReadCaches();
      resourceDocCache.clear();
      inflightSnapshot = null;
      inflightResourceSnapshot = null;
      transfers.dispose();
      presetVariables.dispose();
      scopedVariables.dispose();
      for (const task of generations.values()) Promise.resolve(task.cancel?.()).catch(() => {});
      generations.clear();
    }};
}
