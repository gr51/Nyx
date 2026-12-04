// 将酒馆模块与同源文档接口适配到 Nyx 分页文档桥，保留完整资源内容和文档卸载清理。
abstract final class TavernLegacyApiScript {
  static const characterBookConverter = r'''
// 按角色书的公开字段契约转换完整世界书，补齐副本中的条目标识，不修改调用者的数据。
function convertTavernCharacterBook(book) {
  if (!book || typeof book !== 'object' || !Array.isArray(book.entries)) throw TypeError('invalid_character_book');
  const originalData = JSON.parse(JSON.stringify(book));
  const entries = {};
  const extensionFields = [
    ['excludeRecursion', 'exclude_recursion', false],
    ['preventRecursion', 'prevent_recursion', false],
    ['delayUntilRecursion', 'delay_until_recursion', false],
    ['probability', 'probability', 100], ['useProbability', 'useProbability', true],
    ['depth', 'depth', 4], ['selectiveLogic', 'selectiveLogic', 0],
    ['outletName', 'outlet_name', ''], ['group', 'group', ''],
    ['groupOverride', 'group_override', false], ['groupWeight', 'group_weight', 100],
    ['scanDepth', 'scan_depth', null], ['caseSensitive', 'case_sensitive', null],
    ['matchWholeWords', 'match_whole_words', null], ['useGroupScoring', 'use_group_scoring', null],
    ['automationId', 'automation_id', ''], ['role', 'role', 0], ['vectorized', 'vectorized', false],
    ['sticky', 'sticky', null], ['cooldown', 'cooldown', null], ['delay', 'delay', null],
    ['matchPersonaDescription', 'match_persona_description', false],
    ['matchCharacterDescription', 'match_character_description', false],
    ['matchCharacterPersonality', 'match_character_personality', false],
    ['matchCharacterDepthPrompt', 'match_character_depth_prompt', false],
    ['matchScenario', 'match_scenario', false], ['matchCreatorNotes', 'match_creator_notes', false],
    ['ignoreBudget', 'ignore_budget', false],
  ];
  originalData.entries.forEach((entry, index) => {
    if (!entry || typeof entry !== 'object' || Array.isArray(entry)) throw TypeError('invalid_character_book_entry');
    if (entry.id === undefined) entry.id = index;
    const extensions = entry.extensions ?? {};
    const converted = Object.fromEntries(extensionFields.map(([name, source, fallback]) =>
      [name, extensions[source] ?? fallback]));
    Object.assign(converted, {
      uid: entry.id, key: entry.keys, keysecondary: entry.secondary_keys || [],
      comment: entry.comment || '', content: entry.content,
      constant: entry.constant || false, selective: entry.selective || false,
      order: entry.insertion_order,
      position: extensions.position ?? (entry.position === 'before_char' ? 0 : 1),
      disable: !entry.enabled, addMemo: !!entry.comment,
      displayIndex: extensions.display_index ?? index,
      extensions, triggers: extensions.triggers || [],
    });
    Object.defineProperty(entries, String(entry.id), {value: converted, enumerable: true, configurable: true, writable: true});
  });
  return {originalData, entries};
}
''';

  static const source = '$characterBookConverter\n$_runtime';

  static const _runtime = r'''
function createTavernLegacyApi(frame, hooks) {
  const chunkSize = 16 * 1024, maxReadHandles = 16;
  const readHandles = new Map(), writeHandles = new Set(), fetchReleases = new Set(), downloadReleases = new Set();
  const frameReleases = new Set(), moduleFrames = new Set([frame, hooks.host]);
  let disposed = false, readSequence = 0;
  const error = code => Object.assign(Error(code), {code});
  const isLive = () => !disposed && hooks.isLive();
  const check = signal => {
    if (!isLive()) throw error('unavailable');
    if (signal?.aborted) throw error('cancelled');
  };
  const keyFor = (kind, id) => JSON.stringify([kind, id]);
  const idFor = (kind, value) => {
    if (typeof value !== 'string' || !value.length) throw error('invalid');
    return kind === 'chat' ? value.replace(/\.jsonl$/i, '') : value;
  };
  const rpc = async (params, signal) => {
    for (let attempt = 0;; attempt++) {
      check(signal);
      try { return await hooks.request('resource.document', params, {signal}); }
      catch (failure) {
        // busy 表示宿主尚未执行此请求；其他错误不能重放写入或提交。
        if (failure?.code !== 'busy' || attempt >= 6) throw failure;
        await new Promise((resolve, reject) => {
          const abort = () => { frame.clearTimeout(timer); reject(error('cancelled')); };
          const timer = frame.setTimeout(() => { signal?.removeEventListener('abort', abort); resolve(); }, Math.min(80 * (2 ** attempt), 1050));
          signal?.addEventListener('abort', abort, {once: true});
          if (signal?.aborted) abort();
        });
      }
    }
  };
  const releaseHandle = handle => {
    if (typeof handle !== 'string' || !handle.length) return Promise.resolve();
    try { return Promise.resolve(rpc({op: 'release', handle})).catch(() => {}); }
    catch (_) { return Promise.resolve(); }
  };
  const forget = async (key, entry) => {
    if (readHandles.get(key) === entry) readHandles.delete(key);
    await releaseHandle(entry?.handle);
  };
  async function remember(key, handle, sequence) {
    const previous = readHandles.get(key);
    if (previous && previous.sequence > sequence) { await releaseHandle(handle); return; }
    readHandles.delete(key);
    readHandles.set(key, {handle, sequence});
    if (previous && previous.handle !== handle) await releaseHandle(previous.handle);
    while (readHandles.size > maxReadHandles) {
      const [oldKey, entry] = readHandles.entries().next().value;
      await forget(oldKey, entry);
    }
  }
  async function readDocument(kind, value, {signal} = {}) {
    check(signal);
    const id = idFor(kind, value), sequence = ++readSequence, chunks = [];
    let handle, total, offset = 0;
    try {
      let page = await rpc({op: 'read', kind, id}, signal);
      if (typeof page?.handle !== 'string' || !page.handle.length) throw error('invalid');
      handle = page.handle; total = page.total;
      if (!Number.isSafeInteger(total) || total < 0) throw error('invalid');
      for (;;) {
        check(signal);
        if (page.handle !== handle || page.total !== total || typeof page.chunk !== 'string' ||
            page.chunk.length > chunkSize || (page.offset !== undefined && page.offset !== offset)) throw error('invalid');
        const next = offset + page.chunk.length;
        if (next > total) throw error('invalid');
        chunks.push(page.chunk);
        if (next === total) {
          if (page.nextOffset !== null && page.nextOffset !== total) throw error('invalid');
          break;
        }
        if (page.nextOffset !== next || next <= offset) throw error('invalid');
        offset = next;
        page = await rpc({op: 'readChunk', handle, offset}, signal);
      }
      const encoded = chunks.join('');
      if (encoded.length !== total) throw error('invalid');
      let document;
      try { document = JSON.parse(encoded); } catch (_) { throw error('invalid'); }
      check(signal);
      if (kind === 'portrait') await releaseHandle(handle);
      else await remember(keyFor(kind, id), handle, sequence);
      return document;
    } catch (failure) {
      await releaseHandle(handle);
      throw failure;
    }
  }
  async function writeDocument(kind, value, payload, {signal} = {}) {
    check(signal);
    const id = idFor(kind, value), key = keyFor(kind, id);
    const expected = kind === 'download' ? undefined : readHandles.get(key);
    let encoded;
    try { encoded = JSON.stringify(payload); } catch (_) { throw error('invalid'); }
    if (typeof encoded !== 'string') throw error('invalid');
    let handle;
    try {
      const started = await rpc({op: 'writeBegin', kind, id, expectedHandle: expected?.handle ?? null, total: encoded.length}, signal);
      if (typeof started?.handle !== 'string' || !started.handle.length) throw error('invalid');
      handle = started.handle; writeHandles.add(handle);
      for (let offset = 0; offset < encoded.length;) {
        check(signal);
        let end = Math.min(offset + chunkSize, encoded.length);
        if (end < encoded.length && /[\uD800-\uDBFF]/.test(encoded[end - 1]) && /[\uDC00-\uDFFF]/.test(encoded[end])) --end;
        const chunk = encoded.slice(offset, end);
        const receipt = await rpc({op: 'writeChunk', handle, offset, chunk}, signal);
        offset = end;
        if (receipt?.nextOffset !== offset) throw error('invalid');
      }
      let receipt = await rpc({op: 'writeCommit', handle}, signal);
      if (receipt?.ok !== true) throw error('invalid');
      writeHandles.delete(handle);
      if (expected) await forget(key, expected);
      if (kind === 'download' && typeof receipt.operationId === 'string') {
        const operationId = receipt.operationId;
        for (;;) {
          check(signal);
          await new Promise((resolve, reject) => {
            const abort = () => { frame.clearTimeout(timer); reject(error('cancelled')); };
            const timer = frame.setTimeout(() => { signal?.removeEventListener('abort', abort); resolve(); }, 500);
            signal?.addEventListener('abort', abort, {once: true});
            if (signal?.aborted) abort();
          });
          receipt = await rpc({op: 'downloadStatus', id: operationId}, signal);
          if (receipt?.done === false) continue;
          if (receipt?.done !== true || receipt?.ok !== true) throw error(receipt?.error ?? 'save_failed');
          break;
        }
      }
      return receipt;
    } catch (failure) {
      writeHandles.delete(handle);
      await releaseHandle(handle);
      throw failure;
    }
  }
  const routes = new Set([
    '/api/characters/get', '/api/characters/edit', '/api/characters/export',
    '/api/worldinfo/get', '/api/worldinfo/edit', '/api/chats/export', '/api/chats/save',
  ]);
  function matchRoute(target, input, init) {
    try {
      const URLType = target.URL ?? frame.URL;
      let base = new URLType(target.document?.baseURI ?? target.location.href);
      const location = new URLType(target.location.href);
      const hostLocation = new URLType(hooks.host.location.href);
      if (!/^https?:$/.test(base.protocol)) base = hostLocation;
      const origin = /^https?:$/.test(location.protocol) ? location.origin : hostLocation.origin;
      const raw = typeof input?.url === 'string' ? input.url : String(input);
      const url = new URLType(raw, base.href);
      const method = String(init?.method ?? input?.method ?? 'GET').toUpperCase();
      return method === 'POST' && /^https?:$/.test(url.protocol) && url.origin === origin && routes.has(url.pathname) ? url : null;
    } catch (_) { return null; }
  }
  const object = value => value !== null && typeof value === 'object' && !Array.isArray(value);
  function jsonObject(value) {
    if (!object(value)) throw error('invalid');
    return value;
  }
  function base64(bytes) {
    const parts = [];
    for (let offset = 0; offset < bytes.length; offset += 0x6000)
      parts.push(String.fromCharCode(...bytes.subarray(offset, offset + 0x6000)));
    return frame.btoa(parts.join(''));
  }
  function pngBytes(value) {
    const encoded = typeof value === 'string' ? value : value?.base64;
    if (typeof encoded !== 'string' || !encoded.length) throw error('invalid');
    let raw;
    try { raw = frame.atob(encoded); } catch (_) { throw error('invalid'); }
    return Uint8Array.from(raw, char => char.charCodeAt(0));
  }
  async function fetchRoute(target, url, input, init) {
    const ResponseType = target.Response ?? frame.Response;
    const json = (value, status = 200) => new ResponseType(JSON.stringify(value), {
      status, headers: {'Content-Type': 'application/json; charset=utf-8'},
    });
    let signal = init?.signal ?? input?.signal;
    try {
      check(signal);
      const RequestType = target.Request ?? frame.Request;
      const request = new RequestType(typeof input?.url === 'string' ? input : url.href, init);
      signal = request.signal;
      check(signal);
      const multipart = (request.headers.get('content-type') ?? '').toLowerCase().startsWith('multipart/form-data');
      let form, body;
      try {
        if (multipart) form = await request.formData();
        else body = jsonObject(await request.json());
      } catch (failure) {
        if (signal?.aborted || failure?.name === 'AbortError') throw error('cancelled');
        throw error('invalid');
      }
      check(signal);
      if (url.pathname === '/api/characters/get') {
        return json(await readDocument('character', idFor('character', body?.avatar_url ?? form?.get('avatar_url')), {signal}));
      }
      if (url.pathname === '/api/characters/edit') {
        const source = form?.get('json_data') ?? body?.json_data;
        let document;
        try { document = jsonObject(typeof source === 'string' ? JSON.parse(source) : source); }
        catch (_) { throw error('invalid'); }
        const payload = {document}, portrait = form?.get('avatar');
        if (portrait != null && typeof portrait !== 'string' && portrait.size > 0) {
          payload.portrait = base64(new Uint8Array(await portrait.arrayBuffer()));
        }
        await writeDocument('character', idFor('character', form?.get('avatar_url') ?? body?.avatar_url), payload, {signal});
        return json({ok: true});
      }
      if (url.pathname === '/api/characters/export') {
        const format = body?.format ?? form?.get('format');
        if (format !== 'png') throw error('invalid');
        const document = await readDocument('portrait', idFor('portrait', body?.avatar_url ?? form?.get('avatar_url')), {signal});
        return new ResponseType(new (target.Blob ?? frame.Blob)([pngBytes(document)], {type: 'image/png'}), {
          status: 200, headers: {'Content-Type': 'image/png'},
        });
      }
      if (url.pathname === '/api/worldinfo/get') {
        return json(await readDocument('worldbook', idFor('worldbook', body?.name ?? form?.get('name')), {signal}));
      }
      if (url.pathname === '/api/worldinfo/edit') {
        let document = body?.data ?? form?.get('data');
        if (typeof document === 'string') {
          try { document = JSON.parse(document); } catch (_) { throw error('invalid'); }
        }
        await writeDocument('worldbook', idFor('worldbook', body?.name ?? form?.get('name')), {document: jsonObject(document)}, {signal});
        return json({ok: true});
      }
      if (url.pathname === '/api/chats/export') {
        if (body?.is_group === true || (body?.format !== undefined && body.format !== 'jsonl')) throw error('invalid');
        const rows = await readDocument('chat', idFor('chat', body?.file ?? form?.get('file')), {signal});
        if (!Array.isArray(rows)) throw error('invalid');
        return json({result: rows.map(row => JSON.stringify(row)).join('\n') + '\n'});
      }
      if (url.pathname === '/api/chats/save') {
        let rows = body?.chat ?? form?.get('chat');
        if (typeof rows === 'string') {
          try { rows = JSON.parse(rows); } catch (_) { throw error('invalid'); }
        }
        const force = body?.force ?? (form?.get('force') === 'true');
        if (!Array.isArray(rows) || typeof force !== 'boolean') throw error('invalid');
        await writeDocument('chat', idFor('chat', body?.file_name ?? form?.get('file_name')), {document: rows, force}, {signal});
        return json({ok: true});
      }
      throw error('not_found');
    } catch (failure) {
      if (signal?.aborted || failure?.code === 'cancelled' || failure?.name === 'AbortError') {
        const DOMExceptionType = target.DOMException ?? frame.DOMException;
        throw new DOMExceptionType('The operation was aborted.', 'AbortError');
      }
      const code = failure?.code ?? (String(failure?.message ?? '').includes('not_found') ? 'not_found' : 'host_failure');
      const status = ({not_found: 404, invalid: 400, conflict: 409, stale: 409, busy: 409, unsupported: 501, unavailable: 503})[code] ?? 500;
      return json({error: code}, status);
    }
  }
  function installFetch(target) {
    const key = '__nyxTavernLegacyFetch';
    let shared;
    try {
      shared = target[key];
      if (!shared) {
        if (typeof target.fetch !== 'function') return () => {};
        shared = {original: target.fetch, owners: new Set()};
        shared.wrapper = function(input, init) {
          // 每次调用重新取得当前发布者，父页不捕获已卸载作者文档的请求租约。
          const facade = target.__nyxTavernModules;
          const route = facade?.isLive?.() ? facade.matchRoute(target, input, init) : null;
          return route ? facade.fetchRoute(target, route, input, init) : shared.original.apply(this, arguments);
        };
        Object.defineProperty(target, key, {value: shared, configurable: true});
        target.fetch = shared.wrapper;
      }
      const token = {};
      shared.owners.add(token);
      const release = () => {
        shared.owners.delete(token); fetchReleases.delete(release);
        if (shared.owners.size) return;
        try {
          if (target.fetch === shared.wrapper) target.fetch = shared.original;
          if (target[key] === shared) delete target[key];
        } catch (_) {}
      };
      fetchReleases.add(release);
      return release;
    } catch (_) { return () => {}; }
  }
  async function download(target, url, name) {
    check();
    const original = target.__nyxTavernLegacyFetch?.original ?? target.fetch;
    const response = await original.call(target, url);
    if (!response.ok) throw error('not_found');
    const blob = await response.blob();
    return writeDocument('download', name || 'nyx-export.json', {
      mimeType: blob.type || 'application/octet-stream', base64: base64(new Uint8Array(await blob.arrayBuffer())),
    });
  }
  function installDownload(target) {
    const doc = target.document, key = '__nyxTavernLegacyDownloads';
    if (!doc?.addEventListener) return () => {};
    let shared = doc[key];
    if (!shared) {
      shared = {owners: new Set()};
      shared.click = event => {
        if (!event.isTrusted || event.defaultPrevented || (event.button !== undefined && event.button !== 0)) return;
        const anchor = event.target?.closest?.('a[download]');
        if (!anchor || !anchor.href?.startsWith('blob:')) return;
        const facade = target.__nyxTavernModules;
        if (!facade?.isLive?.()) return;
        event.preventDefault();
        void facade.download(target, anchor.href, anchor.getAttribute('download')).catch(failure => {
          console.error('[Nyx download failed]', failure?.code ?? failure?.message ?? 'host_failure');
          try { target.toastr?.error?.('文件导出失败，请重试'); } catch (_) {}
        });
      };
      Object.defineProperty(doc, key, {value: shared, configurable: true});
      doc.addEventListener('click', shared.click, true);
    }
    const token = {}; shared.owners.add(token);
    const release = () => {
      shared.owners.delete(token); downloadReleases.delete(release);
      if (shared.owners.size) return;
      doc.removeEventListener('click', shared.click, true);
      if (doc[key] === shared) delete doc[key];
    };
    downloadReleases.add(release);
    return release;
  }
  function notify() {
    for (const target of moduleFrames) {
      try { target.dispatchEvent(new target.Event('nyx:tavern:modules')); } catch (_) {}
    }
  }
  const facade = Object.freeze({
    isLive,
    isGenerating: () => {
      check();
      const index = hooks.context().generation?.generatingMessageIndex;
      return hooks.context().generation?.busy === true || (Number.isSafeInteger(index) && index >= 0);
    },
    get isChatSaving() { return isLive() && (hooks.context().saving === true || hooks.isSaving()); },
    getCurrentUserHandle: () => { check(); return 'nyx-local'; },
    convertCharacterBook: book => { check(); return convertTavernCharacterBook(book); },
    readDocument, writeDocument, matchRoute, fetchRoute, download, notify,
    openCharacterChat: async (id, {signal} = {}) => {
      check(signal);
      const result = await rpc({op: 'openChat', id: idFor('chat', id)}, signal);
      if (result !== true && result?.ok !== true) throw error('not_found');
      return true;
    },
    attachFrame: target => {
      const descriptor = Object.getOwnPropertyDescriptor(target, '__nyxTavernModules');
      let getter;
      if (!descriptor || descriptor.configurable) {
        getter = () => isLive() ? facade : undefined;
        Object.defineProperty(target, '__nyxTavernModules', {configurable: true, get: getter});
      }
      moduleFrames.add(target);
      const releaseFetch = installFetch(target), releaseDownload = installDownload(target);
      const release = () => {
        releaseFetch(); releaseDownload();
        frameReleases.delete(release); moduleFrames.delete(target);
        try {
          if (getter && Object.getOwnPropertyDescriptor(target, '__nyxTavernModules')?.get === getter)
            delete target.__nyxTavernModules;
        } catch (_) {}
        target.removeEventListener('pagehide', release);
      };
      frameReleases.add(release);
      target.addEventListener('pagehide', release, {once: true});
      return release;
    },
    release: () => {
      if (disposed) return;
      // 清理请求在 runtime 标记关闭前发出，原生租约退休也会回收同一批文档句柄。
      for (const entry of readHandles.values()) void releaseHandle(entry.handle);
      for (const handle of writeHandles) void releaseHandle(handle);
      readHandles.clear(); writeHandles.clear();
      disposed = true;
      notify();
      for (const release of [...frameReleases]) release();
      for (const release of [...fetchReleases]) release();
      for (const release of [...downloadReleases]) release();
      if (frame.__nyxTavernModules === facade) delete frame.__nyxTavernModules;
    },
  });
  installFetch(frame); installDownload(frame);
  if (hooks.host !== frame) { installFetch(hooks.host); installDownload(hooks.host); }
  return facade;
}
''';
}
