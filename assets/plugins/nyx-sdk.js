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
  let closing = false;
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
  const check = () => { if (closed || closing) throw makeError('stale_context'); };
  const fresh = prefix => `${prefix}-${++sequence}`;
  const normalQueue = [], controlQueue = [];
  const registrations = new Map(), runningCallbacks = new Map();
  let active = 0, normalActive = 0;
  function drain() {
    // 原生传输共16槽，普通请求最多10槽，控制消息始终有余量。
    while (active < 14 && (controlQueue.length || (normalActive < 10 && normalQueue.length))) {
      const control = controlQueue.length > 0;
      const queue = control ? controlQueue : normalQueue;
      const index = closing ? queue.findIndex(job => job.allowClosing) : 0;
      if (closing && index < 0) break;
      const job = queue.splice(index, 1)[0];
      active++; if (!control) normalActive++;
      Promise.resolve().then(() => {
        if ((closed && !job.allowClosing) || (closing && !job.allowClosing)) throw makeError('stale_context');
        job.beforeSend?.(); return transport.call(job.operation, job.args);
      })
        .then(job.resolve, job.reject).finally(() => {
          active--; if (!control) normalActive--; drain();
        });
    }
  }
  const transferMarker = '$nyxTransfer';
  const isTransferReference = value => value && typeof value === 'object' && !Array.isArray(value) &&
    Object.keys(value).length === 1 && Object.prototype.hasOwnProperty.call(value, transferMarker);
  const wireRaw = (operation, args = {}, control = false, beforeSend, allowClosing = false) => new Promise((resolve, reject) => {
    if (closed || (closing && !allowClosing)) { reject(makeError('stale_context')); return; }
    const queue = control ? controlQueue : normalQueue;
    queue.push({operation, args, resolve, reject, beforeSend, allowClosing}); drain();
  });
  const readTransferFallback = async (token, length) => {
    const chunks = [];
    let offset = 0;
    while (offset < length) {
      check();
      const chunk = await wireRaw('transfer.read', {token, offset}, true);
      check();
      if (!chunk || typeof chunk.data !== 'string' || !Number.isSafeInteger(chunk.offset) ||
          chunk.offset <= offset || chunk.offset > length) throw makeError('invalid_response');
      const binary = globalThis.atob(chunk.data);
      const bytes = new Uint8Array(binary.length);
      for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
      if (offset + bytes.length !== chunk.offset) throw makeError('invalid_response');
      chunks.push(bytes);
      offset = chunk.offset;
      if (chunk.done === true) break;
    }
    if (offset !== length) throw makeError('invalid_response');
    const merged = new Uint8Array(length);
    let cursor = 0;
    for (const part of chunks) { merged.set(part, cursor); cursor += part.length; }
    try { return JSON.parse(new TextDecoder('utf-8', {fatal: true}).decode(merged)); }
    catch (_) { throw makeError('invalid_response'); }
  };
  const materializeTransfer = async value => {
    if (!isTransferReference(value)) return value;
    const descriptor = value[transferMarker];
    if (!descriptor || typeof descriptor !== 'object' || Array.isArray(descriptor) ||
        typeof descriptor.url !== 'string' || typeof descriptor.token !== 'string' ||
        !Number.isSafeInteger(descriptor.length) || descriptor.length < 0) {
      throw makeError('invalid_response');
    }
    let parsedUrl;
    try { parsedUrl = new URL(descriptor.url); } catch (_) { throw makeError('invalid_response'); }
    if (parsedUrl.origin !== globalThis.location?.origin ||
        !parsedUrl.pathname.startsWith('/_nyx-transfer/')) {
      throw makeError('invalid_response');
    }
    if (typeof globalThis.fetch === 'function') {
      try {
        const response = await globalThis.fetch(parsedUrl.href, {
          method: 'GET',
          cache: 'no-store',
          credentials: 'omit',
        });
        if (response && response.ok) {
          return await response.json();
        }
      } catch (_) {
        // fetch 不可用或未消费前失败时回退到原生分块 transfer.read。
      }
    }
    return readTransferFallback(descriptor.token, descriptor.length);
  };
  const wire = (operation, args = {}, control = false, beforeSend, allowClosing = false) =>
    wireRaw(operation, args, control, beforeSend, allowClosing).then(materializeTransfer);
  // 任意领域API均以异步任务执行，避免IO、用户确认或脚本回调占满短请求槽。
  const call = (operation, args = {}) => operation === 'callbacks.complete' || operation === 'tasks.cancel' || operation === 'generation.stop' || operation.startsWith('bytes.')
    ? wire(operation, args, true) : operation === 'tasks.start' ? wire(operation, args) : startTask(operation, args);

  // 二进制沿文档私有句柄分块传送；普通 JSON 消息上限保持不变。
  // Android 请求帧包含会话租约和 JSON 信封；输入数组在远低于 64 KiB 时转为句柄。
  const byteMarker = '$nyxBytes', inlineBytes = 8 * 1024, byteChunk = 8 * 1024 * 1024,
    writeChunk = 8 * 1024 * 1024, arrayBytesThreshold = 256 * 1024;
  const isByteReference = value => value && typeof value === 'object' &&
    Object.prototype.hasOwnProperty.call(value, byteMarker);
  const decodeBytes = async (value, guard = check, depth = 0) => {
    guard();
    if (depth > 48) throw makeError('invalid_arguments');
    if (isByteReference(value)) {
      const id = value[byteMarker], length = value.length;
      if (Object.keys(value).length !== 2 || typeof id !== 'string' ||
          !Number.isSafeInteger(length) || length < 0) throw makeError('invalid_arguments');
      try {
        // 大文件用 Uint8Array 避免 8 倍 JS 数组内存膨胀；小文件保留 Array 兼容既有插件。
        const result = length > arrayBytesThreshold ? new Uint8Array(length) : new Array(length);
        let offset = 0;
        while (offset < length) {
          guard();
          const chunk = await wire('bytes.read', {id, offset}, true);
          guard();
          if (typeof chunk.data !== 'string' || chunk.data.length > Math.ceil(byteChunk / 3) * 4) throw makeError('invalid_arguments');
          if (typeof globalThis.__nyxBase64ToBytes === 'function') {
            const bytes = globalThis.__nyxBase64ToBytes(chunk.data);
            if (!bytes.length || bytes.length > byteChunk || offset + bytes.length > length ||
                chunk.offset !== offset + bytes.length || chunk.done !== (chunk.offset === length)) throw makeError('invalid_arguments');
            if (result instanceof Uint8Array) result.set(bytes, offset);
            else for (let i = 0; i < bytes.length; i++) result[offset + i] = bytes[i];
          } else {
            const bytes = globalThis.atob(chunk.data);
            if (!bytes.length || bytes.length > byteChunk || offset + bytes.length > length ||
                chunk.offset !== offset + bytes.length || chunk.done !== (chunk.offset === length)) throw makeError('invalid_arguments');
            for (let i = 0; i < bytes.length; i++) result[offset + i] = bytes.charCodeAt(i);
          }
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
  const encodeBytes = async (value, owned, guard = check, depth = 0, inlineBudget = {remaining: inlineBytes}) => {
    guard();
    if (depth > 48) throw makeError('invalid_arguments');
    const binary = value instanceof Uint8Array ||
      (Array.isArray(value) && value.every(item => Number.isInteger(item) && item >= 0 && item <= 255));
    if (binary) {
      // 同一参数树共享十进制 JSON 预算，content/expected 等多个字段合计只占一份余量。
      const inlineCost = value.length * 4 + 2;
      if (inlineCost <= inlineBudget.remaining) {
        inlineBudget.remaining -= inlineCost;
        return Array.from(value);
      }
      const reference = await wire('bytes.open', {length: value.length}, true);
      const id = reference[byteMarker];
      owned.push(id);
      for (let offset = 0; offset < value.length; offset += writeChunk) {
        guard();
        const end = Math.min(offset + writeChunk, value.length);
        let data;
        if (typeof globalThis.__nyxBytesToBase64 === 'function') {
          const slice = value instanceof Uint8Array
            ? value.subarray(offset, end)
            : new Uint8Array(value.slice(offset, end));
          data = globalThis.__nyxBytesToBase64(slice);
        } else {
          const parts = [];
          for (let i = offset; i < end; i += 8192) {
            const stop = Math.min(i + 8192, end);
            parts.push(String.fromCharCode.apply(null,
              value instanceof Uint8Array ? value.subarray(i, stop) : value.slice(i, stop)));
          }
          data = globalThis.btoa(parts.join(''));
        }
        const result = await wire('bytes.write', {id, offset, data}, true);
        if (result.offset !== end) throw makeError('invalid_arguments');
      }
      guard();
      return reference;
    }
    if (Array.isArray(value)) {
      if (value.every(item => typeof item !== 'object' || item === null)) return value;
      const result = [];
      for (const item of value) result.push(await encodeBytes(item, owned, guard, depth + 1, inlineBudget));
      return result;
    }
    if (value && typeof value === 'object' && Object.getPrototypeOf(value) === Object.prototype) {
      const result = {};
      for (const [key, item] of Object.entries(value)) Object.defineProperty(result, key,
        {value: await encodeBytes(item, owned, guard, depth + 1, inlineBudget), enumerable: true, configurable: true, writable: true});
      return result;
    }
    return value;
  };

  // 在 WebView 序列化前检查并冻结沙箱回执，避免非法值被隐式转换。
  const copySandboxResult = value => {
    const invalid = () => { throw makeError('invalid_response'); };
    const copy = (item, depth) => {
      if (depth > 256) invalid();
      if (item === null || typeof item === 'boolean') return item;
      if (typeof item === 'string') return item;
      if (typeof item === 'number') {
        if (!Number.isFinite(item) || (Number.isInteger(item) && !Number.isSafeInteger(item))) invalid();
        return item;
      }
      if (Array.isArray(item)) {
        const result = [];
        for (const child of item) result.push(copy(child, depth + 1));
        return result;
      }
      if (item && typeof item === 'object' && [Object.prototype, null].includes(Object.getPrototypeOf(item))) {
        const result = Object.create(null);
        for (const key of Object.keys(item)) {
          result[key] = copy(item[key], depth + 1);
        }
        return result;
      }
      return invalid();
    };
    return copy(value ?? null, 0);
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
        const args = event.jsonOnly ? event.arguments : await decodeBytes(event.arguments || {}, guard);
        guard();
        const scopedRequest = event.requestScoped
          ? (operation, argumentsValue = {}) => {
            return startTask(operation, argumentsValue, undefined, {
              callbackLeaseId: event.id,
              checkCurrent: guard,
            });
          }
          : undefined;
        const value = await callback(args, guard, identity.controller?.signal, scopedRequest);
        guard();
        return event.jsonOnly ? copySandboxResult(value) : encodeBytes(value ?? null, owned, guard);
      }).then(value => ({id: event.id, ok: true, value}),
        error => ({id: event.id, ok: false, error: {code: error?.code || 'callback_failed'}}))
        .then(reply => {
          if (closed || runningCallbacks.get(event.id) !== identity) return;
          return wire('callbacks.complete', reply, true, guard).catch(error => {
            // 原生帧按 UTF-8 计量。过大的成功回执改用短错误帧结束本次调用。
            if (event.jsonOnly && reply.ok && (error?.code || error?.message) === 'request_too_large') {
              return wire('callbacks.complete', {id: event.id, ok: false, error: {code: 'response_too_large'}}, true, guard);
            }
            throw error;
          });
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
      options.checkCurrent?.();
      if (tasks.get(taskId) !== task) throw makeError('cancelled');
    };
    result.then(() => { settled = true; release(); }, () => { settled = true; release(); });
    Promise.resolve().then(() => {
      guard();
      return options.prepareArguments ? options.prepareArguments(guard) : argumentsValue;
    }).then(value => encodeBytes(value, owned, guard)).then(encoded => {
      guard();
      const request = direct ? {...encoded, taskId} : {id: taskId, operation, arguments: encoded};
      if (options.callbackLeaseId !== undefined) request.callbackLeaseId = options.callbackLeaseId;
      task.accepted = wire(direct ? operation : 'tasks.start', request, false,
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
    const id = fresh(prefix);
    callbacks.set(id, callback);
    return id;
  };
  const unregisterCallback = id => callbacks.delete(id);
  const subscribe = (operation, args, handler) => {
    check();
    const id = args.id || fresh('subscription');
    if (subscriptions.has(id)) return Promise.reject(makeError('duplicate_id'));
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
        fn = (args, guard, signal, scopedCall) => args.phase === 'surface'
          ? buildSurface(args, guard, signal, scopedCall) : attach?.(args, guard, signal, scopedCall);
        copy.renderSurface = true;
      }
      delete copy.attach; delete copy.buildSurface;
    }
    if (typeof copy.rewrite === 'function') {
      const rewrite = copy.rewrite, inner = typeof fn === 'function' ? fn : callbacks.get(fn);
      fn = (args, guard, signal, scoped) => args && args.phase === 'rewrite'
        ? rewrite(args, guard, signal) : inner?.(args, guard, signal, scoped);
      delete copy.rewrite;
    }
    if (operation === 'extensions.registerExporter' && copy.includeConversation === true) {
      const exporter = typeof fn === 'function' ? fn : callbacks.get(fn);
      if (!exporter) throw makeError('invalid_arguments');
      fn = ({conversationBytes}, guard, signal) =>
        exporter({conversation: readDocument(conversationBytes)}, guard, signal);
    }
    if (operation === 'extensions.registerScriptSandbox') {
      const {onAttach, onMessage, onStaticClick, onStaticDocument} = copy;
      if (typeof onMessage !== 'function' || (onAttach != null && typeof onAttach !== 'function') ||
          (onStaticClick != null && typeof onStaticClick !== 'function') ||
          (onStaticDocument != null && typeof onStaticDocument !== 'function')) {
        throw makeError('invalid_arguments');
      }
      fn = async ({phase, ...request}, _guard, signal, call) => {
        if (phase === 'staticClick') return onStaticClick?.(Object.freeze(request), signal) ?? null;
        const scoped = Object.freeze({...request, call});
        if (phase === 'staticDocument') return onStaticDocument?.(scoped, signal) ?? null;
        if (phase === 'message') return onMessage(scoped, signal);
        await onAttach?.(scoped, signal);
        return null;
      };
      delete copy.onAttach;
      delete copy.onMessage;
      delete copy.onStaticClick;
      delete copy.onStaticDocument;
      copy.handlesStaticClicks = typeof onStaticClick === 'function';
      copy.handlesStaticDocuments = typeof onStaticDocument === 'function';
    }
    delete copy.callback; delete copy.action; delete copy.onAction;
    if (typeof fn === 'function') copy.callbackId = ownedCallback = registerCallback(fn);
    return call(operation, copy).then(result => {
      const kind = operation === 'commands.register' ? 'command' : operation === 'ui.register' ? 'ui'
        : operation === 'tools.register' ? 'tool'
        : operation === 'macro.register' ? 'macroRegistration'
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
          ? 'plugins.unregisterService' : operation === 'macros.register' ? 'macros.unregister'
          : operation === 'macro.register' ? 'macro.unregister' : 'extensions.unregister', key,
        kind === 'command' || kind === 'macroRegistration' ? {name: result.id} : {kind, id: result.id}, identity)};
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
    return new TextEncoder().encode(json);
  };
  // 长文本走字节句柄；普通 JSON 请求帧上限保持不变。
  const textArgument = (text, maxBytes = 16 * 1024) => {
    const value = String(text), bytes = new TextEncoder().encode(value);
    return bytes.length > maxBytes ? {textBytes: bytes} : {text: value};
  };
  const readDocument = value => {
    if (value === null || !(Array.isArray(value) || value instanceof Uint8Array)) return value;
    try { return JSON.parse(new TextDecoder('utf-8', {fatal: true}).decode(new Uint8Array(value))); }
    catch (_) { throw makeError('invalid_response'); }
  };
  const readText = value => {
    if (value instanceof Uint8Array) {
      try { return new TextDecoder('utf-8', {fatal: true}).decode(value); }
      catch (_) { throw makeError('invalid_response'); }
    }
    if (Array.isArray(value) && value.every(item => Number.isInteger(item) && item >= 0 && item <= 255)) {
      return readText(new Uint8Array(value));
    }
    return value;
  };
  const presetName = name => {
    if (typeof name !== 'string' || !name.trim() || /[\x00-\x1f\x7f]/.test(name)) {
      throw makeError('invalid_arguments');
    }
    return name;
  };
  const presetArguments = (name, preset) => {
    presetName(name);
    if (!preset || typeof preset !== 'object' || Array.isArray(preset) ||
        (Object.getPrototypeOf(preset) !== Object.prototype && Object.getPrototypeOf(preset) !== null)) {
      throw makeError('invalid_arguments');
    }
    return {name, presetBytes: documentBytes(preset)};
  };
  const writePreset = (operation, args) => mapTask(startTask(operation, args, undefined, {
    prepareArguments: async guard => {
      const catalog = readDocument(await call('preset.catalog'));
      guard();
      if (!catalog || !Number.isSafeInteger(catalog.revision) || catalog.revision < 0) {
        throw makeError('invalid_response');
      }
      return {...args, expectedRevision: catalog.revision};
    },
  }), readDocument);

  // 文本流与结构化终态共享有界消费队列；工具调用只在 done 中交付，不伪装成文字。
  const streamGeneration = (operation, request, taskId, onDelta, onReasoning) => {
    const chunks = [];
    let units = 0, ended = false, streamError, wake, iterating = false, handler = onDelta;
    const notify = () => { const resolve = wake; wake = null; if (resolve) resolve(); };
    const receive = delta => {
      if (typeof handler === 'function') { handler(delta); return; }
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
    buttons: {
      set(buttons, ...extra) {
        if (extra.length || !Array.isArray(buttons) || buttons.length > 64) throw makeError('invalid_arguments');
        const names = new Set();
        const copy = Array.from(buttons, button => {
          if (!button || typeof button !== 'object' || Array.isArray(button) || Object.keys(button).length !== 2 ||
              !Object.prototype.hasOwnProperty.call(button, 'name') || !Object.prototype.hasOwnProperty.call(button, 'visible') ||
              typeof button.name !== 'string' || !button.name.trim() || button.name.length > 256 ||
              typeof button.visible !== 'boolean' || names.has(button.name)) throw makeError('invalid_arguments');
          names.add(button.name);
          return {name: button.name, visible: button.visible};
        });
        return call('buttons.set', {buttons: copy});
      },
      list(...args) {
        if (args.length) throw makeError('invalid_arguments');
        return call('buttons.list');
      },
      press(name, ...extra) {
        if (extra.length || typeof name !== 'string' || !name.trim() || name.length > 256) throw makeError('invalid_arguments');
        return call('buttons.press', {name});
      },
      onPress(callback, ...extra) {
        check();
        if (extra.length || typeof callback !== 'function') throw makeError('invalid_arguments');
        const listener = event => {
          if (closed || closing || event.type !== 'button' || typeof event.name !== 'string') return;
          Promise.resolve(callback(event.name)).catch(() => {});
        };
        listeners.add(listener);
        return () => listeners.delete(listener);
      },
    },
    conversation: {
      snapshot() { return mapTask(call('conversation.snapshot'), readDocument); },
      commit(change, options = {}) {
        return mapTask(call('conversation.commit', {
          expectedRevision: options.expectedRevision, operationId: options.operationId,
          changeBytes: documentBytes(change),
        }), readDocument);
      },
      history: {
        read(id) { return mapTask(call('conversation.history.read', {id}), readDocument); },
      },
    },
    variables: {
      read(key) { return call('variables.read', {key}); },
      write(key, value) { return call('variables.write', {key, value}); },
      readScope(scope) { return call('variables.readScope', {scope}); },
      replaceScope(scope, values) { return call('variables.replaceScope', {scope, values}); },
      patchScope(scope, patch) { return call('variables.patchScope', {scope, patch}); },
      readMessage(messageId, options = {}) {
        return call('variables.readMessage', {messageId, swipeIndex: options.swipeIndex});
      },
      replaceMessage(messageId, values, options = {}) {
        return call('variables.replaceMessage', {messageId, values, swipeIndex: options.swipeIndex});
      },
      updateVariablesWith(scope, callback, options = {}) {
        const callbackId = options.callbackId || registerCallback(args => callback(args.current), 'variable');
        const task = startTask('variables.updateVariablesWith', {scope, callbackId}, options.taskId);
        const release = () => unregisterCallback(callbackId);
        task.then(release, release);
        return task;
      },
    },
    chat: {
      countTokens(text) { return call('chat.countTokens', textArgument(text)); },
      turn(...args) {
        if (args.length) throw new TypeError('chat.turn does not accept arguments');
        return mapTask(call('chat.turn'), value => value === null ? null : Object.freeze(value));
      },
      readMessages(limit = 100, offset = 0) {
        const encoded = value => value instanceof Uint8Array ||
          (Array.isArray(value) && value.length > 0 &&
            value.every(item => Number.isInteger(item) && item >= 0 && item <= 255));
        return mapTask(call('chat.readMessages', {limit, offset, asBytes: true}), value =>
          encoded(value) ? readDocument(value) : value);
      },
      setDraft(text) { return call('chat.setDraft', {text}); },
      sendMessage(text) { return call('chat.sendMessage', textArgument(text)); },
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
      inject(value) {
        if (!value || typeof value !== 'object' || typeof value.content !== 'string') {
          return call('prompt.inject', value);
        }
        const bytes = new TextEncoder().encode(value.content);
        if (bytes.length <= 16 * 1024) return call('prompt.inject', value);
        const {content, ...rest} = value;
        return call('prompt.inject', {...rest, contentBytes: bytes});
      },
      uninject(key) { return call('prompt.uninject', {key}); },
      listInjections() { return call('prompt.listInjections'); },
    },
    storage: {
      get(key) { return call('storage.get', {key}); },
      read() { return call('storage.read'); },
      set(key, value) { return call('storage.set', {key, value}); },
      delete(key) { return call('storage.delete', {key}); },
    },
    settings: {
      fields() { return call('settings.fields'); },
      get(key) { return call('settings.get', {key}); },
      read() { return call('settings.read'); },
      set(key, value) { return call('settings.set', {key, value}); },
      subscribe(handler, id) { return subscribe('settings.subscribe', {id}, handler); },
    },
    sharedDocuments: {
      list(namespace) { return mapTask(call('sharedDocuments.list', {namespace}), readDocument); },
      replace(namespace, id, values, options = {}) {
        return mapTask(call('sharedDocuments.replace', {...options, namespace, id, valuesBytes: documentBytes(values)}), readDocument);
      },
    },
    regex: {
      list() { return mapTask(call('regex.read'), readDocument); },
      replace(rules, expectedRevision) {
        if (!Array.isArray(rules) || rules.length > 128 ||
            !Number.isSafeInteger(expectedRevision) || expectedRevision < 0) {
          throw makeError('invalid_arguments');
        }
        return call('regex.replace', {rulesBytes: documentBytes(rules), expectedRevision});
      },
    },
    resources: {
      importRaw(kind, fileName, bytes) {
        if (!['character', 'preset', 'worldbook', 'chat'].includes(kind) ||
            typeof fileName !== 'string' || !fileName.trim() || fileName.length > 512 ||
            /[\x00-\x1f\x7f]/.test(fileName) ||
            !(bytes instanceof Uint8Array || Array.isArray(bytes)) || bytes.length === 0) {
          throw makeError('invalid_arguments');
        }
        if (Array.isArray(bytes)) {
          for (const byte of bytes) {
            if (!Number.isInteger(byte) || byte < 0 || byte > 255) throw makeError('invalid_arguments');
          }
        }
        return mapTask(call('resource.importRaw', {
          kind, fileName, bytesBytes: new Uint8Array(bytes),
        }), readDocument);
      },
      replaceCollection(kind, items, options = {}) {
        return mapTask(call('resources.replaceCollection', {...options, kind, itemsBytes: documentBytes(items)}), readDocument);
      },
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
      selection() { return mapTask(call('resources.selection'), readDocument); },
      bindings() { return mapTask(call('resources.bindings'), readDocument); },
      setGlobalBindings(ids, options = {}) {
        return call('resources.setGlobalBindings', {ids, expectedCatalogRevision: options.expectedCatalogRevision});
      },
      setCharacterBindings(characterId, options = {}) {
        return call('resources.setCharacterBindings', {characterId, primaryId: options.primaryId ?? null,
          additionalIds: options.additionalIds ?? [], expectedCatalogRevision: options.expectedCatalogRevision});
      },
      setSelection(overrides, options = {}) {
        return call('resources.setSelection', {
          contentBytes: documentBytes(overrides),
          expectedSessionRevision: options.expectedSessionRevision,
        });
      },
      setDefaultPreset(id, options = {}) {
        return call('resources.setDefaultPreset', {
          id,
          expectedCatalogRevision: options.expectedCatalogRevision,
        });
      },
    },
    preset: {
      catalog() { return mapTask(call('preset.catalog'), readDocument); },
      create(name, preset) {
        return writePreset('preset.create', presetArguments(name, preset));
      },
      update(name, preset, expectedRevision) {
        if (!Number.isSafeInteger(expectedRevision) || expectedRevision < 0) {
          throw makeError('invalid_arguments');
        }
        return mapTask(call('preset.update', {
          ...presetArguments(name, preset), expectedRevision,
        }), readDocument);
      },
      delete(name) {
        return writePreset('preset.delete', {name: presetName(name)});
      },
    },
    personas: {
      current() { return mapTask(call('personas.current'), readDocument); },
      catalog() { return mapTask(call('personas.catalog'), readDocument); },
      list(options = {}) { return mapTask(call('personas.list', {scope: options.scope}), readDocument); },
      get(idOrName, options = {}) {
        return mapTask(call('personas.get', {idOrName, scope: options.scope}), readDocument);
      },
      create(persona, options = {}) {
        return mapTask(call('personas.create', {
          persona, isDefault: options.isDefault === true, expectedRevision: options.expectedRevision,
        }), readDocument);
      },
      update(idOrName, persona, options = {}) {
        return mapTask(call('personas.update', {
          idOrName, persona, isDefault: options.isDefault === true, expectedRevision: options.expectedRevision,
        }), readDocument);
      },
      delete(idOrName, options = {}) {
        return call('personas.delete', {idOrName, expectedRevision: options.expectedRevision});
      },
      setDefault(idOrName, options = {}) {
        return mapTask(call('personas.setDefault', {
          idOrName, expectedRevision: options.expectedRevision,
        }), readDocument);
      },
      setSession(idOrName) {
        return mapTask(call('personas.setSession', {idOrName}), readDocument);
      },
      importAvatar(bytes) {
        return call('personas.importAvatar', typeof bytes === 'string' ? {base64: bytes} : {bytes});
      },
    },
    host: {
      info() { return call('host.info'); },
    },
    characters: {
      documents: {
        read(idOrName = 'current') {
          return mapTask(call('characters.documents.read', {idOrName}), readDocument);
        },
        presentation() {
          return mapTask(call('characters.documents.presentation'), readDocument);
        },
        replace(characterId, content, options = {}) {
          const args = {
            characterId,
            contentBytes: documentBytes(content),
            expectedBytes: documentBytes(options.expected),
          };
          if (options.portraitBytes != null) args.portraitBytes = options.portraitBytes;
          if (options.portraitBase64 != null) args.portraitBase64 = options.portraitBase64;
          if (options.expectedSessionRevision != null) args.expectedSessionRevision = options.expectedSessionRevision;
          return mapTask(call('characters.documents.replace', args), readDocument);
        },
      },
      list() { return mapTask(call('characters.list'), readDocument); },
      get(idOrName) { return mapTask(call('characters.get', {idOrName}), readDocument); },
      create(name, character = {}) {
        return mapTask(call('characters.create', {name, character}), readDocument);
      },
      update(idOrName, character = {}) {
        return mapTask(call('characters.update', {idOrName, character}), readDocument);
      },
      delete(idOrName, options = {}) {
        return call('characters.delete', {idOrName, deleteChats: options.deleteChats === true});
      },
      import(name, bytes) {
        return mapTask(call('characters.import', {name, bytes}), readDocument);
      },
    },
    imports: {
      // scope 只用于 preset/worldbook/regex；character/chat 始终保存到角色库或新建会话。
      raw(options = {}) {
        return mapTask(call('imports.raw', {
          kind: options.kind, name: options.name, bytes: options.bytes,
          mimeType: options.mimeType, scope: options.scope,
        }), readDocument);
      },
    },
    packages: {
      list() { return call('packages.list'); },
      install(url, options = {}) { return call('packages.install', {url, expectedId: options.expectedId}); },
      update(id, options = {}) { return call('packages.update', {id, reinstall: options.reinstall === true}); },
      remove(id) { return call('packages.remove', {id}); },
    },
    models: {
      providers() { return call('models.providers'); },
      list(options = {}) {
        return call('models.list', {baseUrl: options.baseUrl, apiKey: options.apiKey});
      },
    },
    display: {
      message(index) { return mapTask(call('display.message', {index}), readDocument); },
      format(text, options = {}) {
        return mapTask(call('display.format', {text, source: options.source,
          destination: options.destination, depth: options.depth, characterName: options.characterName}),
          value => {
            if (!value || typeof value.text !== 'string') throw makeError('invalid_response');
            return value.text;
          });
      },
      refresh(index) { return mapTask(call('display.refresh', {index}), readDocument); },
    },
    scripts: {
      read(scriptId) { return mapTask(call('scripts.read', {scriptId}), readDocument); },
      setInfo(scriptId, info) { return mapTask(call('scripts.setInfo', {scriptId, info}), readDocument); },
      replace(scriptId, trees) {
        return mapTask(call('scripts.replace', {scriptId, trees}), readDocument);
      },
    },
    files: {
      readAsset(path) { return call('files.readAsset', {path}); },
      read(path) { return call('files.read', {path}); },
      write(path, bytes, options = {}) { return call('files.write', {path, bytes, mimeType: options.mimeType}); },
      delete(path) { return call('files.delete', {path}); },
    },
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
      register(value, callbackId) {
        if (typeof value === 'string') {
          if (typeof callbackId !== 'string' || !callbackId.length) throw makeError('invalid_arguments');
          return register('macro.register', {name: value, callbackId});
        }
        if (!value || typeof value.expand !== 'function') throw makeError('invalid_arguments');
        const {expand, ...descriptor} = value;
        return register('macros.register', {...descriptor, callback: (args, guard, signal) =>
          expand(args.argument, Object.freeze({...args.context, checkCurrent: guard, signal}))});
      },
      unregister(name) {
        const key = `macroRegistration/${name}`;
        return registrations.has(key) || !registrations.has(`macro/${name}`)
          ? unregister('macro.unregister', key, {name})
          : unregister('macros.unregister', `macro/${name}`, {id: name});
      },
      list() { return call('macro.list'); },
      expand(text) { return call('macros.expand', textArgument(text)).then(readText); },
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
      register(value) {
        if (value?.metadata == null) return register('ui.register', value);
        const metadataBytes = documentBytes(value.metadata);
        if (metadataBytes.length <= inlineBytes) return register('ui.register', value);
        const {metadata, ...options} = value;
        return register('ui.register', {...options, metadataBytes});
      },
      unregister(id) { return unregister('ui.unregister', `ui/${id}`, {id}); },
      showOverlay(id) { return call('ui.showOverlay', {id}); },
      dismissOverlay(id) { return call('ui.dismissOverlay', {id}); },
      popup(request, taskId) { return startTask('ui.popup', request, taskId); },
      notify(request) { return call('ui.notify', request); },
      clearNotices(id) { return call('ui.clearNotices', {id}); },
    },
    extensions: {
      register(kind, value) { return register(`extensions.register${kind[0].toUpperCase()}${kind.slice(1)}`, value); },
      registerCardRuntime(value) { return register('extensions.registerCardRuntime', value); },
      registerScriptSandbox(value) { return register('extensions.registerScriptSandbox', value); },
      unregister(kind, id) { return unregister('extensions.unregister', `${kind}/${id}`, {kind, id}); },
      present(layerId, taskId) { return startTask('extensions.present', {layerId}, taskId); },
    },
  };
  let closePromise;
  const close = () => {
    if (closePromise) return closePromise;
    closing = true;
    const owned = [...registrations.entries()];
    const revocations = owned.map(([key, identity]) => {
      const slash = key.indexOf('/');
      const kind = key.slice(0, slash), id = key.slice(slash + 1);
      const operation = kind === 'command' ? 'commands.unregister'
        : kind === 'ui' ? 'ui.unregister'
        : kind === 'tool' ? 'tools.unregister'
        : kind === 'service' ? 'plugins.unregisterService'
        : kind === 'macro' ? 'macros.unregister'
        : kind === 'macroRegistration' ? 'macro.unregister'
        : 'extensions.unregister';
      const args = kind === 'command' || kind === 'macroRegistration' ? {name: id}
        : kind === 'ui' || kind === 'tool' || kind === 'service' || kind === 'macro' ? {id}
        : {kind, id};
      return wire(operation, {...args, ...(identity.registrationId != null ? {registrationId: identity.registrationId} : {})}, true, undefined, true);
    });
    for (const task of tasks.values()) task.reject(makeError('stale_context'));
    for (const job of [...controlQueue, ...normalQueue]) {
      if (!job.allowClosing) job.reject(makeError('stale_context'));
    }
    for (let index = controlQueue.length - 1; index >= 0; index--) {
      if (!controlQueue[index].allowClosing) controlQueue.splice(index, 1);
    }
    for (let index = normalQueue.length - 1; index >= 0; index--) {
      if (!normalQueue[index].allowClosing) normalQueue.splice(index, 1);
    }
    closePromise = Promise.allSettled(revocations).then(() => {
      closed = true;
      tasks.clear(); callbacks.clear();
      for (const callback of runningCallbacks.values()) callback.controller?.abort();
      runningCallbacks.clear(); registrations.clear(); subscriptions.clear(); listeners.clear();
      try { unsubscribeTransport?.(); } catch (_) {}
      globalThis.removeEventListener?.('pagehide', close);
    });
    return closePromise;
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
