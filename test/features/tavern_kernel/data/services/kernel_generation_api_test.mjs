// 覆盖公开同步注入句柄、累计流正文及有限队列的撤销边界；本轮仅编写。
import test from 'node:test';
import assert from 'node:assert/strict';
import {installKernelGenerationApi} from '../../../../../android/app/src/main/assets/tavern_kernel/kernel_generation_api.mjs';

const id = 'a'.repeat(48);
const otherId = 'b'.repeat(48);
const drain = async () => { for (let index = 0; index < 80; index++) { await Promise.resolve(); } };
const deferred = () => {
  let resolve, reject;
  const promise = new Promise((done, fail) => { resolve = done; reject = fail; });
  return {promise, resolve, reject};
};
class FakeTimers {
  next = 0;
  tasks = new Map();
  setTimeout(callback, delay) {
    const timer = ++this.next;
    this.tasks.set(timer, {callback, delay});
    return timer;
  }
  clearTimeout(timer) { this.tasks.delete(timer); }
  fire(delay) {
    for (const [id, task] of [...this.tasks]) {
      if (task.delay === delay) { this.tasks.delete(id); task.callback(); }
    }
  }
}
const packet = (sequence, kind, event = null, generation_id = id) => ({generation_id, sequence, kind, event});
const prompt = {id: 'note', role: 'system', content: 'temporary', position: 'in_chat', depth: 0};

test('fully carries each accumulated body and ended follows both streams exactly once', async () => {
  const emitted = [];
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: event => emitted.push(event),
    host: {invoke(method, _, onEvent) {
      if (method.endsWith('.start')) {
        onEvent(packet(0, 'started'));
        onEvent(packet(1, 'delta', {type: 'reasoning', text: 'private thought'}));
        onEvent(packet(2, 'delta', {type: 'text', text: 'real '}));
        onEvent(packet(3, 'delta', {type: 'text', text: 'answer'}));
        onEvent(packet(4, 'completed', {type: 'completed', reason: 'stop'}));
        onEvent({...packet(5, 'ended'), text: 'real answer'});
        return id;
      }
      if (method.endsWith('.result')) { return 'real answer'; }
      return true;
    }}});
  assert.equal(await api.generate({should_stream: true, should_silence: true}), 'real answer');
  const events = emitted.filter(event => event.name);
  assert.deepEqual(events.map(event => event.name), [
    'js_generation_started',
    'js_stream_token_received_fully', 'js_stream_token_received_incrementally',
    'js_stream_token_received_fully', 'js_stream_token_received_incrementally',
    'js_generation_ended',
  ]);
  assert.deepEqual(events.filter(event => event.name.endsWith('_fully')).map(event => event.text), ['real ', 'real answer']);
  assert.deepEqual(events.filter(event => event.name.endsWith('_incrementally')).map(event => event.text), ['real ', 'answer']);
  assert.equal(events.at(-1).text, 'real answer');
  assert.ok(events.every(event => event.generation_id === id && Object.isFrozen(event)));
  assert.ok(events.every(event => event.text !== 'private thought'));
  assert.equal(events.length, emitted.length);
});

test('streaming defaults to false while ended still carries the final body', async () => {
  const emitted = [];
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: event => emitted.push(event),
    host: {invoke(method, _, onEvent) {
      if (method.endsWith('.start')) {
        onEvent(packet(0, 'started'));
        onEvent(packet(1, 'delta', {type: 'text', text: 'x'}));
        onEvent(packet(2, 'completed'));
        onEvent({...packet(3, 'ended'), text: 'x'});
        return id;
      }
      return 'x';
    }}});
  assert.equal(await api.generate({}), 'x');
  assert.deepEqual(emitted.filter(event => event.name).map(event => event.name), [
    'js_generation_started', 'js_generation_ended',
  ]);
});

test('inject returns an immediate handle and generate waits for registration ack', async () => {
  const registration = deferred(), calls = [];
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {},
    host: {invoke(method, params, onEvent) {
      calls.push({method, params});
      if (method.endsWith('.injectPrompts')) { return registration.promise; }
      if (method.endsWith('.start')) {
        onEvent(packet(0, 'started'));
        onEvent(packet(1, 'delta', {type: 'text', text: 'answer'}));
        onEvent(packet(2, 'completed'));
        onEvent({...packet(3, 'ended'), text: 'answer'});
        return id;
      }
      if (method.endsWith('.result')) { return 'answer'; }
      return true;
    }}});
  const handle = api.injectPrompts([prompt]);
  assert.equal(typeof handle.uninject, 'function');
  assert.equal(handle.then, undefined);
  const generated = api.generate({});
  await drain();
  assert.equal(calls.length, 1);
  assert.equal(calls[0].params.prompts[0].id, 'note');
  assert.equal(Object.hasOwn(calls[0].params.prompts[0], 'id'), true);
  registration.resolve(true);
  assert.equal(await generated, 'answer');
  assert.equal(calls[1].method, 'tavern.generation.start');
  assert.equal(handle.uninject(), undefined);
  assert.equal(api.uninjectPrompts(['unknown']), undefined);
  await drain();
  api.dispose();
});

test('uninject called before registration ack stays ordered and removes the acknowledged ID', async () => {
  const registration = deferred(), calls = [];
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {}, host: {invoke(method, params) {
    calls.push({method, params});
    if (method.endsWith('.injectPrompts')) { return registration.promise; }
    return true;
  }}});
  const handle = api.injectPrompts([prompt]);
  assert.equal(handle.uninject(), undefined);
  registration.resolve(true);
  await drain();
  await drain();
  assert.deepEqual(calls.map(call => call.method), ['tavern.generation.injectPrompts', 'tavern.generation.uninjectPrompts']);
  assert.deepEqual(calls[1].params, {id: 'note'});
  api.dispose();
});

test('uninject before registration ack stays ordered before a subsequent generate', async () => {
  const gate = deferred(), calls = [];
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {},
    host: {invoke(method, _, onEvent) {
      calls.push(method);
      if (method.endsWith('.injectPrompts')) { return gate.promise; }
      if (method.endsWith('.start')) {
        onEvent(packet(0, 'started'));
        onEvent(packet(1, 'delta', {type: 'text', text: 'answer'}));
        onEvent(packet(2, 'completed'));
        onEvent({...packet(3, 'ended'), text: 'answer'});
        return id;
      }
      if (method.endsWith('.result')) { return 'answer'; }
      return true;
    }}});
  api.injectPrompts([prompt]).uninject();
  const generated = api.generate({});
  await drain();
  assert.deepEqual(calls, ['tavern.generation.injectPrompts']);
  gate.resolve(true);
  assert.equal(await generated, 'answer');
  assert.deepEqual(calls.slice(0, 3), ['tavern.generation.injectPrompts', 'tavern.generation.uninjectPrompts', 'tavern.generation.start']);
});

test('replacing a registered public ID is atomic and an old handle cannot remove it', async () => {
  const calls = [];
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {}, host: {invoke(method, params) {
    calls.push({method, params});
    return true;
  }}});
  const first = api.injectPrompts([prompt]);
  await drain();
  const second = api.injectPrompts([{...prompt, content: 'replacement'}]);
  await drain();
  first.uninject();
  await drain();
  assert.deepEqual(calls.map(call => [call.method, call.params.id ?? call.params.prompts?.[0]?.id]), [
    ['tavern.generation.injectPrompts', 'note'],
    ['tavern.generation.injectPrompts', 'note'],
  ]);
  second.uninject();
  await drain();
  assert.equal(calls.at(-1).params.id, 'note');
  api.dispose();
});

test('unacknowledged replacement and public uninject keep invocation order', async () => {
  const firstAck = deferred(), calls = [];
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {}, host: {invoke(method, params) {
    calls.push({method, params});
    if (calls.filter(call => call.method.endsWith('.injectPrompts')).length === 1) { return firstAck.promise; }
    return true;
  }}});
  const first = api.injectPrompts([prompt]);
  const replacement = api.injectPrompts([{...prompt, content: 'new'}]);
  api.uninjectPrompts(['note']);
  firstAck.resolve(true);
  await drain();
  await drain();
  assert.deepEqual(calls.map(call => [call.method, call.params.id ?? call.params.prompts?.[0]?.id]), [
    ['tavern.generation.injectPrompts', 'note'],
    ['tavern.generation.injectPrompts', 'note'],
    ['tavern.generation.uninjectPrompts', 'note'],
  ]);
  assert.equal(calls[0].params.prompts[0].content, 'temporary');
  assert.equal(calls[1].params.prompts[0].content, 'new');
  first.uninject();
  replacement.uninject();
  await drain();
  assert.equal(calls.length, 3);
  api.dispose();
});

test('queued replacement survives prior one-shot consumption and stale handles', async () => {
  const start = deferred(), calls = [];
  let callback;
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {}, host: {invoke(method, params, onEvent) {
    calls.push({method, params});
    if (method.endsWith('.start')) { callback = onEvent; return start.promise; }
    if (method.endsWith('.result')) { return 'answer'; }
    return true;
  }}});
  const first = api.injectPrompts([prompt], {once: true});
  await drain();
  const generated = api.generate({});
  await drain();
  const replacement = api.injectPrompts([{...prompt, content: 'next'}], {once: true});
  first.uninject();
  callback(packet(0, 'started'));
  callback(packet(1, 'delta', {type: 'text', text: 'answer'}));
  callback(packet(2, 'completed'));
  callback({...packet(3, 'ended'), text: 'answer'});
  start.resolve(id);
  assert.equal(await generated, 'answer');
  await drain();
  assert.equal(calls.filter(call => call.method.endsWith('.injectPrompts')).length, 2);
  assert.equal(calls.filter(call => call.method.endsWith('.uninjectPrompts')).length, 0);
  replacement.uninject();
  await drain();
  assert.deepEqual(calls.at(-1), {method: 'tavern.generation.uninjectPrompts', params: {id: 'note'}});
  api.dispose();
});

test('uninject followed by same-ID registration preserves both wire mutations', async () => {
  const registration = deferred(), calls = [];
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {}, host: {invoke(method, params) {
    calls.push({method, params});
    return calls.length === 1 ? registration.promise : true;
  }}});
  const first = api.injectPrompts([prompt]);
  first.uninject();
  const replacement = api.injectPrompts([{...prompt, content: 'replacement'}]);
  registration.resolve(true);
  await drain();
  assert.deepEqual(calls.map(call => call.method), [
    'tavern.generation.injectPrompts', 'tavern.generation.uninjectPrompts', 'tavern.generation.injectPrompts',
  ]);
  first.uninject();
  await drain();
  assert.equal(calls.length, 3);
  replacement.uninject();
  await drain();
  assert.equal(calls.length, 4);
  assert.deepEqual(calls.at(-1).params, {id: 'note'});
  api.dispose();
});

test('one-shot registration is consumed only by a start admitted after its ack', async () => {
  const registration = deferred(), calls = [];
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {}, host: {invoke(method, _, onEvent) {
    calls.push(method);
    if (method.endsWith('.injectPrompts')) { return registration.promise; }
    if (method.endsWith('.start')) {
      onEvent(packet(0, 'started'));
      onEvent(packet(1, 'completed'));
      onEvent({...packet(2, 'ended'), text: ''});
      return id;
    }
    if (method.endsWith('.result')) { return ''; }
    return true;
  }}});
  api.injectPrompts([prompt], {once: true});
  const generated = api.generate({});
  await drain();
  assert.deepEqual(calls, ['tavern.generation.injectPrompts']);
  registration.resolve(true);
  assert.equal(await generated, null);
  assert.deepEqual(calls.slice(0, 2), ['tavern.generation.injectPrompts', 'tavern.generation.start']);
  api.dispose();
});

test('failed uninject is observable and blocks later generations', async () => {
  const calls = [];
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {}, host: {invoke(method) {
    calls.push(method);
    if (method.endsWith('.uninjectPrompts')) { return false; }
    return true;
  }}});
  const handle = api.injectPrompts([prompt]);
  await drain();
  handle.uninject();
  assert.equal(await api.generate({}), null);
  assert.deepEqual(calls, ['tavern.generation.injectPrompts', 'tavern.generation.uninjectPrompts']);
  api.dispose();
});

test('registration rejection is observed and prevents any following model start', async () => {
  const calls = [], emitted = [];
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: event => emitted.push(event),
    host: {invoke(method) { calls.push(method); throw Error('private credential'); }}});
  api.injectPrompts([prompt]);
  assert.equal(await api.generate({}), null);
  assert.deepEqual(calls, ['tavern.generation.injectPrompts']);
  assert.ok(emitted.some(event => event.name === 'js_generation_bridge_error'));
  assert.ok(!JSON.stringify(emitted).includes('credential'));
});

test('unsupported public injection positions and callback predicates fail closed', async () => {
  let calls = 0;
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {}, host: {invoke() { calls++; return true; }}});
  for (const value of [
    {...prompt, position: 'none'},
    {...prompt, filter: () => true},
    {...prompt, filter: async () => true},
    {...prompt, should_scan: true},
    {...prompt, should_scan: false},
  ]) {
    assert.throws(() => api.injectPrompts([value]));
  }
  await drain();
  assert.equal(calls, 0);
});

test('raw wire keeps public role prompts and no-id generate injects for the adapter boundary', async () => {
  const calls = [];
  const config = {user_input: 'question', ordered_prompts: [{role: 'system', content: 'only supplied'}, 'user_input'],
    injects: [{role: 'user', content: 'note', position: 'in_chat', depth: 1}]};
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {}, host: {invoke(method, params, onEvent) {
    calls.push({method, params});
    if (method.endsWith('.startRaw')) {
      onEvent(packet(0, 'started'));
      onEvent(packet(1, 'delta', {type: 'text', text: 'answer'}));
      onEvent(packet(2, 'completed'));
      onEvent({...packet(3, 'ended'), text: 'answer'});
      return id;
    }
    return 'answer';
  }}});
  assert.equal(await api.generateRaw(config), 'answer');
  assert.deepEqual(calls[0], {method: 'tavern.generation.startRaw', params: {config}});
});

test('persistent injection keeps the public ID for the adapter-owned host mapping', async () => {
  let received;
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {}, host: {invoke(method, params) {
    if (method.endsWith('.injectPrompts')) { received = params.prompts[0]; return true; }
    return true;
  }}});
  const handle = api.injectPrompts([prompt]);
  await drain();
  assert.deepEqual(received, {...prompt, id: 'note'});
  assert.equal(handle.uninject(), undefined);
  await drain();
  api.dispose();
});

test('dispose during awaited callbacks suppresses every later public event', async () => {
  for (const heldName of ['js_generation_started', 'js_stream_token_received_fully', 'js_stream_token_received_incrementally', 'js_generation_ended']) {
    const gate = deferred(), emitted = [];
    let callback;
    const api = installKernelGenerationApi({timers: new FakeTimers(), emit: event => {
      emitted.push(event);
      if (event.name === heldName) { return gate.promise; }
    }, host: {invoke(method, _, onEvent) {
      if (method.endsWith('.start')) {
        callback = onEvent;
        onEvent(packet(0, 'started'));
        onEvent(packet(1, 'delta', {type: 'text', text: 'x'}));
        onEvent(packet(2, 'completed'));
        onEvent({...packet(3, 'ended'), text: 'x'});
        return id;
      }
      if (method.endsWith('.result')) { return 'x'; }
      return new Promise(() => {});
    }}});
    const generated = api.generate({should_stream: true});
    await drain();
    assert.equal(emitted.at(-1).name, heldName);
    await api.dispose();
    assert.equal(await generated, null);
    const count = emitted.length;
    gate.resolve();
    callback(packet(2, 'ended'));
    await drain();
    assert.equal(emitted.length, count);
  }
});

test('deadline settles with a never-settling start, result, stop or listener', async () => {
  for (const stuck of ['start', 'result', 'emit']) {
    const timers = new FakeTimers(), gate = deferred(), emitted = [], stops = [];
    const api = installKernelGenerationApi({timers, emit: event => {
      emitted.push(event);
      if (stuck === 'emit') { return gate.promise; }
    }, host: {invoke(method, params, onEvent) {
      if (method.endsWith('.start')) {
        if (stuck === 'start') { return gate.promise; }
        onEvent(packet(0, 'started'));
        return id;
      }
      if (method.endsWith('.stop')) { stops.push(params); return new Promise(() => {}); }
      return new Promise(() => {});
    }}});
    const generated = api.generate({should_stream: true});
    await drain();
    timers.fire(30 * 60 * 1000);
    assert.equal(await generated, null);
    const count = emitted.length;
    await api.dispose();
    gate.resolve(id);
    await drain();
    assert.equal(emitted.length, count);
    assert.deepEqual(stops, [{generationId: id}]);
    assert.equal(timers.tasks.size, 0);
  }
});

test('listener rejection promptly cancels before the host result resolves', async () => {
  const calls = [];
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => Promise.reject(Error('listener')),
    host: {invoke(method, _, onEvent) {
      calls.push(method);
      if (method.endsWith('.start')) { onEvent(packet(0, 'started')); return id; }
      if (method.endsWith('.result')) { return new Promise(() => {}); }
      return true;
    }}});
  assert.equal(await api.generate({}), null);
  await drain();
  assert.ok(calls.includes('tavern.generation.stop'));
});

test('invalid identity, sequence and queue pressure fail rather than accepting a success result', async () => {
  for (const scenario of ['identity', 'sequence', 'queue', 'missing-lifecycle']) {
    const emitted = [], gate = deferred();
    const api = installKernelGenerationApi({timers: new FakeTimers(), emit: event => {
      emitted.push(event);
      if (scenario === 'queue') { return gate.promise; }
    },
      host: {invoke(method, _, onEvent) {
        if (method.endsWith('.start')) {
          onEvent(packet(0, 'started'));
          if (scenario === 'identity') { onEvent(packet(1, 'ended', null, otherId)); }
          if (scenario === 'sequence') { onEvent(packet(2, 'ended')); }
          if (scenario === 'queue') {
            for (let i = 1; i <= 4096; i++) { onEvent(packet(i, 'delta', {type: 'text', text: 'x'})); }
          }
          return id;
        }
        if (method.endsWith('.result')) { return 'success'; }
        return true;
      }}});
    assert.equal(await api.generate({should_stream: true}), null);
    assert.ok(emitted.every(event => event.name !== 'js_generation_ended'));
    assert.ok(emitted.every(event => event.text !== 'success'));
    const count = emitted.length;
    gate.resolve();
    await drain();
    assert.equal(emitted.length, count);
  }
});

test('concurrency cap includes queued starts and rejects excess without another host call', async () => {
  const timers = new FakeTimers();
  let starts = 0;
  const api = installKernelGenerationApi({timers, emit: () => {}, host: {invoke() { starts++; return new Promise(() => {}); }}});
  const pending = Array.from({length: 16}, () => api.generate({}));
  await assert.rejects(api.generate({}), error => error.code === 'limit');
  await drain();
  // Starts share the host mutation admission queue; the first hung ack holds
  // the others, but all sixteen already consume the local operation budget.
  assert.equal(starts, 1);
  api.dispose();
  assert.deepEqual(await Promise.all(pending), Array(16).fill(null));
});

test('UTF8, cyclic and non-JSON input is rejected before host invocation', async () => {
  let calls = 0;
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {}, host: {invoke() { calls++; }}});
  const cyclic = {}; cyclic.self = cyclic;
  for (const config of [cyclic, {user_input: '界'.repeat(100000)}, {user_input: undefined},
    {user_input: () => true}, {custom_api: new Date()}, {user_input: 1n}]) {
    await assert.rejects(api.generate(config));
  }
  assert.equal(calls, 0);
});

test('stop only accepts this frame active identity and revokes before an untrusted stop ack', async () => {
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {}, host: {invoke(method) {
    if (method.endsWith('.start')) { return id; }
    return new Promise(() => {});
  }}});
  const generated = api.generate({});
  await drain();
  assert.equal(api.stopGenerationById(otherId), false);
  assert.equal(api.stopGenerationById(id), true);
  assert.equal(await generated, null);
  assert.equal(api.stopGenerationById(id), false);
});

test('pre-start failures and cancellations end once with body and identity', async () => {
  for (const terminal of ['failed', 'stopped']) {
    const emitted = [];
    const api = installKernelGenerationApi({timers: new FakeTimers(), emit: event => emitted.push(event),
      host: {invoke(method, _, onEvent) {
        if (method.endsWith('.start')) {
          onEvent(packet(0, terminal));
          onEvent({...packet(1, 'ended'), text: ''});
          return id;
        }
        return null;
      }}});
    assert.equal(await api.generate({}), null);
    assert.deepEqual(emitted, [{name: 'js_generation_ended', text: '', generation_id: id}]);
  }
});

test('public builtins need real host data and custom API cannot select credentials or routes', async () => {
  let calls = 0;
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {},
    host: {invoke() { calls++; return id; }}});
  for (const config of [
    {ordered_prompts: ['chat_history']}, {ordered_prompts: ['char_description']},
    {ordered_prompts: ['user_input']},
    {ordered_prompts: [{role: 'user', content: 'explicit'}], user_input: 'would be lost'},
    {ordered_prompts: [{id: 'private', role: 'user', content: 'private DTO'}]},
    {injects: [prompt]}, {overrides: {char_description: 'unavailable'}},
    ...['url', 'apiurl', 'base_url', 'model', 'api_key', 'key', 'headers', 'header'].map(key => ({custom_api: {[key]: 'secret'}})),
  ]) {
    await assert.rejects(api.generate(config));
    await assert.rejects(api.generateRaw(config));
  }
  assert.equal(calls, 0);
});

test('input cloning rejects accessors and toJSON without executing them', async () => {
  let invoked = 0, calls = 0;
  const getter = Object.defineProperty({}, 'user_input', {enumerable: true, get() { invoked++; return 'x'; }});
  const serialization = {toJSON() { invoked++; return {}; }};
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {},
    host: {invoke() { calls++; }}});
  for (const config of [getter, serialization, {ordered_prompts: Array(2)}, {user_input: Symbol('input')},
    {custom_api: {temperature: NaN}}, Object.assign({}, {[Symbol('hidden')]: true})]) {
    await assert.rejects(api.generate(config));
  }
  assert.equal(invoked, 0);
  assert.equal(calls, 0);
});

test('mutation count and aggregate UTF8 budgets are enforced before another host call', async () => {
  for (const budget of ['count', 'bytes']) {
    const timers = new FakeTimers();
    let calls = 0;
    const api = installKernelGenerationApi({timers, emit: () => {},
      host: {invoke() { calls++; return new Promise(() => {}); }}});
    if (budget === 'count') {
      for (let index = 0; index < 256; index++) { api.injectPrompts([prompt]); }
      assert.throws(() => api.injectPrompts([prompt]), error => error.code === 'limit');
    } else {
      api.injectPrompts([{...prompt, content: '界'.repeat(50000)}]);
      assert.throws(() => api.injectPrompts([{...prompt, content: '界'.repeat(50000)}]), error => error.code === 'limit');
    }
    await drain();
    assert.equal(calls, 1);
    assert.equal(api.dispose(), undefined);
    await drain();
    assert.equal(calls, 1);
  }
});

test('false or timed out registration is observable and blocks the generation barrier', async () => {
  for (const mode of ['false', 'timeout']) {
    const timers = new FakeTimers(), emitted = [], calls = [];
    const api = installKernelGenerationApi({timers, emit: event => emitted.push(event), host: {invoke(method) {
      calls.push(method);
      return mode === 'false' ? false : new Promise(() => {});
    }}});
    api.injectPrompts([prompt]).uninject();
    const generated = api.generate({});
    await drain();
    timers.fire(10000);
    assert.equal(await generated, null);
    assert.deepEqual(calls, ['tavern.generation.injectPrompts']);
    assert.equal(emitted.filter(event => event.name === 'js_generation_bridge_error').length, 1);
    assert.throws(() => api.injectPrompts([prompt]));
    api.dispose();
  }
});

test('live queued deltas have a shared bound while a listener is suspended', async () => {
  const gate = deferred(), emitted = [], calls = [];
  let callback;
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: event => {
    emitted.push(event);
    return gate.promise;
  }, host: {invoke(method, _, onEvent) {
    calls.push(method);
    if (method.endsWith('.start')) { callback = onEvent; onEvent(packet(0, 'started')); return id; }
    return new Promise(() => {});
  }}});
  const generated = api.generate({should_stream: true});
  await drain();
  assert.deepEqual(emitted.map(event => event.name), ['js_generation_started']);
  for (let sequence = 1; sequence <= 4096; sequence++) {
    callback(packet(sequence, 'delta', {type: 'text', text: 'x'}));
  }
  assert.equal(await generated, null);
  assert.equal(calls.filter(method => method.endsWith('.stop')).length, 1);
  gate.resolve();
  callback(packet(4097, 'delta', {type: 'text', text: 'late'}));
  await drain();
  assert.equal(emitted.length, 1);
  api.dispose();
});

test('cumulative UTF8 body is bounded even when every packet fits and queue drains', async () => {
  const emitted = [], calls = [];
  let callback;
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: event => emitted.push(event),
    host: {invoke(method, _, onEvent) {
      calls.push(method);
      if (method.endsWith('.start')) { callback = onEvent; onEvent(packet(0, 'started')); return id; }
      return new Promise(() => {});
    }}});
  const generated = api.generate({should_stream: true});
  await drain();
  for (let sequence = 1; sequence <= 11; sequence++) {
    callback(packet(sequence, 'delta', {type: 'text', text: '界'.repeat(35000)}));
    await drain();
  }
  assert.equal(await generated, null);
  assert.equal(calls.filter(method => method.endsWith('.stop')).length, 1);
  assert.ok(emitted.every(event => event.name !== 'js_generation_ended'));
  api.dispose();
});

test('a valid large final packet can repeat a body larger than the public input budget', async () => {
  const text = '\u0000'.repeat(300000);
  const emitted = [];
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: event => emitted.push(event),
    host: {invoke(method, _, onEvent) {
      if (method.endsWith('.start')) {
        onEvent(packet(0, 'started'));
        for (let index = 0; index < 10; index++) {
          onEvent(packet(index + 1, 'delta', {type: 'text', text: text.slice(index * 30000, (index + 1) * 30000)}));
        }
        onEvent(packet(11, 'completed'));
        onEvent({...packet(12, 'ended'), text});
        return id;
      }
      return text;
    }}});
  assert.equal(await api.generate({}), text);
  assert.equal(emitted.at(-1).text, text);
});

test('rejecting any streamed callback cancels immediately without awaiting result or stop', async () => {
  for (const heldName of ['js_stream_token_received_fully', 'js_stream_token_received_incrementally']) {
    const emitted = [], calls = [];
    let callback;
    const api = installKernelGenerationApi({timers: new FakeTimers(), emit: event => {
      emitted.push(event);
      if (event.name === heldName) { return Promise.reject(Error('private listener detail')); }
    }, host: {invoke(method, _, onEvent) {
      calls.push(method);
      if (method.endsWith('.start')) {
        callback = onEvent;
        onEvent(packet(0, 'started'));
        onEvent(packet(1, 'delta', {type: 'text', text: 'partial'}));
        return id;
      }
      return new Promise(() => {});
    }}});
    assert.equal(await api.generate({should_stream: true}), null);
    assert.equal(emitted.at(-1).name, heldName);
    assert.equal(calls.filter(method => method.endsWith('.stop')).length, 1);
    const count = emitted.length;
    callback({...packet(2, 'ended'), text: 'partial'});
    await drain();
    assert.equal(emitted.length, count);
    api.dispose();
  }
});

test('ended requires a matching final body and cannot accept malformed lifecycle', async () => {
  for (const scenario of ['no-body', 'mismatch', 'duplicate-terminal', 'restarted', 'no-start', 'wrong-result']) {
    const emitted = [];
    const api = installKernelGenerationApi({timers: new FakeTimers(), emit: event => emitted.push(event),
      host: {invoke(method, _, onEvent) {
        if (method.endsWith('.start')) {
          if (scenario === 'no-start') { onEvent(packet(0, 'completed')); return id; }
          onEvent(packet(0, 'started'));
          onEvent(packet(1, 'delta', {type: 'text', text: 'x'}));
          onEvent(packet(2, 'completed'));
          if (scenario === 'duplicate-terminal') { onEvent(packet(3, 'failed')); }
          else if (scenario === 'restarted') { onEvent(packet(3, 'started')); }
          else { onEvent({...packet(3, 'ended'), ...(scenario === 'no-body' ? {} : {text: scenario === 'mismatch' ? 'y' : 'x'})}); }
          return id;
        }
        return scenario === 'wrong-result' ? 'wrong' : 'x';
      }}});
    assert.equal(await api.generate({should_stream: true}), null);
    assert.ok(emitted.every(event => event.name !== 'js_generation_ended'));
    api.dispose();
  }
});

test('hanging host calls remain charged after local disposal of operations', async () => {
  const timers = new FakeTimers();
  let calls = 0;
  const api = installKernelGenerationApi({timers, emit: () => {}, host: {invoke() { calls++; return new Promise(() => {}); }}});
  for (let index = 0; index < 16; index++) {
    const pending = api.generate({});
    await drain();
    timers.fire(10000);
    assert.equal(await pending, null);
  }
  await assert.rejects(api.generate({}), error => error.code === 'limit');
  assert.equal(calls, 16);
  api.dispose();
});

test('generate immediately followed by uninject holds start admission in call order', async () => {
  const registration = deferred(), start = deferred(), result = deferred(), calls = [];
  let callback;
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: () => {}, host: {invoke(method, _, onEvent) {
    calls.push(method);
    if (method.endsWith('.injectPrompts')) { return registration.promise; }
    if (method.endsWith('.start')) { callback = onEvent; return start.promise; }
    if (method.endsWith('.result')) { return result.promise; }
    return true;
  }}});
  const handle = api.injectPrompts([prompt]);
  const generated = api.generate({});
  handle.uninject();
  await drain();
  assert.deepEqual(calls, ['tavern.generation.injectPrompts']);
  registration.resolve(true);
  await drain();
  assert.deepEqual(calls, ['tavern.generation.injectPrompts', 'tavern.generation.start']);
  start.resolve(id);
  await drain();
  assert.ok(calls.includes('tavern.generation.uninjectPrompts'));
  callback(packet(0, 'started'));
  callback(packet(1, 'delta', {type: 'text', text: 'registered'}));
  callback(packet(2, 'completed'));
  callback({...packet(3, 'ended'), text: 'registered'});
  result.resolve('registered');
  assert.equal(await generated, 'registered');
});

test('separate installations never dispatch to the other frame listener', async () => {
  const frames = [[], []], callbacks = [], results = [deferred(), deferred()];
  const apis = frames.map((events, index) => installKernelGenerationApi({timers: new FakeTimers(), emit: event => events.push(event),
    host: {invoke(method, _, onEvent) {
      if (method.endsWith('.start')) { callbacks[index] = onEvent; return index === 0 ? id : otherId; }
      if (method.endsWith('.result')) { return results[index].promise; }
      return true;
    }}}));
  const pending = apis.map(api => api.generate({should_stream: true}));
  await drain();
  callbacks[0](packet(0, 'started', null, otherId));
  assert.equal(await pending[0], null);
  assert.equal(apis[1].stopGenerationById(id), false);
  callbacks[1](packet(0, 'started', null, otherId));
  callbacks[1](packet(1, 'delta', {type: 'text', text: 'frame two'}, otherId));
  callbacks[1](packet(2, 'completed', null, otherId));
  callbacks[1]({...packet(3, 'ended', null, otherId), text: 'frame two'});
  results[1].resolve('frame two');
  assert.equal(await pending[1], 'frame two');
  assert.equal(frames[0].length, 0);
  assert.ok(frames[1].every(event => event.generation_id === otherId));
  apis.forEach(api => api.dispose());
});

test('queued packet count is shared across concurrent operations', async () => {
  const gate = deferred(), callbacks = [], emitted = [];
  let next = 0;
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: event => {
    emitted.push(event);
    return gate.promise;
  }, host: {invoke(method, _, onEvent) {
    if (method.endsWith('.start')) {
      const generationId = next++ === 0 ? id : otherId;
      callbacks.push(onEvent);
      onEvent(packet(0, 'started', null, generationId));
      return generationId;
    }
    return new Promise(() => {});
  }}});
  const first = api.generate({should_stream: true});
  const second = api.generate({should_stream: true});
  await drain();
  assert.equal(callbacks.length, 2);
  for (let sequence = 1; sequence <= 2200; sequence++) {
    callbacks[0](packet(sequence, 'delta', {type: 'reasoning', text: 'r'}));
  }
  for (let sequence = 1; sequence <= 2200; sequence++) {
    callbacks[1](packet(sequence, 'delta', {type: 'reasoning', text: 'r'}, otherId));
  }
  assert.equal(await second, null);
  api.dispose();
  assert.equal(await first, null);
  gate.resolve();
  await drain();
  assert.equal(emitted.length, 2);
});

test('queued packet bytes are bounded independently from packet count and text', async () => {
  const gate = deferred(), emitted = [];
  let callback;
  const api = installKernelGenerationApi({timers: new FakeTimers(), emit: event => {
    emitted.push(event);
    return gate.promise;
  }, host: {invoke(method, _, onEvent) {
    if (method.endsWith('.start')) { callback = onEvent; onEvent(packet(0, 'started')); return id; }
    return new Promise(() => {});
  }}});
  const generated = api.generate({should_stream: true});
  await drain();
  for (let sequence = 1; sequence <= 30; sequence++) {
    callback(packet(sequence, 'delta', {type: 'reasoning', text: 'r'.repeat(240000)}));
  }
  assert.equal(await generated, null);
  gate.resolve();
  await drain();
  assert.deepEqual(emitted.map(event => event.name), ['js_generation_started']);
  api.dispose();
});

test('never-settling listeners exhaust a finite pool even after operation timeouts', async () => {
  const timers = new FakeTimers();
  let starts = 0, emits = 0;
  const api = installKernelGenerationApi({timers, emit: () => { emits++; return new Promise(() => {}); },
    host: {invoke(method, _, onEvent) {
      if (method.endsWith('.start')) {
        starts++;
        onEvent(packet(0, 'started'));
        onEvent(packet(1, 'delta', {type: 'text', text: 'x'}));
        onEvent(packet(2, 'completed'));
        onEvent({...packet(3, 'ended'), text: 'x'});
        return id;
      }
      if (method.endsWith('.result')) { return 'x'; }
      return true;
    }}});
  for (let index = 0; index < 16; index++) {
    const generated = api.generate({should_stream: true});
    await drain();
    timers.fire(30 * 60 * 1000);
    assert.equal(await generated, null);
    await drain();
  }
  await assert.rejects(api.generate({}), error => error.code === 'limit');
  assert.equal(starts, 16);
  assert.equal(emits, 16);
  api.dispose();
});
