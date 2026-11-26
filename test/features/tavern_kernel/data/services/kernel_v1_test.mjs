// 使用纯 JS fake bridge 覆盖序列化、协商、写穿、取消与 TH 事件顺序；不加载来源脚本。
import test from 'node:test';
import assert from 'node:assert/strict';
import {createKernel} from '../../../../../android/app/src/main/assets/tavern_kernel/kernel_v1.mjs';
import {ABI, FEATURES, LIMITS, KernelFailure, checksum, copyJson, decode, encode,
  snapshotFromWire} from '../../../../../android/app/src/main/assets/tavern_kernel/kernel_protocol.mjs';

class FakeTimers {
  time = 0;
  next = 0;
  tasks = new Map();
  setTimeout(fn, delay) {
    const id = ++this.next;
    this.tasks.set(id, {fn, at: this.time + delay});
    return id;
  }
  clearTimeout(id) { this.tasks.delete(id); }
  advance(delay) {
    this.time += delay;
    for (const [id, task] of [...this.tasks]) {
      if (task.at <= this.time) { this.tasks.delete(id); task.fn(); }
    }
  }
}
const deferred = () => {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return {promise, resolve};
};
const drain = async () => { for (let i = 0; i < 30; i++) { await Promise.resolve(); } };
const fails = code => error => error instanceof KernelFailure && error.code === code && !String(error).includes('secret');

function fixture(offered = ['state.v1', 'chat.read.v1', 'vars.v1', 'events.v1']) {
  const timers = new FakeTimers();
  const host = {
    state: {revision: 0, messages: [{id: 'm1', role: 'assistant', name: 'Nyx',
      mes: 'hello', hidden: false, swipes: ['hello', 'again'], swipeId: 0}],
    variables: {chat: {count: 1}, 'message:m1:0': {value: 'first'}, 'message:m1:1': {value: 'second'}}},
    requests: [], hold: new Set(), held: [], cancelled: new Set(), failWrite: null,
  };
  let kernel;
  function wire() {
    const state = copyJson({...host.state,
      messages: offered.includes('chat.read.v1') ? host.state.messages : [],
      variables: offered.includes('vars.v1') ? host.state.variables : {}});
    return {...state, checksum: checksum(state)};
  }
  function reply(request, result = {}, error = null) {
    kernel.receive(encode({abi: ABI, kind: 'response', frameId: 'frame1', id: request.id,
      revision: host.state.revision, ok: error === null, result, error}));
  }
  function deliver(request) {
    if (host.cancelled.has(request.id)) { reply(request, {}, 'unavailable'); return; }
    switch (request.method) {
      case 'kernel.negotiate':
        reply(request, {abi: ABI, frameId: 'frame1', features: request.params.features.filter(name => offered.includes(name))});
        break;
      case 'session.state':
        reply(request, {sessionId: 's1', revision: host.state.revision, updatedAt: '2026-11-26T00:00:00.000Z'});
        break;
      case 'state.snapshot': case 'state.reset': case 'state.flush': reply(request, wire()); break;
      case 'vars.set': {
        if (host.failWrite) { const error = host.failWrite; host.failWrite = null; reply(request, {}, error); break; }
        if (request.revision !== host.state.revision) { reply(request, {}, 'stale'); break; }
        const target = request.params.target;
        const key = target.type === 'message' ? `message:${target.messageId}:${target.swipeId}` : target.type;
        host.state.variables[key] = copyJson(request.params.variables);
        host.state.revision++;
        reply(request, {opId: request.opId, revision: host.state.revision, checksum: wire().checksum});
        break;
      }
      case 'events.subscribe': reply(request, {subscribed: true}); break;
      case 'events.unsubscribe': reply(request, {removed: true}); break;
      case 'events.emit': case 'events.emitAndWait': reply(request, {emitted: true}); break;
      case 'kernel.cancel': host.cancelled.add(request.params.id); reply(request, {cancelled: true}); break;
      default: reply(request, {}, 'unavailable');
    }
  }
  kernel = createKernel({frameId: 'frame1', timers, transport: {post(raw) {
    const request = decode(raw);
    host.requests.push(request);
    if (host.hold.has(request.method)) { host.held.push(request); }
    else { queueMicrotask(() => deliver(request)); }
  }}});
  return {host, kernel, timers, wire,
    release() { for (const request of host.held.splice(0)) { deliver(request); } },
    push(message) { return kernel.receive(encode({abi: ABI, frameId: 'frame1', ...message})); },
  };
}

test('strict JSON rejects escaped duplicate keys, unsafe values and bounded input', () => {
  assert.throws(() => decode('{"a":1,"\\u0061":2}'), fails('invalid'));
  assert.throws(() => encode({value: undefined}), fails('invalid'));
  assert.throws(() => decode('{"__proto__":{}}'), fails('invalid'));
  assert.throws(() => encode({value: 'x'.repeat(65537)}), fails('limit'));
  assert.throws(() => copyJson(Array(100).fill('x'.repeat(65536))), fails('limit'));
  assert.throws(() => decode('['.repeat(26) + '0' + ']'.repeat(26)), fails('limit'));
  const data = {unicode: '酒馆😀', value: -0, list: [true, null, 1.25]};
  assert.deepEqual(decode(encode(data)), {...data, value: 0});
});

test('only negotiated features are public and frames are isolated', async () => {
  const {kernel, push} = fixture(['state.v1']);
  const api = await kernel.start();
  assert.equal(kernel.TH, kernel.TavernHelper);
  assert.deepEqual(api.getFeatures(), ['state.v1']);
  assert.throws(() => api.getChatMessages(), fails('denied'));
  assert.throws(() => api.getVariables(), fails('denied'));
  assert.equal(push({kind: 'state.reset', frameId: 'foreign'}), false);
  kernel.dispose();
  assert.throws(() => api.getFeatures(), fails('unavailable'));
});

test('optimistic writes are synchronous, copied and persisted in revision order before flush', async () => {
  const {kernel, host} = fixture();
  const api = await kernel.start();
  const variables = {count: 2};
  assert.equal(api.replaceVariables(variables), 'frame1:op:1');
  variables.count = 999;
  api.updateVariables({count: 3});
  assert.deepEqual(api.getVariables(), {count: 3});
  const returned = api.getChatMessages();
  returned[0].mes = 'external mutation';
  assert.equal(api.getChatMessages()[0].mes, 'hello');
  assert.equal(await api.flush(), 2);
  assert.deepEqual(host.state.variables.chat, {count: 3});
  assert.deepEqual(host.requests.filter(item => item.method === 'vars.set').map(item => item.revision), [0, 1]);
  assert.equal(api.getRevision(), 2);
  assert.equal(api.getVariables({type: 'message', messageId: 'm1', swipeId: 1}).value, 'second');
  assert.throws(() => api.getVariables({type: 'message', messageId: 'missing', swipeId: 0}), fails('stale'));
  kernel.dispose();
});

test('failed write resets the mirror and flush refuses the lost optimistic operation', async () => {
  const {kernel, host} = fixture();
  const api = await kernel.start();
  host.failWrite = 'stale';
  api.replaceVariables({count: 2});
  api.replaceVariables({count: 3});
  await assert.rejects(api.flush(), fails('stale'));
  assert.equal(host.state.revision, 0);
  assert.throws(() => api.getVariables(), fails('unavailable'));
  await kernel.reset();
  assert.deepEqual(api.getVariables(), {count: 1});
  assert.equal(host.requests.filter(item => item.method === 'vars.set').length, 1);
  kernel.dispose();
});

test('concurrent explicit resets share a barrier and keep variable access closed until recovery', async () => {
  const {kernel, host, release} = fixture();
  const api = await kernel.start();
  host.hold.add('state.reset');
  const first = kernel.reset();
  const second = kernel.reset();
  assert.equal(first, second);
  assert.throws(() => api.getVariables(), fails('unavailable'));
  assert.throws(() => api.replaceVariables({count: 8}), fails('unavailable'));
  await assert.rejects(api.flush(), fails('unavailable'));
  assert.equal(host.held.length, 1);
  release();
  assert.equal(await first, 0);
  assert.equal(await second, 0);
  assert.deepEqual(api.getVariables(), {count: 1});
  kernel.dispose();
});

test('AbortSignal, timeout, concurrency limits and disposal reject pending calls', async () => {
  const {kernel, host, timers, release} = fixture();
  await kernel.start();
  host.hold.add('state.snapshot');
  const abort = new AbortController();
  const cancelled = kernel.request('state.snapshot', {}, {signal: abort.signal});
  const cancelledCheck = assert.rejects(cancelled, fails('unavailable'));
  abort.abort();
  await cancelledCheck;
  await drain();
  assert.ok(host.requests.some(item => item.method === 'kernel.cancel'));
  const pending = Array.from({length: LIMITS.pending}, () => kernel.request('state.snapshot', {}));
  const checks = pending.map(promise => assert.rejects(promise, fails('unavailable')));
  await assert.rejects(kernel.request('state.snapshot', {}), fails('limit'));
  timers.advance(LIMITS.timeout);
  await Promise.all(checks);
  release();
  const doomed = kernel.request('state.snapshot', {});
  const disposal = assert.rejects(doomed, fails('unavailable'));
  kernel.dispose();
  await disposal;
  assert.equal(timers.tasks.size, 0);
});

test('on/once/priority/removal preserve order and listener failures do not stop delivery', async () => {
  const {kernel} = fixture();
  const api = await kernel.start();
  const order = [];
  const first = () => order.push('first');
  const last = () => order.push('last');
  api.eventOn('th:order', last);
  api.eventOnce('th:order', () => { order.push('once'); throw new Error('secret'); });
  api.eventMakeFirst('th:order', first);
  api.eventMakeLast('th:order', last);
  await api.emit('th:order', 1);
  await api.emit('th:order', 2);
  assert.deepEqual(order, ['first', 'once', 'last', 'first', 'last']);
  assert.equal(api.eventRemoveListener('th:order', first), true);
  assert.equal(api.eventRemoveListener('th:order', first), false);
  assert.equal(api.eventClearListener('th:order'), true);
  assert.equal(api.eventClearListener('th:order'), false);
  await assert.rejects(api.emit('message_sent'), fails('denied'));
  kernel.dispose();
});

test('emit waits listeners sequentially; emitAndWait only completes their synchronous phase', async () => {
  const {kernel, host, release} = fixture();
  const api = await kernel.start();
  let gate = deferred();
  const order = [];
  api.eventOn('th:async', async () => { order.push('start'); await gate.promise; order.push('end'); });
  api.eventOn('th:async', () => { order.push('next'); });
  const ordinary = api.emit('th:async');
  await drain();
  assert.deepEqual(order, ['start']);
  gate.resolve();
  await ordinary;
  assert.deepEqual(order, ['start', 'end', 'next']);
  order.length = 0;
  gate = deferred();
  host.hold.add('events.emitAndWait');
  const waited = api.emitAndWait('th:async');
  await drain();
  assert.deepEqual(order, ['start', 'next']);
  await assert.rejects(api.emitAndWait('th:async'), fails('limit'));
  release();
  await waited;
  assert.deepEqual(order, ['start', 'next']);
  gate.resolve();
  kernel.dispose();
});

test('concurrent dispatch consumes once only once and skips removed snapshot entries', async () => {
  const {kernel} = fixture();
  const api = await kernel.start();
  const gate = deferred(), order = [];
  let rounds = 0;
  api.eventOn('th:reentrant', () => { rounds++; return rounds === 1 ? gate.promise : undefined; });
  const once = () => order.push('once');
  api.eventOnce('th:reentrant', once);
  const first = api.emit('th:reentrant');
  await api.emit('th:reentrant');
  gate.resolve();
  await first;
  assert.deepEqual(order, ['once']);

  const blocked = deferred();
  const removed = () => order.push('removed');
  api.eventOn('th:removed', () => blocked.promise);
  api.eventOnce('th:removed', removed);
  const dispatch = api.emit('th:removed');
  api.eventRemoveListener('th:removed', removed);
  api.eventOnce('th:removed', removed);
  blocked.resolve();
  await dispatch;
  assert.deepEqual(order, ['once']);
  await api.emit('th:removed');
  assert.deepEqual(order, ['once', 'removed']);
  kernel.dispose();
});

test('host events queue in sequence and destroying a renderer rejects a waiting local emit', async () => {
  const {kernel, push} = fixture();
  const api = await kernel.start();
  const gate = deferred(), order = [];
  api.eventOn('message_received', async number => { order.push(number); if (number === 1) { await gate.promise; } });
  await drain();
  assert.equal(push({kind: 'event', sequence: 0, event: 'message_received', args: [1]}), true);
  assert.equal(push({kind: 'event', sequence: 1, event: 'message_received', args: [2]}), true);
  assert.equal(push({kind: 'event', sequence: 0, event: 'message_received', args: [99]}), false);
  await drain();
  assert.deepEqual(order, [1]);
  gate.resolve();
  await drain();
  assert.deepEqual(order, [1, 2]);
  api.eventOn('th:blocked', () => new Promise(() => {}));
  const blocked = api.emit('th:blocked');
  const check = assert.rejects(blocked, fails('unavailable'));
  kernel.dispose();
  await check;
});

test('snapshot, revision patch and reset protect the mirror against stale or corrupt state', async () => {
  const {kernel, host, push, wire} = fixture();
  const api = await kernel.start();
  host.state.revision = 1;
  host.state.variables.chat.count = 7;
  assert.equal(push({kind: 'state.patch', baseRevision: 0, opId: null, ...wire()}), true);
  assert.equal(api.getVariables().count, 7);
  assert.throws(() => snapshotFromWire({...wire(), checksum: '00000000'}), fails('stale'));
  host.state.revision = 2;
  assert.equal(push({kind: 'state.patch', baseRevision: 0, opId: null, ...wire()}), false);
  await drain();
  await kernel.reset();
  assert.equal(api.getRevision(), 2);
  kernel.dispose();
});
