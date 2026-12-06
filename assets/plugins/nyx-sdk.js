// ABI2 插件通用会话 SDK 门面：只依赖宿主通用传输，不注入酒馆兼容全局。
export function createNyxSdk(transport, legacyGeneration) {
  if (!transport || typeof transport.call !== 'function' || typeof transport.onEvent !== 'function') {
    throw new TypeError('invalid_transport');
  }
  const tasks = new Map();
  const callbacks = new Map();
  const subscriptions = new Map();
  const listeners = new Set();
  let closed = false;
  let sequence = 0;

  const makeError = value => {
    const code = value && typeof value === 'object' && typeof value.code === 'string'
      ? value.code : typeof value === 'string' ? value : 'operation_failed';
    const message = value && typeof value === 'object' && typeof value.message === 'string'
      ? value.message : code;
    const result = new Error(message);
    result.code = code;
    return result;
  };
  const check = () => { if (closed) throw makeError('stale_context'); };
  const fresh = prefix => `${prefix}-${++sequence}`;
  const normalQueue = [], controlQueue = [];
  const registrations = new Map(), runningCallbacks = new Map();
  let active = 0, normalActive = 0;
  function drain() {
    // 原生传输共16槽，普通请求最多10槽，控制消息始终有余量。
    while (!closed && active < 14 && (controlQueue.length || (normalActive < 10 && normalQueue.length))) {
      const control = controlQueue.length > 0;
      const job = (control ? controlQueue : normalQueue).shift();
      active++; if (!control) normalActive++;
      Promise.resolve().then(() => {
        check(); job.beforeSend?.(); return transport.call(job.operation, job.args);
      })
        .then(job.resolve, job.reject).finally(() => {
          active--; if (!control) normalActive--; drain();
        });
    }
  }
  const wire = (operation, args = {}, control = false, beforeSend) => new Promise((resolve, reject) => {
    if (closed) { reject(makeError('stale_context')); return; }
    const queue = control ? controlQueue : normalQueue;
    if (queue.length >= 128) { reject(makeError('pending_limit')); return; }
    queue.push({operation, args, resolve, reject, beforeSend}); drain();
  });
  // 任意领域API均以异步任务执行，避免IO、用户确认或脚本回调占满短请求槽。
  const call = (operation, args = {}) => operation === 'callbacks.complete' || operation === 'tasks.cancel' || operation === 'generation.stop'
    ? wire(operation, args, true) : operation === 'tasks.start' ? wire(operation, args) : startTask(operation, args);

  // 二进制沿文档私有句柄分块传送；普通 JSON 消息上限保持不变。
  const byteMarker = '$nyxBytes', byteChunk = 48 * 1024, maxByteLength = 16 * 1024 * 1024;
  const isByteReference = value => value && typeof value === 'object' &&
    Object.prototype.hasOwnProperty.call(value, byteMarker);
  const decodeBytes = async (value, guard = check, depth = 0) => {
    guard();
    if (depth > 48) throw makeError('invalid_arguments');
    if (isByteReference(value)) {
      const id = value[byteMarker], length = value.length;
      if (Object.keys(value).length !== 2 || typeof id !== 'string' ||
          !Number.isSafeInteger(length) || length < 0 || length > maxByteLength) throw makeError('invalid_arguments');
      try {
        const result = new Array(length);
        let offset = 0;
        while (offset < length) {
          guard();
          const chunk = await wire('bytes.read', {id, offset}, true);
          guard();
          if (typeof chunk.data !== 'string' || chunk.data.length > byteChunk / 3 * 4) throw makeError('invalid_arguments');
          const bytes = globalThis.atob(chunk.data);
          if (!bytes.length || bytes.length > byteChunk || offset + bytes.length > length ||
              chunk.offset !== offset + bytes.length || chunk.done !== (chunk.offset === length)) throw makeError('invalid_arguments');
          for (let i = 0; i < bytes.length; i++) result[offset + i] = bytes.charCodeAt(i);
          offset = chunk.offset;
        }
        guard();
        return result;
      } finally { await wire('bytes.close', {id}, true).catch(() => {}); }
    }
    if (Array.isArray(value)) {
      // 普通字节数组已经是 JSON；不为每个数字创建 Promise。
      if (value.every(item => typeof item !== 'object' || item === null)) return value;
      const result = [];
      for (const item of value) result.push(await decodeBytes(item, guard, depth + 1));
      return result;
    }
    if (value && typeof value === 'object') {
      const result = {};
      for (const [key, item] of Object.entries(value)) Object.defineProperty(result, key,
        {value: await decodeBytes(item, guard, depth + 1), enumerable: true, configurable: true, writable: true});
      return result;
    }
    return value;
  };
  const encodeBytes = async (value, owned, guard = check, depth = 0) => {
    guard();
    if (depth > 48) throw makeError('invalid_arguments');
    const binary = value instanceof Uint8Array ||
      (Array.isArray(value) && value.length > 32 * 1024 && value.every(item => Number.isInteger(item) && item >= 0 && item <= 255));
    if (binary) {
      if (value.length > maxByteLength) throw makeError('response_too_large');
      if (value.length <= 32 * 1024) return Array.from(value);
      const reference = await wire('bytes.open', {length: value.length}, true);
      const id = reference[byteMarker];
      owned.push(id);
      for (let offset = 0; offset < value.length; offset += byteChunk) {
        guard();
        let raw = '';
        for (let i = offset; i < Math.min(offset + byteChunk, value.length); i++) raw += String.fromCharCode(value[i]);
        const result = await wire('bytes.write', {id, offset, data: globalThis.btoa(raw)}, true);
        if (result.offset !== Math.min(offset + byteChunk, value.length)) throw makeError('invalid_arguments');
      }
      guard();
      return reference;
    }
    if (Array.isArray(value)) {
      if (value.every(item => typeof item !== 'object' || item === null)) return value;
      const result = [];
      for (const item of value) result.push(await encodeBytes(item, owned, guard, depth + 1));
      return result;
    }
    if (value && typeof value === 'object' && Object.getPrototypeOf(value) === Object.prototype) {
      const result = {};
      for (const [key, item] of Object.entries(value)) Object.defineProperty(result, key,
        {value: await encodeBytes(item, owned, guard, depth + 1), enumerable: true, configurable: true, writable: true});
      return result;
    }
    return value;
  };

  const finishTask = event => {
    const task = tasks.get(event.id);
    if (!task || task.finishing) return;
    if (event.type === 'task.complete' || event.type === 'generation.done' || event.type === 'generation.error') {
      task.finishing = true;
      if (event.ok === false || event.type === 'generation.error') {
        tasks.delete(event.id); task.reject(makeError(event.error));
      } else {
        decodeBytes(Object.prototype.hasOwnProperty.call(event, 'value') ? event.value : {id: event.id})
          .then(task.resolve, task.reject).finally(() => {
            if (tasks.get(event.id) === task) tasks.delete(event.id);
          });
      }
    }
  };
  const unsubscribeTransport = transport.onEvent(event => {
    if (closed || !event || typeof event !== 'object') return;
    finishTask(event);
    if (event.type === 'generation.delta') {
      const task = tasks.get(event.id);
      if (task && task.onDelta) {
        try { task.onDelta(event.delta); } catch (error) {
          tasks.delete(event.id); task.reject(error); cancel(event.id).catch(() => {});
        }
      }
    }
    if (event.type === 'generation.reasoning') {
      const task = tasks.get(event.id);
      if (task?.onReasoning) {
        try { task.onReasoning(event.delta); } catch (error) {
          tasks.delete(event.id); task.reject(error); cancel(event.id).catch(() => {});
        }
      }
    }
    if (event.type === 'subscription.error' || event.type === 'subscription.done') subscriptions.delete(event.id);
    if (event.type === 'event' && event.id && subscriptions.has(event.id)) {
      const handler = subscriptions.get(event.id);
      try { handler(event.event); } catch (_) {}
    }
    if (event.type === 'settings.change' && event.id && subscriptions.has(event.id)) {
      const handler = subscriptions.get(event.id);
      try { handler(event.key); } catch (_) {}
    }
    if (event.type === 'callback.cancel') {
      runningCallbacks.get(event.id)?.controller?.abort();
      runningCallbacks.delete(event.id);
    }
    if (event.type === 'callback') {
      const callback = callbacks.get(event.callbackId);
      const identity = {controller: typeof AbortController === 'function' ? new AbortController() : null}, owned = [];
      const guard = () => {
        check();
        if (runningCallbacks.get(event.id) !== identity) throw makeError('cancelled');
      };
      runningCallbacks.set(event.id, identity);
      Promise.resolve().then(async () => {
        guard();
        if (!callback) throw makeError('callback_unavailable');
        const args = await decodeBytes(event.arguments || {}, guard);
        guard();
        const value = await callback(args, guard, identity.controller?.signal);
        guard();
        return encodeBytes(value ?? null, owned, guard);
      }).then(value => ({id: event.id, ok: true, value}),
        error => ({id: event.id, ok: false, error: {code: error?.code || 'callback_failed'}}))
        .then(reply => {
          if (closed || runningCallbacks.get(event.id) !== identity) return;
          return wire('callbacks.complete', reply, true);
        }).catch(() => {}).finally(async () => {
          identity.controller?.abort();
          if (runningCallbacks.get(event.id) === identity) runningCallbacks.delete(event.id);
          for (const id of owned) await wire('bytes.close', {id}, true).catch(() => {});
        });
    }
    for (const listener of [...listeners]) {
      try { listener(event); } catch (_) {}
    }
  });

  const startTask = (operation, argumentsValue = {}, taskId = fresh('task'), options = {}) => {
    check();
    if (tasks.has(taskId)) return Promise.reject(makeError('duplicate_id'));
    if (tasks.size >= 48) return Promise.reject(makeError('pending_limit'));
    let resolve, reject;
    const result = new Promise((yes, no) => { resolve = yes; reject = no; });
    result.catch(() => {});
    const task = {resolve, reject, onDelta: options.onDelta, onReasoning: options.onReasoning, promise: result, started: false};
    tasks.set(taskId, task);
    const direct = operation.startsWith('generation.'), owned = [];
    let prepared = false, settled = false;
    const release = () => {
      if (!prepared || !settled) return;
      for (const id of owned.splice(0)) wire('bytes.close', {id}, true).catch(() => {});
    };
    const guard = () => {
      check();
      if (tasks.get(taskId) !== task) throw makeError('cancelled');
    };
    result.then(() => { settled = true; release(); }, () => { settled = true; release(); });
    Promise.resolve().then(() => encodeBytes(argumentsValue, owned, guard)).then(encoded => {
      guard();
      task.accepted = wire(direct ? operation : 'tasks.start', direct
        ? {...encoded, taskId} : {id: taskId, operation, arguments: encoded}, false,
        () => { guard(); task.started = true; });
      return task.accepted;
    }).catch(error => {
      if (tasks.get(taskId) !== task) return;
      tasks.delete(taskId); reject(error);
    }).finally(() => { prepared = true; release(); });
    Object.defineProperties(result, {id: {value: taskId}, cancel: {value: () => cancel(taskId)}});
    return result;
  };
  const cancel = id => {
    const task = tasks.get(id);
    if (task && !task.started) {
      tasks.delete(id); task.reject(makeError('cancelled'));
      return Promise.resolve(true);
    }
    // 已发送的启动请求先取到确认，再取消，避免控制消息抢先于启动抵达宿主。
    return Promise.resolve(task?.accepted).catch(() => {}).then(() => wire('tasks.cancel', {id}, true));
  };
  const registerCallback = (callback, prefix = 'callback') => {
    check();
    if (typeof callback !== 'function') throw makeError('invalid_arguments');
    if (callbacks.size >= 128) throw makeError('callback_limit');
    const id = fresh(prefix);
    callbacks.set(id, callback);
    return id;
  };
  const unregisterCallback = id => callbacks.delete(id);
  const subscribe = (operation, args, handler) => {
    check();
    const id = args.id || fresh('subscription');
    if (subscriptions.has(id)) return Promise.reject(makeError('duplicate_id'));
    if (subscriptions.size >= 128) return Promise.reject(makeError('subscription_limit'));
    subscriptions.set(id, handler || (() => {}));
    return call(operation, {...args, id}).then(() => () => {
      subscriptions.delete(id);
      return call(operation.replace('.subscribe', '.unsubscribe'), {id});
    }, error => { subscriptions.delete(id); throw error; });
  };
  const unregister = (operation, key, args, expected = registrations.get(key)) => {
    // 旧句柄既不能撤销替代注册，也不能删除替代者的脚本回调。
    if (expected && registrations.get(key) !== expected) return Promise.resolve(false);
    return call(operation, {...args, ...(expected?.registrationId != null ? {registrationId: expected.registrationId} : {})}).then(result => {
      if (registrations.get(key) === expected) {
        if (expected?.callbackId) callbacks.delete(expected.callbackId);
        registrations.delete(key);
      }
      return result;
    });
  };
  const register = (operation, value) => {
    const copy = {...value};
    let ownedCallback;
    let fn = copy.callback || copy.callbackId || copy.action || copy.onAction;
    if (operation === 'extensions.registerCardRuntime') {
      fn = copy.attach || fn;
      if (typeof copy.buildSurface === 'function') {
        const buildSurface = copy.buildSurface;
        const attach = typeof fn === 'function' ? fn : callbacks.get(fn);
        fn = args => args.phase === 'surface' ? buildSurface(args) : attach?.(args);
        copy.renderSurface = true;
      }
      delete copy.attach; delete copy.buildSurface;
    }
    delete copy.callback; delete copy.action; delete copy.onAction;
    if (typeof fn === 'function') copy.callbackId = ownedCallback = registerCallback(fn);
    return call(operation, copy).then(result => {
      const kind = operation === 'commands.register' ? 'command' : operation === 'ui.register' ? 'ui'
        : operation === 'tools.register' ? 'tool'
        : operation === 'plugins.registerService' ? 'service' : operation === 'macros.register' ? 'macro'
        : operation.slice('extensions.register'.length).replace(/^./, letter => letter.toLowerCase());
      const key = `${kind}/${result.id}`;
      const previous = registrations.get(key);
      const identity = {callbackId: copy.callbackId, registrationId: result.registrationId};
      if (previous && typeof previous.registrationId === 'number' && previous.registrationId > identity.registrationId) {
        if (ownedCallback) callbacks.delete(ownedCallback);
      } else {
        if (previous?.callbackId && previous.callbackId !== copy.callbackId) callbacks.delete(previous.callbackId);
        registrations.set(key, identity);
      }
      return {...result, dispose: () => unregister(operation === 'commands.register' ? 'commands.unregister'
        : operation === 'ui.register' ? 'ui.unregister' : operation === 'tools.register' ? 'tools.unregister' : operation === 'plugins.registerService'
          ? 'plugins.unregisterService' : operation === 'macros.register' ? 'macros.unregister' : 'extensions.unregister', key,
        kind === 'command' ? {name: result.id} : {kind, id: result.id}, identity)};
    }, error => { if (ownedCallback) callbacks.delete(ownedCallback); throw error; });
  };

  // 文档走 UTF-8 字节通道；保留任务身份与取消，不让包装 Promise 丢失控制能力。
  const mapTask = (task, convert) => {
    const mapped = task.then(convert);
    mapped.catch(() => {});
    Object.defineProperties(mapped, {id: {value: task.id}, cancel: {value: task.cancel}});
    return mapped;
  };
  const documentBytes = value => {
    check();
    let json;
    try { json = JSON.stringify(value); } catch (_) { throw makeError('invalid_arguments'); }
    if (typeof json !== 'string') throw makeError('invalid_arguments');
    const bytes = new TextEncoder().encode(json);
    if (bytes.length > maxByteLength) throw makeError('response_too_large');
    return bytes;
  };
  const readDocument = value => {
    if (value === null || !Array.isArray(value)) return value;
    try { return JSON.parse(new TextDecoder('utf-8', {fatal: true}).decode(new Uint8Array(value))); }
    catch (_) { throw makeError('invalid_response'); }
  };

  // 文本流与结构化终态共享有界消费队列；工具调用只在 done 中交付，不伪装成文字。
  const streamGeneration = (operation, request, taskId, onDelta, onReasoning) => {
    const chunks = [];
    let units = 0, ended = false, streamError, wake, iterating = false, handler = onDelta;
    const notify = () => { const resolve = wake; wake = null; if (resolve) resolve(); };
    const receive = delta => {
      if (typeof handler === 'function') { handler(delta); return; }
      if (chunks.length >= 128 || units + delta.length > 1048576) throw makeError('consumer_too_slow');
      chunks.push(delta); units += delta.length; notify();
    };
    const done = startTask(operation, {request}, taskId, {onDelta: receive, onReasoning});
    done.then(() => { ended = true; notify(); }, error => { streamError = error; ended = true; notify(); });
    return Object.freeze({
      id: taskId, done, cancel: () => cancel(taskId),
      onDelta(fn) {
        if (iterating || typeof fn !== 'function') throw makeError('invalid_arguments');
        handler = fn;
        while (chunks.length) { const delta = chunks.shift(); units -= delta.length; fn(delta); }
      },
      [Symbol.asyncIterator]() {
        if (iterating || handler) throw makeError('stream_already_consumed');
        iterating = true;
        return {
          async next() {
            while (!chunks.length && !ended) await new Promise(resolve => { wake = resolve; });
            if (streamError) throw streamError;
            if (!chunks.length) return {done: true};
            const value = chunks.shift(); units -= value.length;
            return {value, done: false};
          },
          async return() { if (!ended) await cancel(taskId); ended = true; chunks.length = 0; notify(); return {done: true}; },
        };
      },
    });
  };

  const api = {
    call,
    startTask,
    cancel,
    onEvent(handler) { check(); listeners.add(handler); return () => listeners.delete(handler); },
    callbacks: {register: registerCallback, unregister: unregisterCallback},
    events: {
      subscribe(topic, options = {}, handler) {
        return subscribe('events.subscribe', {topic, fromCursor: options.fromCursor, id: options.id}, handler);
      },
      publish(topic, payload = {}) { return call('events.publish', {topic, payload}); },
    },
    variables: {
      read(key) { return call('variables.read', {key}); },
      write(key, value) { return call('variables.write', {key, value}); },
      readScope(scope) { return call('variables.readScope', {scope}); },
      replaceScope(scope, values) { return call('variables.replaceScope', {scope, values}); },
      patchScope(scope, patch) { return call('variables.patchScope', {scope, patch}); },
      updateVariablesWith(scope, callback, options = {}) {
        const callbackId = options.callbackId || registerCallback(args => callback(args.current), 'variable');
        const task = startTask('variables.updateVariablesWith', {scope, callbackId}, options.taskId);
        const release = () => unregisterCallback(callbackId);
        task.then(release, release);
        return task;
      },
    },
    chat: {
      readMessages(limit = 100) { return call('chat.readMessages', {limit}); },
      setDraft(text) { return call('chat.setDraft', {text}); },
      insertMessage(message, beforeIndex) { return call('chat.insertMessage', {message, beforeIndex}); },
      updateMessage(messageId, message) { return call('chat.updateMessage', {messageId, message}); },
      deleteMessage(messageId) { return call('chat.deleteMessage', {messageId}); },
      setMessageHidden(messageId, hidden) { return call('chat.setMessageHidden', {messageId, hidden}); },
      selectSwipe(messageId, swipeIndex) { return call('chat.selectSwipe', {messageId, swipeIndex}); },
      addSwipe(messageId, text) { return call('chat.addSwipe', {messageId, text}); },
    },
    prompt: {
      read(key) { return call('prompt.read', {key}); },
      set(key, text) { return call('prompt.set', {key, text}); },
      inject(value) { return call('prompt.inject', value); },
      uninject(key) { return call('prompt.uninject', {key}); },
      listInjections() { return call('prompt.listInjections'); },
    },
    storage: {
      get(key) { return call('storage.get', {key}); },
      read() { return call('storage.read'); },
      set(key, value) { return call('storage.set', {key, value}); },
    },
    settings: {
      fields() { return call('settings.fields'); },
      get(key) { return call('settings.get', {key}); },
      read() { return call('settings.read'); },
      set(key, value) { return call('settings.set', {key, value}); },
      subscribe(handler, id) { return subscribe('settings.subscribe', {id}, handler); },
    },
    resources: {
      read() { return call('resources.read'); },
      requestOverrides(overrides) { return call('resources.requestOverrides', {overrides}); },
      catalog(options = {}) { return call('resources.catalog', options); },
      list(kind, options = {}) { return call('resources.list', {...options, kind}); },
      get(kind, id, options = {}) {
        return mapTask(call('resources.get', {...options, kind, id}), readDocument);
      },
      create(kind, content, options = {}) {
        return mapTask(call('resources.create', {...options, kind, contentBytes: documentBytes(content)}), readDocument);
      },
      update(kind, id, content, options = {}) {
        return mapTask(call('resources.update', {...options, kind, id, contentBytes: documentBytes(content)}), readDocument);
      },
      delete(kind, id, options = {}) { return call('resources.delete', {...options, kind, id}); },
      currentPreset() { return mapTask(call('resources.currentPreset'), readDocument); },
      currentPersona() { return mapTask(call('resources.currentPersona'), readDocument); },
      currentModel() { return mapTask(call('resources.currentModel'), readDocument); },
      currentCharacter() { return mapTask(call('character.read'), readDocument); },
    },
    files: {readAsset(path) { return call('files.readAsset', {path});}},
    network: {
      request(value) {
        const request = {...value};
        if (typeof request.body === 'string' && request.body.length > 32 * 1024) {
          request.bodyBytes = new TextEncoder().encode(request.body);
          delete request.body;
        }
        return mapTask(call('network.request', request), response => {
          if (!response || !Object.prototype.hasOwnProperty.call(response, 'bodyBytes')) return response;
          const {bodyBytes, ...metadata} = response;
          try { return {...metadata, body: new TextDecoder('utf-8', {fatal: true}).decode(new Uint8Array(bodyBytes))}; }
          catch (_) { throw makeError('invalid_response'); }
        });
      },
    },
    tables: {
      read(table) { return call('tables.read', {table}); },
      replace(table, rows) { return call('tables.replace', {table, rows}); },
      snapshot(table) { return call('tables.snapshot', {table}); },
      openManager(taskId) { return startTask('tables.openManager', {}, taskId); },
      review(draft, taskId) { return startTask('tables.review', {draft}, taskId); },
    },
    generation: {
      request(prompt, taskId) { return startTask('generation.request', {prompt}, taskId); },
      requestRaw(request, taskId) { return startTask('generation.requestRaw', {request}, taskId); },
      requestRawDetailed(request, taskId) { return startTask('generation.requestRawDetailed', {request}, taskId); },
      runTools(request, options = {}) {
        return mapTask(startTask('generation.runTools', {request,
          selectedTools: options.tools, limits: options.limits,
          stream: !!(options.onDelta || options.onReasoning)}, options.taskId,
          {onDelta: options.onDelta, onReasoning: options.onReasoning}), readDocument);
      },
      streamRaw(request, taskId = fresh('generation'), onDelta) {
        return streamGeneration('generation.streamRaw', request, taskId, onDelta);
      },
      streamRawDetailed(request, options = {}) {
        return streamGeneration('generation.streamRawDetailed', request,
          options.taskId || fresh('generation'), options.onDelta, options.onReasoning);
      },
      stop(taskId) { return cancel(taskId); },
      legacy: legacyGeneration,
    },
    tools: {
      register(value) {
        const action = value?.execute || value?.action;
        if (typeof action !== 'function') throw makeError('invalid_arguments');
        const {execute, action: ignoredAction, ...descriptor} = value;
        return register('tools.register', {...descriptor, callback: (args, guard, signal) =>
          action(args.arguments, Object.freeze({...args.context, checkCurrent: guard, signal}))});
      },
      unregister(name) { return unregister('tools.unregister', `tool/${name}`, {id: name}); },
      list(options = {}) { return call('tools.list', {includePeers: !!options.includePeers}); },
      invoke(tool, argumentsValue = {}, options = {}) {
        return startTask('tools.invoke', {pluginId: tool.pluginId, serviceId: tool.serviceId,
          registrationId: tool.registrationId, arguments: argumentsValue,
          timeoutMs: options.timeoutMs, parentRequestId: options.parentRequestId}, options.taskId);
      },
    },
    macros: {
      register(value) {
        if (!value || typeof value.expand !== 'function') throw makeError('invalid_arguments');
        const {expand, ...descriptor} = value;
        return register('macros.register', {...descriptor, callback: (args, guard, signal) =>
          expand(args.argument, Object.freeze({...args.context, checkCurrent: guard, signal}))});
      },
      unregister(name) { return unregister('macros.unregister', `macro/${name}`, {id: name}); },
      expand(text) { return call('macros.expand', {text}); },
    },
    records: {
      read(collection) { return call('records.read', {collection}); },
      get(collection, id) { return call('records.get', {collection, id}); },
      put(collection, id, value, options = {}) {
        return call('records.put', {collection, id, value, expectedRevision: options.expectedRevision});
      },
      remove(collection, id, options = {}) {
        return call('records.remove', {collection, id, expectedRevision: options.expectedRevision});
      },
    },
    plugins: {
      list(options = {}) { return call('plugins.list', options); },
      get(pluginId) { return call('plugins.get', {pluginId}); },
      waitFor(pluginId, options = {}) {
        return startTask('plugins.waitFor', {...options, pluginId}, options.taskId);
      },
      call(pluginId, serviceId, method, argumentsValue = null, options = {}) {
        return startTask('plugins.call', {...options, pluginId, serviceId, method,
          arguments: argumentsValue}, options.taskId);
      },
      async connect(pluginId, serviceId) {
        const peer = await call('plugins.get', {pluginId});
        if (!peer) throw makeError('peer_unavailable');
        const service = peer.services.find(value => value.id === serviceId);
        if (!service) throw makeError('service_unavailable');
        const invoke = (method, argumentsValue = null, options = {}) =>
          startTask('plugins.call', {...options, pluginId, serviceId, method,
            arguments: argumentsValue, registrationId: service.registrationId}, options.taskId);
        return Object.freeze({...service, pluginId, call: invoke,
          methods: Object.freeze(Object.fromEntries(service.methods.map(method =>
            [method, (argumentsValue, options) => invoke(method, argumentsValue, options)])))});
      },
      registerService(value) {
        if (!value || !value.methods || typeof value.methods !== 'object') throw makeError('invalid_arguments');
        const methods = Object.freeze({...value.methods});
        if (!Object.values(methods).every(method => typeof method === 'function')) throw makeError('invalid_arguments');
        return register('plugins.registerService', {...value, methods: Object.keys(methods),
          callback: async (payload, guard, signal) => {
            guard();
            if (!Object.prototype.hasOwnProperty.call(methods, payload.method)) throw makeError('method_unavailable');
            const context = Object.freeze({...payload.context, signal, checkCurrent: guard,
              call(pluginId, serviceId, method, argumentsValue = null, options = {}) {
                guard();
                return startTask('plugins.call', {...options, pluginId, serviceId, method,
                  arguments: argumentsValue, parentRequestId: payload.context.requestId}, options.taskId);
              }});
            return methods[payload.method](payload.arguments, context);
          }});
      },
      unregisterService(id) { return unregister('plugins.unregisterService', `service/${id}`, {id}); },
    },
    commands: {
      register(value) { return register('commands.register', value); },
      unregister(name) { return unregister('commands.unregister', `command/${name}`, {name}); },
      registered() { return call('commands.registered'); },
      run(name, argumentsValue = {}, taskId) { return startTask('commands.run', {name, arguments: argumentsValue}, taskId); },
    },
    ui: {
      register(value) { return register('ui.register', value); },
      unregister(id) { return unregister('ui.unregister', `ui/${id}`, {id}); },
      showOverlay(id) { return call('ui.showOverlay', {id}); },
      dismissOverlay(id) { return call('ui.dismissOverlay', {id}); },
      popup(request, taskId) { return startTask('ui.popup', request, taskId); },
      notify(request) { return call('ui.notify', request); },
      clearNotices(id) { return call('ui.clearNotices', {id}); },
    },
    extensions: {
      register(kind, value) { return register(`extensions.register${kind[0].toUpperCase()}${kind.slice(1)}`, value); },
      unregister(kind, id) { return unregister('extensions.unregister', `${kind}/${id}`, {kind, id}); },
      present(layerId, taskId) { return startTask('extensions.present', {layerId}, taskId); },
    },
  };
  const close = () => {
    if (closed) return;
    closed = true;
    for (const task of tasks.values()) task.reject(makeError('stale_context'));
    for (const job of [...controlQueue, ...normalQueue]) job.reject(makeError('stale_context'));
    controlQueue.length = 0; normalQueue.length = 0;
    tasks.clear(); callbacks.clear();
    for (const callback of runningCallbacks.values()) callback.controller?.abort();
    runningCallbacks.clear(); registrations.clear(); subscriptions.clear(); listeners.clear();
    try { unsubscribeTransport?.(); } catch (_) {}
    globalThis.removeEventListener?.('pagehide', close);
  };
  for (const kind of ['PromptProcessor', 'ReplyProcessor', 'MessageRenderer', 'SessionLayer', 'Importer', 'Exporter', 'CardRuntime',
    'ReplyVariableProjection', 'RuleImportInterpreter', 'StatusHudSource']) {
    api.extensions[`register${kind}`] = value => register(`extensions.register${kind}`, value);
  }
  Object.defineProperty(api, 'dispose', {value: close});
  globalThis.addEventListener?.('pagehide', close, {once: true});
  for (const value of Object.values(api)) if (value && typeof value === 'object') Object.freeze(value);
  return Object.freeze(api);
}
