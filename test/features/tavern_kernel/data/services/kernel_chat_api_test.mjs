// 通过纯 JS 假宿主覆盖消息 facade 的索引、过滤、确认写入、拒绝、租约与资源上限。
import test from 'node:test';
import assert from 'node:assert/strict';
import {createMessageApi} from '../../../../../android/app/src/main/assets/tavern_kernel/kernel_chat_api.mjs';
import {copyJson, fail, KernelFailure, LIMITS} from '../../../../../android/app/src/main/assets/tavern_kernel/kernel_protocol.mjs';

const rejected = code => caught => caught instanceof KernelFailure && caught.code === code &&
  !String(caught).includes('secret');
const deferred = () => {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return {promise, resolve};
};
const drain = async () => { for (let index = 0; index < 20; index++) { await Promise.resolve(); } };

class Timers {
  next = 0;
  tasks = new Map();
  setTimeout(fn) { const id = ++this.next; this.tasks.set(id, fn); return id; }
  clearTimeout(id) { this.tasks.delete(id); }
  expire() {
    for (const [id, fn] of [...this.tasks]) { this.tasks.delete(id); fn(); }
  }
}
function message(index, role = 'assistant', hidden = false) {
  return {message_id: index, role, name: `name-${index}`, is_hidden: hidden,
    message: `text-${index}`, swipe_id: 1,
    data: {candidate: 1}, swipes: [`other-${index}`, `text-${index}`],
    swipes_data: [{candidate: 0}, {candidate: 1}],
    swipes_info: [{unknown: 'first'}, {custom: ['keep'], ...(role === 'system' ? {type: 'narrator'} : {})}],
    extra: {custom: ['keep'], ...(role === 'system' ? {type: 'narrator'} : {})}};
}
function fixture() {
  const timers = new Timers();
  const host = {
    state: {sessionId: 'session', epoch: 1, revision: 0,
      capabilities: ['chat.read.v1', 'chat.write.v1'],
      messages: [message(0), message(1, 'system', true), message(2, 'user')]},
    requests: [], gate: null, reject: null, sequence: 0,
    snapshot() { return this.state; },
    nextOpId() { return `message-op-${++this.sequence}`; },
    async request(method, params, scope) {
      this.requests.push({method, params, scope});
      await this.gate?.promise;
      scope.lease.check();
      if (this.reject) { fail(this.reject); }
      if (this.state.revision !== scope.expectedRevision) { fail('stale'); }
      // Test-only facade host. Dart planner tests use real ChatMessageRecords;
      // this minimal in-memory model is not a v17 persistence implementation.
      let next = copyJson(this.state.messages), changed = true;
      const indexOf = raw => {
        if (!Number.isSafeInteger(raw)) { fail('invalid'); }
        const index = raw < 0 ? next.length + raw : raw;
        if (index < 0 || index >= next.length) { fail('stale'); }
        return index;
      };
      if (method === 'chat.messages.set') {
        const seen = new Set();
        for (const patch of params.patches) {
          const index = indexOf(patch.message_id);
          if (seen.has(index)) { fail('invalid'); }
          seen.add(index);
          if (patch.swipe_id !== undefined && (patch.swipe_id < 0 || patch.swipe_id >= next[index].swipes.length)) {
            fail('stale');
          }
          const item = next[index];
          const selected = patch.swipe_id ?? item.swipe_id;
          if (patch.message !== undefined) { item.swipes[selected] = patch.message; }
          if (patch.extra !== undefined) { item.swipes_info[selected] = patch.extra; }
          item.swipe_id = selected;
          item.message = item.swipes[selected];
          item.data = item.swipes_data[selected];
          item.extra = item.swipes_info[selected];
          if (item.role !== 'user') { item.role = item.extra.type === 'narrator' ? 'system' : 'assistant'; }
        }
        changed = params.patches.length > 0;
      } else if (method === 'chat.messages.create') {
        const requested = params.options.insert_before ?? 'end';
        const at = requested === 'end' ? next.length : resolveIndex(requested, next.length);
        if (at < 0 || at > next.length) { fail('stale'); }
        next.splice(at, 0, ...params.drafts.map((draft, index) => ({
          message_id: at + index, name: `created-${index}`, role: draft.role,
          is_hidden: draft.is_hidden ?? false, message: draft.message, data: draft.data ?? {},
          extra: draft.extra ?? {}, swipe_id: 0, swipes: [draft.message],
          swipes_data: [draft.data ?? {}], swipes_info: [draft.extra ?? {}],
        })));
        changed = params.drafts.length > 0;
      } else if (method === 'chat.messages.delete') {
        const raw = Array.isArray(params.message_ids) ? params.message_ids : [params.message_ids];
        const indices = raw.map(indexOf);
        next = next.filter((_, index) => !indices.includes(index));
        changed = indices.length > 0;
      } else if (method === 'chat.messages.rotate') {
        const {begin, middle, end} = params;
        next = [...next.slice(0, begin), ...next.slice(middle, end),
          ...next.slice(begin, middle), ...next.slice(end)];
        changed = begin !== middle && middle !== end;
      } else { fail('invalid'); }
      // Publish only after all planning and lease checks have succeeded.
      scope.lease.check();
      this.state = {...this.state, messages: next.map((item, index) => ({...item, message_id: index})),
        revision: this.state.revision + (changed ? 1 : 0)};
      return {revision: this.state.revision, opId: scope.opId, changed};
    },
  };
  const controller = createMessageApi({host, timers});
  return {host, timers, controller, api: controller.api};
}

function resolveIndex(index, length) { return index < 0 ? length + index : index; }

test('reads current indices with negative closed ranges and isolated candidates', () => {
  const {api, host} = fixture();
  assert.equal(api.getLastMessageId(), 2);
  assert.deepEqual(api.getChatMessages('-2--1').map(item => item.message_id), [1, 2]);
  assert.deepEqual(api.getChatMessages('0-{{lastMessageId}}').map(item => item.message_id), [0, 1, 2]);
  assert.deepEqual(api.getChatMessages('{{lastMessageId}}').map(item => item.message_id), [2]);
  assert.deepEqual(api.getChatMessages('{{lastMessageId}}--1').map(item => item.message_id), [2]);
  assert.deepEqual(api.getChatMessages(99), []);
  assert.equal(api.getChatMessages('0--1', {role: 'system', hide_state: 'hidden'})[0].message_id, 1);
  const partial = api.getChatMessages(0)[0];
  assert.deepEqual(Object.keys(partial).sort(), ['data', 'extra', 'is_hidden', 'message', 'message_id', 'name', 'role']);
  const full = api.getChatMessages(0, {include_swipes: true})[0];
  assert.deepEqual(Object.keys(full).sort(), ['is_hidden', 'message_id', 'name', 'role', 'swipe_id', 'swipes',
    'swipes_data', 'swipes_info']);
  full.swipes[0] = 'mutated'; full.swipes_data[1].candidate = 9; partial.extra.custom.push('mutated');
  assert.equal(host.state.messages[0].swipes[0], 'other-0');
  assert.equal(host.state.messages[0].swipes_data[1].candidate, 1);
  assert.deepEqual(host.state.messages[0].extra.custom, ['keep']);
});

test('filters and malformed read parameters fail strictly and empty last is minus one', () => {
  const {api, host} = fixture();
  assert.throws(() => api.getChatMessages('0--1', {role: 'invalid'}), rejected('invalid'));
  assert.throws(() => api.getChatMessages('0--1', {include_swipes: 1}), rejected('invalid'));
  assert.throws(() => api.getChatMessages('0--1', {extra: true}), rejected('invalid'));
  assert.throws(() => api.getChatMessages(null), rejected('invalid'));
  for (const input of ['0-{{lastMessageId + 1}}', '{{lastMessageId}}\n', '0-' + '1'.repeat(64)]) {
    assert.throws(() => api.getChatMessages(input), rejected('invalid'));
  }
  host.state.messages = [];
  assert.equal(api.getLastMessageId(), -1);
  assert.deepEqual(api.getChatMessages(), []);
  assert.deepEqual(api.getChatMessages('{{lastMessageId}}'), []);
  assert.deepEqual(api.getChatMessages('0-{{lastMessageId}}'), []);
});

test('set captures input and revision without optimistic writes then resolves after mirror publication', async () => {
  const {api, host} = fixture();
  host.gate = deferred();
  const patches = [{message_id: -1, message: 'confirmed'}];
  const pending = api.setChatMessages(patches);
  patches[0].message = 'caller mutation';
  assert.equal(api.getChatMessages(-1)[0].message, 'text-2');
  await drain();
  assert.equal(host.requests[0].scope.expectedRevision, 0);
  assert.equal(host.requests[0].params.patches[0].message_id, -1);
  host.gate.resolve();
  assert.equal(await pending, undefined);
  assert.equal(api.getChatMessages(-1)[0].message, 'confirmed');
});

test('failed batch and stale or missing swipe do not partially write', async () => {
  const {api, host} = fixture();
  const original = copyJson(host.state);
  await assert.rejects(api.setChatMessages([
    {message_id: 0, message: 'secret-first'}, {message_id: 99, message: 'secret-last'},
  ]), rejected('stale'));
  await assert.rejects(api.setChatMessages([{message_id: 0, swipe_id: 2}]), rejected('stale'));
  assert.deepEqual(host.state, original);
  host.reject = 'unavailable';
  await assert.rejects(api.deleteChatMessages([0]), rejected('unavailable'));
  assert.deepEqual(host.state, original);
});

test('concurrent writes keep invocation indices and one fails CAS without rollback', async () => {
  const {api, host} = fixture();
  host.gate = deferred();
  const one = api.setChatMessages([{message_id: 0, message: 'winner'}]);
  const two = api.setChatMessages([{message_id: 1, message: 'loser'}]);
  const rejectedTwo = assert.rejects(two, rejected('stale'));
  await drain();
  assert.equal(host.requests[0].scope.expectedRevision, host.requests[1].scope.expectedRevision);
  host.gate.resolve();
  await one; await rejectedTwo;
  assert.equal(api.getChatMessages(0)[0].message, 'winner');
  assert.equal(api.getChatMessages(1)[0].message, 'text-1');
});

test('create rotate delete use confirmed current array positions and preserve unknown data', async () => {
  const {api, host} = fixture();
  assert.equal(await api.createChatMessages([{role: 'assistant', message: '', extra: {unknown: true}}],
    {insert_at: 1}), undefined);
  assert.equal(api.getLastMessageId(), 3);
  assert.equal(api.getChatMessages(1)[0].message, '');
  assert.equal(await api.rotateChatMessages(0, 1, 4, {refresh: 'all'}), undefined);
  assert.equal(api.getChatMessages(-1)[0].name, 'name-0');
  assert.equal(api.getChatMessages(0)[0].extra.unknown, true);
  assert.equal(await api.deleteChatMessages([0]), undefined);
  assert.equal(host.state.revision, 3);
  assert.equal(api.getLastMessageId(), 2);
  assert.equal(await api.setChatMessages([]), undefined);
});

test('end insertion accepts the public sentinel and conflicts never reach the host', async () => {
  const {api, host} = fixture();
  const draft = {role: 'user', message: 'tail'};
  await assert.rejects(api.createChatMessages([draft], {insert_before: 'end', insert_at: 0}), rejected('invalid'));
  assert.equal(host.requests.length, 0);
  assert.equal(await api.createChatMessages([draft], {insert_before: 'end'}), undefined);
  assert.equal(api.getChatMessages('{{lastMessageId}}')[0].message, 'tail');
  assert.equal(await api.createChatMessages([draft], {insert_at: 'end'}), undefined);
  assert.equal(await api.createChatMessages([draft], {insert_before: 'end', insert_at: 'end'}), undefined);
});

test('floor macros use exactly one confirmed snapshot and never evaluate expressions', () => {
  const {api, host} = fixture();
  let snapshots = 0;
  host.snapshot = function () { snapshots++; return this.state; };
  assert.deepEqual(api.getChatMessages('0-{{lastMessageId}}').map(item => item.message_id), [0, 1, 2]);
  assert.equal(snapshots, 1);
  assert.deepEqual(api.getChatMessages('{{lastMessageId}}').map(item => item.message_id), [2]);
  assert.equal(snapshots, 2);
  for (const range of ['{{lastMessageId()}}', '{{lastMessageId+1}}', '${lastMessageId}',
    '{{lastMessageId}};globalThis.injected=true']) {
    assert.throws(() => api.getChatMessages(range), rejected('invalid'));
  }
});

test('projection ignores opaque fields and writes can only reach a candidate public map', async () => {
  const {api, host} = fixture();
  host.state.messages[0]._nyx_st_jsonl = {archive: 'private'};
  host.state.messages[0].id = 'msg-stable';
  for (const include_swipes of [false, true]) {
    assert.doesNotMatch(JSON.stringify(api.getChatMessages(0, {include_swipes})), /private|msg-stable/);
  }
  await assert.rejects(api.setChatMessages([{message_id: 0, _nyx_st_jsonl: {overwritten: true}}]), rejected('invalid'));
  assert.equal(host.requests.length, 0);
  await api.setChatMessages([{message_id: 0, swipe_id: 0, extra: {_nyx_st_jsonl: 'visible user data', type: 'narrator'}}]);
  assert.equal(api.getChatMessages(0, {role: 'system'})[0].extra._nyx_st_jsonl, 'visible user data');
  assert.deepEqual(host.state.messages[0]._nyx_st_jsonl, {archive: 'private'});
  await api.setChatMessages([{message_id: 0, swipe_id: 1}]);
  assert.deepEqual(api.getChatMessages(0)[0].extra.custom, ['keep']);
  assert.equal(api.getChatMessages(0)[0].role, 'assistant');
  await api.setChatMessages([{message_id: 0, extra: {}}]);
  assert.deepEqual(api.getChatMessages(0)[0].extra, {});
  await api.setChatMessages([{message_id: 0, swipe_id: 0}]);
  assert.deepEqual(api.getChatMessages(0)[0].extra,
    {_nyx_st_jsonl: 'visible user data', type: 'narrator'});
  await api.setChatMessages([{message_id: 0, swipe_id: 1}]);
  assert.deepEqual(api.getChatMessages(0)[0].extra, {});
  assert.deepEqual(host.state.messages[0]._nyx_st_jsonl, {archive: 'private'});
});

test('a full trusted mirror projects the last of 128 candidates without truncation', () => {
  const {api, host} = fixture();
  const item = host.state.messages[0];
  item.swipes = Array.from({length: 128}, (_, index) => `swipe-${index}`);
  item.swipes_data = item.swipes.map((_, index) => ({index}));
  item.swipes_info = item.swipes.map(() => ({}));
  item.swipe_id = 127;
  item.message = item.swipes[127];
  item.data = item.swipes_data[127];
  item.extra = item.swipes_info[127];
  const full = api.getChatMessages(0, {include_swipes: true})[0];
  assert.equal(full.swipes.length, 128);
  assert.equal(full.swipes[full.swipe_id], 'swipe-127');
  assert.deepEqual(api.getChatMessages(0)[0].data, {index: 127});
});

test('cross-session epoch and live capability changes invalidate pending leases', async () => {
  for (const change of [state => { state.sessionId = 'other'; }, state => { state.epoch++; },
    state => { state.capabilities = ['chat.read.v1']; }]) {
    const {api, host} = fixture();
    host.gate = deferred();
    const pending = api.setChatMessages([{message_id: 0, message: 'secret'}]);
    const result = assert.rejects(pending, error => error instanceof KernelFailure &&
      ['stale', 'denied'].includes(error.code));
    await drain();
    change(host.state);
    host.gate.resolve();
    await result;
    assert.equal(host.state.messages[0].message, 'text-0');
  }
});

test('timeout retains bounded pending slots and cancels late native writes', async () => {
  const {api, host, timers} = fixture();
  host.gate = deferred();
  const pending = Array.from({length: LIMITS.pending}, () => api.setChatMessages([{message_id: 0, message: 'late'}]));
  const results = pending.map(promise => assert.rejects(promise, rejected('unavailable')));
  await drain();
  await assert.rejects(api.setChatMessages([]), rejected('limit'));
  timers.expire();
  await Promise.all(results);
  await assert.rejects(api.setChatMessages([]), rejected('limit'));
  host.gate.resolve();
  await drain();
  assert.equal(host.state.revision, 0);
  assert.equal(host.state.messages[0].message, 'text-0');
});

test('bounds cyclic values denied capabilities and disposed facades fail with fixed errors', async () => {
  const {api, host, controller} = fixture();
  await assert.rejects(api.setChatMessages(Array.from({length: 257}, () => ({message_id: 0}))), rejected('limit'));
  const cycle = {}; cycle.self = cycle;
  await assert.rejects(api.setChatMessages([{message_id: 0, extra: cycle}]), rejected('limit'));
  host.state.capabilities = [];
  assert.throws(() => api.getLastMessageId(), rejected('denied'));
  await assert.rejects(api.setChatMessages([]), rejected('denied'));
  controller.dispose();
  await assert.rejects(api.setChatMessages([]), rejected('unavailable'));
  assert.equal(host.requests.length, 0);
});
