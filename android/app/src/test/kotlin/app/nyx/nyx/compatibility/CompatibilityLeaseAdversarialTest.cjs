// 独立执行真实宿主及文档脚本，验证跨帧隔离、满额撤销、重建、迟到回复和严格截止时间。
'use strict';

const assert = require('node:assert/strict');
const vm = require('node:vm');
const {test} = require('node:test');
const {TextEncoder} = require('node:util');
const {bootstrap: buildBootstrap, prelude: buildPrelude, scope, origin} = require('./compatibility_runtime_test_support.cjs');

// 时钟和消息队列可分别推进：事件循环拥塞时，过期的 timer 不一定先于 reply 执行。
function clock() {
  let now = 100000, serial = 0;
  const timers = new Map();
  return {
    timers,
    now: () => now,
    advance: ms => { now += ms; },
    setTimeout(fn, delay) { const id = ++serial; timers.set(id, {fn, due: now + delay, delay}); return id; },
    clearTimeout(id) { timers.delete(id); },
    fireDue() {
      for (const [id, timer] of [...timers]) {
        if (timer.due <= now && timers.delete(id)) timer.fn();
      }
    },
    bindings() {
      return {setTimeout: this.setTimeout, clearTimeout: this.clearTimeout,
        Date: class extends Date { static now() { return now; } }, performance: {now: () => now}};
    },
  };
}

function events(target = {}) {
  const listeners = new Map();
  target.addEventListener = (name, fn) => {
    if (!listeners.has(name)) listeners.set(name, new Set());
    listeners.get(name).add(fn);
  };
  target.removeEventListener = (name, fn) => listeners.get(name)?.delete(fn);
  target.fire = (name, event = {}) => {
    let stopped = false;
    const message = {origin, ...event, stopImmediatePropagation() { stopped = true; }};
    for (const fn of [...(listeners.get(name) || [])]) {
      fn(message);
      if (stopped) break;
    }
  };
  return target;
}

function harness({enabled = true, promptResult = 'accepted', enabledMethods, initialFrames = []} = {}) {
  const hostClock = clock(), queue = [], prompts = [], frames = [], children = [];
  const readySignals = [];
  const root = element('section');
  function element(tag) {
    const node = events({tag, style: {setProperty() {}}, children: [], isConnected: true});
    node.appendChild = child => { node.children.push(child); child.parentNode = node; };
    node.insertBefore = (child, successor) => {
      const at = successor ? node.children.indexOf(successor) : node.children.length;
      assert.ok(at >= 0, 'insertion successor must belong to this parent');
      node.children.splice(at, 0, child); child.parentNode = node;
    };
    node.compareDocumentPosition = other => {
      assert.equal(node.parentNode, other.parentNode);
      return node.parentNode.children.indexOf(node) < node.parentNode.children.indexOf(other) ? 4 : 2;
    };
    node.contains = other => node === other || node.children.some(child => child.contains(other));
    node.replaceChildren = () => { node.children = []; };
    node.remove = () => {
      node.isConnected = false;
      if (node.parentNode) node.parentNode.children = node.parentNode.children.filter(child => child !== node);
    };
    node.setAttribute = () => {};
    node.getBoundingClientRect = () => ({top: 0, bottom: 100, height: 100});
    if (tag === 'iframe') {
      node.contentWindow = {postMessage(value) {
        node.posts.push(structuredClone(value));
        queue.push(() => node.child?.receive(value));
      }};
      node.posts = [];
      frames.push(node);
    }
    return node;
  }
  const hostWindow = events({scrollY: 0, innerHeight: 600, scrollTo() {},
    getComputedStyle: () => ({display: 'block', visibility: 'visible', position: 'static', overflowY: 'visible'}),
    prompt(value) {
    if (value === 'test-host-ready') {
      readySignals.push({frames: frames.length, bridge: typeof hostWindow.__nyxCompatibility?.dispatch});
      return 'accepted';
    }
    assert.ok(value.startsWith('test-prefix:'));
    prompts.push(JSON.parse(value.slice('test-prefix:'.length)));
    if (promptResult instanceof Error) throw promptResult;
    return promptResult;
  }});
  hostWindow.top = hostWindow;
  const config = {...scope, nativeTransport: 'prompt', scriptsEnabled: enabled,
    promptPrefix: 'test-prefix:', hostReadyPrompt: 'test-host-ready',
    frames: initialFrames, assets: [], revision: 1, enabledMethods};
  const script = buildBootstrap(config);
  const hostContext = vm.createContext({window: hostWindow, innerHeight: 600, TextEncoder,
    location: {origin}, Node: {DOCUMENT_POSITION_FOLLOWING: 4},
    document: {getElementById: () => root, createElement: element, querySelectorAll: () => [],
      documentElement: Object.assign(element('html'), {scrollHeight: 100}), body: element('body')},
    requestAnimationFrame: () => 1, cancelAnimationFrame() {}, ...hostClock.bindings()});
  vm.runInContext(script, hostContext, {filename: 'actual-compatibility-bootstrap.js'});
  const dispatch = (method, args) => hostWindow.__nyxCompatibility.dispatch(method, args);
  function drain() {
    let count = 0;
    while (queue.length) {
      assert.ok(++count < 10000, 'Message loop did not quiesce');
      queue.shift()();
    }
  }
  function attach(id, ticket = `ticket-${id}-${children.length}`) {
    ticket = new URL(ticket, origin).href;
    dispatch('rebuildFrame', {id, url: ticket, variables: {}});
    const frame = frames.at(-1), childClock = clock(), outbound = [];
    const parent = {postMessage(value) {
      outbound.push(structuredClone(value));
      queue.push(() => hostWindow.fire('message', {source: frame.contentWindow, data: value}));
    }};
    const childWindow = events({parent, scrollY: 0, getComputedStyle: () => ({marginBottom: '0'})});
    const childDocument = events({documentElement: {style: {setProperty() {}}},
      body: {style: {setProperty() {}}, scrollHeight: 100, offsetHeight: 100,
        getBoundingClientRect: () => ({top: 0, height: 100})}});
    const prelude = buildPrelude({url: ticket, messageIndex: 7});
    vm.runInContext(prelude, vm.createContext({window: childWindow, document: childDocument, TextEncoder, URL,
      requestAnimationFrame: () => 1, cancelAnimationFrame() {}, ...childClock.bindings()}),
    {filename: 'actual-compatibility-document.js'});
    const child = {id, ticket, frame, clock: childClock, outbound, window: childWindow, parent,
      get mount() { return frame.posts.find(value => value.kind === 'mount')?.mount; },
      bridge: childWindow.__nyxCompatBridge,
      receive(value, sender = parent) {
        childWindow.fire('message', {source: sender, data: structuredClone(value)});
      },
      send(value, sender = frame.contentWindow) {
        hostWindow.fire('message', {source: sender,
          data: {marker: 'nyx-card-v1', ...scope, mount: child.mount, ...value}});
      },
    };
    frame.child = child;
    children.push(child);
    childDocument.fire('DOMContentLoaded');
    drain();
    return child;
  }
  return {hostClock, prompts, attach, drain, dispatch, readySignals,
    requests: () => prompts.filter(item => item.kind !== 'cancel'),
    cancellations: () => prompts.filter(item => item.kind === 'cancel'),
    reply(request, extra = {}) {
      const accepted = dispatch('scriptResult', {...request, ok: true, value: 'completed', ...extra});
      drain();
      return accepted;
    },
  };
}

test('host accepts projection changes while the first author frame is still loading', () => {
  const initial = {id: 'opening', url: 'pending-card', variables: {}};
  const host = harness({initialFrames: [initial]});
  assert.deepEqual(host.readySignals, [{frames: 1, bridge: 'function'}]);
  assert.equal(host.dispatch('syncProjection', {revision: 2,
    frames: [{...initial, url: 'new-greeting'}]}), true);
  assert.equal(host.dispatch('readStatus', {}).frames[0].url, 'new-greeting');
});

test('script frame loading tolerates slow author resources but remains bounded', () => {
  const host = harness({initialFrames: [{id: 'slow', url: 'slow-card', variables: {}}]});
  host.hostClock.advance(11000);
  host.hostClock.fireDue();
  assert.deepEqual(Array.from(host.dispatch('readStatus', {}).frames[0].issues), []);
  host.hostClock.advance(19000);
  host.hostClock.fireDue();
  assert.deepEqual(Array.from(host.dispatch('readStatus', {}).frames[0].issues), ['load_failed']);
});

test('static frame loading keeps its original ten-second deadline', () => {
  const host = harness({enabled: false,
    initialFrames: [{id: 'static', url: 'static-card', variables: {}}]});
  host.hostClock.advance(10000);
  host.hostClock.fireDue();
  assert.deepEqual(Array.from(host.dispatch('readStatus', {}).frames[0].issues), ['load_failed']);
});

test('a ready script frame is not failed by its old loading deadline', () => {
  const host = harness({initialFrames: [{id: 'ready', url: 'pending-ready', variables: {}}]});
  host.attach('ready');
  host.hostClock.advance(30000);
  host.hostClock.fireDue();
  assert.deepEqual(Array.from(host.dispatch('readStatus', {}).frames[0].issues), []);
});

// 立即注册拒绝观察器，测试不会把预期的撤销误报为 unhandledRejection。
function request(child, method = 'state.flush', params = {}) {
  const promise = child.bridge.request(method, params);
  const observed = {promise, settled: false};
  observed.done = promise.then(value => {
    observed.settled = true;
    return {ok: true, value};
  }, error => {
    observed.settled = true;
    return {ok: false, code: error.code};
  });
  return observed;
}
const failed = (observed, code) => observed.done.then(result => assert.deepEqual(result, {ok: false, code}));

test('a document AbortSignal cancels its transport once without starting pre-aborted work', async () => {
  const h = harness(), a = h.attach('a');
  const already = new AbortController();
  already.abort();
  await assert.rejects(a.bridge.request('state.flush', {}, {signal: already.signal}), {code: 'cancelled'});
  h.drain();
  assert.equal(h.requests().length, 0);
  const controller = new AbortController();
  const pending = a.bridge.request('state.flush', {}, {signal: controller.signal});
  const rejected = assert.rejects(pending, {code: 'cancelled'});
  h.drain();
  controller.abort();
  h.drain();
  await rejected;
  assert.equal(h.cancellations().length, 1);
  assert.equal(h.reply(h.requests()[0]), false);
});

test('same private request numbers in two documents route and settle independently', async () => {
  const h = harness(), a = h.attach('a'), b = h.attach('b');
  const first = request(a), second = request(b);
  h.drain();
  assert.equal(a.outbound.at(-1).requestId, 1);
  assert.equal(b.outbound.at(-1).requestId, 1);
  const [ra, rb] = h.requests();
  assert.ok(rb.requestId > ra.requestId);
  assert.equal(h.reply(rb, {value: 'b-only'}), true);
  await Promise.resolve();
  assert.equal(first.settled, false);
  assert.deepEqual(await second.done, {ok: true, value: 'b-only'});
  assert.equal(h.reply(ra, {value: 'a-only'}), true);
  assert.deepEqual(await first.done, {ok: true, value: 'a-only'});
  assert.equal(h.reply(ra), false);
});

test('unknown senders and another document mount cannot submit or cancel work', async () => {
  const h = harness(), a = h.attach('a'), b = h.attach('b');
  const pending = request(a);
  h.drain();
  const ra = h.requests()[0];
  b.send({kind: 'cancel', requestId: 1, mount: a.mount, reason: 'cancelled', id: 'a'});
  a.send({kind: 'cancel', requestId: 1, reason: 'cancelled'}, {});
  a.send({kind: 'request', requestId: 88, method: 'state.flush', params: {}}, {});
  b.send({kind: 'request', requestId: 88, method: 'state.flush', params: {}, mount: a.mount});
  assert.equal(h.cancellations().length, 0);
  assert.equal(h.requests().length, 1);
  assert.equal(h.reply(ra), true);
  assert.equal((await pending.done).ok, true);
});

test('reply tuple mismatches leave the legitimate request pending', async () => {
  const h = harness(), a = h.attach('a'), pending = request(a);
  h.drain();
  const ra = h.requests()[0];
  for (const mismatch of [{id: 'other'}, {documentUrl: 'old-ticket'}, {revision: 2}, {requestId: 99}]) {
    assert.equal(h.reply(ra, mismatch), false);
    await Promise.resolve();
    assert.equal(pending.settled, false);
  }
  assert.equal(h.reply(ra), true);
  assert.equal((await pending.done).ok, true);
});

test('child ignores forged parent, wrong mount, and wrong request number', async () => {
  const h = harness(), a = h.attach('a'), pending = request(a);
  h.drain();
  const result = {marker: 'nyx-card-v1', ...scope, mount: a.mount, kind: 'result', requestId: 1, ok: true};
  a.receive(result, {});
  a.receive({...result, mount: a.mount + 1});
  a.receive({...result, requestId: 2});
  await Promise.resolve();
  assert.equal(pending.settled, false);
  h.reply(h.requests()[0]);
  assert.equal((await pending.done).ok, true);
});

test('full host pool still admits cancellation and preserves other frame leases', async () => {
  const h = harness(), a = h.attach('a'), b = h.attach('b');
  const pending = Array.from({length: 16}, (_, index) => request(index % 2 ? b : a));
  h.drain();
  const admitted = h.requests();
  const busy = request(b);
  h.drain();
  await failed(busy, 'busy');
  assert.equal(h.requests().length, 16);
  assert.equal(pending[0].promise.cancel(), true);
  h.drain();
  await failed(pending[0], 'cancelled');
  assert.equal(h.cancellations().length, 1);
  assert.equal(h.cancellations()[0].requestId, admitted[0].requestId);
  assert.equal(h.reply(admitted[0]), false);
  const next = request(a);
  h.drain();
  const replacement = h.requests().at(-1);
  assert.ok(replacement.requestId > admitted.at(-1).requestId);
  for (const item of admitted.slice(1).reverse()) assert.equal(h.reply(item), true);
  assert.equal(h.reply(replacement), true);
  assert.ok((await Promise.all([...pending.slice(1), next].map(item => item.done))).every(item => item.ok));
  assert.equal(h.hostClock.timers.size + a.clock.timers.size + b.clock.timers.size, 0);
});

test('full document pool rejects locally but cancellation frees its next monotonic ID', async () => {
  const h = harness(), a = h.attach('a');
  const pending = Array.from({length: 16}, () => request(a));
  h.drain();
  const busy = request(a);
  await failed(busy, 'busy');
  assert.equal(a.outbound.filter(item => item.kind === 'request').length, 16);
  pending[0].promise.cancel();
  h.drain();
  const next = request(a);
  h.drain();
  assert.equal(a.outbound.at(-1).requestId, 17);
  h.dispatch('dispose'); h.drain();
  await failed(pending[0], 'cancelled');
  await Promise.all([...pending.slice(1), next].map(item => failed(item, 'unavailable')));
});

test('exhausted per-second business quota does not block cleanup controls', async () => {
  const h = harness(), a = h.attach('a');
  for (let i = 0; i < 16; i++) {
    const p = request(a); h.drain(); h.reply(h.requests().at(-1)); await p.done;
  }
  const pending = Array.from({length: 16}, () => request(a));
  h.drain();
  pending[0].promise.cancel(); h.drain();
  const busy = request(a); h.drain(); await failed(busy, 'busy');
  for (const item of pending.slice(1)) item.promise.cancel();
  h.drain();
  await Promise.all(pending.map(item => failed(item, 'cancelled')));
  assert.equal(h.cancellations().length, 16);
  h.hostClock.advance(1000);
  const fresh = request(a); h.drain(); h.reply(h.requests().at(-1));
  assert.equal((await fresh.done).ok, true);
});

test('actual rebuild retires old document, preserves old cancellation identity, rejects late replies', async () => {
  const h = harness(), a = h.attach('a', 'old-ticket'), old = request(a);
  h.drain();
  const retired = h.requests()[0];
  const replacement = h.attach('a', 'new-ticket');
  await failed(old, 'unavailable');
  assert.deepEqual(h.cancellations()[0], {kind: 'cancel', ...scope, id: 'a', documentUrl: retired.documentUrl,
    revision: 1, mount: retired.mount, requestId: retired.requestId, reason: 'unavailable'});
  const fresh = request(replacement); h.drain();
  const current = h.requests().at(-1);
  assert.equal(replacement.outbound.at(-1).requestId, 1);
  assert.ok(current.requestId > retired.requestId);
  a.send({kind: 'cancel', ticket: replacement.ticket, requestId: 1, reason: 'cancelled'});
  a.send({kind: 'request', ticket: replacement.ticket, requestId: 2, method: 'state.flush', params: {}});
  assert.equal(h.cancellations().length, 1);
  assert.equal(h.requests().length, 2);
  assert.equal(h.reply(retired), false);
  assert.equal(h.reply(current), true);
  assert.equal((await fresh.done).ok, true);
  assert.equal(a.clock.timers.size, 0);
});

test('projection revision invalidates pending work before new revision requests', async () => {
  const h = harness(), a = h.attach('a'), pending = request(a);
  h.drain();
  const old = h.requests()[0];
  h.dispatch('syncProjection', {revision: 2, frames: [{id: 'a', url: a.ticket, variables: {}}]});
  h.drain();
  await failed(pending, 'stale');
  assert.equal(h.cancellations()[0].revision, 1);
  assert.equal(h.reply(old), false);
  const next = request(a); h.drain();
  const fresh = h.requests().at(-1);
  assert.equal(fresh.revision, 2);
  assert.ok(fresh.requestId > old.requestId);
  h.reply(fresh);
  assert.equal((await next.done).ok, true);
});

for (const side of ['child', 'host']) {
  test(`${side} timeout revokes exactly once and ignores late replies`, async () => {
    const h = harness(), a = h.attach('a'), pending = request(a);
    h.drain();
    const admitted = h.requests()[0];
    const timer = side === 'child' ? a.clock : h.hostClock;
    timer.advance(29999); timer.fireDue(); h.drain();
    await Promise.resolve(); assert.equal(pending.settled, false);
    timer.advance(1); timer.fireDue(); h.drain();
    await failed(pending, 'timeout');
    assert.equal(h.cancellations().length, 1);
    assert.equal(h.cancellations()[0].reason, 'timeout');
    assert.equal(pending.promise.cancel(), false);
    assert.equal(h.reply(admitted), false);
    timer.fireDue(); h.drain();
    assert.equal(h.cancellations().length, 1);
    assert.equal(a.clock.timers.size + h.hostClock.timers.size, 0);
  });
}

test('pagehide closes only its document and cannot cancel a same-number neighbor', async () => {
  const h = harness(), a = h.attach('a'), b = h.attach('b');
  const pa = request(a), pb = request(b); h.drain();
  const [ra, rb] = h.requests();
  a.window.fire('pagehide'); a.window.fire('pagehide'); h.drain();
  await failed(pa, 'unavailable');
  await failed(request(a), 'unavailable');
  assert.equal(h.cancellations().length, 1);
  assert.equal(h.cancellations()[0].reason, 'closed');
  assert.equal(h.reply(ra), false);
  assert.equal(h.reply(rb), true);
  assert.equal((await pb.done).ok, true);
});

test('actual host dispose drains every document and blocks all late dispatches', async () => {
  const h = harness(), a = h.attach('a'), b = h.attach('b');
  const pending = [request(a), request(b), request(a)]; h.drain();
  const admitted = h.requests();
  assert.equal(h.dispatch('dispose'), true); h.drain();
  await Promise.all(pending.map(item => failed(item, 'unavailable')));
  assert.equal(h.cancellations().length, 3);
  for (const item of admitted) assert.equal(h.reply(item), null);
  assert.equal(h.dispatch('dispose'), null);
  await failed(request(b), 'unavailable');
  assert.equal(h.requests().length, 3);
  assert.equal(a.clock.timers.size + b.clock.timers.size + h.hostClock.timers.size, 0);
});

for (const promptResult of ['denied', new Error('test transport failure')]) {
  test(`native admission ${typeof promptResult === 'string' ? 'denial' : 'exception'} fails closed`, async () => {
    const h = harness({promptResult}), a = h.attach('a'), pending = request(a); h.drain();
    await failed(pending, 'unavailable');
    assert.equal(h.reply(h.requests()[0]), false);
    assert.equal(a.clock.timers.size + h.hostClock.timers.size, 0);
  });
}

test('unknown method reports unavailable instead of synthetic success', async () => {
  const h = harness(), a = h.attach('a'), pending = request(a, 'unsupported.method'); h.drain();
  await failed(pending, 'unavailable');
  assert.equal(h.prompts.length, 0);
});

test('trusted per-surface method set only forwards known requested methods', async () => {
  const h = harness({enabledMethods: ['generate.raw', 'generate.cancel', 'worldbook.get', 'worldbook.replace']});
  const a = h.attach('a');
  const denied = ['generate.start', 'slash.trigger', 'events.emit', 'worldbook.delete'];
  const rejected = denied.map(method => request(a, method, {enabledMethods: [method]}));
  h.drain();
  await Promise.all(rejected.map(item => failed(item, 'unavailable')));
  assert.equal(h.prompts.length, 0, 'denied calls do not cross into the native host');
  const allowed = ['generate.raw', 'generate.cancel', 'worldbook.get', 'worldbook.replace'];
  const accepted = allowed.map(method => request(a, method));
  h.drain();
  assert.deepEqual(h.requests().map(req => req.method), allowed);
  for (const req of h.requests()) h.reply(req, {value: req.method});
  assert.deepEqual((await Promise.all(accepted.map(item => item.done))).map(item => item.value), allowed);
});

test('malformed or oversized trusted method declarations fail closed', async () => {
  for (const enabledMethods of [{ 'state.flush': true }, Array(1024).fill('state.flush'), []]) {
    const h = harness({enabledMethods}), a = h.attach('a'), rejected = request(a);
    h.drain();
    await failed(rejected, 'unavailable');
    assert.equal(h.prompts.length, 0);
  }
});

test('duplicate optional requests cannot re-enter before or after result', async () => {
  const h = harness({enabledMethods: ['generate.raw']}), a = h.attach('a');
  const first = request(a, 'generate.raw'), duplicate = {
    kind: 'request', requestId: 1, method: 'generate.raw', params: {},
  };
  h.drain();
  a.send(duplicate);
  h.drain();
  assert.equal(h.requests().length, 1);
  assert.equal(first.settled, false);
  assert.equal(h.reply(h.requests()[0]), true);
  assert.equal((await first.done).ok, true);
  a.send(duplicate);
  h.drain();
  assert.equal(h.requests().length, 1);
  assert.equal(a.frame.posts.at(-1).error, 'stale');
});

test('negotiated generation retains document isolation, capacity, and deadline', async () => {
  const h = harness({enabledMethods: ['generate.raw']}), a = h.attach('a'), b = h.attach('b');
  const pending = [request(a, 'generate.raw'),
    ...Array.from({length: 15}, () => request(b, 'generate.raw'))];
  h.drain();
  const admitted = h.requests();
  assert.equal(admitted.length, 16);
  const overflow = request(a, 'generate.raw');
  h.drain();
  await failed(overflow, 'busy');
  b.send({kind: 'cancel', requestId: 1, mount: a.mount, reason: 'cancelled'});
  assert.equal(h.cancellations().length, 0);
  assert.equal(h.reply(admitted[1], {value: 'b-only'}), true);
  assert.deepEqual(await pending[1].done, {ok: true, value: 'b-only'});
  h.hostClock.advance(30000);
  assert.equal(h.reply(admitted[0]), false);
  await failed(pending[0], 'timeout');
  h.hostClock.fireDue();
  h.drain();
  await Promise.all(pending.slice(2).map(item => failed(item, 'timeout')));
  assert.equal(h.cancellations().length, 15);
  assert.equal(h.requests().length, 16);
});

test('disabled scripts cannot obtain a native request through messages', () => {
  const h = harness({enabled: false}), a = h.attach('a');
  a.send({kind: 'request', requestId: 1, method: 'state.flush', params: {}});
  a.send({kind: 'cancel', requestId: 1, reason: 'cancelled'});
  assert.equal(h.prompts.length, 0);
});

// 安全断言必须保持严格；当前若失败，交由父任务修复冻结的生产实现，不能标为跳过。
test('host rejects an expired result even when its timeout callback has not run', async () => {
  const h = harness(), a = h.attach('a'), pending = request(a); h.drain();
  h.hostClock.advance(30001);
  h.reply(h.requests()[0]);
  a.clock.advance(30001); a.clock.fireDue(); h.drain();
  assert.deepEqual(await pending.done, {ok: false, code: 'timeout'},
    'Expired host request resolved successfully before delayed timeout callback');
  assert.equal(h.cancellations().length, 1);
  assert.equal(h.cancellations()[0].reason, 'timeout');
});

test('document rejects an expired result even when its timeout callback has not run', async () => {
  const h = harness(), a = h.attach('a'), pending = request(a); h.drain();
  a.clock.advance(30001);
  a.receive({marker: 'nyx-card-v1', ticket: a.ticket, kind: 'result', requestId: 1,
    ok: true, value: 'expired-success'});
  a.clock.fireDue(); h.drain();
  h.dispatch('dispose'); h.drain();
  assert.deepEqual(await pending.done, {ok: false, code: 'timeout'},
    'Expired document request resolved successfully before delayed timeout callback');
});
