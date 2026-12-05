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
      Promise.resolve().then(() => { check(); return transport.call(job.operation, job.args); })
        .then(job.resolve, job.reject).finally(() => {
          active--; if (!control) normalActive--; drain();
        });
    }
  }
  const wire = (operation, args = {}, control = false) => new Promise((resolve, reject) => {
    if (closed) { reject(makeError('stale_context')); return; }
    const queue = control ? controlQueue : normalQueue;
    if (queue.length >= 128) { reject(makeError('pending_limit')); return; }
    queue.push({operation, args, resolve, reject}); drain();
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
      for (const [key, item] of Object.entries(value)) result[key] = await decodeBytes(item, guard, depth + 1);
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
      for (const [key, item] of Object.entries(value)) result[key] = await encodeBytes(item, owned, guard, depth + 1);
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
    if (event.type === 'subscription.error' || event.type === 'subscription.done') subscriptions.delete(event.id);
    if (event.type === 'event' && event.id && subscriptions.has(event.id)) {
      const handler = subscriptions.get(event.id);
      try { handler(event.event); } catch (_) {}
    }
    if (event.type === 'settings.change' && event.id && subscriptions.has(event.id)) {
      const handler = subscriptions.get(event.id);
      try { handler(event.key); } catch (_) {}
    }
    if (event.type === 'callback.cancel') runningCallbacks.delete(event.id);
    if (event.type === 'callback') {
      const callback = callbacks.get(event.callbackId);
      const identity = {}, owned = [];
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
        const value = await callback(args);
        guard();
        return encodeBytes(value ?? null, owned, guard);
      }).then(value => ({id: event.id, ok: true, value}),
        error => ({id: event.id, ok: false, error: {code: error?.code || 'callback_failed'}}))
        .then(reply => {
          if (closed || runningCallbacks.get(event.id) !== identity) return;
          return wire('callbacks.complete', reply, true);
        }).catch(() => {}).finally(async () => {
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
    const task = {resolve, reject, onDelta: options.onDelta, promise: result};
    tasks.set(taskId, task);
    const direct = operation.startsWith('generation.');
    wire(direct ? operation : 'tasks.start', direct
      ? {...argumentsValue, taskId} : {id: taskId, operation, arguments: argumentsValue})
      .catch(error => {
        if (tasks.get(taskId) !== task) return;
        tasks.delete(taskId); reject(error);
      });
    Object.defineProperties(result, {id: {value: taskId}, cancel: {value: () => cancel(taskId)}});
    return result;
  };
  const cancel = id => wire('tasks.cancel', {id}, true);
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
    const fn = copy.callback || copy.callbackId || copy.action || copy.onAction;
    delete copy.callback; delete copy.action; delete copy.onAction;
    if (typeof fn === 'function') copy.callbackId = ownedCallback = registerCallback(fn);
    return call(operation, copy).then(result => {
      const kind = operation === 'commands.register' ? 'command' : operation === 'ui.register' ? 'ui'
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
        : operation === 'ui.register' ? 'ui.unregister' : 'extensions.unregister', key,
        kind === 'command' ? {name: result.id} : {kind, id: result.id}, identity)};
    }, error => { if (ownedCallback) callbacks.delete(ownedCallback); throw error; });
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
    },
    files: {readAsset(path) { return call('files.readAsset', {path});}},
    network: {request(value) { return call('network.request', value);}},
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
      streamRaw(request, taskId = fresh('generation'), onDelta) {
        const chunks = [];
        let units = 0, ended = false, streamError, wake, iterating = false, handler = onDelta;
        const notify = () => { const resolve = wake; wake = null; if (resolve) resolve(); };
        const receive = delta => {
          if (typeof handler === 'function') { handler(delta); return; }
          if (chunks.length >= 128 || units + delta.length > 1048576) throw makeError('consumer_too_slow');
          chunks.push(delta); units += delta.length; notify();
        };
        const done = startTask('generation.streamRaw', {request}, taskId, {onDelta: receive});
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
      },
      stop(taskId) { return cancel(taskId); },
      legacy: legacyGeneration,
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
    tasks.clear(); callbacks.clear(); runningCallbacks.clear(); registrations.clear(); subscriptions.clear(); listeners.clear();
    try { unsubscribeTransport?.(); } catch (_) {}
    globalThis.removeEventListener?.('pagehide', close);
  };
  for (const kind of ['PromptProcessor', 'ReplyProcessor', 'MessageRenderer', 'SessionLayer', 'Importer', 'Exporter', 'CardRuntime']) {
    api.extensions[`register${kind}`] = value => register(`extensions.register${kind}`, value);
  }
  Object.defineProperty(api, 'dispose', {value: close});
  globalThis.addEventListener?.('pagehide', close, {once: true});
  for (const value of Object.values(api)) if (value && typeof value === 'object') Object.freeze(value);
  return Object.freeze(api);
}
