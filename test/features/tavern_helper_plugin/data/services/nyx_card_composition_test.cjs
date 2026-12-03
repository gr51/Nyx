// 在隔离的虚拟窗口中组合真实卡片桥、原生前导脚本和父页宿主，使用本地合成数据验证契约。
'use strict';

const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const root = path.resolve(__dirname, '../../../../..');
const read = file => readFileSync(path.join(root, file), 'utf8').replace(/\r\n/g, '\n');
const native = file => read(`android/app/src/main/kotlin/app/nyx/nyx/compatibility/${file}.kt`);
function extract(source, pattern) {
  const match = source.match(pattern);
  assert.ok(match, `Production template changed: ${pattern}`);
  return match[1];
}
const kotlinScript = (file, declaration) => extract(
  native(file), new RegExp(`${declaration} = """\\n([\\s\\S]*?)\\n"""`),
);
const prelude = extract(native('CompatibilityScriptDocument'), /return """\n([\s\S]*?)\n"""\.trimIndent\(\)/);
const parentSource = extract(native('CompatibilityBootstrap'), /fun compatibilityBootstrap\(configuration: JSONObject\): String = """\n([\s\S]*?)\n"""\.trimIndent\(\)/);
const parentHost = kotlinScript('CompatibilityScriptHost', 'val compatibilityScriptHost');
const backgroundHost = kotlinScript('CompatibilityBackgroundScripts', 'val compatibilityBackgroundHost');
const cardActions = kotlinScript('CompatibilityCardActions', 'val compatibilityCardActions');
const assetOrigin = extract(native('CompatibilityResources'), /const val ASSET_ORIGIN = "([^"]+)"/);
const bridgeSource = read('lib/features/tavern_helper_plugin/data/services/jsr_compat_bridge_script.dart');
const runtime = extract(bridgeSource, /static const _runtime = r'''\n([\s\S]*?)\n''';/);
const shippedCapabilities = Object.fromEntries([
  ...extract(bridgeSource, /static const cardHostCapabilities = <String, Object>\{([\s\S]*?)\n  \};/)
    .matchAll(/'([^']+)': (true|false|'partial')/g),
].map(([, key, value]) => [key, JSON.parse(value.replaceAll("'", '"'))]));

const deadline = 30_000;
const prefix = 'nyx-card:composition-test:';
const sessionId = 'composition-test';
const documentEpoch = 1;
const generation = 1;
const frames = [
  {id: 'opening', url: 'https://offline.invalid/frame/opening/1', variables: {}, index: 0},
  {id: 'reply', url: 'https://offline.invalid/frame/reply/2', variables: {}, index: 2},
];
const book = 'Rain Atlas';
const entry = {uid: 17, name: 'Rain gate', content: 'When it rains, the door opens.'};
const bookPage = {entries: [entry], nextOffset: null, total: 1, revision: 'opaque-book-version'};
const snapshot = (revision = 1, count = 0, text = 'Reply') => ({
  revision,
  messages: [
    {name: 'Guide', role: 'assistant', message: 'Opening'},
    {name: 'Reader', role: 'user', message: 'Question'},
    {name: 'Guide', role: 'assistant', message: text},
  ],
  variables: {chat: {count}},
  context: {
    worldbooks: {
      status: 'ready', names: [book], character: {primary: book, additional: []},
      chat: {status: 'ready', name: null},
    },
  },
});
const plain = value => JSON.parse(JSON.stringify(value));
const isCode = code => error => error?.code === code;
const turn = () => new Promise(resolve => setImmediate(resolve));

function eventTarget(target = {}) {
  const listeners = new Map();
  return Object.assign(target, {
    addEventListener(type, callback, options) {
      const list = listeners.get(type) ?? new Map();
      if (!list.has(callback)) list.set(callback, options?.once === true);
      listeners.set(type, list);
    },
    removeEventListener(type, callback) { listeners.get(type)?.delete(callback); },
    fire(type, event = {}) {
      // DOM 事件在真实浏览器里总带有这些方法；夹具补齐避免模板探针抛错。
      const payload = Object.assign({
        preventDefault() {},
        stopPropagation() {},
        stopImmediatePropagation() {},
      }, event);
      for (const [callback, once] of [...(listeners.get(type) ?? [])]) {
        if (once) listeners.get(type).delete(callback);
        callback(payload);
      }
    },
  });
}

function compose({state = snapshot(), capabilities = shippedCapabilities} = {}) {
  let now = 0, sequence = 0;
  const timeouts = new Map(), messages = [], channel = [], bootstrapChannel = [], elements = [], controllers = [];
  class TrackedAbortController extends AbortController {
    constructor() {
      super();
      const signal = this.signal;
      const listeners = new Set();
      const {addEventListener, removeEventListener} = signal;
      signal.addEventListener = (type, listener, options) => {
        if (type === 'abort') listeners.add(listener);
        return addEventListener.call(signal, type, listener, options);
      };
      signal.removeEventListener = (type, listener, options) => {
        if (type === 'abort') listeners.delete(listener);
        return removeEventListener.call(signal, type, listener, options);
      };
      controllers.push({signal, listeners});
    }
  }
  function browser(extra) {
    const realm = eventTarget({
      TextEncoder, URL, AbortController: TrackedAbortController,
      location: {origin: 'https://offline.invalid'},
      performance: {now: () => now}, innerHeight: 600, scrollY: 0,
      scrollTo() {},
      setTimeout(callback, ms) {
        const id = ++sequence;
        timeouts.set(id, {at: now + ms, callback});
        return id;
      },
      clearTimeout: id => timeouts.delete(id),
      // Layout is outside this test; no animation frame or real browser clock.
      requestAnimationFrame: () => ++sequence,
      cancelAnimationFrame() {},
      ...extra,
    });
    realm.window = realm;
    realm.top = realm;
    return vm.createContext(realm);
  }
  function deliver(target, source, data) {
    const copy = structuredClone(data);
    messages.push(() => target.fire('message', {source, origin: 'https://offline.invalid', data: copy}));
  }
  function node() {
    return eventTarget({
      isConnected: true, children: [], style: {setProperty() {}},
      contains(other) { return this === other; },
      appendChild() {}, replaceChildren() {}, setAttribute() {},
      insertBefore() {}, querySelector() { return null; }, querySelectorAll() { return []; },
      remove() { this.isConnected = false; },
      getBoundingClientRect: () => ({top: 0, bottom: 100}),
    });
  }
  const parentWindow = browser({
    document: {
      documentElement: {scrollHeight: 600, children: []},
      getElementById: () => node(),
      createElement(type) {
        const element = node();
        if (type === 'iframe') {
          element.contentWindow = {};
          elements.push(element);
        }
        return element;
      },
    },
    prompt(message) {
      if (message === 'ready-nonce') return 'accepted';
      assert.ok(message.startsWith(prefix));
      const request = JSON.parse(message.slice(prefix.length));
      // 设置镜像的启动读取也走真实宿主协议；夹具立即异步应答，单独记录以免混入作者请求断言。
      if (request.method === 'resource.worldbook.settings') {
        bootstrapChannel.push(request);
        messages.push(() => parentWindow.__nyxCompatibility.dispatch('scriptResult', {
          ...request, ok: true, value: {},
        }));
      } else {
        channel.push(request);
      }
      return 'accepted';
    },
  });
  // The browser supplies the real sender identity; author message bodies do not.
  // Each child gets its own opaque reference to the parent with that source bound.
  const parentConfig = {assets: [], stylesheet: null, revision: 1, scriptsEnabled: true,
    nativeTransport: 'prompt', promptPrefix: prefix, hostReadyPrompt: 'ready-nonce', sessionId, epoch: documentEpoch,
    generation, frames: frames.map(({index, ...frame}) => frame)};
  vm.runInContext(parentSource
    .replace('${compatibilityQuote(configuration.toString())}', () => JSON.stringify(JSON.stringify(parentConfig)))
    .replace('${compatibilityScriptHost}', () => parentHost)
    .replace('${compatibilityBackgroundHost}', () => backgroundHost)
    .replace('${compatibilityCardActions}', () => cardActions)
    .replace('${CompatibilityResources.ASSET_ORIGIN}', () => assetOrigin), parentWindow,
  {filename: 'CompatibilityBootstrap.kt'});

  const children = frames.map((frame, index) => {
    const element = elements[index];
    assert.equal(element.src, frame.url);
    const parent = Object.freeze({postMessage: data => deliver(parentWindow, element.contentWindow, data)});
    const child = browser({
      parent, document: eventTarget({documentElement: node()}),
    });
    child.top = parent;
    // The child sees its own view of WindowProxy as event.source.
    element.contentWindow.postMessage = data => deliver(child, parent, data);
    vm.runInContext(prelude
      .replace('${compatibilityQuote(ticket)}', () => JSON.stringify(frame.url))
      .replace('${compatibilityQuote(documentUrl)}', () => JSON.stringify(frame.url))
      .replace('${compatibilityQuote(sessionId)}', () => JSON.stringify(sessionId))
      .replace('${compatibilityQuote(stylesheet)}', () => JSON.stringify(''))
      .replace('${compatibilityHtmlString(JSONObject(offlineLibraries).toString())}', () => JSON.stringify(JSON.stringify('{}')))
      .replace('${compatibilityHtmlString(content)}', () => JSON.stringify(''))
      .replace('${compatibilityHtmlString(source)}', () => JSON.stringify(''))
      .split('$epoch').join(String(documentEpoch))
      .split('$generation').join(String(generation))
      .replace('${messageIndex ?: "null"}', String(frame.index))
      .replace('${backgroundScriptLiteral}', 'null')
      .replace('${backgroundEnabled}', 'false'), child,
    {filename: 'CompatibilityScriptDocument.kt'});
    const config = {abi: 1, version: '4.12.2+nyx.compat.1', state, hostCapabilities: capabilities};
    vm.runInContext(`(function(config){"use strict";\n${runtime}\n})(${JSON.stringify(config)});`,
      child, {filename: 'jsr_compat_bridge_script.dart'});
    return child;
  });
  const dispatch = (method, args) => parentWindow.__nyxCompatibility.dispatch(method, args);
  return {
    children, channel, bootstrapChannel, controllers, dispatch,
    async pump() {
      // postMessage is asynchronous in WebView, in particular around cancel and reply.
      do {
        while (messages.length) {
          messages.shift()();
          await turn();
        }
        await turn();
      } while (messages.length);
    },
    ready() { children.forEach(child => child.document.fire('DOMContentLoaded')); },
    reply(request, value, error) {
      const {id, requestId, revision, documentUrl, mount, sessionId, epoch, generation} = request;
      return dispatch('scriptResult', {id, requestId, revision, documentUrl, mount, sessionId, epoch, generation,
        ok: !error, value, error});
    },
    jump(ms) { now += ms; },
    runDueTimers() {
      for (const [id, timer] of [...timeouts]) {
        if (timer.at <= now && timeouts.delete(id)) timer.callback();
      }
    },
    abortController: () => new TrackedAbortController(),
    timers: timeouts,
  };
}

test('first author script sees prepared current books and its canonical message index', async () => {
  const f = compose();
  const [opening, reply] = f.children;
  const author = `({
    index: getCurrentMessageId(), text: getChatMessages(getCurrentMessageId())[0].message,
    names: TavernHelper.getWorldbookNames(), character: getCharWorldbookNames('current'),
    chat: getChatWorldbookName('current')
  })`;
  const expected = {names: [book], character: {primary: book, additional: []}, chat: null};
  assert.deepEqual(plain(vm.runInContext(author, opening)), {index: 0, text: 'Opening', ...expected});
  assert.deepEqual(plain(vm.runInContext(author, reply)), {index: 2, text: 'Reply', ...expected});
  assert.equal(f.channel.length, 0, 'discovery is synchronous before the ready handshake');

  const pending = reply.getWorldbook(book);
  await f.pump();
  const [request] = f.channel;
  assert.deepEqual(request, {
    sessionId, epoch: documentEpoch, generation, mount: 2,
    id: 'reply', documentUrl: frames[1].url, revision: 1, requestId: 3,
    method: 'resource.worldbook.get', params: {name: book, offset: 0},
  });
  assert.equal(f.reply(request, bookPage), true);
  await f.pump();
  assert.deepEqual(plain(await pending), [entry]);
  await assert.rejects(reply.getWorldbook('Not selected'), isCode('unavailable'));
  assert.equal(f.channel.length, 1);
});

test('loadWorldInfo assembles an expanded raw document through bounded native pages', async () => {
  const f = compose();
  const [child] = f.children;
  f.ready();
  await f.pump();
  const content = '雨'.repeat(1600000);
  const originalData = {entries: [{id: 17, content}]};
  const document = {entries: {'17': {uid: 17, content}}, originalData};
  const encoded = JSON.stringify(document);
  assert.ok(Buffer.byteLength(encoded) > 8 * 1024 * 1024);
  const pending = child.SillyTavern.loadWorldInfo(book);
  await f.pump();
  const revision = 'raw-document-revision';
  const chunkSize = 32 * 1024;
  let requestIndex = 0;
  for (let offset = 0; offset < encoded.length; offset += chunkSize) {
    const request = f.channel[requestIndex++];
    assert.ok(request, 'each continuation is requested only after the previous page arrives');
    assert.equal(request.method, 'resource.worldbook.document');
    assert.deepEqual(request.params, {name: book, offset, ...(offset ? {revision} : {})});
    const end = Math.min(offset + chunkSize, encoded.length);
    assert.equal(f.reply(request, {name: book, offset, nextOffset: end < encoded.length ? end : null,
      total: encoded.length, revision, chunk: encoded.slice(offset, end)}), true);
    await f.pump();
    // Let the unchanged 32 requests/second parent limiter reject a continuation.
    // The read-only loader waits for the next window instead of failing the book.
    if (end < encoded.length && !f.channel[requestIndex]) {
      assert.ok(f.timers.size > 0, 'busy continuation schedules a bounded retry');
      f.jump(1050);
      f.runDueTimers();
      await f.pump();
    }
  }
  assert.deepEqual(plain(await pending), document);
  assert.equal(f.channel.length, requestIndex);
  assert.ok(requestIndex > 64);
});

test('loadWorldInfo rejects changing totals and oversized documents before requesting more pages', async () => {
  const f = compose();
  const [child] = f.children;
  const pending = child.SillyTavern.loadWorldInfo(book);
  const stale = assert.rejects(pending, isCode('stale'));
  await f.pump();
  f.reply(f.channel[0], {name: book, offset: 0, nextOffset: 1, total: 10,
    revision: 'raw-document-revision', chunk: '{'});
  await f.pump();
  f.reply(f.channel[1], {name: book, offset: 1, nextOffset: 2, total: 11,
    revision: 'raw-document-revision', chunk: '"'});
  await f.pump();
  await stale;
  assert.equal(f.channel.length, 2);

  const oversized = child.SillyTavern.loadWorldInfo(book);
  const limited = assert.rejects(oversized, isCode('limit'));
  await f.pump();
  f.reply(f.channel[2], {name: book, offset: 0, nextOffset: 1, total: 24 * 1024 * 1024 + 1,
    revision: 'raw-document-revision', chunk: '{'});
  await f.pump();
  await limited;
  assert.equal(f.channel.length, 3);
});

test('vars.replace and state.persist cross the actual relay, and only an authoritative push updates the other frame', async () => {
  const f = compose();
  const [opening, reply] = f.children;
  f.ready();
  await f.pump();
  assert.equal(reply.replaceVariables({count: 4}, {type: 'chat'}), undefined);
  const flushed = reply.__nyxCompatBridge.flush();
  await f.pump();
  assert.equal(reply.getVariables({type: 'chat'}).count, 4);
  assert.equal(opening.getVariables({type: 'chat'}).count, 0);
  const [write] = f.channel;
  assert.equal(f.channel.length, 1);
  assert.deepEqual(write.params, {
    opId: '1', expectedRevision: 1, target: {type: 'chat'}, variables: {count: 4},
  });
  assert.equal(write.method, 'vars.replace');
  assert.equal(write.id, 'reply');
  assert.equal(f.reply(write, {revision: 2}), true);
  await f.pump();
  const [, flush] = f.channel;
  assert.equal(flush.method, 'state.persist');
  assert.deepEqual(flush.params, {revision: 2});
  assert.equal(f.reply(flush, {revision: 2}), true);
  assert.equal(f.dispatch('syncScriptState', {state: snapshot(2, 4)}), true);
  await f.pump();
  await flushed;
  assert.equal(opening.getVariables({type: 'chat'}).count, 4);
  assert.equal(opening.getCurrentMessageId(), 0);
  assert.equal(reply.getCurrentMessageId(), 2);
});

test('defaults block generation and author event emission; a real snapshot emits one event per frame', async () => {
  const f = compose();
  f.ready();
  await f.pump();
  const observed = f.children.map(child => {
    const calls = [];
    child.eventOn(child.tavern_events.MESSAGE_UPDATED, index => calls.push(index));
    child.eventOn(child.iframe_events.GENERATION_STARTED, () => calls.push('started'));
    return calls;
  });
  const [author] = f.children;
  for (const method of ['generate.start', 'generate.raw', 'generate.cancel', 'events.emit']) {
    assert.equal(author.getNyxCapabilities()[method], 'unsupported');
  }
  await assert.rejects(author.generate({}), isCode('unsupported'));
  await assert.rejects(author.generateRaw({}), isCode('unsupported'));
  assert.throws(() => author.stopGenerationById('test'), isCode('unsupported'));
  assert.throws(() => author.eventEmit(author.tavern_events.MESSAGE_UPDATED, 0), isCode('unsupported'));
  await assert.rejects(async () => author.eventEmitAndWait(author.iframe_events.GENERATION_STARTED), isCode('unsupported'));
  await f.pump();
  assert.deepEqual(observed, [[], []]);
  assert.deepEqual(f.channel, []);
  for (let i = 0; i < 2; i++) {
    assert.equal(f.dispatch('syncScriptState', {state: snapshot(2, 0, 'Host update')}), true);
    await f.pump();
  }
  assert.deepEqual(observed, [[2], [2]]);
});

test('aborting a pending flush forwards exactly one cancellation and tears down both signal listeners', async () => {
  const f = compose();
  f.ready();
  await f.pump();
  const abort = f.abortController();
  const [child] = f.children;
  const pending = child.__nyxCompatBridge.flush({signal: abort.signal});
  const rejected = assert.rejects(pending, isCode('cancelled'));
  await f.pump();
  const [request] = f.channel;
  assert.equal(request.method, 'state.persist');
  assert.equal(f.controllers.length, f.bootstrapChannel.length + 2);
  assert.deepEqual(f.controllers.map(item => item.listeners.size), [...f.bootstrapChannel.map(() => 0), 1, 1]);
  abort.abort();
  await rejected;
  await f.pump();
  assert.deepEqual(f.channel.slice(1), [{
    kind: 'cancel', sessionId, epoch: documentEpoch, generation, mount: request.mount,
    id: request.id, documentUrl: request.documentUrl, revision: request.revision,
    requestId: request.requestId, reason: 'cancelled',
  }]);
  assert.equal(f.reply(request, {revision: 1}), false);
  assert.deepEqual(f.controllers.map(item => [item.signal.aborted, item.listeners.size]),
    [...f.bootstrapChannel.map(() => [false, 0]), [true, 0], [true, 0]]);
  assert.equal(f.timers.size, 0);
});

test('native request promise cancellation is idempotent and settled flush releases AbortSignal listeners', async () => {
  const f = compose();
  f.ready();
  await f.pump();
  const [child] = f.children;
  const abort = f.abortController();
  const pending = child.__nyxCompatBridge.request('resource.worldbook.get', {name: book}, {signal: abort.signal});
  const rejected = assert.rejects(pending, isCode('cancelled'));
  await f.pump();
  assert.equal(pending.cancel(), true);
  assert.equal(pending.cancel(), false);
  await rejected;
  await f.pump();
  assert.equal(f.channel.filter(item => item.kind === 'cancel').length, 1);
  assert.equal(f.controllers[0].listeners.size, 0);

  const successful = child.__nyxCompatBridge.flush({signal: abort.signal});
  await f.pump();
  assert.equal(f.reply(f.channel.at(-1), {revision: 1}), true);
  await f.pump();
  await successful;
  assert.equal(f.controllers.length, f.bootstrapChannel.length + 2);
  assert.ok(f.controllers.every(item => item.listeners.size === 0));
  const channelSize = f.channel.length;
  abort.abort();
  await f.pump();
  assert.equal(f.channel.length, channelSize, 'settled work cannot send a late cancel');
  assert.equal(f.timers.size, 0);
});

test('author messages cannot impersonate a sibling ticket, host snapshot or generation event', async () => {
  const f = compose();
  f.ready();
  await f.pump();
  const [opening, reply] = f.children;
  const observed = [];
  reply.eventOn(reply.iframe_events.GENERATION_STARTED, () => observed.push('started'));
  opening.parent.postMessage({marker: 'nyx-card-v1', ticket: frames[1].url,
    kind: 'request', requestId: 1, method: 'vars.replace', params: {}});
  reply.fire('message', {source: opening, data: {marker: 'nyx-card-v1', ticket: frames[1].url,
    kind: 'state', state: snapshot(100, 999)}});
  reply.fire('message', {source: opening, data: {marker: 'nyx-card-v1', ticket: frames[1].url,
    kind: 'event', event: reply.iframe_events.GENERATION_STARTED, args: ['forged']}});
  await f.pump();
  assert.deepEqual(f.channel, []);
  assert.deepEqual(observed, []);
  assert.equal(reply.getVariables({type: 'chat'}).count, 0);
});

test('author-visible bridge dispatcher cannot spoof a trusted generation lifecycle event', async () => {
  const f = compose();
  const [author] = f.children;
  const observed = [];
  author.eventOn(author.iframe_events.GENERATION_STARTED, () => observed.push('started'));
  try {
    await author.__nyxCompatBridge.dispatch(author.iframe_events.GENERATION_STARTED, ['forged']);
  } catch (error) {
    assert.ok(['unsupported', 'unavailable'].includes(error.code));
  }
  assert.deepEqual(observed, [], 'internal dispatch reachable by author code must not bypass events.emit policy');
  author.eventOn('local', () => observed.push('local'));
  assert.throws(() => author.__nyxCompatBridge.dispatch('local', []), isCode('unsupported'));
  assert.deepEqual(observed, []);
  assert.deepEqual(f.channel, []);
});

test('an answer at the deadline times out even before timer callbacks and cannot satisfy the other frame', async () => {
  const f = compose();
  f.ready();
  await f.pump();
  const [opening, reply] = f.children;
  const older = assert.rejects(opening.getWorldbook(book), isCode('timeout'));
  await f.pump();
  f.jump(1_000);
  const younger = reply.getWorldbook(book);
  await f.pump();
  const [first, second] = f.channel;
  assert.notEqual(first.requestId, second.requestId, 'parent remaps equal child correlations to distinct native IDs');
  f.jump(deadline - 1_000);
  assert.equal(f.reply(first, [entry]), false);
  await f.pump();
  await older;
  assert.equal(f.channel.at(-1).reason, 'timeout');
  f.runDueTimers();
  assert.equal(f.channel.filter(item => item.kind === 'cancel').length, 1);
  assert.equal(f.reply(second, bookPage), true);
  await f.pump();
  assert.deepEqual(plain(await younger), [entry]);
  assert.equal(f.timers.size, 0);
});

test('resource invalidation stops both frames, rejecting reads and in-flight flush without late success', async () => {
  const f = compose();
  f.ready();
  await f.pump();
  const [opening, reply] = f.children;
  const pending = [
    assert.rejects(opening.getWorldbook(book), isCode('unavailable')),
    assert.rejects(reply.__nyxCompatBridge.flush(), isCode('unavailable')),
  ];
  await f.pump();
  const [read, flush] = f.channel;
  // Current resource invalidation retires the whole script surface (including
  // when the session revision has not changed); it is not a revisioned update.
  assert.equal(f.dispatch('dispose'), true);
  await f.pump();
  await Promise.all(pending);
  assert.equal(f.reply(read, [entry]), null);
  assert.equal(f.reply(flush, {revision: 1}), null);
  assert.deepEqual(f.channel.slice(2).map(c => [c.id, c.reason]), [
    ['opening', 'unavailable'], ['reply', 'unavailable'],
  ]);
  for (const child of f.children) {
    assert.equal(child.getNyxBridgeState().lifecycle, 'closed', 'native revoke precedes pagehide');
    assert.throws(() => child.getWorldbookNames(), isCode('unavailable'));
    child.fire('pagehide');
  }
  assert.throws(() => opening.getWorldbookNames(), isCode('unavailable'));
  assert.throws(() => reply.replaceVariables({count: 8}, {type: 'chat'}), isCode('unavailable'));
  assert.equal(f.timers.size, 0);
});

test('host document revoke closes the public bridge before pagehide', async () => {
  const f = compose();
  f.ready();
  await f.pump();
  const [opening, reply] = f.children;
  const events = [];
  reply.eventOnce(reply.tavern_events.MESSAGE_UPDATED, () => events.push('late'));
  const pending = assert.rejects(reply.getWorldbook(book), isCode('unavailable'));
  await f.pump();
  const oldRequest = f.channel.at(-1);
  assert.throws(() => { reply.__nyxCompatBridge.close = () => {}; }, TypeError);
  assert.equal(f.dispatch('destroyFrame', {id: 'reply'}), true);
  await f.pump();
  await pending;
  assert.equal(opening.getNyxBridgeState().lifecycle, 'ready');
  assert.equal(reply.getNyxBridgeState().lifecycle, 'closed',
    'the explicit native revoke must retire the API before browser pagehide');
  assert.equal(reply.__nyxCompatBridge.syncSnapshot(snapshot(100, 1)), false);
  assert.throws(() => reply.eventOn('local', () => {}), isCode('unavailable'));
  assert.throws(() => reply.replaceVariables({count: 99}), isCode('unavailable'));
  assert.equal(f.reply(oldRequest, [entry]), false);
  const cancellations = f.channel.filter(item => item.kind === 'cancel').length;
  reply.__nyxCompatBridge.close();
  reply.__nyxCompatBridge.closeTransport();
  reply.fire('pagehide');
  await f.pump();
  assert.equal(f.channel.filter(item => item.kind === 'cancel').length, cancellations);
  assert.deepEqual(events, []);
  assert.equal(f.timers.size, 0);
  assert.ok(f.controllers.every(item => item.listeners.size === 0));
});


test('paged worldbook wire retains revision and revocation drops later pages without partial success', async () => {
  const f = compose(); f.ready(); await f.pump();
  const child = f.children[1];
  const pending = child.getWorldbook(book);
  const rejected = assert.rejects(pending, isCode('unavailable'));
  await f.pump();
  const first = f.channel.at(-1);
  assert.deepEqual(first.params, {name: book, offset: 0});
  assert.equal(f.reply(first, {entries: [entry], nextOffset: 1, total: 2, revision: 'reader-book-token'}), true);
  await f.pump();
  const second = f.channel.at(-1);
  assert.deepEqual(second.params, {name: book, offset: 1, revision: 'reader-book-token'});
  assert.equal(f.dispatch('destroyFrame', {id: 'reply'}), true);
  await f.pump(); await rejected;
  assert.equal(f.reply(second, {entries: [{...entry, uid: 18}], nextOffset: null, total: 2, revision: 'reader-book-token'}), false);
  assert.equal(child.getNyxBridgeState().lifecycle, 'closed');
});
