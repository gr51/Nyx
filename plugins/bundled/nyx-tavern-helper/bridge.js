// 在公开会话沙箱内发布酒馆助手兼容入口，消息读写映射到宿主 SDK，调用保持逐请求租约。
import {installAuthorScope} from './author-scope.js';

function installHelper(installScope) {
  const shared = createHelperContext(installScope);
  const chat = installChatApi(shared);
  const core = installCoreApi(shared, chat);
  const worldbook = installWorldbookApi(shared, core);
  const audio = installAudioApi(shared);
  const buttons = installButtonsApi(shared);
  const extension = installExtensionApi(shared);
  Object.assign(shared.api, {
    ...shared.author.api,
    ...core.resources,
    ...worldbook.books,
    ...core.scripts,
    ...chat.messages,
    ...buttons.buttons,
    ...core.utilities,
    ...worldbook.settings,
    ...chat.refresh,
    ...core.generation,
    ...buttons.events,
    ...core.variables,
    ...worldbook.lorebooks,
    ...extension,
    ...audio.api,
    ...core.files,
  });
  publishHelperApi(shared, chat, core, audio.dispose);

  function createHelperContext(installScope) {
    const hasOwn = (value, key) => Object.prototype.hasOwnProperty.call(value, key);
    const errorMessages = Object.freeze({
      invalid: 'Invalid arguments.',
      unsupported: 'This capability is not supported.',
      conflict: 'The request conflicts with the resource state or revision.',
      not_found: 'The requested resource was not found.',
      stale: 'The operation has been revoked or has expired.',
      limit: 'The request exceeds a supported limit.',
      unavailable: 'The host is unavailable or returned an invalid response.',
    });
    const errorAliases = Object.freeze({
      invalid_arguments: 'invalid', invalid_tool_call: 'invalid', rpc_cycle: 'invalid',
      unknown_operation: 'unsupported', method_unavailable: 'unsupported', tool_unavailable: 'unsupported',
      permission_denied: 'unsupported', tool_denied: 'unsupported',
      resource_conflict: 'conflict', revision_conflict: 'conflict', duplicate_id: 'conflict', stream_already_consumed: 'conflict',
      resource_not_found: 'not_found',
      closed: 'stale', stale_context: 'stale', cancelled: 'stale', callback_revoked: 'stale', service_revoked: 'stale',
      timeout: 'stale', callback_timeout: 'stale', rpc_timeout: 'stale', agent_timeout: 'stale',
      busy: 'limit', pending_limit: 'limit', callback_limit: 'limit', subscription_limit: 'limit', response_too_large: 'limit',
      rpc_limit: 'limit', agent_history_limit: 'limit', consumer_too_slow: 'limit', invalid_response: 'unavailable',
    });
    const normalizeError = error => {
      const originalCode = typeof error?.code === 'string' ? error.code : '';
      const code = hasOwn(errorMessages, originalCode) ? originalCode
        : hasOwn(errorAliases, originalCode) ? errorAliases[originalCode] : 'unavailable';
      const originalMessage = typeof error?.message === 'string' ? error.message : typeof error === 'string' ? error : '';
      if (!hasOwn(errorMessages, originalCode) && !hasOwn(errorAliases, originalCode))
        console.error('[TavernHelper error] unmapped code=' + originalCode + ' message=' + originalMessage);
      const message = originalMessage.trim() && originalMessage !== originalCode ? originalMessage : errorMessages[code];
      return Object.assign(new Error(message), {code});
    };
    const fail = (code, message = errorMessages[code]) => {
      throw normalizeError({code, message});
    };
    const guardErrors = callback => function (...args) {
      try {
        const result = callback.apply(this, args);
        return result instanceof Promise ? result.catch(error => { throw normalizeError(error); }) : result;
      } catch (error) { throw normalizeError(error); }
    };
    const hostValue = action => {
      try { return action(); }
      catch (error) {
        if (error?.code === 'invalid') fail('unavailable', 'The host returned invalid data.');
        throw normalizeError(error);
      }
    };
    const transport = window.NyxSandbox;
    if (!transport || typeof transport.request !== 'function') fail('unavailable', 'The host transport is unavailable.');
    const chatSdk = window.Nyx?.chat;
    const variablesSdk = window.Nyx?.variables;
    const regexSdk = window.Nyx?.regex;
    const macrosSdk = window.Nyx?.macros;
    const presetSdk = window.Nyx?.preset;
    const resourcesSdk = window.Nyx?.resources;
    const worldbookStorage = window.Nyx?.storage;
    const audioStorage = window.Nyx?.storage;
    const author = guardErrors(installScope)();
    let closed = false, pending = 0;
    const check = () => { if (closed) fail('stale'); };
    const record = value => {
      if (!value || typeof value !== 'object' || Array.isArray(value)) fail('invalid');
      return value;
    };
    const clone = value => JSON.parse(JSON.stringify(value));
    const unsupported = () => { check(); fail('unsupported'); };
    const request = async (method, params = {}) => {
      check();
      if (pending >= 12) fail('limit', 'At most 12 host requests may be pending.');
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
    const exactOptions = (options, allowed) => {
      record(options);
      const prototype = Object.getPrototypeOf(options);
      if (prototype !== null && prototype !== Object.prototype ||
          Reflect.ownKeys(options).some(key => !allowed.includes(key))) fail('invalid');
      return options;
    };
    const textValue = (value, maximum, allowEmpty = false) => {
      if (typeof value !== 'string' || !allowEmpty && !value || value.includes('\0')) fail('invalid');
      if (value.length > maximum) fail('limit', `Text exceeds the ${maximum} character limit.`);
      return value;
    };
    const macroName = value => {
      textValue(value, 64);
      if (/[^A-Za-z0-9_]/.test(value)) fail('invalid');
      return value;
    };
    const resourceName = value => {
      textValue(value, 256);
      if (!value.trim() || /[\x00-\x1f\x7f]/.test(value)) fail('invalid');
      return value;
    };
    const jsonRecord = value => {
      record(value);
      const active = new Set();
      let nodes = 0;
      const validate = (item, depth) => {
        if (++nodes > 8000 || depth > 24) fail('limit', 'JSON exceeds the 8000 node or 24 level nesting limit.');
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
    const requireResourcesSdk = (...methods) => {
      check();
      if (!resourcesSdk || methods.some(method => typeof resourcesSdk[method] !== 'function')) fail('unsupported');
    };
    const resourceSelection = async () => {
      requireResourcesSdk('selection');
      const result = await resourcesSdk.selection();
      check();
      const selection = hostValue(() => jsonRecord(result));
      if (!Number.isSafeInteger(selection.sessionRevision) || selection.sessionRevision < 0) fail('unavailable');
      return selection;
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
    return {
      api: {},
      author, chatSdk, variablesSdk, regexSdk, macrosSdk, presetSdk, resourcesSdk, worldbookStorage,
      audioStorage, check, fail, guardErrors, hostValue, record, clone, unsupported, request, scriptId,
      messageId, hasOwn, exactOptions, textValue, macroName, resourceName, jsonRecord, supportedMethods,
      requireResourcesSdk, resourceSelection,
      isClosed: () => closed,
      revoke: () => { closed = true; },
    };
  }

  function installChatApi(shared) {
    const {
      api, chatSdk, check, fail, hostValue, record, clone, request, hasOwn, exactOptions,
    } = shared;
    let temporaryMessageSequence = 0;
    const messageList = value => {
      if (!Array.isArray(value)) fail('invalid');
      if (value.length > 1024) fail('limit', 'At most 1024 messages may be supplied.');
      return Array.from(value);
    };
    const requireChatSdk = (...methods) => {
      check();
      if (!chatSdk || methods.some(name => typeof chatSdk[name] !== 'function')) fail('unsupported');
    };
    let chatSnapshotCache = null, chatSnapshotTimer = null;
    const invalidateChatSnapshot = () => {
      chatSnapshotCache = null;
      if (chatSnapshotTimer !== null) clearTimeout(chatSnapshotTimer);
      chatSnapshotTimer = null;
    };
    const freezeChatSnapshot = value => {
      if (value && typeof value === 'object') {
        for (const child of Object.values(value)) freezeChatSnapshot(child);
        Object.freeze(value);
      }
      return value;
    };
    const chatSnapshot = async (...methods) => {
      requireChatSdk('readMessages', ...methods);
      if (!chatSnapshotCache) {
        const snapshot = (async () => {
          const messages = await chatSdk.readMessages(1024);
          check();
          if (!Array.isArray(messages)) fail('unavailable');
          if (messages.length >= 1024) fail('limit', 'The chat snapshot must contain fewer than 1024 messages.');
          const ids = new Set();
          for (const message of messages) {
            hostValue(() => record(message));
            if (typeof message.id !== 'string' || !/^[A-Za-z0-9_.:-]{1,128}$/.test(message.id) || ids.has(message.id) ||
                !['system', 'assistant', 'user'].includes(message.role) || typeof message.text !== 'string' ||
                !Number.isSafeInteger(message.swipeIndex) || message.swipeIndex < 0 ||
                message.swipeIndex > 63 || typeof message.hidden !== 'boolean' || !Array.isArray(message.swipes) ||
                Array.from(message.swipes).some(text => typeof text !== 'string')) fail('unavailable');
            if (message.text.length > 65536 || message.swipes.length > 64 ||
                Array.from(message.swipes).some(text => text.length > 65536)) fail('limit', 'Messages support 65536 characters and at most 64 swipes.');
            const swipes = message.swipes.length ? message.swipes : [message.text];
            if (message.swipeIndex >= swipes.length) fail('unavailable');
            ids.add(message.id);
          }
          return freezeChatSnapshot(clone(messages));
        })();
        chatSnapshotCache = snapshot;
        snapshot.then(() => {
          if (chatSnapshotCache === snapshot) chatSnapshotTimer = setTimeout(invalidateChatSnapshot, 0);
        }, () => {
          if (chatSnapshotCache === snapshot) invalidateChatSnapshot();
        });
      }
      const snapshot = chatSnapshotCache;
      const messages = await snapshot;
      check();
      if (chatSnapshotCache !== snapshot) return chatSnapshot(...methods);
      return messages;
    };
    const writeChatMessage = async (method, ...args) => {
      check();
      invalidateChatSnapshot();
      try {
        await chatSdk[method](...args);
        check();
      } finally {
        invalidateChatSnapshot();
      }
    };
    const chatHistory = async (args, brief) => {
      check();
      if (args.length > 1) fail('invalid');
      const index = args[0];
      if (index !== undefined && (!Number.isSafeInteger(index) || index < 0)) fail('invalid');
      const messages = await chatSnapshot();
      check();
      if (index !== undefined && index >= messages.length) fail('not_found', 'The requested message was not found.');
      const output = (message, index) => brief
        ? {index, role: message.role, text: Array.from(message.text).slice(0, 200).join('')}
        : clone(message);
      return index === undefined ? messages.map(output) : output(messages[index], index);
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
      if (index < 0 || index > length || (!boundary && index === length)) fail('not_found', 'The requested message index was not found.');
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
      if (hasOwn(patch, 'message')) {
        if (typeof patch.message !== 'string') fail('invalid');
        if (patch.message.length > 65536) fail('limit', 'Message text exceeds the 65536 character limit.');
      }
      let swipes = message.swipes.length ? [...message.swipes] : [message.text];
      if (hasOwn(patch, 'swipes')) {
        if (!Array.isArray(patch.swipes) || patch.swipes.length < 1 ||
            Array.from(patch.swipes).some(text => typeof text !== 'string')) fail('invalid');
        if (patch.swipes.length > 64 || Array.from(patch.swipes).some(text => text.length > 65536)) fail('limit', 'Swipes support 65536 characters and at most 64 entries.');
        swipes = [...patch.swipes];
      }
      const swipeIndex = hasOwn(patch, 'swipe_id') ? patch.swipe_id : message.swipeIndex;
      if (!Number.isSafeInteger(swipeIndex) || swipeIndex < 0) fail('invalid');
      if (swipeIndex >= swipes.length) fail('not_found', 'The requested swipe was not found.');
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
    const messages = {
      getChatHistoryBrief: (...args) => chatHistory(args, true),
      getChatHistoryDetail: (...args) => chatHistory(args, false),
      invalidateChatSnapshot: () => {
        check();
        invalidateChatSnapshot();
      },
      getChatMessages: async (...args) => {
        check();
        if (args.length < 1 || args.length > 2) fail('invalid');
        const options = exactOptions(args[1] === undefined ? {} : args[1], ['role', 'hide_state', 'include_swipes']);
        const role = options.role === undefined ? 'all' : options.role;
        const hideState = options.hide_state === undefined ? 'all' : options.hide_state;
        const includeSwipes = options.include_swipes === undefined ? false : options.include_swipes;
        if (!['all', 'system', 'assistant', 'user'].includes(role) ||
            !['all', 'hidden', 'unhidden'].includes(hideState) || typeof includeSwipes !== 'boolean') fail('invalid');
        const messages = await chatSnapshot();
        check();
        const bounds = queryRange(args[0], messages.length);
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
        const messages = await chatSnapshot();
        check();
        return messages.length - 1;
      },
      setChatMessages: async (...args) => {
        check();
        if (args.length < 1 || args.length > 2) fail('invalid');
        const changes = messageList(args[0]), options = exactOptions(args[1] === undefined ? {} : args[1], ['refresh']);
        requireRefresh(options);
        const messages = await chatSnapshot('updateMessage');
        check();
        const seen = new Set();
        const updates = changes.map(patch => {
          record(patch);
          const index = messageIndex(patch.message_id, messages.length);
          if (seen.has(index)) fail('invalid');
          seen.add(index);
          return {message: messages[index], next: setMessagePatch(patch, messages[index])};
        });
        for (const update of updates) {
          check();
          await writeChatMessage('updateMessage', update.message.id, update.next);
          check();
        }
      },
      setChatMessage: async (...args) => {
        check();
        if (args.length < 2 || args.length > 3) fail('invalid');
        const fields = typeof args[0] === 'string' ? {message: args[0]} : record(args[0]);
        const options = exactOptions(args[2] === undefined ? {} : args[2], ['swipe_id', 'refresh']);
        const swipeId = options.swipe_id === undefined ? 'current' : options.swipe_id;
        if (swipeId !== 'current' && (!Number.isSafeInteger(swipeId) || swipeId < 0)) fail('invalid');
        if (swipeId !== 'current' && swipeId > 63) fail('not_found', 'The requested swipe was not found.');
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
        check();
      },
      createChatMessages: async (...args) => {
        check();
        if (args.length < 1 || args.length > 2) fail('invalid');
        const values = messageList(args[0]), options = exactOptions(args[1] === undefined ? {} : args[1], ['insert_before', 'insert_at', 'refresh']);
        requireRefresh(options);
        if (options.insert_before !== undefined && options.insert_at !== undefined &&
            options.insert_before !== options.insert_at) fail('invalid');
        const position = options.insert_before !== undefined ? options.insert_before
          : options.insert_at === undefined ? 'end' : options.insert_at;
        if (position !== 'end' && !Number.isSafeInteger(position)) fail('invalid');
        const messages = await chatSnapshot('insertMessage');
        check();
        const beforeIndex = position === 'end' ? messages.length : messageIndex(position, messages.length, true);
        const inserts = values.map(value => {
          exactOptions(value, ['role', 'is_hidden', 'message', 'name', 'data', 'extra']);
          if (hasOwn(value, 'name') || hasOwn(value, 'data') || hasOwn(value, 'extra')) fail('unsupported');
          if (Object.keys(value).some(key => !['role', 'is_hidden', 'message'].includes(key)) ||
              !['system', 'assistant', 'user'].includes(value.role) || typeof value.message !== 'string' ||
              hasOwn(value, 'is_hidden') && typeof value.is_hidden !== 'boolean') fail('invalid');
          if (value.message.length > 65536) fail('limit', 'Message text exceeds the 65536 character limit.');
          return {
            id: temporaryMessageId(), role: value.role, text: value.message,
            swipeIndex: 0, hidden: value.is_hidden ?? false, swipes: [value.message],
          };
        });
        for (let offset = inserts.length - 1; offset >= 0; offset--) {
          check();
          await writeChatMessage('insertMessage', inserts[offset], beforeIndex);
          check();
        }
      },
      deleteChatMessages: async (...args) => {
        check();
        if (args.length < 1 || args.length > 2) fail('invalid');
        const indices = messageList(args[0]), options = exactOptions(args[1] === undefined ? {} : args[1], ['refresh']);
        requireRefresh(options);
        const messages = await chatSnapshot('deleteMessage');
        check();
        const seen = new Set();
        const ids = indices.map(value => {
          const index = messageIndex(value, messages.length);
          if (seen.has(index)) fail('invalid');
          seen.add(index);
          return messages[index].id;
        });
        for (const id of ids) {
          check();
          await writeChatMessage('deleteMessage', id);
          check();
        }
      },
      rotateChatMessages: async (...args) => {
        check();
        if (args.length < 3 || args.length > 4) fail('invalid');
        const withOffset = typeof args[2] === 'object' && args[2] !== null;
        if (withOffset && args.length !== 3) fail('invalid');
        const options = exactOptions(withOffset ? args[2] : args[3] === undefined ? {} : args[3],
          withOffset ? ['by', 'refresh'] : ['refresh']);
        requireRefresh(options);
        if (withOffset && !Number.isSafeInteger(options.by)) fail('invalid');
        const messages = await chatSnapshot('deleteMessage', 'insertMessage');
        check();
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
          check();
          await writeChatMessage('deleteMessage', message.id);
          check();
        }
        for (let offset = 0; offset < moved.length; offset++) {
          check();
          const message = moved[offset];
          await writeChatMessage('insertMessage', message, begin + offset);
          check();
        }
      },
    };
    const refresh = {
      refreshOneMessage: async (...args) => {
        check();
        if (args.length !== 1) fail('invalid');
        const index = args[0];
        if (!Number.isSafeInteger(index) || index < 0) fail('invalid');
        await request('display.refresh', {index});
        check();
        return true;
      },
    };
    return {messages, refresh, chatSnapshot, messageIndex, invalidateChatSnapshot};
  }

  function installCoreApi(shared, {chatSnapshot, messageIndex}) {
    const {
      api, variablesSdk, regexSdk, macrosSdk, presetSdk, check, fail, hostValue, record, clone, request,
      scriptId, messageId, hasOwn, exactOptions, textValue, macroName, resourceName, jsonRecord, resourceSelection,
    } = shared;
    const variableSchemas = new Map();
    const localMacros = new Map();
    const importRaw = async (kind, args) => {
      check();
      if (args.length !== 2) fail('invalid');
      const [fileName, content] = args;
      textValue(fileName, 512);
      if (!fileName.trim() || /[\x00-\x1f\x7f]/.test(fileName)) fail('invalid');
      const maximum = 16 * 1024 * 1024;
      if (typeof content !== 'string' && !(content instanceof Uint8Array) || !content.length) fail('invalid');
      if (content.length > maximum) fail('limit', 'Import content exceeds the 16 MiB limit.');
      if (typeof window.Nyx?.resources?.importRaw !== 'function' ||
          typeof content === 'string' && typeof TextEncoder !== 'function') fail('unsupported');
      const bytes = typeof content === 'string' ? new TextEncoder().encode(content) : new Uint8Array(content);
      if (bytes.length > maximum) fail('limit', 'Import content exceeds the 16 MiB limit.');
      check();
      const receipt = await window.Nyx.resources.importRaw(kind, fileName, bytes);
      check();
      return hostValue(() => record(receipt));
    };
    const substituteMacros = async (...args) => {
      check();
      if (args.length !== 1) fail('invalid');
      const text = textValue(args[0], 65536, true);
      const parts = [];
      let cursor = 0, outputLength = text.length;
      const replacementText = (value, original) => {
        textValue(value, 65536, true);
        const length = outputLength - original.length + value.length;
        if (length > 65536) fail('limit', 'Expanded text exceeds the 65536 character limit.');
        outputLength = length;
        return value;
      };
      for (const match of text.matchAll(/\{\{\s*([A-Za-z0-9_]{1,64})\s*(?:::([^{}]*))?\}\}/g)) {
        const callback = localMacros.get(match[1]);
        if (!callback) continue;
        if (match.index > cursor) parts.push({text: text.slice(cursor, match.index), local: false});
        let value = match[0];
        try {
          const result = await callback(match[2] ?? '');
          check();
          value = replacementText(result, match[0]);
        }
        catch (_) { check(); }
        check();
        parts.push({text: value, local: true});
        cursor = match.index + match[0].length;
      }
      if (cursor < text.length || !parts.length) parts.push({text: text.slice(cursor), local: false});
      for (const part of parts) {
        if (part.local) continue;
        try {
          const result = await request('macro.expand', {text: part.text});
          check();
          part.text = replacementText(result, part.text);
        }
        catch (_) { check(); }
      }
      return parts.map(part => part.text).join('');
    };
    const requirePresetSdk = (...methods) => {
      check();
      if (!presetSdk || methods.some(method => typeof presetSdk[method] !== 'function')) fail('unsupported');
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
      hostValue(() => record(catalog));
      if (catalog.revision == null || catalog.items == null) return null;
      if (!Number.isSafeInteger(catalog.revision) || catalog.revision < 0 || !Array.isArray(catalog.items)) fail('unavailable');
      const snapshot = hostValue(() => presetContent(catalog));
      for (const item of snapshot.items) {
        hostValue(() => record(item));
        if (item.name == null || item.id == null || item.revision == null) return null;
        hostValue(() => resourceName(item.name));
        hostValue(() => textValue(item.id, 256));
        if (!Number.isSafeInteger(item.revision) || item.revision < 0) fail('unavailable');
      }
      return snapshot;
    };
    const presetRequest = async (method, name) => {
      try {
        const result = await request(method, {name: resourceName(name)});
        check();
        return result ?? null;
      }
      catch (error) {
        check();
        if (error?.code === 'not_found' || error?.code === 'resource_not_found') return null;
        throw error;
      }
    };
    const readPreset = async (name = 'in_use') => {
      const value = await presetRequest('preset.get', name);
      check();
      return value == null ? null : hostValue(() => presetContent(value));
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
      let value;
      try { value = await presetRequest('preset.get', name); }
      catch (error) {
        check();
        if (error?.code === 'unavailable') return null;
        throw error;
      }
      check();
      const preset = value == null ? null : hostValue(() => presetContent(value));
      if (preset == null) return null;
      let field = null;
      for (const key of ['prompts', 'fields']) {
        if (!hasOwn(preset, key)) continue;
        const fields = preset[key];
        const matches = Array.isArray(fields)
          ? fields.map(value => hostValue(() => record(value))).filter(prompt => prompt.id === id || prompt.identifier === id)
          : hasOwn(hostValue(() => record(fields)), id) ? [hostValue(() => record(fields[id]))] : [];
        if (matches.length > 1 || field !== null && matches.length) fail('conflict');
        if (matches.length) field = matches[0];
      }
      if (field == null) return null;
      const extra = hasOwn(field, 'extra') ? hostValue(() => record(field.extra)) : {};
      for (const source of [field, extra]) {
        if (hasOwn(source, 'marker') && typeof source.marker !== 'boolean') fail('unavailable');
      }
      if (hasOwn(field, 'role') && !['system', 'user', 'assistant'].includes(field.role)) fail('unavailable');
      const marker = hasOwn(field, 'marker') ? field.marker : extra.marker;
      return marker === true ? 'placeholder' : field.role === 'system' ? 'system' : 'normal';
    };
    const presetTarget = async (catalog, name) => {
      if (!catalog) return null;
      if (name === 'in_use') {
        const current = await readPreset(name);
        check();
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
      check();
      const result = method === 'update' ? await presetSdk.update(name, preset, revision) : await presetSdk.create(name, preset);
      check();
      return result == null ? null : hostValue(() => record(result));
    };
    const selectPreset = async args => {
      check();
      if (args.length !== 1) fail('invalid');
      return presetRequest('preset.session', args[0]);
    };
    const resourceData = async (method, name = 'current') => {
      try {
        const result = await request(method, {name});
        check();
        if (result == null) return null;
        hostValue(() => record(result));
        if (!hasOwn(result, 'dto')) return result;
        const data = hostValue(() => record(result.dto));
        return {...data, id: data.id ?? result.expected?.characterId ?? null};
      } catch (error) {
        check();
        if (error?.code === 'not_found' || error?.code === 'conflict') return null;
        throw error;
      }
    };
    const currentResourceValue = async (args, method, fields) => {
      check();
      if (args.length) fail('invalid');
      const data = await resourceData(method);
      check();
      for (const field of fields) if (data?.[field] != null) return hostValue(() => textValue(data[field], 65536));
      return null;
    };
    const resourceAvatarPath = async (args, method) => {
      check();
      if (args.length > 1) fail('invalid');
      const data = await resourceData(method, resourceName(args[0] === undefined ? 'current' : args[0]));
      check();
      for (const field of ['avatar_path', 'avatarPath']) {
        if (data?.[field] != null) return hostValue(() => textValue(data[field], 65536, true)) || null;
      }
      if (data?.avatar == null) return null;
      const avatar = hostValue(() => textValue(data.avatar, 65536, true));
      return /[\\/]|^[a-z][a-z\d+.-]*:/i.test(avatar) ? avatar : null;
    };
    const resourceContent = (kind, value, update = false) => {
      const content = jsonRecord(value), character = kind === 'character';
      const allowed = character ? ['name', 'avatar', 'description', 'personality', 'scenario', 'first_messages']
        : ['name', 'avatar', 'avatar_id', 'description', 'title', 'lorebook', 'connections', 'position', 'depth', 'role', 'is_default'];
      if (Object.keys(content).some(key => !allowed.includes(key))) fail('unsupported');
      if (hasOwn(content, 'avatar') && content.avatar !== null) {
        if (typeof content.avatar !== 'string') fail('invalid');
        if (content.avatar.length > 65536) fail('limit', 'Avatar text exceeds the 65536 character limit.');
      }
      if (hasOwn(content, 'name')) {
        resourceName(content.name);
        if (!character && content.name.length > 96) fail('limit', 'Persona names may contain at most 96 characters.');
      }
      for (const field of character ? ['description', 'personality', 'scenario'] : ['description']) {
        if (hasOwn(content, field)) textValue(content[field], 65536, true);
      }
      if (character && hasOwn(content, 'first_messages')) {
        if (!Array.isArray(content.first_messages)) fail('invalid');
        for (const message of content.first_messages) textValue(message, 65536, true);
        if (update) fail('unsupported');
        if (content.first_messages.length > 1) fail('limit', 'At most one first message is supported.');
      }
      if (!character) {
        if (hasOwn(content, 'avatar_id') && content.avatar_id !== null) textValue(content.avatar_id, 256);
        if (hasOwn(content, 'title') && content.title !== null) textValue(content.title, 256, true);
        if (hasOwn(content, 'lorebook') && content.lorebook !== null) textValue(content.lorebook, 256, true);
        if (hasOwn(content, 'connections')) {
          if (!Array.isArray(content.connections)) fail('invalid');
          if (content.connections.length > 128) fail('limit', 'At most 128 persona connections are supported.');
          for (const item of content.connections) {
            exactOptions(item, ['type', 'id']);
            if (!['character', 'group'].includes(item.type)) fail('invalid');
            textValue(item.id, 256);
          }
        }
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
      check();
      if (result == null) return null;
      const catalog = kind === 'character' ? {items: result} : hostValue(() => record(result));
      if (catalog.items == null || kind === 'persona' && catalog.revision == null) return null;
      if (!Array.isArray(catalog.items) || kind === 'persona' &&
          (!Number.isSafeInteger(catalog.revision) || catalog.revision < 0)) fail('unavailable');
      const snapshot = hostValue(() => jsonRecord(catalog));
      for (const item of snapshot.items) {
        hostValue(() => record(item));
        if (item.id == null || item.name == null) return null;
        hostValue(() => textValue(item.id, 256));
        hostValue(() => resourceName(item.name));
        if (kind === 'persona' && item.avatar_id != null) hostValue(() => textValue(item.avatar_id, 256));
      }
      return snapshot;
    };
    const resourceTarget = async (kind, catalog, name) => {
      if (name === 'current') {
        const current = await resourceData(`${kind}.get`);
        check();
        name = current?.id ?? current?.avatar_id ?? current?.name;
        if (name == null) return null;
        hostValue(() => resourceName(name));
      }
      const ids = catalog.items.filter(item => item.id === name || kind === 'character' && `${item.id}.png` === name ||
        kind === 'persona' && item.avatar_id === name);
      const matches = ids.length ? ids : catalog.items.filter(item => item.name === name);
      if (matches.length > 1) fail('conflict', 'Multiple resources match the requested name.');
      return matches[0] ?? null;
    };
    const personaWriteTarget = async args => {
      check();
      if (args.length !== 2) fail('invalid');
      const [name, value] = args;
      resourceName(name);
      if (name.length > 96) fail('limit', 'Persona names may contain at most 96 characters.');
      const persona = resourceContent('persona', value), catalog = await resourceCatalog('persona');
      check();
      if (!catalog) return null;
      const current = await resourceTarget('persona', catalog, name);
      check();
      return {name, persona, catalog, current};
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
      if (!Array.isArray(value)) fail('invalid');
      if (value.length > 128) fail('limit', 'At most 128 regex rules are supported.');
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
        if (!Array.isArray(rule.trim_strings)) fail('invalid');
        if (rule.trim_strings.length > 32) fail('limit', 'At most 32 trim strings are supported per regex rule.');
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
    const outputRegexes = (rules, legacy = false) => hostValue(() => tavernRegexes(rules.map(rule => {
      record(rule);
      const placements = rule.scriptPlacements;
      if (!Array.isArray(placements)) fail('unavailable');
      if (placements.length > 5) fail('limit', 'At most five regex placements are supported.');
      if (new Set(placements).size !== placements.length ||
          Array.from(placements).some(value => !Object.values(regexSources).includes(value)) ||
          !['message', 'display', 'prompt', 'displayAndPrompt'].includes(rule.scope)) fail('unavailable');
      return {id: rule.id, script_name: rule.name, enabled: rule.enabled, ...(legacy ? {scope: 'global'} : {}),
        find_regex: rule.pattern, replace_string: rule.replacement, trim_strings: rule.trim,
        source: Object.fromEntries(Object.entries(regexSources).map(([key, value]) => [key, placements.includes(value)])),
        destination: {display: ['display', 'displayAndPrompt'].includes(rule.scope), prompt: ['prompt', 'displayAndPrompt'].includes(rule.scope)},
        run_on_edit: rule.runOnEdit, min_depth: rule.minDepth, max_depth: rule.maxDepth};
    })));
    const regexSnapshot = async (write = false) => {
      check();
      if (!regexSdk || typeof regexSdk.list !== 'function' || write && typeof regexSdk.replace !== 'function') fail('unsupported');
      const result = await regexSdk.list();
      check();
      const snapshot = hostValue(() => record(result));
      if (!Number.isSafeInteger(snapshot.revision) || snapshot.revision < 0 ||
          !Array.isArray(snapshot.rules)) fail('unavailable');
      if (snapshot.rules.length > 128) fail('limit', 'At most 128 regex rules are supported.');
      outputRegexes(snapshot.rules);
      return {revision: snapshot.revision, rules: clone(snapshot.rules)};
    };
    const inputRegexes = (rules, snapshot) => rules.map(rule => {
      const previous = snapshot.rules.find(item => item.id === rule.id);
      let source = {};
      if (previous?.scriptSource != null) {
        const document = hostValue(() => textValue(record(previous.scriptSource).document, 1024 * 1024));
        try { source = record(JSON.parse(document)); }
        catch (_) { fail('unavailable', 'The host returned invalid regex source JSON.'); }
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
    let importedRegexSequence = 0;
    const importTavernRegex = async args => {
      check();
      if (args.length !== 2) fail('invalid');
      const [fileName, content] = args;
      textValue(fileName, 512);
      if (!fileName.trim() || /[\x00-\x1f\x7f]/.test(fileName)) fail('invalid');
      textValue(content, 1024 * 1024);
      let parsed;
      try { parsed = JSON.parse(content); } catch (_) { return false; }
      if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed) || typeof parsed.findRegex !== 'string' || !parsed.findRegex) return false;
      const source = jsonRecord(parsed), snapshot = await regexSnapshot(true);
      check();
      if (snapshot.rules.length >= 128) fail('limit', 'At most 128 regex rules are supported.');
      let id;
      do { id = `regex_${Date.now().toString(36)}_${(++importedRegexSequence).toString(36)}`; }
      while (snapshot.rules.some(rule => rule.id === id));
      const placements = Array.isArray(source.placement) ? source.placement.filter(Number.isSafeInteger) : [];
      const retired = placements.includes(0);
      const rule = tavernRegexes([{id, script_name: fileName, enabled: source.disabled !== true,
        find_regex: source.findRegex, replace_string: source.replaceString ?? '',
        trim_strings: Array.isArray(source.trimStrings) ? [...new Set(source.trimStrings.filter(item =>
          typeof item === 'string' && item && !item.includes('\0')))] : [],
        source: Object.fromEntries(Object.entries(regexCodes).map(([key, code]) =>
          [key, placements.includes(code) || retired && placements.length === 1 && [1, 2, 5].includes(code)])),
        destination: {display: retired || source.markdownOnly === true, prompt: retired || source.promptOnly === true},
        run_on_edit: source.runOnEdit === true,
        min_depth: source.minDepth == null || source.minDepth < 0 ? null : source.minDepth,
        max_depth: source.maxDepth == null || source.maxDepth < 0 ? null : source.maxDepth}])[0];
      const imported = inputRegexes([rule], snapshot)[0];
      imported.macros = source.substituteRegex === true || source.substituteRegex === 1 ? 'raw'
        : source.substituteRegex === 2 ? 'escaped' : 'none';
      imported.scriptSource = {document: JSON.stringify({...source, id, scriptName: fileName}), fallbackName: fileName};
      check();
      await regexSdk.replace([...snapshot.rules, imported], snapshot.revision);
      check();
      return true;
    };
    const formatRegexText = async (text, source, destination, depth) => {
      check();
      try {
        const snapshot = await regexSnapshot();
        check();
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
              if (pieceLength > 1024 * 1024) fail('limit', 'Regex replacement exceeds the 1048576 character limit.');
              return captured;
            });
            length += replacement.length - captures[0].length;
            if (length > 1024 * 1024) fail('limit', 'Regex output exceeds the 1048576 character limit.');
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
      check();
      if (!messages.length) {
        if (Number.isSafeInteger(target)) fail('not_found', 'The requested message was not found.');
        return text;
      }
      const index = target === 'last' ? messages.length - 1 : target === 'last_user' || target === 'last_char'
        ? messages.map(message => message.role).lastIndexOf(target === 'last_user' ? 'user' : 'assistant')
        : messageIndex(target, messages.length);
      if (index < 0 || messages[index].role === 'system') return text;
      return formatRegexText(text, messages[index].role === 'user' ? 'user_input' : 'ai_output', 'display', messages.length - index - 1);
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
    const scriptScope = option => {
      if (!option || option.type !== 'character' || Object.keys(option).some(key => key !== 'type')) fail('unsupported');
      scriptId();
    };
    const fileKey = name => {
      if (typeof name !== 'string' || !name) fail('invalid');
      if (name.length > 104) fail('limit', 'File names may contain at most 104 characters.');
      return 'tavern-file.' + Array.from(new TextEncoder().encode(name))
        .map(byte => byte.toString(16).padStart(2, '0')).join('');
    };
    const runSlash = async raw => {
      check();
      let pipe = '';
      const injected = [];
      for (const line of raw.split('\n')) {
        check();
        const command = line.trim();
        if (!command) continue;
        if (!command.startsWith('/')) fail('invalid');
        const space = command.indexOf(' ');
        const name = (space < 0 ? command.slice(1) : command.slice(1, space)).toLowerCase();
        const argument = (space < 0 ? '' : command.slice(space + 1)).replaceAll('{{pipe}}', pipe).trim();
        if (name === 'setvar' || name === 'setglobalvar' || name === 'setchatvar') {
          const index = argument.indexOf('=');
          if (index <= 0) fail('invalid');
          const key = argument.slice(0, index).trim();
          const type = name === 'setglobalvar' ? 'global' : 'chat';
          const current = await api.getVariables({type});
          check();
          await api.replaceVariables({...current, [key]: argument.slice(index + 1)}, {type});
          check();
          pipe = argument.slice(index + 1);
        } else if (name === 'getvar' || name === 'getglobalvar' || name === 'listvar') {
          const type = name === 'getglobalvar' ? 'global' : 'chat';
          const values = await api.getVariables({type});
          check();
          pipe = name === 'listvar' ? Object.keys(values).join(' ') : (values[argument] == null ? '' : String(values[argument]));
        } else if (name === 'flushvar') {
          await api.replaceVariables({}, {type: 'chat'});
          check();
          pipe = '';
        } else if (name === 'delvar') {
          await api.deleteVariable(argument, {type: 'chat'});
          check();
          pipe = '';
        } else if (name === 'addvar' || name === 'addglobalvar') {
          const index = argument.indexOf('=');
          if (index <= 0) fail('invalid');
          const key = argument.slice(0, index).trim();
          const type = name === 'addglobalvar' ? 'global' : 'chat';
          const current = await api.getVariables({type});
          check();
          const next = String(Number(current[key] ?? 0) + Number(argument.slice(index + 1)));
          if (!Number.isFinite(Number(next))) fail('invalid');
          await api.replaceVariables({...current, [key]: next}, {type});
          check();
          pipe = next;
        } else if (name === 'stop') {
          await api.stopAllGeneration().catch(() => {});
          check();
          pipe = '';
        } else if (name === 'trigger') {
          api.eventEmit('trigger', argument);
          pipe = '';
        } else if (name === 'mulvar' || name === 'divvar') {
          const index = argument.indexOf('=');
          if (index <= 0) fail('invalid');
          const key = argument.slice(0, index).trim();
          const value = Number(argument.slice(index + 1));
          if (!Number.isFinite(value) || (name === 'divvar' && value === 0)) fail('invalid');
          const current = await api.getVariables({type: 'chat'});
          check();
          const next = String(Number(current[key] ?? 0) * (name === 'mulvar' ? value : 1 / value));
          await api.replaceVariables({...current, [key]: next}, {type: 'chat'});
          check();
          pipe = next;
        } else if (name === 'sendas') {
          const index = argument.indexOf('=');
          const speaker = index > 0 ? argument.slice(0, index).trim() : '';
          const text = index > 0 ? argument.slice(index + 1).trim() : argument;
          if (!speaker) fail('invalid');
          await api.createChatMessages([{role: 'assistant', name: speaker, message: text}]);
          check();
          pipe = '';
        } else if (name === 'continue' || name === 'impersonate') {
          const text = await api.generate('');
          check();
          if (typeof text === 'string') {
            pipe = text;
            if (text) {
              await api.createChatMessages([{role: name === 'continue' ? 'assistant' : 'user', message: text}]);
              check();
            }
          }
        } else if (name === 'inject') {
          const id = `slash-inject-${injected.length}-${Date.now()}`;
          await api.injectPrompts([{id, content: argument, position: 'inChat', depth: 0, role: 'system'}]);
          check();
          injected.push(id);
          pipe = '';
        } else if (name === 'listinjects') {
          pipe = injected.join(' ');
        } else if (name === 'flushinject') {
          await api.uninjectPrompts([...injected]);
          check();
          injected.length = 0;
          pipe = '';
        } else if (name === 'cut') {
          const limit = argument ? Number(argument) : 200;
          if (!Number.isSafeInteger(limit) || limit < 0) fail('invalid');
          pipe = Array.from(pipe).slice(0, limit).join('');
        } else if (name === 'random') {
          const choices = argument.split('|').map(item => item.trim()).filter(Boolean);
          if (!choices.length) fail('invalid');
          pipe = choices[Math.floor(Math.random() * choices.length)];
        } else if (name === 'echo' || name === 'pass') {
          pipe = argument;
        } else if (name === 'send' || name === 'message' || name === 'sys' || name === 'comment') {
          await api.createChatMessages([{role: name === 'send' ? 'user' : name === 'message' ? 'assistant' : 'system',
            message: argument, is_hidden: name === 'comment'}]);
          check();
          pipe = '';
        } else {
          fail('unsupported');
        }
      }
      return pipe;
    };
    const resources = {
      getTavernHelperVersion: () => { check(); return '1.0.0'; },
      getTavernHelperExtensionId: () => { check(); return 'nyx-tavern-helper'; },
      getCharacter: (name = 'current') => request('character.get', {name}),
      getCharData: async (...args) => {
        check();
        if (args.length > 1) fail('invalid');
        const name = resourceName(args[0] === undefined ? 'current' : args[0]);
        try {
          const result = await request('character.get', {name});
          check();
          if (result == null) return null;
          const data = hasOwn(hostValue(() => record(result)), 'dto') ? result.dto : result;
          return data == null ? null : hostValue(() => clone(record(data)));
        } catch (error) {
          check();
          if (error?.code === 'not_found' || error?.code === 'resource_not_found') return null;
          throw error;
        }
      },
      getCharacterNames: async () => {
        const items = await request('character.catalog');
        check();
        return items.map(item => item.name);
      },
      getCharacterIds: async () => {
        const items = await request('character.catalog');
        check();
        return items.map(item => `${item.id}.png`);
      },
      importRawCharacter: (...args) => importRaw('character', args),
      importRawPreset: (...args) => importRaw('preset', args),
      importRawWorldbook: (...args) => importRaw('worldbook', args),
      importRawChat: (...args) => importRaw('chat', args),
      getCurrentCharacterName: (...args) => currentResourceValue(args, 'character.get', ['name']),
      getCurrentCharacterId: (...args) => currentResourceValue(args, 'character.get', ['id', 'avatar']),
      getCharAvatarPath: (...args) => resourceAvatarPath(args, 'character.get'),
      createCharacter: async (name, character = {}) => {
        const receipt = await request('character.create', {name, character});
        check();
        if (typeof receipt?.created !== 'boolean') fail('unavailable');
        return receipt.created;
      },
      createOrReplaceCharacter: async (...args) => {
        check();
        if (args.length !== 2) fail('invalid');
        const [name, value] = args;
        resourceName(name);
        const character = resourceContent('character', value), catalog = await resourceCatalog('character');
        check();
        if (!catalog) return null;
        const current = await resourceTarget('character', catalog, name);
        check();
        if (name === 'current' && !current) return null;
        if (current) resourceContent('character', character, true);
        else if (hasOwn(character, 'name') && character.name !== name) fail('invalid');
        const receipt = await request(current ? 'character.update' : 'character.create', {name: current?.id ?? name, character});
        check();
        if (receipt == null || hostValue(() => record(receipt)).created == null) return null;
        if (typeof receipt.created !== 'boolean') fail('unavailable');
        return receipt.created;
      },
      updateCharacterWith: async (...args) => {
        check();
        if (args.length !== 2 || typeof args[1] !== 'function') fail('invalid');
        const [name, updater] = args;
        resourceName(name);
        const catalog = await resourceCatalog('character');
        check();
        if (!catalog) return null;
        const current = await resourceTarget('character', catalog, name);
        check();
        if (!current) return null;
        const previous = await api.getCharData(current.id);
        check();
        if (previous == null) return null;
        const next = jsonRecord(updater(clone(previous)));
        check();
        const changed = Object.fromEntries(Object.entries(next).filter(([key, value]) =>
          !hasOwn(previous, key) || JSON.stringify(value) !== JSON.stringify(previous[key])));
        const character = resourceContent('character', changed, true);
        const receipt = await request('character.update', {name: current.id, character});
        check();
        if (receipt == null || hostValue(() => record(receipt)).created == null) return null;
        if (receipt.created !== false) fail('unavailable');
        return clone(next);
      },
      replaceCharacter: async (name, character) => { await request('character.update', {name, character}); check(); },
      deleteCharacter: async (name, options = {}) => {
        record(options);
        if (Object.keys(options).some(key => key !== 'delete_chats')) fail('unsupported');
        return request('character.delete', {name, deleteChats: options.delete_chats === true});
      },
      getPersona: (name = 'current') => request('persona.get', {name}),
      getPersonas: async () => {
        check();
        const catalog = await request('persona.catalog');
        check();
        return Array.isArray(catalog?.items) ? catalog.items.map(item => clone(item)) : [];
      },
      getPersonaNames: async () => {
        const catalog = await request('persona.catalog');
        check();
        return catalog.items.map(item => item.name);
      },
      getPersonaIds: async () => {
        const catalog = await request('persona.catalog');
        check();
        return catalog.items.map(item => item.avatar_id);
      },
      getCurrentPersonaName: (...args) => currentResourceValue(args, 'persona.get', ['name']),
      getCurrentPersonaId: (...args) => currentResourceValue(args, 'persona.get', ['avatar_id', 'avatarId']),
      getPersonaAvatarPath: (...args) => resourceAvatarPath(args, 'persona.get'),
      createPersona: async (...args) => {
        const target = await personaWriteTarget(args);
        check();
        if (!target) return null;
        const {name, persona, catalog, current} = target;
        if (current) return false;
        if (name === 'current') return null;
        if (hasOwn(persona, 'name') && persona.name !== name) fail('invalid');
        const result = await request('persona.create', {name, persona, expectedRevision: catalog.revision});
        check();
        if (result == null) return null;
        if (typeof result !== 'boolean') fail('unavailable');
        return result;
      },
      createOrReplacePersona: async (...args) => {
        const target = await personaWriteTarget(args);
        check();
        if (!target) return null;
        const {name, persona, catalog, current} = target;
        if (name === 'current' && !current) return null;
        if (!current && hasOwn(persona, 'name') && persona.name !== name) fail('invalid');
        const result = await request(current ? 'persona.update' : 'persona.create', {
          name: current?.id ?? name, persona: {...(current ? {name: current.name} : {}), ...persona},
          expectedRevision: catalog.revision,
        });
        check();
        if (result == null) return null;
        if (typeof result !== 'boolean') fail('unavailable');
        return result && !current;
      },
      replacePersona: async (name, persona) => {
        const catalog = await request('persona.catalog');
        check();
        await request('persona.update', {name, persona, expectedRevision: catalog.revision});
        check();
      },
      updatePersonaWith: async (name, updater) => {
        check();
        if (typeof updater !== 'function') fail('invalid');
        const catalog = await request('persona.catalog');
        check();
        const matches = catalog.items.filter(item => item.name === name || item.id === name || item.avatar_id === name);
        if (matches.length !== 1) fail(matches.length ? 'conflict' : 'not_found');
        const value = await updater(clone(matches[0]));
        check();
        const next = record(value);
        await request('persona.update', {name, persona: next, expectedRevision: catalog.revision});
        check();
        return next;
      },
      deletePersona: async name => {
        const catalog = await request('persona.catalog');
        check();
        return request('persona.delete', {name, expectedRevision: catalog.revision});
      },
      setDefaultPersona: async (name = null) => {
        check();
        if (name !== null) resourceName(name);
        const catalog = await resourceCatalog('persona');
        check();
        if (!catalog) return null;
        const current = name === null ? null : await resourceTarget('persona', catalog, name);
        check();
        if (name !== null && !current) fail('not_found');
        await request('persona.default.set', {name: current?.id ?? null, expectedRevision: catalog.revision});
        check();
      },
      getPreset: readPreset,
      getLoadedPresetName: async () => {
        const preset = await readPreset();
        check();
        return preset?.name ?? null;
      },
      getPresetCatalog: async () => {
        const catalog = await presetCatalog();
        check();
        return catalog?.items ?? [];
      },
      getPresetNames: async (...args) => {
        check();
        if (args.length) fail('invalid');
        const names = await request('preset.names');
        check();
        if (names == null) return null;
        if (!Array.isArray(names)) fail('unavailable');
        return hostValue(() => Array.from(names, resourceName));
      },
      isPresetNormalPrompt: async (...args) => {
        const kind = await presetPromptKind(args);
        check();
        return kind === 'normal';
      },
      isPresetPlaceholderPrompt: async (...args) => {
        const kind = await presetPromptKind(args);
        check();
        return kind === 'placeholder';
      },
      isPresetSystemPrompt: async (...args) => {
        const kind = await presetPromptKind(args);
        check();
        return kind === 'system';
      },
      createPreset: async (name, preset) => {
        check();
        resourceName(name);
        const content = presetContent(preset, name);
        const catalog = await presetCatalog('create');
        check();
        if (!catalog) return null;
        if (name === 'in_use') return false;
        const current = await presetTarget(catalog, name);
        check();
        if (current) return false;
        const result = await writePreset('create', name, content);
        check();
        return result == null ? null : true;
      },
      createOrReplacePreset: async (name, preset) => {
        check();
        resourceName(name);
        const content = presetContent(preset, name), catalog = await presetCatalog();
        check();
        if (!catalog) return null;
        const current = await presetTarget(catalog, name);
        check();
        if (name === 'in_use' && !current) return null;
        const result = await writePreset(current ? 'update' : 'create', current?.name ?? name, content, catalog.revision);
        check();
        return result == null ? null : !current;
      },
      replacePreset: async (name, preset) => {
        check();
        resourceName(name);
        const content = presetContent(preset, name), catalog = await presetCatalog('update');
        check();
        const current = await presetTarget(catalog, name);
        check();
        if (!current) return null;
        const result = await writePreset('update', current.name, content, catalog.revision);
        check();
        if (result == null) return null;
      },
      updatePresetWith: async (name, updater) => {
        check();
        resourceName(name);
        if (typeof updater !== 'function') fail('invalid');
        const catalog = await presetCatalog('update');
        check();
        const current = await presetTarget(catalog, name);
        check();
        if (!current) return null;
        const previous = await readPreset(current.name);
        check();
        if (!previous) return null;
        const next = await updater(previous);
        check();
        const content = presetContent(next, current.name);
        const result = await writePreset('update', current.name, content, catalog.revision);
        check();
        return result == null ? null : clone(content);
      },
      deletePreset: async name => {
        check();
        resourceName(name);
        if (name === 'in_use') fail('invalid');
        const catalog = await presetCatalog('delete');
        check();
        const current = await presetTarget(catalog, name);
        check();
        if (!catalog) return null;
        if (!current) return false;
        check();
        const result = await presetSdk.delete(current.name);
        check();
        if (result == null) return null;
        if (typeof result !== 'boolean') fail('unavailable');
        return result;
      },
      renamePreset: async (name, nextName) => {
        check();
        resourceName(name);
        resourceName(nextName);
        if (name === 'in_use' || nextName === 'in_use') fail('invalid');
        const catalog = await presetCatalog('update');
        check();
        const current = await presetTarget(catalog, name);
        check();
        if (!catalog) return null;
        if (!current) return false;
        if (name === nextName) return true;
        const next = await presetTarget(catalog, nextName);
        check();
        if (next) return false;
        const previous = await readPreset(name);
        check();
        if (!previous) return null;
        const content = presetContent({...previous, name: nextName});
        check();
        const result = await presetSdk.update(name, content, catalog.revision);
        check();
        if (result == null) return null;
        hostValue(() => record(result));
        return true;
      },
      setDefaultPreset: (...args) => selectPreset(args),
      setPreset: (...args) => selectPreset(args),
      loadPreset: (...args) => selectPreset(args),
    };
    const scripts = {
      getTavernRegexes: async (...args) => {
        check();
        if (args.length > 1) fail('invalid');
        const option = regexOptions(args[0], true);
        const snapshot = await regexSnapshot();
        check();
        return outputRegexes(snapshot.rules, option.legacy)
          .filter(rule => option.enableState === 'all' || rule.enabled === (option.enableState === 'enabled'));
      },
      isCharacterTavernRegexesEnabled: async (...args) => {
        check();
        if (args.length) fail('invalid');
        const selection = await resourceSelection();
        check();
        return selection?.characterRegexEnabled === true;
      },
      replaceTavernRegexes: async (...args) => {
        check();
        if (args.length < 1 || args.length > 2) fail('invalid');
        regexOptions(args[1]);
        const rules = tavernRegexes(args[0]), snapshot = await regexSnapshot(true);
        check();
        await regexSdk.replace(inputRegexes(rules, snapshot), snapshot.revision);
        check();
      },
      updateTavernRegexesWith: async (...args) => {
        check();
        if (args.length < 1 || args.length > 2 || typeof args[0] !== 'function') fail('invalid');
        const option = regexOptions(args[1]), snapshot = await regexSnapshot(true);
        check();
        const next = await args[0](outputRegexes(snapshot.rules, option.legacy));
        check();
        const rules = inputRegexes(tavernRegexes(next), snapshot);
        check();
        await regexSdk.replace(rules, snapshot.revision);
        check();
        return outputRegexes(rules, option.legacy);
      },
      importRawTavernRegex: (...args) => importTavernRegex(args),
      formatAsDisplayedMessage: formatDisplayedMessage,
      formatAsTavernRegexedString: formatTavernRegex,
      substitudeMacros: substituteMacros,
      substituteMacros,
      getScriptTrees: async (option = {}) => {
        scriptScope(option);
        const script = await request('script.read');
        check();
        return script.trees;
      },
      getScriptName: async () => {
        scriptId();
        const script = await request('script.read');
        check();
        return script.name;
      },
      getScriptInfo: async () => {
        scriptId();
        const script = await request('script.read');
        check();
        return script.info;
      },
      replaceScriptInfo: async info => { scriptId(); await request('script.info', {info}); check(); },
      setScriptInfo: async (id, info) => {
        if (id !== scriptId()) fail('unsupported');
        await request('script.info', {info});
        check();
      },
      replaceScriptTrees: async (trees, option = {}) => {
        scriptScope(option);
        const current = await request('script.read');
        check();
        await request('script.replace', {trees, expected: current.trees});
        check();
      },
      updateScriptTreesWith: async (updater, option = {}) => {
        scriptScope(option);
        if (typeof updater !== 'function') fail('invalid');
        const current = await request('script.read');
        check();
        const next = await updater(clone(current.trees));
        check();
        await request('script.replace', {trees: next, expected: current.trees});
        check();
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
    };
    const utilities = {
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
        return hostValue(() => record(values));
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
          if (current != null) values = {...values, ...hostValue(() => jsonRecord(current))};
        }
        return values;
      },
      triggerSlash: async (...args) => {
        check();
        if (args.length !== 1 || typeof args[0] !== 'string') fail('invalid');
        return runSlash(args[0]);
      },
      triggerSlashWithResult: async (...args) => {
        check();
        if (args.length !== 1 || typeof args[0] !== 'string') fail('invalid');
        const pipe = await runSlash(args[0]);
        check();
        return {pipe};
      },
    };
    const generation = {
      getProxyPresetNames: async () => {
        check();
        const names = await request('preset.names');
        check();
        return Array.isArray(names) ? names.filter(name => typeof name === 'string') : [];
      },
      generate: (...args) => {
        check();
        if (args.length < 1 || args.length > 2 || typeof args[0] !== 'string') fail('invalid');
        return window.Nyx.generation.legacy.generate(args[0]);
      },
      generateRaw: (...args) => {
        check();
        if (args.length !== 1) fail('invalid');
        return window.Nyx.generation.legacy.generateRaw(record(args[0]));
      },
      stopGenerationById: (...args) => {
        check();
        if (args.length > 1) fail('invalid');
        return window.Nyx.generation.legacy.stopGenerationById(args[0]);
      },
      stopAllGeneration: (...args) => {
        check();
        if (args.length) fail('invalid');
        return window.Nyx.generation.legacy.stopAllGeneration();
      },
      injectPrompts: async (...args) => {
        check();
        if (args.length < 1 || args.length > 2 || !Array.isArray(args[0])) fail('invalid');
        for (const entry of args[0]) {
          record(entry);
          check();
          await window.Nyx.prompt.inject({
            id: entry.id,
            content: entry.content,
            position: entry.position,
            depth: entry.depth,
            role: entry.role,
          });
          check();
        }
        return true;
      },
      uninjectPrompts: async (...args) => {
        check();
        if (args.length !== 1 || !Array.isArray(args[0])) fail('invalid');
        for (const id of args[0]) {
          check();
          await window.Nyx.prompt.uninject(id);
          check();
        }
        return true;
      },
    };
    const variables = {
      registerMacroLike: async (...args) => {
        check();
        if (args.length !== 2) fail('invalid');
        const name = macroName(args[0]), callback = args[1];
        if (typeof callback === 'function') {
          if (!localMacros.has(name) && localMacros.size >= 64) fail('limit', 'At most 64 local macros are supported.');
          localMacros.set(name, callback);
        } else {
          textValue(callback, 128);
          if (/[^A-Za-z0-9_.:-]/.test(callback)) fail('invalid');
          if (typeof macrosSdk?.register !== 'function') fail('unsupported');
          check();
          await macrosSdk.register(name, callback);
          check();
          localMacros.delete(name);
        }
        return true;
      },
      unregisterMacroLike: async (...args) => {
        check();
        if (args.length !== 1) fail('invalid');
        const name = macroName(args[0]);
        if (localMacros.delete(name)) return true;
        if (typeof macrosSdk?.unregister !== 'function') fail('unsupported');
        check();
        await macrosSdk.unregister(name);
        check();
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
        const value = await args[0](clone(current));
        check();
        const next = record(value);
        await api.replaceVariables(next, option);
        check();
        return clone(next);
      },
      insertOrAssignVariables: async (values, options) => {
        check();
        if (!values || typeof values !== 'object' || Array.isArray(values)) fail('invalid');
        const scope = options && options.type ? options.type : 'chat';
        check();
        await window.Nyx.variables.patchScope(scope, values);
        check();
        return true;
      },
      insertVariables: async (values, options) => {
        check();
        if (!values || typeof values !== 'object' || Array.isArray(values)) fail('invalid');
        const scope = options && options.type ? options.type : 'chat';
        const patch = {};
        for (const [key, value] of Object.entries(values)) patch[key] = {$ifAbsent: value};
        check();
        await window.Nyx.variables.patchScope(scope, patch);
        check();
        return true;
      },
      deleteVariable: async (key, options) => {
        check();
        if (typeof key !== 'string' || !key) fail('invalid');
        const scope = options && options.type ? options.type : 'chat';
        const current = await window.Nyx.variables.readScope(scope);
        check();
        if (!(key in current)) return false;
        delete current[key];
        check();
        await window.Nyx.variables.replaceScope(scope, current);
        check();
        return true;
      },
    };
    const files = {
      getTavernFile: async name => {
        check();
        const value = await window.Nyx.storage.get(fileKey(name));
        check();
        return value ?? null;
      },
      uploadTavernFile: async (name, content) => {
        check();
        if (typeof content !== 'string') fail('invalid');
        await window.Nyx.storage.set(fileKey(name), content);
        check();
        return name;
      },
      deleteTavernFile: async name => {
        check();
        await window.Nyx.storage.delete(fileKey(name));
        check();
        return true;
      },
    };
    return {
      resources, scripts, utilities, generation, variables, files,
      resourceData, resourceCatalog, resourceTarget,
      clearLocalMacros: () => localMacros.clear(),
    };
  }

  function installWorldbookApi(shared, {resourceData, resourceCatalog, resourceTarget}) {
    const {
      api, resourcesSdk, worldbookStorage, check, fail, hostValue, record, clone, request, hasOwn,
      exactOptions, textValue, resourceName, jsonRecord, requireResourcesSdk, resourceSelection,
    } = shared;
    const worldbookNames = value => {
      const names = Array.isArray(value) ? value : record(value).names;
      if (!Array.isArray(names)) fail('invalid');
      return Array.from(names, resourceName);
    };
    const resourceCatalogSnapshot = async (scope = 'global') => {
      requireResourcesSdk('catalog');
      const result = await resourcesSdk.catalog({scope});
      check();
      const catalog = hostValue(() => record(result));
      const catalogRevision = catalog.catalogRevision ?? catalog.revision;
      if (!Number.isSafeInteger(catalogRevision) || catalogRevision < 0 || !Array.isArray(catalog.resources)) fail('unavailable');
      const resources = catalog.resources.map(item => hostValue(() => {
        record(item);
        textValue(item.id, 256);
        resourceName(item.name);
        return {...item};
      }));
      return {catalogRevision, resources};
    };
    const namedWorldbook = (catalog, name) => {
      resourceName(name);
      const matches = catalog.resources.filter(item => item.kind === 'worldbook' && item.name === name);
      if (matches.length > 1) fail('conflict');
      return matches[0] ?? null;
    };
    const boundWorldbookNames = names => {
      const result = worldbookNames(names);
      if (result.length > 128) fail('limit', 'At most 128 worldbooks may be bound.');
      if (new Set(result).size !== result.length) fail('invalid');
      return result;
    };
    const characterWorldbooks = value => {
      const bindings = exactOptions(value, ['primary', 'additional']);
      return {primary: bindings.primary == null ? null : resourceName(bindings.primary),
        additional: boundWorldbookNames(bindings.additional ?? [])};
    };
    const worldbookIds = (catalog, names) => boundWorldbookNames(names).map(name => {
      const item = namedWorldbook(catalog, name);
      if (!item) fail('not_found');
      return item.id;
    });
    const worldbookNamesForIds = (catalog, ids) => {
      if (!Array.isArray(ids)) fail('unavailable');
      if (ids.length > 128) fail('limit', 'At most 128 worldbooks may be bound.');
      return ids.map(id => {
        hostValue(() => textValue(id, 256));
        const item = catalog.resources.find(resource => resource.kind === 'worldbook' && resource.id === id);
        if (!item) fail('not_found');
        return item.name;
      });
    };
    const chatWorldbookName = names => {
      if (names == null) return null;
      const values = boundWorldbookNames(names);
      if (values.length > 1) fail('limit', 'At most one chat worldbook may be bound.');
      return values[0] ?? null;
    };
    const worldbookCatalog = async () => {
      const result = await request('worldbook.names');
      check();
      let names = hostValue(() => worldbookNames(result));
      let catalogRevision = Array.isArray(result) ? undefined : result.catalogRevision;
      if (catalogRevision == null) {
        const catalog = await resourceCatalogSnapshot();
        check();
        catalogRevision = catalog.catalogRevision;
        names = catalog.resources.filter(item => item.kind === 'worldbook')
          .map(item => resourceName(item.name));
      }
      if (!Number.isSafeInteger(catalogRevision) || catalogRevision < 0) fail('unavailable');
      return {names, catalogRevision};
    };
    const worldbookSettingLimits = {scanDepth: 1000, budget: 65536, tokenBudget: 65536,
      maxRecursionDepth: 32, minActivations: 128};
    const worldbookSettingsValue = value => {
      const settings = exactOptions(jsonRecord(value), [...Object.keys(worldbookSettingLimits), 'recursive']);
      for (const [field, setting] of Object.entries(settings)) {
        if (field === 'recursive' ? typeof setting !== 'boolean'
          : !Number.isSafeInteger(setting) || setting < 0 || setting > worldbookSettingLimits[field]) fail('invalid');
      }
      return settings;
    };
    const worldbookSettingsTarget = async name => {
      const catalog = await resourceCatalogSnapshot('session');
      check();
      const books = catalog.resources.filter(item => item.kind === 'worldbook');
      const ids = books.filter(item => item.id === name);
      const matches = ids.length ? ids : books.filter(item => item.name === name);
      if (matches.length > 1) fail('conflict');
      return matches[0] ?? null;
    };
    const readWorldbookSettingsStore = async () => {
      check();
      if (!worldbookStorage || typeof worldbookStorage.get !== 'function') fail('unsupported');
      const raw = await worldbookStorage.get('worldbook.perBook');
      check();
      if (raw == null) return {};
      if (typeof raw !== 'string') fail('unavailable');
      return hostValue(() => record(JSON.parse(raw)));
    };
    const storedWorldbookSettings = (values, book) => {
      const key = hasOwn(values, book.id) ? book.id : hasOwn(values, book.name) ? book.name : null;
      return key === null ? null : hostValue(() => worldbookSettingsValue(values[key]));
    };
    let worldbookSettingsQueue = Promise.resolve();
    const withWorldbookSettings = action => {
      const result = worldbookSettingsQueue.then(() => { check(); return action(); });
      worldbookSettingsQueue = result.catch(() => {});
      return result;
    };
    const worldbookEntries = entries => {
      if (!Array.isArray(entries)) fail('invalid');
      if (entries.length > 1000) fail('limit', 'At most 1000 worldbook entries are supported.');
      return Array.from(entries, jsonRecord);
    };
    const readWorldbookForWrite = async name => {
      check();
      resourceName(name);
      const catalog = await worldbookCatalog();
      check();
      if (!catalog.names.includes(name)) fail('not_found');
      const current = await request('worldbook.get', {name});
      check();
      return {catalog, entries: hostValue(() => worldbookEntries(record(current).entries))};
    };
    const writeWorldbook = (method, name, entries, catalog) => {
      check();
      return request(method, {name, entries, expectedCatalogRevision: catalog.catalogRevision});
    };
    const lorebookFields = ['uid', 'display_index', 'comment', 'enabled', 'type', 'position', 'depth', 'order',
      'probability', 'keys', 'logic', 'filters', 'scan_depth', 'case_sensitive', 'match_whole_words', 'use_group_scoring',
      'automation_id', 'exclude_recursion', 'prevent_recursion', 'delay_until_recursion', 'content', 'group',
      'group_prioritized', 'group_weight', 'sticky', 'cooldown', 'delay'];
    const lorebookUid = uid => {
      if (!Number.isSafeInteger(uid) || uid < 0) fail('invalid');
      return uid;
    };
    const lorebookUids = value => {
      const uids = Array.isArray(value) ? value : [value];
      if (uids.length > 1000) fail('limit', 'At most 1000 lorebook entry IDs are supported.');
      return Array.from(uids, lorebookUid);
    };
    const lorebookValues = values => worldbookEntries(values).map(value => {
      exactOptions(value, lorebookFields);
      if (hasOwn(value, 'uid')) lorebookUid(value.uid);
      if (hasOwn(value, 'display_index')) lorebookUid(value.display_index);
      return value;
    });
    const outputLorebookEntry = (entry, index) => {
      const strategy = hostValue(() => record(entry.strategy)), position = hostValue(() => record(entry.position)), extra = entry.extra ?? {};
      return {uid: entry.uid, display_index: index, comment: entry.name, enabled: entry.enabled, type: strategy.type,
        position: position.type === 'at_depth' ? `at_depth_as_${position.role}` : position.type,
        depth: position.type === 'at_depth' ? position.depth : null, order: position.order, probability: entry.probability,
        keys: clone(strategy.keys), logic: strategy.keys_secondary.logic, filters: clone(strategy.keys_secondary.keys),
        scan_depth: strategy.scan_depth, case_sensitive: extra.caseSensitive ?? 'same_as_global',
        match_whole_words: extra.matchWholeWords ?? 'same_as_global', use_group_scoring: extra.useGroupScoring ?? false,
        automation_id: extra.automationId || null, exclude_recursion: entry.recursion.prevent_incoming,
        prevent_recursion: entry.recursion.prevent_outgoing, delay_until_recursion: entry.recursion.delay_until ?? false,
        content: entry.content, group: extra.group ?? '', group_prioritized: extra.groupOverride ?? false,
        group_weight: extra.groupWeight ?? 100, sticky: entry.effect.sticky, cooldown: entry.effect.cooldown, delay: entry.effect.delay};
    };
    const inputLorebookEntry = (value, uid, baseline) => {
      const next = baseline ? clone(baseline) : {uid, name: '', enabled: true,
        strategy: {type: 'selective', keys: [], keys_secondary: {logic: 'and_any', keys: []}, scan_depth: 'same_as_global'},
        position: {type: 'before_character_definition', role: 'system', depth: 4, order: 100},
        content: '', probability: 100, recursion: {prevent_incoming: false, prevent_outgoing: false, delay_until: null},
        effect: {sticky: null, cooldown: null, delay: null}, extra: {}};
      next.uid = lorebookUid(uid);
      const integer = (item, maximum) => {
        if (!Number.isSafeInteger(item) || item < 0 || item > maximum) fail('invalid');
        return item;
      };
      const boolean = item => { if (typeof item !== 'boolean') fail('invalid'); return item; };
      const strings = item => {
        if (!Array.isArray(item)) fail('invalid');
        if (item.length > 1000) fail('limit', 'At most 1000 lorebook keys are supported.');
        return item.map(text => textValue(text, 65536, true));
      };
      for (const [source, target] of Object.entries({comment: 'name', content: 'content', enabled: 'enabled', probability: 'probability'})) {
        if (!hasOwn(value, source)) continue;
        next[target] = source === 'enabled' ? boolean(value[source]) : source === 'probability'
          ? integer(value[source], 100) : textValue(value[source], source === 'content' ? 32768 : 65536, true);
      }
      if (hasOwn(value, 'type')) {
        if (!['constant', 'selective', 'vectorized'].includes(value.type)) fail('invalid');
        next.strategy.type = value.type;
      }
      if (hasOwn(value, 'keys')) next.strategy.keys = strings(value.keys);
      if (hasOwn(value, 'filters')) next.strategy.keys_secondary.keys = strings(value.filters);
      if (hasOwn(value, 'logic')) {
        if (!['and_any', 'and_all', 'not_any', 'not_all'].includes(value.logic)) fail('invalid');
        next.strategy.keys_secondary.logic = value.logic;
      }
      if (hasOwn(value, 'scan_depth')) next.strategy.scan_depth = value.scan_depth === 'same_as_global'
        ? value.scan_depth : integer(value.scan_depth, 1000);
      if (hasOwn(value, 'position')) {
        if (typeof value.position !== 'string') fail('invalid');
        const match = /^at_depth_as_(system|user|assistant)$/.exec(value.position);
        if (match) { next.position.type = 'at_depth'; next.position.role = match[1]; }
        else {
          if (!['before_character_definition', 'after_character_definition', 'before_example_messages', 'after_example_messages',
            'before_author_note', 'after_author_note', 'outlet'].includes(value.position)) fail('invalid');
          next.position.type = value.position;
        }
      }
      if (hasOwn(value, 'depth') && value.depth !== null) next.position.depth = integer(value.depth, 999);
      if (hasOwn(value, 'order')) next.position.order = integer(value.order, 99999);
      for (const [source, target] of Object.entries({exclude_recursion: 'prevent_incoming', prevent_recursion: 'prevent_outgoing'})) {
        if (hasOwn(value, source)) next.recursion[target] = boolean(value[source]);
      }
      if (hasOwn(value, 'delay_until_recursion')) next.recursion.delay_until = value.delay_until_recursion === false ? null
        : value.delay_until_recursion === true ? 1 : integer(value.delay_until_recursion, 10000);
      for (const field of ['sticky', 'cooldown', 'delay']) {
        if (hasOwn(value, field)) next.effect[field] = value[field] === null ? null : integer(value[field], 10000);
      }
      next.extra ??= {};
      for (const [source, target] of Object.entries({case_sensitive: 'caseSensitive', match_whole_words: 'matchWholeWords'})) {
        if (hasOwn(value, source)) next.extra[target] = value[source] === 'same_as_global' ? null : boolean(value[source]);
      }
      if (hasOwn(value, 'use_group_scoring')) {
        if (value.use_group_scoring === 'same_as_global') fail('unsupported');
        next.extra.useGroupScoring = boolean(value.use_group_scoring);
      }
      if (hasOwn(value, 'automation_id')) next.extra.automationId = value.automation_id === null
        ? '' : textValue(value.automation_id, 65536, true);
      if (hasOwn(value, 'group')) next.extra.group = textValue(value.group, 65536, true);
      if (hasOwn(value, 'group_prioritized')) next.extra.groupOverride = boolean(value.group_prioritized);
      if (hasOwn(value, 'group_weight')) next.extra.groupWeight = integer(value.group_weight, 10000);
      return next;
    };
    const readLorebook = async (name, write = false) => {
      check();
      resourceName(name);
      const result = await request('worldbook.get', {name});
      check();
      const current = hostValue(() => record(result));
      const entries = hostValue(() => worldbookEntries(current.entries)), ids = new Set();
      for (const entry of entries) {
        hostValue(() => lorebookUid(entry.uid));
        if (ids.has(entry.uid)) fail('unavailable');
        ids.add(entry.uid);
      }
      const expected = current.expected == null ? null : hostValue(() => jsonRecord(current.expected));
      if (write && expected == null) fail('unsupported');
      return {entries, expected};
    };
    const orderLorebookEntries = rows => rows.sort((left, right) => left.order - right.order || left.index - right.index)
      .map(row => row.entry);
    const replaceLorebookValues = (values, current) => {
      const reserved = new Set([...current.entries.map(entry => entry.uid), ...values.filter(value => hasOwn(value, 'uid')).map(value => value.uid)]);
      const assigned = new Set();
      let nextUid = 0;
      return orderLorebookEntries(values.map((value, index) => {
        while (reserved.has(nextUid)) nextUid++;
        const uid = hasOwn(value, 'uid') ? value.uid : nextUid++;
        if (assigned.has(uid)) fail('invalid');
        reserved.add(uid);
        assigned.add(uid);
        return {entry: inputLorebookEntry(value, uid, current.entries.find(entry => entry.uid === uid)),
          order: value.display_index ?? index, index};
      }));
    };
    const writeLorebook = async (name, entries, current) => {
      check();
      if (entries.length > 1000) fail('limit', 'At most 1000 lorebook entries are supported.');
      let expected = current.expected;
      for (let attempt = 1; ; attempt++) {
        try {
          await request('worldbook.replace', {name, entries, expected});
          break;
        } catch (error) {
          if (error?.code !== 'conflict' && error?.code !== 'resource_conflict') throw error;
          if (attempt >= 3) throw error;
          // 其他写入推进了目录修订；重读当前正文换取新的 CAS 凭证。
          expected = (await readLorebook(name, true)).expected;
          check();
        }
      }
      check();
      return entries.map(outputLorebookEntry);
    };
    const readCharacterWorldbooks = async (name = 'current') => {
      resourceName(name);
      const result = await request('worldbook.bindings');
      check();
      const bindings = hostValue(() => record(result));
      const current = () => hostValue(() => characterWorldbooks({primary: bindings.primary, additional: bindings.additional}));
      if (name === 'current' && hasOwn(bindings, 'primary') && hasOwn(bindings, 'additional')) return current();
      const characters = await resourceCatalog('character');
      check();
      if (!characters) fail('unavailable', 'The character catalog is unavailable.');
      const target = await resourceTarget('character', characters, name);
      check();
      if (!target) fail('not_found');
      if (name !== 'current' && hasOwn(bindings, 'primary') && hasOwn(bindings, 'additional')) {
        const character = await resourceData('character.get');
        check();
        if (character?.id === target.id) return current();
      }
      if (bindings.characters != null) {
        const all = hostValue(() => record(bindings.characters));
        return hostValue(() => characterWorldbooks(hasOwn(all, target.id) ? all[target.id] : {primary: null, additional: []}));
      }
      requireResourcesSdk('bindings');
      const response = await resourcesSdk.bindings();
      check();
      const shared = hostValue(() => record(response));
      const catalog = await resourceCatalogSnapshot();
      check();
      if (shared.catalogRevision !== catalog.catalogRevision) fail('conflict');
      const all = hostValue(() => record(shared.characterWorldbookBindings));
      const value = hasOwn(all, target.id) ? hostValue(() => record(all[target.id])) : {primaryId: null, additionalIds: []};
      return {primary: worldbookNamesForIds(catalog, value.primaryId == null ? [] : [value.primaryId])[0] ?? null,
        additional: worldbookNamesForIds(catalog, value.additionalIds)};
    };
    const writeCharacterWorldbooks = async (name, value, partial = false) => {
      resourceName(name);
      const patch = exactOptions(jsonRecord(value), ['primary', 'additional']);
      if (!partial && (!hasOwn(patch, 'primary') || !hasOwn(patch, 'additional'))) fail('invalid');
      if (hasOwn(patch, 'primary') && patch.primary !== null) resourceName(patch.primary);
      if (hasOwn(patch, 'additional')) boundWorldbookNames(patch.additional);
      requireResourcesSdk('setCharacterBindings');
      if (partial && !Object.keys(patch).length) return;
      let characterId, primaryId = null, additionalIds = [], selection, shared;
      if (partial) {
        requireResourcesSdk('bindings');
        selection = await resourceSelection();
        check();
        characterId = hostValue(() => textValue(selection.characterId, 256));
        primaryId = selection.characterWorldbookId ?? null;
        additionalIds = selection.characterAdditionalWorldbookIds;
        const response = await resourcesSdk.bindings();
        check();
        shared = hostValue(() => record(response));
      } else {
        const characters = await resourceCatalog('character');
        check();
        if (!characters) fail('unavailable', 'The character catalog is unavailable.');
        const target = await resourceTarget('character', characters, name);
        check();
        if (!target) fail('not_found');
        characterId = target.id;
      }
      const catalog = await resourceCatalogSnapshot();
      check();
      if (partial) {
        if (shared.catalogRevision !== catalog.catalogRevision) fail('conflict');
        const current = await resourceSelection();
        check();
        if (JSON.stringify(selection) !== JSON.stringify(current)) fail('conflict');
        if (primaryId !== null) worldbookNamesForIds(catalog, [primaryId]);
        worldbookNamesForIds(catalog, additionalIds);
      }
      if (hasOwn(patch, 'primary')) primaryId = patch.primary === null ? null : worldbookIds(catalog, [patch.primary])[0];
      if (hasOwn(patch, 'additional')) additionalIds = worldbookIds(catalog, patch.additional);
      check();
      await resourcesSdk.setCharacterBindings(characterId, {primaryId, additionalIds, expectedCatalogRevision: catalog.catalogRevision});
      check();
    };
    const currentScope = scope => {
      if (scope !== 'current') fail('unsupported');
    };
    let chatWorldbookQueue = Promise.resolve(), chatWorldbookSequence = 0;
    const books = {
      getWorldbook: async name => {
        const worldbook = await request('worldbook.get', {name});
        check();
        return worldbook.entries;
      },
      createWorldbook: async (name, entries = []) => {
        check();
        resourceName(name);
        const next = worldbookEntries(entries), catalog = await worldbookCatalog();
        check();
        if (catalog.names.includes(name)) return false;
        await writeWorldbook('worldbook.create', name, next, catalog);
        check();
        return true;
      },
      createOrReplaceWorldbook: async (name, entries = []) => {
        check();
        resourceName(name);
        const next = worldbookEntries(entries), catalog = await worldbookCatalog();
        check();
        await writeWorldbook('worldbook.upsert', name, next, catalog);
        check();
        return !catalog.names.includes(name);
      },
      replaceWorldbook: async (name, entries) => {
        check();
        resourceName(name);
        const next = worldbookEntries(entries), catalog = await worldbookCatalog();
        check();
        if (!catalog.names.includes(name)) fail('not_found');
        await writeWorldbook('worldbook.upsert', name, next, catalog);
        check();
      },
      updateWorldbookWith: async (name, updater) => {
        check();
        if (typeof updater !== 'function') fail('invalid');
        const current = await readWorldbookForWrite(name);
        check();
        const values = await updater(clone(current.entries));
        check();
        const next = worldbookEntries(values);
        await writeWorldbook('worldbook.upsert', name, next, current.catalog);
        check();
        return clone(next);
      },
      deleteWorldbook: async name => {
        check();
        resourceName(name);
        const catalog = await worldbookCatalog();
        check();
        const result = await request('worldbook.delete', {name, expectedCatalogRevision: catalog.catalogRevision});
        check();
        if (typeof result !== 'boolean') fail('unavailable');
        return result;
      },
      createWorldbookEntries: async (name, entries) => {
        const added = worldbookEntries(entries), current = await readWorldbookForWrite(name);
        check();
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
        check();
        return {worldbook: clone(worldbook), new_entries: clone(newEntries)};
      },
      deleteWorldbookEntries: async (name, predicate) => {
        check();
        if (typeof predicate !== 'function') fail('invalid');
        const current = await readWorldbookForWrite(name);
        check();
        const worldbook = [], deletedEntries = [];
        for (const entry of current.entries) {
          const remove = predicate(clone(entry));
          check();
          if (typeof remove !== 'boolean') fail('invalid');
          (remove ? deletedEntries : worldbook).push(entry);
        }
        if (deletedEntries.length) {
          await writeWorldbook('worldbook.upsert', name, worldbook, current.catalog);
          check();
        }
        return {worldbook: clone(worldbook), deleted_entries: clone(deletedEntries)};
      },
      rebindChatWorldbook: async (chat = 'current', name) => {
        currentScope(chat);
        if (name !== null) resourceName(name);
        requireResourcesSdk('setSelection');
        const selection = await resourceSelection();
        check();
        const catalog = await resourceCatalogSnapshot('session');
        check();
        const ids = name === null ? [] : worldbookIds(catalog, [name]);
        check();
        await resourcesSdk.setSelection({worldbookIds: ids}, {expectedSessionRevision: selection.sessionRevision});
        check();
      },
      setChatWorldbook: (...args) => api.setChatLorebook(...args),
      getOrCreateChatWorldbook: (...args) => {
        check();
        if (args.length > 2) fail('invalid');
        currentScope(args[0] === undefined ? 'current' : args[0]);
        const requestedName = args[1] === undefined ? undefined : resourceName(args[1]);
        const operation = chatWorldbookQueue.then(async () => {
          check();
          const selection = await resourceSelection();
          check();
          const catalog = await resourceCatalogSnapshot('session');
          check();
          const current = chatWorldbookName(worldbookNamesForIds(catalog, selection.worldbookIds));
          if (current !== null) return current;
          requireResourcesSdk('setSelection');
          let name = requestedName ?? `Chat ${Date.now()}-${++chatWorldbookSequence}`;
          if (requestedName === undefined) {
            while (namedWorldbook(catalog, name)) name = `Chat ${Date.now()}-${++chatWorldbookSequence}`;
          }
          let item = namedWorldbook(catalog, name);
          if (!item) {
            requireResourcesSdk('create');
            const global = await resourceCatalogSnapshot();
            check();
            if (namedWorldbook(global, name)) fail('conflict');
            check();
            const result = await resourcesSdk.create('worldbook', {name, entries: []},
              {scope: 'global', expectedCatalogRevision: global.catalogRevision});
            check();
            item = hostValue(() => record(record(result).content));
            hostValue(() => textValue(item.id, 256));
          }
          check();
          await resourcesSdk.setSelection({worldbookIds: [item.id]}, {expectedSessionRevision: selection.sessionRevision});
          check();
          return name;
        });
        chatWorldbookQueue = operation.catch(() => {});
        return operation;
      },
    };
    const settings = {
      getLorebookSettings: async () => {
        check();
        const result = await request('worldbook.settings.get');
        check();
        const raw = result && typeof result === 'object' ? (result.settings ?? {}) : {};
        const mapped = {
          scan_depth: 2,
          include_names: true,
          nyx_character_budget: 32768,
          context_percentage: 25,
          budget_cap: 0,
          max_recursion_steps: 0,
          insertion_strategy: 'evenly',
          use_group_scoring: false,
          overflow_alert: false,
        };
        const mapping = {
          scanDepth: 'scan_depth', includeNames: 'include_names', characterBudget: 'nyx_character_budget',
          contextPercentage: 'context_percentage', budgetCap: 'budget_cap',
          maxRecursionSteps: 'max_recursion_steps', insertionStrategy: 'insertion_strategy',
          useGroupScoring: 'use_group_scoring', overflowAlert: 'overflow_alert',
        };
        for (const [key, value] of Object.entries(raw)) {
          const target = mapping[key] ?? key;
          const mappedValue = target === 'insertion_strategy'
            ? (value === 'character_lore_first' ? 'character_first'
              : value === 'global_lore_first' ? 'global_first' : value)
            : value;
          mapped[target] = clone(mappedValue);
        }
        return mapped;
      },
      setLorebookSettings: async (...args) => {
        check();
        if (args.length !== 1) fail('invalid');
        const input = record(args[0]);
        const mapping = {
          scan_depth: 'scanDepth', include_names: 'includeNames', nyx_character_budget: 'characterBudget',
          context_percentage: 'contextPercentage', budget_cap: 'budgetCap',
          max_recursion_steps: 'maxRecursionSteps', insertion_strategy: 'insertionStrategy',
          use_group_scoring: 'useGroupScoring', overflow_alert: 'overflowAlert',
        };
        const current = await request('worldbook.settings.get');
        check();
        const settings = {...(current?.settings ?? {})};
        for (const [key, value] of Object.entries(input)) {
          const target = mapping[key] ?? key;
          const normalized = target === 'insertionStrategy'
            ? (value === 'character_first' ? 'character_lore_first'
              : value === 'global_first' ? 'global_lore_first' : value)
            : value;
          settings[target] = normalized;
        }
        await request('worldbook.settings.set', {
          settings,
          expectedSessionRevision: current?.sessionRevision ?? 0,
        });
        check();
        return true;
      },
      getWorldbookSettings: (...args) => {
        check();
        if (args.length !== 1) fail('invalid');
        const name = resourceName(args[0]);
        return withWorldbookSettings(async () => {
          const book = await worldbookSettingsTarget(name);
          check();
          if (!book) return null;
          const values = await readWorldbookSettingsStore();
          check();
          const settings = storedWorldbookSettings(values, book);
          if (settings && Object.keys(settings).length) return settings;
          const result = await request('worldbook.settings.get');
          check();
          return result?.settings == null ? null : hostValue(() => jsonRecord(result.settings));
        });
      },
      setWorldbookSettings: (...args) => {
        check();
        if (args.length !== 2) fail('invalid');
        const name = resourceName(args[0]), patch = worldbookSettingsValue(args[1]);
        return withWorldbookSettings(async () => {
          const book = await worldbookSettingsTarget(name);
          check();
          if (!book) return null;
          if (!worldbookStorage || typeof worldbookStorage.set !== 'function') fail('unsupported');
          const values = await readWorldbookSettingsStore();
          check();
          const settings = {...storedWorldbookSettings(values, book), ...patch};
          await worldbookStorage.set('worldbook.perBook', JSON.stringify({...values, [book.id]: settings}));
          check();
          return true;
        });
      },
    };
    const lorebooks = {
      getWorldbookNames: async () => {
        const result = await request('worldbook.names');
        check();
        return hostValue(() => worldbookNames(result));
      },
      getGlobalWorldbookNames: async () => {
        const result = await request('worldbook.bindings');
        check();
        return hostValue(() => boundWorldbookNames(record(result).global));
      },
      getChatWorldbookName: async (chat = 'current') => {
        currentScope(chat);
        const result = await request('worldbook.bindings');
        check();
        return hostValue(() => chatWorldbookName(record(result).chat));
      },
      getCharWorldbookNames: (name = 'current') => readCharacterWorldbooks(name),
      rebindGlobalWorldbooks: async names => {
        const values = boundWorldbookNames(names);
        requireResourcesSdk('setGlobalBindings');
        const catalog = await resourceCatalogSnapshot();
        check();
        await resourcesSdk.setGlobalBindings(worldbookIds(catalog, values), {expectedCatalogRevision: catalog.catalogRevision});
        check();
      },
      rebindCharWorldbooks: (name, bindings) => writeCharacterWorldbooks(name, bindings),
      setCurrentCharLorebooks: patch => writeCharacterWorldbooks('current', patch, true),
      getLorebooks: () => api.getWorldbookNames(),
      getCharLorebooks: async (option = {}) => {
        const values = exactOptions(option, ['name', 'type']);
        if (values.type !== undefined && !['all', 'primary', 'additional'].includes(values.type)) fail('invalid');
        const bindings = await readCharacterWorldbooks(values.name === undefined ? 'current' : values.name);
        check();
        return values.type === 'primary' ? {...bindings, additional: []}
          : values.type === 'additional' ? {...bindings, primary: null} : bindings;
      },
      getCurrentCharPrimaryLorebook: async () => {
        const bindings = await readCharacterWorldbooks();
        check();
        return bindings.primary;
      },
      getChatLorebook: () => api.getChatWorldbookName('current'),
      getOrCreateChatLorebook: name => api.getOrCreateChatWorldbook('current', name),
      createLorebook: async name => {
        resourceName(name);
        requireResourcesSdk('create');
        const catalog = await resourceCatalogSnapshot();
        check();
        if (namedWorldbook(catalog, name)) return false;
        check();
        await resourcesSdk.create('worldbook', {name, entries: []}, {scope: 'global', expectedCatalogRevision: catalog.catalogRevision});
        check();
        return true;
      },
      deleteLorebook: async name => {
        resourceName(name);
        requireResourcesSdk('delete');
        const catalog = await resourceCatalogSnapshot();
        check();
        const item = namedWorldbook(catalog, name);
        if (!item) return false;
        if (!Number.isSafeInteger(item.revision) || item.revision < 0) fail('unavailable');
        check();
        await resourcesSdk.delete('worldbook', item.id, {scope: 'global', expectedRevision: item.revision,
          expectedCatalogRevision: catalog.catalogRevision});
        check();
        return true;
      },
      getLorebookEntries: async (name, option = {}) => {
        const values = exactOptions(option, ['filter']);
        const filter = values.filter == null || values.filter === 'none' ? null
          : typeof values.filter === 'number' || Array.isArray(values.filter) ? {uid: values.filter}
            : exactOptions(jsonRecord(values.filter), lorebookFields);
        if (filter !== null && hasOwn(filter, 'uid')) filter.uid = lorebookUids(filter.uid);
        const current = await readLorebook(name);
        check();
        const entries = current.entries.map(outputLorebookEntry);
        return filter === null ? entries : entries.filter(entry => Object.entries(filter).every(([key, value]) =>
          key === 'uid' ? value.includes(entry.uid)
            : Array.isArray(entry[key]) ? (Array.isArray(value) ? value : [value]).every(item => entry[key].includes(item))
              : typeof entry[key] === 'string' && typeof value === 'string' ? entry[key].includes(value) : entry[key] === value));
      },
      replaceLorebookEntries: async (name, values) => {
        check();
        const entries = lorebookValues(values), current = await readLorebook(name, true);
        check();
        await writeLorebook(name, replaceLorebookValues(entries, current), current);
        check();
      },
      updateLorebookEntriesWith: async (name, updater) => {
        check();
        if (typeof updater !== 'function') fail('invalid');
        const current = await readLorebook(name, true);
        check();
        const next = await updater(current.entries.map(outputLorebookEntry));
        check();
        const values = lorebookValues(next);
        return writeLorebook(name, replaceLorebookValues(values, current), current);
      },
      updatelorebookEntriesWith: (name, updater) => api.updateLorebookEntriesWith(name, updater),
      setLorebookEntries: async (name, values) => {
        check();
        const patches = lorebookValues(values), byUid = new Map();
        for (const patch of patches) {
          lorebookUid(patch.uid);
          if (byUid.has(patch.uid)) fail('invalid');
          byUid.set(patch.uid, patch);
        }
        const current = await readLorebook(name, true);
        check();
        const rows = current.entries.map((entry, index) => {
          const patch = byUid.get(entry.uid);
          byUid.delete(entry.uid);
          return {entry: patch ? inputLorebookEntry(patch, entry.uid, entry) : entry, order: patch?.display_index ?? index, index};
        });
        for (const patch of byUid.values()) {
          const index = rows.length;
          rows.push({entry: inputLorebookEntry(patch, patch.uid), order: patch.display_index ?? index, index});
        }
        check();
        return writeLorebook(name, orderLorebookEntries(rows), current);
      },
      createLorebookEntries: async (name, values) => {
        check();
        const added = lorebookValues(values), current = await readLorebook(name, true);
        check();
        if (current.entries.length + added.length > 1000) fail('limit', 'At most 1000 lorebook entries are supported.');
        const reserved = new Set(current.entries.map(entry => entry.uid)), newUids = [];
        const rows = current.entries.map((entry, index) => ({entry, order: index, index}));
        let nextUid = 0;
        for (const value of added) {
          while (reserved.has(nextUid)) nextUid++;
          const uid = nextUid++, index = rows.length;
          reserved.add(uid);
          newUids.push(uid);
          rows.push({entry: inputLorebookEntry(value, uid), order: value.display_index ?? index, index});
        }
        check();
        const entries = await writeLorebook(name, orderLorebookEntries(rows), current);
        check();
        return {entries, new_uids: newUids};
      },
      createLorebookEntry: async (name, entry = {}) => {
        const result = await api.createLorebookEntries(name, [entry]);
        check();
        return result.new_uids[0];
      },
      deleteLorebookEntries: async (name, uids) => {
        check();
        if (!Array.isArray(uids)) fail('invalid');
        if (uids.length > 1000) fail('limit', 'At most 1000 lorebook entry IDs are supported.');
        const ids = new Set(Array.from(uids, lorebookUid)), current = await readLorebook(name, true);
        check();
        const next = current.entries.filter(entry => !ids.has(entry.uid)), deleted = next.length !== current.entries.length;
        const entries = deleted ? await writeLorebook(name, next, current) : next.map(outputLorebookEntry);
        check();
        return {entries, delete_occurred: deleted};
      },
      deleteLorebookEntry: async (name, uid) => {
        const result = await api.deleteLorebookEntries(name, lorebookUids(uid));
        check();
        return result.delete_occurred;
      },
      setChatLorebook: name => api.rebindChatWorldbook('current', name),
    };
    return {books, settings, lorebooks};
  }

  function installAudioApi(shared) {
    const {
      audioStorage, check, fail, request, hasOwn, exactOptions, textValue, jsonRecord, isClosed,
    } = shared;
    const audioModes = ['off', 'one', 'all', 'repeat_one', 'repeat_all', 'shuffle', 'play_one_and_stop'];
    const audioMode = mode => ({repeat_one: 'one', repeat_all: 'all', play_one_and_stop: 'off'})[mode] ?? mode;
    const defaultAudioSettings = {enabled: true, mode: 'repeat_all', muted: false, volume: 100, fadeDuration: 200, currentTime: 0};
    const audioFileLimit = 8 * 1024 * 1024;
    const audioItemKey = item => {
      let first = 2166136261, second = 0x9e3779b9;
      for (let index = 0; index < item.url.length; index++) {
        const code = item.url.charCodeAt(index);
        first = Math.imul(first ^ code, 16777619);
        second = Math.imul(second ^ code ^ index, 2246822519);
      }
      return `${(first >>> 0).toString(16).padStart(8, '0')}${(second >>> 0).toString(16).padStart(8, '0')}`;
    };
    const audioChannels = Object.fromEntries(['bgm', 'ambient'].map(type => [type,
      {type, selection: null, revision: 0, request: 0, resume: null, retiring: new Set()}]));
    let audioQueue = Promise.resolve(), audioDisposed = false;
    const audioHidden = () => document.hidden === true;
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
      const item = exactOptions(jsonRecord(value), ['title', 'name', 'url']);
      const url = audioUrl(item.url);
      if (hasOwn(item, 'name')) textValue(item.name, 512, true);
      if (hasOwn(item, 'title') && hasOwn(item, 'name') && item.title !== item.name) fail('invalid');
      const title = hasOwn(item, 'title') ? textValue(item.title, 512, true) : hasOwn(item, 'name') ? item.name
        : /^https?:/i.test(url) ? new URL(url).pathname.split('/').filter(Boolean).at(-1) ?? '' : '';
      textValue(title, 512, true);
      return {title, url};
    };
    const audioSelector = value => {
      if (typeof value === 'number') {
        if (!Number.isSafeInteger(value) || value < 0) fail('invalid');
        if (value >= 256) fail('not_found', 'The requested audio index was not found.');
      } else if (typeof value === 'string') {
        textValue(value, 512);
        if (!value.trim() || /[\x00-\x1f\x7f]/.test(value)) fail('invalid');
      } else return audioItem(value);
      return value;
    };
    const audioList = value => {
      if (!Array.isArray(value)) fail('invalid');
      if (value.length > 256) fail('limit', 'At most 256 audio items are supported.');
      return jsonRecord({items: value}).items.map(audioItem);
    };
    const audioSettings = (value, partial = false, persisted = false) => {
      const allowed = persisted ? ['enabled', 'mode', 'muted', 'volume', 'fadeDuration', 'currentTime', 'currentIndex', 'currentTitle', 'currentKey']
        : ['enabled', 'mode', 'muted', 'volume', 'fadeDuration'];
      const settings = exactOptions(jsonRecord(value), allowed);
      if (!partial && ['enabled', 'mode', 'muted', 'volume'].some(key => !hasOwn(settings, key)) ||
          hasOwn(settings, 'enabled') && typeof settings.enabled !== 'boolean' ||
          hasOwn(settings, 'muted') && typeof settings.muted !== 'boolean' ||
          hasOwn(settings, 'mode') && !audioModes.includes(settings.mode) ||
          hasOwn(settings, 'volume') && (typeof settings.volume !== 'number' ||
            !Number.isFinite(settings.volume) || settings.volume < 0 || settings.volume > 100) ||
          hasOwn(settings, 'fadeDuration') && (typeof settings.fadeDuration !== 'number' ||
            !Number.isFinite(settings.fadeDuration) || settings.fadeDuration < 0 || settings.fadeDuration > 2000) ||
          hasOwn(settings, 'currentTime') && (typeof settings.currentTime !== 'number' ||
            !Number.isFinite(settings.currentTime) || settings.currentTime < 0 || settings.currentTime > Number.MAX_SAFE_INTEGER) ||
          hasOwn(settings, 'currentIndex') && (!Number.isSafeInteger(settings.currentIndex) || settings.currentIndex < 0 || settings.currentIndex >= 256)) fail('invalid');
      if (hasOwn(settings, 'currentTitle')) textValue(settings.currentTitle, 512, true);
      if (hasOwn(settings, 'currentKey') && (typeof settings.currentKey !== 'string' || !/^[\da-f]{16}$/.test(settings.currentKey))) fail('invalid');
      return partial ? settings : {...defaultAudioSettings, ...settings};
    };
    const withAudioStorage = (action, final = false) => {
      const operation = audioQueue.then(() => { if (!final) check(); return action(); });
      audioQueue = operation.catch(() => {});
      return operation;
    };
    const readAudioStore = async (key, final = false) => {
      if (!final) check();
      if (!audioStorage || typeof audioStorage.get !== 'function') fail('unsupported');
      const raw = await audioStorage.get(key);
      if (!final) check();
      if (raw == null) return {};
      if (typeof raw !== 'string') return null;
      try {
        const data = exactOptions(jsonRecord(JSON.parse(raw)), ['bgm', 'ambient']);
        for (const type of Object.keys(data)) data[type] = key === 'audio.list' ? audioList(data[type]) : audioSettings(data[type], false, true);
        return data;
      } catch (_) { return null; }
    };
    const writeAudioStore = async (key, data, final = false) => {
      if (!final) check();
      if (!audioStorage || typeof audioStorage.set !== 'function') fail('unsupported');
      await audioStorage.set(key, JSON.stringify(data));
      if (!final) check();
    };
    const captureAudioPosition = selection => {
      if (!selection) return null;
      const element = selection.element;
      const currentTime = element?.ended ? 0 : selection.restoreTime ?? element?.currentTime ?? selection.position;
      if (!Number.isFinite(currentTime) || currentTime < 0 || currentTime > Number.MAX_SAFE_INTEGER) return null;
      selection.position = currentTime;
      selection.settings.currentTime = currentTime;
      selection.settings.currentIndex = selection.index;
      selection.settings.currentTitle = selection.item.title;
      selection.settings.currentKey = selection.key;
      return {type: selection.type, currentTime, currentIndex: selection.index, currentTitle: selection.item.title, currentKey: selection.key};
    };
    const persistAudioPositions = (positions, final = false) => {
      const snapshots = positions.filter(Boolean);
      if (!snapshots.length) return Promise.resolve(false);
      return withAudioStorage(async () => {
        const data = await readAudioStore('audio.settings', final);
        if (!data) return false;
        for (const {type, currentTime, currentIndex, currentTitle, currentKey} of snapshots) {
          data[type] = {...defaultAudioSettings, ...data[type], currentTime, currentIndex, currentTitle, currentKey};
        }
        await writeAudioStore('audio.settings', data, final);
        return true;
      }, final);
    };
    const saveAudioPosition = selection => persistAudioPositions([captureAudioPosition(selection)]).catch(() => {});
    const cancelAudioWork = selection => {
      if (!selection) return;
      selection.cancel?.();
      selection.cancel = null;
      selection.fade?.cancel();
    };
    const fadeAudio = (selection, target, outgoing = false) => {
      selection.fade?.cancel();
      const element = selection.element, duration = audioHidden() ? 0 : selection.settings.fadeDuration;
      if (!element || audioDisposed || isClosed()) return Promise.resolve(false);
      if (!duration || element.paused || element.ended || element.volume === target) {
        element.volume = target;
        return Promise.resolve(true);
      }
      return new Promise(resolve => {
        const initial = element.volume, started = Date.now();
        let timer = null;
        const finish = completed => {
          if (timer !== null) clearTimeout(timer);
          if (selection.fade === fade) selection.fade = null;
          resolve(completed);
        };
        const fade = {target, outgoing, cancel: () => finish(false)};
        selection.fade = fade;
        const step = () => {
          if (audioDisposed || isClosed() || selection.element !== element || selection.fade !== fade) return finish(false);
          const progress = Math.max(0, Math.min(1, (Date.now() - started) / duration));
          element.volume = Math.max(0, Math.min(1, initial + (fade.target - initial) * progress));
          if (progress >= 1) finish(true);
          else timer = setTimeout(step, Math.min(16, duration));
        };
        step();
      });
    };
    const releaseAudio = (selection, remember = true, preserveSelection = false) => {
      if (!selection) return;
      if (remember && !audioDisposed && !isClosed()) saveAudioPosition(selection);
      cancelAudioWork(selection);
      const element = selection.element;
      selection.element = null;
      selection.intent = false;
      const channel = audioChannels[selection.type];
      channel.retiring.delete(selection);
      if (!preserveSelection && channel.selection === selection) channel.selection = null;
      if (!element) return;
      element.onended = null;
      element.onerror = null;
      element.onpause = null;
      element.ontimeupdate = null;
      element.onloadedmetadata = null;
      element.pause();
      element.removeAttribute('src');
      element.load();
    };
    const retireAudio = (channel, selection) => {
      if (!selection) return;
      for (const previous of channel.retiring) releaseAudio(previous, false);
      cancelAudioWork(selection);
      selection.intent = false;
      if (channel.selection === selection) channel.selection = null;
      if (channel.resume === selection) channel.resume = null;
      if (!selection.element) return;
      selection.element.onended = null;
      selection.element.onerror = null;
      selection.element.onpause = null;
      selection.element.ontimeupdate = null;
      selection.element.onloadedmetadata = null;
      saveAudioPosition(selection);
      channel.retiring.add(selection);
      fadeAudio(selection, 0, true).then(completed => {
        if (completed) releaseAudio(selection, false);
      }).catch(() => releaseAudio(selection, false));
    };
    const applyAudioSettings = selection => {
      check();
      const {element, settings} = selection;
      if (!element) return;
      if (!selection.fade) element.volume = settings.volume / 100;
      else if (!selection.fade.outgoing) selection.fade.target = settings.volume / 100;
      element.muted = settings.muted;
      element.loop = audioMode(settings.mode) === 'one';
    };
    const restoreAudioPosition = (channel, selection, currentTime) => {
      const element = selection.element;
      if (!element) return;
      selection.restoreTime = currentTime;
      const restore = () => {
        if (audioDisposed || isClosed() || channel.selection !== selection || selection.element !== element) return;
        const target = Number.isFinite(element.duration) && element.duration > 0 && currentTime >= element.duration ? 0 : currentTime;
        try {
          element.currentTime = target;
          selection.position = target;
          if (element.readyState > 0) {
            selection.restoreTime = null;
            element.onloadedmetadata = null;
          }
        } catch (_) {}
      };
      element.onloadedmetadata = restore;
      restore();
    };
    const pauseAudioChannel = (channel, resume = false) => {
      const selection = channel.selection;
      channel.request++;
      channel.revision++;
      channel.resume = resume ? selection : null;
      if (!selection) return false;
      selection.intent = resume;
      cancelAudioWork(selection);
      const element = selection.element, revision = channel.revision;
      if (!element) return false;
      saveAudioPosition(selection);
      const finish = () => {
        if (audioDisposed || isClosed() || channel.selection !== selection || channel.revision !== revision) return;
        element.pause();
        saveAudioPosition(selection);
      };
      if (audioHidden() || element.paused || element.ended) finish();
      else fadeAudio(selection, 0, true).then(completed => { if (completed) finish(); }).catch(finish);
      return true;
    };
    const audioSelection = async type => {
      const lists = await readAudioStore('audio.list');
      check();
      const settings = await readAudioStore('audio.settings');
      check();
      return lists && settings ? {list: lists[type] ?? [], settings: settings[type] ?? {...defaultAudioSettings}} : null;
    };
    const currentAudioIndex = (list, selection) => {
      if (!selection) return -1;
      const item = list[selection.index];
      return item?.url === selection.item.url && item.title === selection.item.title ? selection.index
        : list.findIndex(entry => entry.url === selection.item.url && entry.title === selection.item.title);
    };
    const nextAudioIndex = (state, index, direction, automatic = false) => {
      const count = state.list.length, mode = audioMode(state.settings.mode);
      if (!count) return -1;
      if (index < 0) return direction > 0 ? 0 : count - 1;
      if (automatic) {
        if (state.settings.mode === 'play_one_and_stop') return -1;
        if (mode === 'one') return index;
        if (mode === 'shuffle' && count > 1) return (index + 1 + Math.floor(Math.random() * (count - 1))) % count;
      }
      const next = index + direction;
      return next >= 0 && next < count ? next : mode === 'off' ? -1 : (next + count) % count;
    };
    const advanceAudio = async (selection, failed = false, remaining = null) => {
      const channel = audioChannels[selection.type];
      if (isClosed() || channel.selection !== selection || selection.revision !== channel.revision || selection.advancing) return false;
      check();
      selection.advancing = true;
      const request = channel.request, revision = channel.revision;
      if (failed) releaseAudio(selection, true, true);
      try {
        if (remaining === 0) return false;
        const state = await withAudioStorage(() => audioSelection(selection.type));
        check();
        if (!state || channel.selection !== selection || request !== channel.request || revision !== channel.revision) return false;
        const current = currentAudioIndex(state.list, selection);
        if (current < 0) return false;
        const index = nextAudioIndex(state, current, 1, !failed);
        if (index < 0) return false;
        const result = await startAudio(selection.type, state, index, ++channel.revision,
          remaining === null ? state.list.length : Math.min(remaining, state.list.length));
        check();
        return result;
      } finally { check(); selection.advancing = false; }
    };
    const startAudio = async (type, state, index, revision, remaining = state.list.length) => {
      check();
      const channel = audioChannels[type];
      if (revision !== channel.revision) return false;
      if (typeof Audio !== 'function') fail('unsupported');
      while (remaining > 0 && index >= 0 && index < state.list.length) {
        check();
        if (revision !== channel.revision) return false;
        const item = state.list[index];
        const previous = channel.selection;
        const sameTrack = previous?.item.url === item.url && previous.item.title === item.title;
        const wasPlaying = sameTrack && previous.element && !previous.element.paused && !previous.element.ended;
        const previousPosition = sameTrack ? captureAudioPosition(previous)?.currentTime : null;
        if (previous && !sameTrack) retireAudio(channel, previous);
        else if (previous) {
          cancelAudioWork(previous);
          if (previous.element) {
            previous.element.onended = null;
            previous.element.onerror = null;
            previous.element.onpause = null;
            previous.element.ontimeupdate = null;
          }
        }
        const itemKey = audioItemKey(item);
        const restoredPosition = state.settings.currentIndex === index && state.settings.currentTitle === item.title && state.settings.currentKey === itemKey
          ? state.settings.currentTime : 0;
        const selection = {
          type, item, index, settings: state.settings, state, revision, advancing: false, cancel: null,
          element: sameTrack ? previous.element : null,
          position: previousPosition ?? restoredPosition,
          restoreTime: previousPosition ?? restoredPosition, key: audioItemKey(item),
          intent: true, playPending: false, fade: null, lastPersistAt: 0,
        };
        channel.selection = selection;
        channel.resume = null;
        if (!state.settings.enabled) { selection.intent = false; return false; }
        if (audioHidden()) { channel.resume = selection; selection.intent = true; return false; }
        remaining--;
        let element = null, starting = true, failed = false, played = false;
        const active = () => !audioDisposed && !isClosed() && revision === channel.revision && channel.selection === selection && selection.element === element;
        try {
          element = selection.element ?? new Audio(item.url);
          selection.element = element;
          element.onended = () => {
            if (!active() || failed) return;
            selection.position = 0;
            selection.settings.currentTime = 0;
            selection.settings.currentIndex = selection.index;
            selection.settings.currentTitle = selection.item.title;
            persistAudioPositions([{type, currentTime: 0, currentIndex: selection.index, currentTitle: item.title, currentKey: selection.key}]).catch(() => {});
            advanceAudio(selection).catch(() => {});
          };
          element.onerror = () => {
            if (!active() || failed || selection.advancing) return;
            failed = true;
            if (starting) selection.cancel?.();
            else advanceAudio(selection, true, remaining).catch(() => {});
          };
          element.onpause = () => {
            if (!active() || audioHidden() || !selection.intent) return;
            channel.resume = null;
            saveAudioPosition(selection);
          };
          element.ontimeupdate = () => {
            if (!active() || element.paused || Date.now() - selection.lastPersistAt < 3000) return;
            selection.lastPersistAt = Date.now();
            saveAudioPosition(selection);
          };
          applyAudioSettings(selection);
          if (!wasPlaying) element.volume = 0;
          restoreAudioPosition(channel, selection, selection.restoreTime);
          if (element.ended) element.currentTime = 0;
          if (!element.paused && !element.ended) {
            starting = false;
            selection.cancel = null;
            const fade = fadeAudio(selection, state.settings.volume / 100);
            await fade;
            return active() && !failed;
          }
          played = await new Promise(resolve => {
            selection.playPending = true;
            let settled = false;
            const finish = result => {
              if (settled) return;
              settled = true;
              selection.playPending = false;
              selection.cancel = null;
              resolve(result);
            };
            selection.cancel = () => finish(false);
            try { Promise.resolve(element.play()).then(() => finish(true), () => finish(false)); }
            catch (_) { finish(false); }
          });
          check();
        } catch (_) { check(); }
        check();
        starting = false;
        selection.playPending = false;
        selection.cancel = null;
        if (!active() || selection.advancing) return false;
        if (played && !failed && !element.paused && !element.ended && !element.error) {
          const fade = fadeAudio(selection, state.settings.volume / 100);
          await fade;
          return active() && !failed && !element.paused && !element.ended && !element.error;
        }
        selection.intent = false;
        releaseAudio(selection);
        if (channel.selection === selection) channel.selection = null;
        index = nextAudioIndex(state, index, 1);
      }
      return false;
    };
    const moveAudio = async (type, direction) => {
      check();
      if (typeof Audio !== 'function') fail('unsupported');
      const channel = audioChannels[type];
      const request = ++channel.request;
      const state = await withAudioStorage(() => audioSelection(type));
      check();
      if (!state || request !== channel.request) return false;
      const current = currentAudioIndex(state.list, channel.selection);
      const index = nextAudioIndex(state, current, direction);
      return index < 0 ? false : startAudio(type, state, index, ++channel.revision);
    };
    const handleAudioVisibilityChange = () => {
      if (audioDisposed || isClosed()) return;
      if (audioHidden()) {
        for (const channel of Object.values(audioChannels)) {
          const selection = channel.selection;
          if (!selection?.intent || !(selection.playPending || selection.element && !selection.element.paused && !selection.element.ended)) continue;
          pauseAudioChannel(channel, true);
        }
        return;
      }
      for (const channel of Object.values(audioChannels)) {
        const selection = channel.resume;
        if (!selection || channel.selection !== selection || !selection.settings.enabled) continue;
        channel.resume = null;
        startAudio(channel.type, selection.state, selection.index, ++channel.revision).catch(() => {});
      }
    };
    document.addEventListener('visibilitychange', handleAudioVisibilityChange);
    const changeAudioList = (type, values, replace) => withAudioStorage(async () => {
      const data = await readAudioStore('audio.list');
      check();
      if (!data) return false;
      const next = replace ? values : [...(data[type] ?? [])];
      let added = replace;
      if (!replace) for (const item of values) {
        if (next.some(previous => previous.url === item.url || item.title && previous.title === item.title)) continue;
        next.push(item);
        added = true;
      }
      if (next.length > 256) fail('limit', 'At most 256 audio items are supported.');
      if (!added) return false;
      await writeAudioStore('audio.list', {...data, [type]: next});
      check();
      if (replace) {
        const channel = audioChannels[type];
        channel.request++;
        if (channel.selection) { channel.revision++; releaseAudio(channel.selection); }
      }
      return true;
    });
    const setAudioSettings = (type, patch) => withAudioStorage(async () => {
      const data = await readAudioStore('audio.settings');
      check();
      if (!data) return false;
      const settings = {...defaultAudioSettings, ...data[type], ...patch};
      await writeAudioStore('audio.settings', {...data, [type]: settings});
      check();
      const channel = audioChannels[type];
      if (channel.selection) {
        const selection = channel.selection;
        selection.settings = settings;
        selection.state.settings = settings;
        if (!settings.enabled) {
          channel.resume = null;
          pauseAudioChannel(channel);
        } else if (selection.element) applyAudioSettings(selection);
      }
      return true;
    });
    const audioApi = {
      getAudioList: (...args) => {
        const type = audioArguments(args, 1);
        return withAudioStorage(async () => {
          const data = await readAudioStore('audio.list');
          check();
          return data?.[type] ?? null;
        });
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
        return withAudioStorage(async () => {
          const data = await readAudioStore('audio.settings');
          check();
          return data?.[type] ?? null;
        });
      },
      setAudioSettings: (...args) => {
        const type = audioArguments(args, 2);
        return setAudioSettings(type, audioSettings(args[1], true));
      },
      getCurrentAudio: (...args) => {
        const type = audioArguments(args, 1);
        const selection = audioChannels[type].selection;
        if (!selection || typeof selection.item.url !== 'string') return null;
        const element = selection.element, {item, settings} = selection;
        return {name: item.title, url: item.url, src: item.url, title: item.title,
          playing: !!element && !element.paused && !element.ended && !element.error,
          volume: settings.volume, muted: settings.muted, mode: audioMode(settings.mode),
          progress: element && Number.isFinite(element.duration) && element.duration > 0 && Number.isFinite(element.currentTime)
            ? Math.max(0, Math.min(100, element.currentTime / element.duration * 100)) : 0};
      },
      playAudio: async (...args) => {
        const type = audioArguments(args, 2), choice = audioSelector(args[1]);
        if (typeof Audio !== 'function') fail('unsupported');
        const channel = audioChannels[type];
        const request = ++channel.request;
        const state = await withAudioStorage(async () => {
          const data = await readAudioStore('audio.list');
          check();
          const settings = await readAudioStore('audio.settings');
          check();
          if (!data || !settings || request !== channel.request) return null;
          const list = data[type] ?? [];
          let index = typeof choice === 'number' ? choice : typeof choice === 'string'
            ? list.findIndex(entry => entry.title === choice)
            : list.findIndex(entry => entry.url === choice.url || choice.title && entry.title === choice.title);
          if (typeof choice === 'object' && index < 0) {
            if (list.length >= 256) fail('limit', 'At most 256 audio items are supported.');
            index = list.length;
            list.push(choice);
            await writeAudioStore('audio.list', {...data, [type]: list});
            check();
          }
          return list[index] ? {list, index, settings: settings[type] ?? {...defaultAudioSettings}} : null;
        });
        check();
        return state && request === channel.request ? startAudio(type, state, state.index, ++channel.revision) : false;
      },
      pauseAudio: (...args) => {
        const type = audioArguments(args, 1);
        return pauseAudioChannel(audioChannels[type]);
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
        if (!Number.isSafeInteger(index) || index < 0) fail('invalid');
        if (index >= 256) fail('not_found', 'The requested audio index was not found.');
        const channel = audioChannels[type];
        const request = ++channel.request;
        const state = await withAudioStorage(() => audioSelection(type));
        check();
        if (!state || !state.list[index] || request !== channel.request) return false;
        const revision = ++channel.revision;
        const previous = channel.selection;
        const playing = !!previous?.element && !previous.element.paused && !previous.element.ended;
        const item = state.list[index];
        if (playing) return startAudio(type, state, index, revision);
        const previousPosition = previous ? captureAudioPosition(previous)?.currentTime : null;
        if (previous) releaseAudio(previous);
        const itemKey = audioItemKey(item);
        const restoredPosition = previous?.item.url === item.url ? previousPosition
          : state.settings.currentIndex === index && state.settings.currentTitle === item.title && state.settings.currentKey === itemKey
            ? state.settings.currentTime : 0;
        channel.selection = {
          type, item, index, settings: state.settings, state, revision, advancing: false, cancel: null,
          element: null, position: restoredPosition, restoreTime: restoredPosition, key: itemKey,
          intent: playing, playPending: false, fade: null, lastPersistAt: 0,
        };
        channel.resume = null;
        return true;
      },
      audioPlay: async (...args) => {
        const type = audioArguments(args, 1);
        const channel = audioChannels[type];
        if (!channel.selection) return false;
        if (typeof Audio !== 'function') fail('unsupported');
        const selection = channel.selection, request = ++channel.request;
        const state = await withAudioStorage(() => audioSelection(type));
        check();
        if (!state || request !== channel.request || channel.selection !== selection) return false;
        const index = currentAudioIndex(state.list, selection);
        return index < 0 ? false : startAudio(type, state, index, ++channel.revision);
      },
      audioNext: (...args) => {
        const type = audioArguments(args, 1);
        return moveAudio(type, 1);
      },
      audioPrev: (...args) => {
        const type = audioArguments(args, 1);
        return moveAudio(type, -1);
      },
      audioImport: async (...args) => {
        const type = audioArguments(args, 2), value = args[1];
        if (typeof value !== 'string' || /^[a-z][a-z\d+.-]*:/i.test(value) && !/^[a-z]:[\\/]/i.test(value)) {
          const url = audioUrl(textValue(value, 1024 * 1024));
          return changeAudioList(type, [audioItem({url})], false);
        }
        try {
          const file = await request('file.read', {path: value});
          check();
          const bytes = file?.bytes;
          if (!Array.isArray(bytes) && !(bytes instanceof Uint8Array) || !bytes.length || bytes.length > audioFileLimit ||
              bytes.some(byte => !Number.isInteger(byte) || byte < 0 || byte > 255)) return false;
          const chunks = [];
          for (let offset = 0; offset < bytes.length; offset += 32768) {
            chunks.push(String.fromCharCode(...bytes.slice(offset, offset + 32768)));
          }
          const mimeType = typeof file.mimeType === 'string' && /^audio\/[a-z\d.+-]+$/i.test(file.mimeType)
            ? file.mimeType : 'audio/mpeg';
          const url = `data:${mimeType};base64,${btoa(chunks.join(''))}`;
          const result = await changeAudioList(type, [audioItem({url})], false);
          check();
          return result;
        } catch (_) { check(); return false; }
      },
    };
    return {
      api: audioApi,
      dispose: () => {
        if (audioDisposed) return;
        audioDisposed = true;
        document.removeEventListener('visibilitychange', handleAudioVisibilityChange);
        const positions = [];
        for (const channel of Object.values(audioChannels)) {
          channel.request++;
          channel.revision++;
          const selection = channel.selection;
          const position = captureAudioPosition(selection);
          if (position) positions.push(position);
          channel.selection = null;
          channel.resume = null;
          for (const retiring of channel.retiring) {
            releaseAudio(retiring, false);
          }
          channel.retiring.clear();
          releaseAudio(selection, false);
        }
        persistAudioPositions(positions, true).catch(() => {});
      },
    };
  }

  function installButtonsApi(shared) {
    const {
      api, check, fail, record, textValue,
    } = shared;
    const buttonListeners = new Set();
    const eventListeners = new Map();
    let lastButtonEvent = null;
    const buttons = {
      getScriptButtons: async () => {
        check();
        const raw = await window.Nyx.storage.get('script.buttons');
        check();
        const list = raw ? JSON.parse(raw) : [];
        return Array.isArray(list) ? list : [];
      },
      replaceScriptButtons: async (...args) => {
        check();
        if (args.length !== 1 || !Array.isArray(args[0])) fail('invalid');
        if (args[0].length > 64) fail('limit', 'At most 64 script buttons are supported.');
        const list = args[0].map(item => {
          record(item);
          const name = textValue(item.name, 64);
          return {name, visible: item.visible !== false};
        });
        check();
        await window.Nyx.storage.set('script.buttons', JSON.stringify(list));
        check();
        return true;
      },
      appendScriptButtons: async (...args) => {
        check();
        if (args.length !== 1 || !Array.isArray(args[0])) fail('invalid');
        const current = await api.getScriptButtons();
        check();
        const names = new Set(current.map(item => item.name));
        const merged = [...current];
        for (const item of args[0]) {
          record(item);
          const name = textValue(item.name, 64);
          if (names.has(name)) continue;
          names.add(name);
          merged.push({name, visible: item.visible !== false});
        }
        if (merged.length > 64) fail('limit', 'At most 64 script buttons are supported.');
        check();
        await window.Nyx.storage.set('script.buttons', JSON.stringify(merged));
        check();
        return true;
      },
      updateScriptButtonsWith: async (...args) => {
        check();
        if (args.length !== 1 || typeof args[0] !== 'function') fail('invalid');
        const current = await api.getScriptButtons();
        check();
        const next = args[0](current);
        check();
        if (!Array.isArray(next)) fail('invalid');
        return api.replaceScriptButtons(next);
      },
      getAllEnabledScriptButtons: async () => {
        const buttons = await api.getScriptButtons();
        check();
        return buttons.filter(item => item.visible !== false);
      },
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
    };
    const events = {
      eventOn: (...args) => {
        check();
        if (args.length !== 2 || typeof args[0] !== 'string' || typeof args[1] !== 'function') fail('invalid');
        const set = eventListeners.get(args[0]) ?? new Set();
        set.add(args[1]);
        eventListeners.set(args[0], set);
        return () => set.delete(args[1]);
      },
      eventOnce: (...args) => {
        check();
        if (args.length !== 2 || typeof args[0] !== 'string' || typeof args[1] !== 'function') fail('invalid');
        const off = api.eventOn(args[0], (...values) => { off(); return args[1](...values); });
        return off;
      },
      eventEmit: (...args) => {
        check();
        if (args.length < 1 || args.length > 2 || typeof args[0] !== 'string') fail('invalid');
        const set = eventListeners.get(args[0]);
        if (!set) return 0;
        for (const listener of [...set]) {
          try {
            listener(args[1]);
          } catch (error) {
            console.warn('[nyx-tavern-helper] event listener failed', args[0], error);
          }
        }
        return set.size;
      },
      eventRemoveListener: (...args) => {
        check();
        if (args.length !== 2 || typeof args[0] !== 'string' || typeof args[1] !== 'function') fail('invalid');
        return eventListeners.get(args[0])?.delete(args[1]) ?? false;
      },
      eventRemoveAllListeners: (...args) => {
        check();
        if (args.length !== 1 || typeof args[0] !== 'string') fail('invalid');
        return eventListeners.delete(args[0]);
      },
    };
    return {buttons, events};
  }

  function installExtensionApi(shared) {
    const {
      check, fail, hostValue, record, request, resourceName, jsonRecord,
    } = shared;
    const extension = {
      isInstalledExtension: async id => {
        check();
        if (typeof id !== 'string' || !id) fail('invalid');
        const items = await window.Nyx.packages.list();
        check();
        return items.some(item => item.id === id);
      },
      getExtensionInstallationInfo: async id => {
        check();
        if (typeof id !== 'string' || !id) fail('invalid');
        const items = await window.Nyx.packages.list();
        check();
        return items.find(item => item.id === id) ?? null;
      },
      getExtensionStatus: async (...args) => {
        check();
        if (args.length !== 1) fail('invalid');
        const id = resourceName(args[0]), items = await request('packages.list');
        check();
        if (items == null) return null;
        if (!Array.isArray(items)) fail('unavailable');
        const matches = items.map(value => hostValue(() => record(value))).filter(item => item.id === id);
        if (matches.length > 1) fail('conflict', 'Multiple extensions match the requested ID.');
        return matches.length ? hostValue(() => jsonRecord(matches[0])) : null;
      },
      getExtensionType: async id => {
        check();
        if (typeof id !== 'string' || !id) fail('invalid');
        const items = await window.Nyx.packages.list();
        check();
        const item = items.find(entry => entry.id === id);
        return item ? 'local' : null;
      },
      installExtension: async url => {
        check();
        if (typeof url !== 'string' || !url) fail('invalid');
        const result = await window.Nyx.packages.install(url);
        check();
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
        const result = await window.Nyx.packages.update(id);
        check();
        return result != null;
      },
      reinstallExtension: async id => {
        check();
        if (typeof id !== 'string' || !id) fail('invalid');
        const result = await window.Nyx.packages.update(id, {reinstall: true});
        check();
        return result != null;
      },
      isAdmin: () => { check(); return false; },
      getTavernVersion: () => { check(); return '1.0.0'; },
      getFrontendVersion: () => { check(); return '1.0.0'; },
      updateFrontendVersion: async () => { check(); return false; },
      updateTavernHelper: async () => { check(); return false; },
    };
    return extension;
  }

  function publishHelperApi(shared, {invalidateChatSnapshot}, {clearLocalMacros}, disposeAudio) {
    const {
      api, author, variablesSdk, resourcesSdk, worldbookStorage, check, fail, guardErrors, unsupported,
      request, supportedMethods, isClosed, revoke,
    } = shared;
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
setAudioSettings audioEnable audioMode audioSelect audioPlay audioNext audioPrev audioImport getScriptButtons replaceScriptButtons appendScriptButtons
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
      [name, api[name] === unsupported ||
        name === 'getAllVariables' && typeof variablesSdk?.readScope !== 'function' ? 'unsupported' : 'partial'])));
    const capabilityDetails = Object.freeze(Object.fromEntries(Object.entries(capabilities).map(([name, status]) =>
      [name, Object.freeze({available: status !== 'unsupported', status})])));
    for (const [name, callback] of Object.entries(api)) {
      if (typeof callback === 'function') api[name] = guardErrors(callback);
    }
    const nyx = Object.freeze({
      apiVersion: '1.0.0',
      resources: resourcesSdk,
      storage: worldbookStorage,
      supports: method => !isClosed() && supportedMethods.has(method),
      call: guardErrors(function (method, params = {}) {
        if (!supportedMethods.has(method)) fail('unsupported');
        return request(method, params);
      }),
    });
    Object.assign(window, api);
    window.TavernHelper = Object.assign(window.TavernHelper ?? {}, api);
    window.Nyx = nyx;
    const close = () => {
      if (isClosed()) return;
      revoke();
      invalidateChatSnapshot();
      clearLocalMacros();
      disposeAudio();
      author.dispose();
      window.removeEventListener('pagehide', close);
      window.removeEventListener('unload', close);
    };
    window.addEventListener('pagehide', close, {once: true});
    window.addEventListener('unload', close, {once: true});
  }
}

export const helperBridgeScript = `;(${installHelper.toString()})(${installAuthorScope.toString()});`;
