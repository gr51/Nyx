// 验证真实 JSR 桥源码的跨卡状态同步、写回排序、错误保留与撤销；不运行第三方卡片。
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.resolve(__dirname, '../../../../../lib/features/tavern_compatibility/data/services/jsr_compat_bridge_script.dart'), 'utf8');
const runtime = source.split("static const _runtime = r'''")[1].split("''';")[0];
const plain = value => JSON.parse(JSON.stringify(value));
const state = (revision, count, text = 'hello') => ({revision, messages: [{name: 'Character', role: 'assistant', swipes: [text], swipe_id: 0, swipes_data: [{}], swipes_info: [{}]}], variables: {chat: {count}}, context: {message_id: 0}});
const drain = async () => { for (let i = 0; i < 15; i++) await Promise.resolve(); };
const cardCapabilities = Object.fromEntries([...source.match(/static const cardHostCapabilities = <String, Object>\{([\s\S]*?)\n  \};/)[1]
  .matchAll(/'([^']+)': (true|false|'partial')/g)].map(([,key,value]) => [key,value === 'true' ? true : value === 'false' ? false : 'partial']));
function fixture(request = async () => ({}), hostCapabilities = {}, nativeMessageIndex, initialWorldbooks) {
  const bridge = {request};
  const window = {__nyxCompatBridge: bridge, addEventListener() {}};
  if (nativeMessageIndex !== undefined) Object.defineProperty(window, '__nyxCardMessageIndex', {value: nativeMessageIndex});
  const initialState = state(0, 0);
  if (initialWorldbooks !== undefined) initialState.context.worldbooks = initialWorldbooks;
  if (nativeMessageIndex !== undefined) delete initialState.context.message_id;
  const context = vm.createContext({window, console, Error, AbortController, TextEncoder, config: {abi: 1, version: '4.12.2+nyx.compat.1', state: initialState, hostCapabilities}});
  vm.runInContext('(function(config){"use strict";\n' + runtime + '\n})(config);', context);
  return {window, bridge};
}

test('native message identity is seeded before author code and survives unchanged revision sync', () => {
  const {window, bridge} = fixture(undefined, cardCapabilities, 7);
  assert.equal(window.getCurrentMessageId(), 7);
  assert.equal(bridge.syncSnapshot(state(0, 0)), true);
  assert.equal(window.getCurrentMessageId(), 7);
  const detached = fixture(undefined, cardCapabilities, null);
  assert.throws(() => detached.window.getCurrentMessageId(), {code: 'unavailable'});
});

test('authoritative updates refresh reads and emit real changes once', async () => {
  const {window, bridge} = fixture();
  const events = [];
  window.eventOn('message_updated', index => events.push(index));
  assert.equal(bridge.syncSnapshot(state(1, 2, 'changed')), true);
  await drain();
  assert.equal(window.getChatMessages(0)[0].message, 'changed');
  assert.deepEqual(plain(window.getVariables({type: 'chat'})), {count: 2});
  bridge.syncSnapshot(state(1, 2, 'changed'));
  await drain();
  assert.deepEqual(events, [0]);
  assert.equal(bridge.syncSnapshot(state(0, 0)), false);
});

test('pending writes keep optimistic data until acknowledgment, then apply newest state', async () => {
  let finish;
  const {window, bridge} = fixture(method => method === 'vars.replace'
    ? new Promise(resolve => { finish = resolve; }) : Promise.resolve({}));
  window.replaceVariables({count: 1}, {type: 'chat'});
  await drain();
  assert.equal(typeof finish, 'function');
  bridge.syncSnapshot(state(2, 9));
  bridge.syncSnapshot(state(1, 4));
  assert.equal(window.getVariables({type: 'chat'}).count, 1);
  finish({revision: 1});
  await bridge.flush();
  assert.equal(window.getVariables({type: 'chat'}).count, 9);
  assert.equal(bridge.getSnapshot().revision, 2);
});

test('older queued snapshots never roll back an acknowledged write', async () => {
  let finish;
  const {window, bridge} = fixture(method => method === 'vars.replace'
    ? new Promise(resolve => { finish = resolve; }) : Promise.resolve({}));
  window.replaceVariables({count: 3}, {type: 'chat'});
  await drain();
  bridge.syncSnapshot(state(0, 0));
  finish({revision: 1});
  await bridge.flush();
  assert.equal(window.getVariables({type: 'chat'}).count, 3);
});

test('external state cannot conceal a failed void write from flush', async () => {
  let rejectWrite;
  const {window, bridge} = fixture(() => new Promise((_, reject) => { rejectWrite = reject; }));
  window.replaceVariables({count: 3}, {type: 'chat'});
  await drain();
  bridge.syncSnapshot(state(1, 8));
  rejectWrite(new Error('save_failed'));
  await assert.rejects(bridge.flush(), /save_failed/);
  assert.equal(window.getNyxBridgeState().lifecycle, 'failed');
});

test('closed frames reject state pushes and do not dispatch updates', async () => {
  const {window, bridge} = fixture();
  let called = false;
  window.eventOn('message_updated', () => { called = true; });
  bridge.close();
  assert.equal(bridge.syncSnapshot(state(5, 5, 'late')), false);
  await drain();
  assert.equal(called, false);
});


const unsupported = error => error.code === 'unsupported';
test('generic bridge declares unknown support without breaking existing transports', async () => {
  const calls = [];
  const {window, bridge} = fixture(async (method, params) => {
    calls.push({method, params});
    return method === 'generation.start' ? 'answer' : {};
  });
  assert.equal(window.getNyxCapabilities()['generate.start'], 'unknown');
  assert.equal(window.getNyxCapabilities()['vars.read.global'], 'unknown');
  assert.equal(window.getNyxBridgeState().lifecycle, 'ready');
  assert.equal(Object.isFrozen(bridge.capabilities), true);
  assert.throws(() => { bridge.capabilities['generate.start'] = 'supported'; }, TypeError);
  assert.equal(await window.generate({}), 'answer');
  assert.deepEqual(calls.map(call => call.method), ['state.persist', 'generation.start']);
  bridge.close();
  assert.equal(window.getNyxBridgeState().lifecycle, 'closed');
});

test('card unsupported functions remain present but neither mutate nor report success', async () => {
  const calls = [], events = [];
  const {window, bridge} = fixture(async (method, params) => { calls.push({method, params}); return {}; }, cardCapabilities);
  for (const name of ['generate', 'generateRaw', 'injectPrompts', 'stopGenerationById', 'createChatMessages', 'eventEmit']) {
    assert.equal(typeof window[name], 'function');
  }
  window.eventOn(window.iframe_events.GENERATION_STARTED, () => events.push('started'));
  window.eventOn('local', () => events.push('local'));
  const before = plain(bridge.getSnapshot());
  assert.throws(() => window.injectPrompts([{id: 'note', role: 'system', content: 'x', position: 'in_chat', depth: 0}]), unsupported);
  assert.throws(() => window.uninjectPrompts(['note']), unsupported);
  assert.throws(() => window.stopGenerationById('missing'), unsupported);
  await assert.rejects(window.generate({}), unsupported);
  await assert.rejects(window.generateRaw({}), unsupported);
  await assert.rejects(window.eventEmit('local'), unsupported);
  assert.throws(() => window.eventEmitAndWait('local'), unsupported);
  assert.throws(() => window.deleteChatMessages([0]), unsupported);
  assert.throws(() => window.rotateChatMessages(0, 0, 1), unsupported);
  assert.throws(() => window.replaceVariables({x: 1}, {type: 'character'}), unsupported);
  assert.throws(() => window.getVariables({type: 'global'}), unsupported);
  assert.throws(() => window.getVariables({type: 'script', script_id: 'test'}), unsupported);
  await drain();
  assert.deepEqual(calls, []);
  assert.deepEqual(events, []);
  assert.deepEqual(plain(bridge.getSnapshot()), before);
  assert.equal(window.getNyxBridgeState().lifecycle, 'ready');
});

test('card partial capabilities describe scope, preserve host failures and allow actual writes', async () => {
  const calls = [];
  const {window, bridge} = fixture(async (method, params) => {
    calls.push({method, params});
    if (method === 'vars.replace') return {revision: 1};
    if (method === 'state.persist') return {revision: 1};
    throw Object.assign(new Error('unavailable'), {code: 'unavailable'});
  }, cardCapabilities);
  const caps = window.getNyxCapabilities();
  assert.equal(caps['chat.set'], 'partial');
  assert.equal(caps['worldbook.entries'], 'partial');
  assert.equal(caps['worldbook.settings'], 'partial');
  assert.equal(caps['worldbook.character'], 'partial');
  assert.match(window.getNyxCapabilityDetails()['worldbook.settings'], /no global selections or token-budget/);
  assert.equal(caps['vars.write.message'], 'unsupported');
  assert.equal(Object.isFrozen(window.getNyxCapabilityDetails()), true);
  window.replaceVariables({count: 9}, {type: 'chat'});
  await bridge.flush();
  assert.equal(window.getVariables({type: 'chat'}).count, 9);
  assert.equal(bridge.getSnapshot().revision, 1);
  await assert.rejects(window.getLorebookEntries('not-selected'), /unavailable/);
  await assert.rejects(window.getLorebookSettings(), /unavailable/);
  assert.deepEqual(calls.map(call => call.method), ['vars.replace', 'state.persist', 'resource.worldbook.entries', 'resource.worldbook.settings']);
  assert.deepEqual(plain(calls[2].params), {name: 'not-selected', options: {}});
  assert.deepEqual(plain(calls[3].params), {});
});

test('message range filters preserve ids and selected swipe data without leaking mutable references', () => {
  const {window, bridge} = fixture();
  const initial = state(1, 0);
  initial.messages = [
    {role: 'system', message: 'system', is_hidden: true},
    {role: 'user', message: 'question'},
    {role: 'assistant', swipes: ['old', 'selected'], swipe_id: 1, swipes_data: [{old: true}, {value: 2}], swipes_info: [{}, {tag: 'active'}]},
  ];
  bridge.reset(initial);
  assert.deepEqual(plain(window.getChatMessages('0-{{lastMessageId}}', {role: 'assistant', hide_state: 'unhidden'})), [
    {message_id: 2, name: '', role: 'assistant', is_hidden: false, message: 'selected', data: {value: 2}, extra: {tag: 'active'}},
  ]);
  assert.deepEqual(plain(window.getChatMessages('-3--2', {hide_state: 'hidden'})).map(item => item.message_id), [0]);
  assert.deepEqual(plain(window.getChatMessages('9-10')), []);
  const allSwipes = window.getChatMessages(-1, {include_swipes: true})[0];
  assert.equal('message' in allSwipes, false);
  allSwipes.swipes_data[1].value = 99;
  assert.equal(window.getVariables({type: 'message', message_id: -1}).value, 2);
  assert.throws(() => window.getChatMessages(0, {include_swipes: 'false'}), error => error.code === 'invalid');
  assert.throws(() => window.getChatMessages([0]), error => error.code === 'invalid');
});

test('variable updater reads the same latest write target even when the last message is hidden', async () => {
  const calls = [];
  const {window, bridge} = fixture(async (method, params) => {
    calls.push({method, params});
    return {revision: 2};
  });
  const initial = state(1, 0);
  initial.messages[0].swipes_data = [{visible: 1}];
  initial.messages.push({role: 'assistant', message: 'hidden', is_hidden: true, data: {hidden: 2}});
  bridge.reset(initial);
  assert.deepEqual(plain(window.getVariables({type: 'message'})), {visible: 1});
  const updated = window.updateVariablesWith(value => ({...value, edited: true}), {type: 'message'});
  assert.deepEqual(plain(updated), {hidden: 2, edited: true});
  assert.equal(typeof updated.then, 'undefined');
  await bridge.flush();
  assert.deepEqual(plain(calls[0].params.target), {type: 'message', message_id: 1, swipe_id: 0});
  assert.deepEqual(plain(window.getVariables({type: 'message', message_id: 0})), {visible: 1});
});

test('insertVariables fills missing nested values synchronously and preserves existing values', async () => {
  let revision = 0;
  const {window, bridge} = fixture(async () => ({revision: ++revision}));
  assert.equal(window.replaceVariables({profile: {score: 0, optional: null}, flags: [false]}), undefined);
  const inserted = window.insertVariables({profile: {score: 9, added: true, optional: 2}, flags: [true, 'new']});
  assert.deepEqual(plain(inserted), {profile: {score: 0, optional: null, added: true}, flags: [false, 'new']});
  inserted.profile.score = 100;
  assert.equal(window.getVariables().profile.score, 0);
  await bridge.flush();
});

test('variable helpers reject unsupported writes before running updater and stale async results never publish', async () => {
  const {window, bridge} = fixture(async () => ({revision: 1}), cardCapabilities);
  let called = false;
  assert.throws(() => window.updateVariablesWith(value => { called = true; return value; }, {type: 'character'}), unsupported);
  assert.equal(called, false);
  let resume;
  const update = window.updateVariablesWith(() => new Promise(resolve => { resume = resolve; }), {type: 'chat'});
  window.replaceVariables({count: 5}, {type: 'chat'});
  resume({count: 99});
  await assert.rejects(update, error => error.code === 'stale');
  await bridge.flush();
  assert.equal(window.getVariables({type: 'chat'}).count, 5);
});

test('synchronous mutations queue serial revisions and detach arguments and return values', async () => {
  const calls = [];
  let finishFirst;
  const {window, bridge} = fixture((method, params) => {
    calls.push({method, params});
    if (method === 'vars.replace' && calls.length === 1) return new Promise(resolve => { finishFirst = resolve; });
    return Promise.resolve({revision: params.expectedRevision + 1});
  });
  const input = {count: 1};
  window.replaceVariables(input);
  input.count = 90;
  const updated = window.updateVariablesWith(value => ({count: value.count + 1}));
  updated.count = 91;
  await drain();
  assert.equal(calls.length, 1);
  assert.equal(window.getVariables().count, 2);
  finishFirst({revision: 1});
  await bridge.flush();
  assert.deepEqual(calls.filter(call => call.method === 'vars.replace').map(call => [call.params.opId, call.params.expectedRevision, call.params.variables.count]), [['1', 0, 1], ['2', 1, 2]]);
  assert.equal(bridge.getSnapshot().revision, 2);
});

test('flush also drains writes added while the host flush is awaiting acknowledgment', async () => {
  const calls = [];
  let finishFlush, finishWrite;
  const {window, bridge} = fixture((method, params) => {
    calls.push({method, params});
    if (method === 'state.persist' && calls.length === 1) return new Promise(resolve => { finishFlush = resolve; });
    if (method === 'vars.replace') return new Promise(resolve => { finishWrite = resolve; });
    return Promise.resolve({});
  });
  let flushed = false;
  const pending = bridge.flush().then(() => { flushed = true; });
  await drain();
  window.replaceVariables({count: 4});
  await drain();
  finishFlush({});
  await drain();
  assert.equal(flushed, false);
  finishWrite({revision: 1});
  await pending;
  assert.deepEqual(calls.map(call => call.method), ['state.persist', 'vars.replace', 'state.persist']);
  assert.equal(calls[2].params.revision, 1);
});

test('equal revision conflicts cannot overwrite authoritative or pending snapshots', async () => {
  const {window, bridge} = fixture(async () => ({revision: 2}));
  assert.equal(bridge.syncSnapshot(state(1, 5)), true);
  assert.equal(bridge.syncSnapshot(state(1, 99)), false);
  assert.equal(window.getVariables().count, 5);
  assert.throws(() => bridge.reset(state(1, 99)), error => error.code === 'stale');
  let resume;
  const pending = window.updateVariablesWith(value => new Promise(resolve => { resume = () => resolve(value); }));
  // Identical pushes are no-ops; they must not invalidate a pending updater.
  assert.equal(bridge.syncSnapshot(state(1, 5)), true);
  resume();
  await pending;
  await bridge.flush();
});

test('pending equal revisions cannot replace the first accepted snapshot or a matching write acknowledgment', async () => {
  let finish;
  const {window, bridge} = fixture(method => method === 'vars.replace' ? new Promise(resolve => { finish = resolve; }) : Promise.resolve({}));
  window.replaceVariables({count: 3});
  await drain();
  assert.equal(bridge.syncSnapshot(state(2, 8)), true);
  assert.equal(bridge.syncSnapshot(state(2, 99)), false);
  finish({revision: 2});
  await bridge.flush();
  assert.equal(window.getVariables().count, 3);
});

test('foreign realm host failures retain code and message and prevent queued writes from escaping', async () => {
  const failure = vm.runInNewContext('Object.assign(new Error("lease expired"), {code: "deadline"})');
  const calls = [];
  const {window, bridge} = fixture(async method => { calls.push(method); throw failure; });
  window.replaceVariables({count: 1});
  window.replaceVariables({count: 2});
  await assert.rejects(bridge.flush(), error => error.code === 'deadline' && error.message === 'lease expired');
  assert.deepEqual(calls, ['vars.replace']);
  assert.equal(bridge.getSnapshot().variables.chat.count, 0);
});

test('sync transport throws are promise rejections for asynchronous read methods', async () => {
  const failure = Object.assign(new Error('read denied'), {code: 'denied'});
  const {window} = fixture(() => { throw failure; });
  let result;
  assert.doesNotThrow(() => { result = window.getLorebookSettings(); });
  await assert.rejects(result, error => error === failure);
});

test('local event ordering handles once reentrancy, duplicates, removal, and newly added listeners', async () => {
  const {window, bridge} = fixture();
  const events = [];
  const late = () => events.push('late');
  const removed = () => events.push('removed');
  const first = () => { events.push('first'); window.eventRemoveListener('local', removed); window.eventOn('local', late); };
  window.eventOn('local', first);
  window.eventOnce('local', first); // Duplicate registration must not convert on to once.
  window.eventOnce('local', () => { events.push('once'); void bridge.dispatch('local', [], false); });
  window.eventOn('local', removed);
  await bridge.dispatch('local', [], false);
  assert.deepEqual(events, ['first', 'once', 'first', 'late']);
  window.eventClearAll();
  await bridge.dispatch('local', [], false);
  assert.equal(events.length, 4);
});

test('public event reordering and selective clearing preserve once registrations', async () => {
  const {window, bridge} = fixture();
  const events = [];
  const a = () => events.push('a'), b = () => events.push('b'), c = () => events.push('c');
  window.eventOn('local', a);
  window.eventOnce('local', b);
  window.eventOn('local', c);
  window.eventMakeFirst('local', b);
  window.eventMakeLast('local', a);
  await bridge.dispatch('local', []);
  await bridge.dispatch('local', []);
  assert.deepEqual(events, ['b', 'c', 'a', 'c', 'a']);
  window.eventOn('other', c);
  window.eventClearListener(c);
  window.eventClearEvent('local');
  await bridge.dispatch('local', []);
  await bridge.dispatch('other', []);
  assert.equal(events.length, 5);
});

test('listener clearAll during a dispatch prevents remaining callbacks', async () => {
  const {window, bridge} = fixture();
  const events = [];
  window.eventOn('local', () => { events.push('first'); window.eventClearAll(); });
  window.eventOn('local', () => events.push('removed'));
  await bridge.dispatch('local', []);
  assert.deepEqual(events, ['first']);
});

test('bridge close forwards cancellation through optional transport signal and suppresses late read success', async () => {
  let signal, finish;
  const {window, bridge} = fixture((method, params, options) => {
    signal = options?.signal;
    return new Promise(resolve => { finish = resolve; });
  });
  const pending = window.getLorebookSettings();
  assert.equal(signal?.aborted, false);
  bridge.close();
  assert.equal(signal.aborted, true);
  finish({late: true});
  await assert.rejects(pending, error => error.code === 'unavailable');
});

test('flush forwards caller cancellation without claiming transport or generation success', async () => {
  let signal, finish;
  const {window, bridge} = fixture((method, params, options) => {
    signal = options?.signal;
    return new Promise(resolve => { finish = resolve; });
  });
  const controller = new AbortController();
  const pending = bridge.flush({signal: controller.signal});
  await drain();
  controller.abort();
  assert.equal(signal?.aborted, true);
  finish({});
  await assert.rejects(pending, error => error.code === 'cancelled');
  assert.equal(window.getNyxBridgeState().lifecycle, 'ready');
});

test('transport failure never emits synthetic generation started or ended events', async () => {
  const {window} = fixture(async method => {
    if (method === 'generation.start') throw Object.assign(new Error('denied'), {code: 'denied'});
    return {};
  });
  const events = [];
  window.eventOn(window.iframe_events.GENERATION_STARTED, () => events.push('started'));
  window.eventOn(window.iframe_events.GENERATION_ENDED, () => events.push('ended'));
  await assert.rejects(window.generate({}), error => error.code === 'denied');
  assert.deepEqual(events, []);
});

test('reordered JSON keys at an unchanged revision do not generate update events or invalidate updaters', async () => {
  const {window, bridge} = fixture();
  const initial = state(1, 0);
  initial.variables.chat = {one: 1, two: 2};
  bridge.reset(initial);
  const reordered = state(1, 0);
  reordered.variables.chat = {two: 2, one: 1};
  let events = 0;
  window.eventOn('message_updated', () => events++);
  assert.equal(bridge.syncSnapshot(reordered), true);
  await drain();
  assert.equal(events, 0);
  assert.deepEqual(plain(window.getVariables()), {one: 1, two: 2});
});

test('new local listener helpers clear only listeners owned by the attached frame', async () => {
  const {window, bridge} = fixture();
  const lifecycle = new Map();
  const frame = {
    document: {readyState: 'loading', addEventListener() {}, removeEventListener() {}},
    addEventListener(type, callback) { lifecycle.set(type, callback); },
    removeEventListener() {},
  };
  bridge.attachFrame(frame);
  const events = [];
  const parent = () => events.push('parent');
  const local = () => events.push('local');
  const once = () => events.push('once');
  window.eventOn('local', parent);
  frame.eventOn('local', local);
  frame.eventOnce('local', once);
  frame.eventMakeFirst('local', once);
  frame.eventMakeLast('local', local);
  await bridge.dispatch('local', []);
  assert.deepEqual(events, ['once', 'parent', 'local']);
  frame.eventClearEvent('local');
  await bridge.dispatch('local', []);
  assert.deepEqual(events, ['once', 'parent', 'local', 'parent']);
  frame.eventOn('other', local);
  frame.eventClearListener(local);
  await bridge.dispatch('other', []);
  frame.eventOn('local', local);
  lifecycle.get('pagehide')();
  await bridge.dispatch('local', []);
  assert.deepEqual(events, ['once', 'parent', 'local', 'parent', 'parent']);
});

test('close is idempotent and a late write acknowledgment cannot commit closed optimistic state', async () => {
  let finish, closes = 0, signal;
  const {window, bridge} = fixture((method, params, options) => {
    signal = options.signal;
    return new Promise(resolve => { finish = resolve; });
  });
  bridge.closeTransport = () => { closes++; };
  const pending = window.setChatMessages([{message_id: 0, message: 'optimistic'}]);
  await drain();
  bridge.close();
  bridge.close();
  assert.equal(closes, 1);
  assert.equal(signal.aborted, true);
  finish({revision: 1});
  await assert.rejects(pending, error => error.code === 'unavailable');
  assert.equal(bridge.getSnapshot().revision, 0);
  assert.equal(bridge.getSnapshot().messages[0].swipes[0], 'hello');
});

test('optional generation cancellation forwards signal without generating completion events', async () => {
  let signal, rejectGeneration;
  const calls = [], events = [];
  const {window} = fixture((method, params, options) => {
    calls.push(method);
    if (method === 'generation.start') {
      signal = options.signal;
      return new Promise((_, reject) => { rejectGeneration = reject; });
    }
    return Promise.resolve({});
  });
  window.eventOn(window.iframe_events.GENERATION_STARTED, () => events.push('started'));
  window.eventOn(window.iframe_events.GENERATION_ENDED, () => events.push('ended'));
  const pending = window.generate({generation_id: 'cancel-local'});
  await drain();
  assert.equal(signal.aborted, false);
  assert.equal(window.stopGenerationById('cancel-local'), true);
  assert.equal(signal.aborted, true);
  rejectGeneration(Object.assign(new Error('cancelled'), {code: 'cancelled'}));
  await assert.rejects(pending, error => error.code === 'cancelled');
  assert.deepEqual(calls, ['state.persist', 'generation.start', 'generation.cancel']);
  assert.deepEqual(events, []);
  assert.equal(window.stopGenerationById('cancel-local'), false);
});

test('legacy transports remain usable when AbortController is absent', async () => {
  const calls = [];
  const bridge = {request: async (method, params) => { calls.push(method); return {}; }};
  const window = {__nyxCompatBridge: bridge, addEventListener() {}};
  const context = vm.createContext({window, Error, config: {abi: 1, version: '4.12.2+nyx.compat.1', state: state(0, 0)}});
  vm.runInContext('(function(config){"use strict";\n' + runtime + '\n})(config);', context);
  await window.getLorebookSettings();
  await bridge.flush();
  bridge.close();
  assert.deepEqual(calls, ['resource.worldbook.settings', 'state.persist']);
});

test('higher revisions with only message object key reordering do not emit false updates', async () => {
  const {window, bridge} = fixture();
  const initial = state(1, 0);
  initial.messages[0].swipes_data = [{one: 1, two: 2}];
  bridge.reset(initial);
  let events = 0;
  window.eventOn('message_updated', () => events++);
  const next = state(2, 1);
  next.messages[0].swipes_data = [{two: 2, one: 1}];
  assert.equal(bridge.syncSnapshot(next), true);
  await drain();
  assert.equal(events, 0);
  assert.equal(window.getVariables().count, 1);
});

test('message patch selected swipe and variable helpers share one synchronously updated mirror', async () => {
  let revision = 1;
  const calls = [];
  const {window, bridge} = fixture(async (method, params) => { calls.push({method, params}); return {revision: ++revision}; });
  const initial = state(1, 0);
  initial.messages[0].swipes = ['first', 'second'];
  initial.messages[0].swipes_data = [{count: 1}, {count: 2}];
  bridge.reset(initial);
  const pending = window.setChatMessages([{message_id: -1, swipe_id: 1, message: 'edited', data: {count: 3}}]);
  assert.equal(window.getChatMessages(-1)[0].message, 'edited');
  assert.equal(window.getVariables({type: 'message', message_id: -1}).count, 3);
  window.insertOrAssignVariables({extra: true}, {type: 'message', message_id: -1});
  await pending;
  await bridge.flush();
  const message = window.getChatMessages(0, {include_swipes: true})[0];
  assert.deepEqual(plain(message.swipes_data), [{count: 1}, {count: 3, extra: true}]);
  assert.deepEqual(plain(message.swipes), ['first', 'edited']);
  const [patch] = calls;
  assert.equal(patch.method, 'chat.messages.set');
  assert.deepEqual(Object.keys(patch.params).sort(), ['expectedRevision', 'opId', 'options', 'patches']);
  assert.deepEqual(plain(patch.params.patches), [{message_id: 0, swipe_id: 1, message: 'edited', data: {count: 3}}]);
});

test('array merge updates supplied indexes and deleteVariable reports actual deletion synchronously', async () => {
  let revision = 0;
  const {window, bridge} = fixture(async () => ({revision: ++revision}));
  window.replaceVariables({items: [{score: 1, keep: true}, {score: 2}]});
  const updated = window.insertOrAssignVariables({items: [{score: 3}]});
  assert.deepEqual(plain(updated), {items: [{score: 3, keep: true}, {score: 2}]});
  assert.equal(window.deleteVariable('items[0].keep').delete_occurred, true);
  assert.equal(window.deleteVariable('items[0].missing').delete_occurred, false);
  assert.throws(() => window.insertVariables(JSON.parse('{"__proto__":{"polluted":true}}')), error => error.code === 'invalid');
  await bridge.flush();
  assert.deepEqual(plain(window.getVariables()), {items: [{score: 3}, {score: 2}]});
});


const page = (entries, {total = entries.length, nextOffset = null, revision = 'opaque-book-1'} = {}) =>
  ({entries, total, nextOffset, revision});
const readyWorldbooks = () => ({status: 'ready', names: ['Primary', 'Extra', 'Chat'],
  character: {primary: 'Primary', additional: ['Extra']}, chat: {status: 'ready', name: 'Chat'}});
const withWorldbooks = (revision, books) => ({...state(revision, 0), context: {message_id: 0, worldbooks: books}});
const unavailable = error => error.code === 'unavailable';

test('prepared worldbook names are synchronous selected-scope detached snapshots', () => {
  const books = readyWorldbooks(), calls = [];
  const {window} = fixture(method => { calls.push(method); }, cardCapabilities, undefined, books);
  books.names.push('outside-after-install');
  const names = window.getWorldbookNames(), character = window.getCharWorldbookNames('current');
  assert.equal(typeof names.then, 'undefined');
  assert.deepEqual(plain(names), ['Primary', 'Extra', 'Chat']);
  assert.deepEqual(plain(character), {primary: 'Primary', additional: ['Extra']});
  assert.equal(window.getChatWorldbookName('current'), 'Chat');
  names.length = 0; character.primary = 'outside'; character.additional.push('outside');
  assert.deepEqual(plain(window.getWorldbookNames()), ['Primary', 'Extra', 'Chat']);
  assert.deepEqual(plain(window.getCharWorldbookNames()), {primary: 'Primary', additional: ['Extra']});
  for (const key of ['worldbook.get', 'worldbook.names', 'worldbook.characterNames', 'worldbook.chatName']) {
    assert.equal(window.getNyxCapabilities()[key], 'partial');
    assert.match(window.getNyxCapabilityDetails()[key], /session|character|chat/);
  }
  assert.deepEqual(calls, []);
});

test('worldbook cache missing or unready rejects rather than fabricating empty names', async () => {
  for (const books of [undefined, {status: 'unavailable'}, {...readyWorldbooks(), status: 'loading'}]) {
    const calls = [], {window} = fixture(method => { calls.push(method); }, cardCapabilities, undefined, books);
    assert.throws(() => window.getWorldbookNames(), unavailable);
    assert.throws(() => window.getCharWorldbookNames('current'), unavailable);
    assert.throws(() => window.getChatWorldbookName('current'), unavailable);
    await assert.rejects(window.getWorldbook('Primary'), unavailable);
    assert.deepEqual(calls, []);
  }
  const {window} = fixture(undefined, cardCapabilities, undefined,
    {status: 'ready', names: [], character: {primary: null, additional: []}, chat: {status: 'ready', name: null}});
  assert.deepEqual(plain(window.getWorldbookNames()), []);
  assert.deepEqual(plain(window.getCharWorldbookNames()), {primary: null, additional: []});
  assert.equal(window.getChatWorldbookName(), null, 'explicit ready+null means no selected chat book');
});

test('ambiguous aliases and foreign scope references cannot select a worldbook', async () => {
  const malformed = [
    {...readyWorldbooks(), names: ['Primary', 'Primary']},
    {...readyWorldbooks(), names: ['Primary', '']},
  ];
  for (const books of malformed) {
    const calls = [], {window} = fixture(method => { calls.push(method); }, cardCapabilities, undefined, books);
    assert.throws(() => window.getWorldbookNames(), unavailable);
    await assert.rejects(window.getWorldbook('Primary'), unavailable);
    assert.deepEqual(calls, []);
  }
  const {window} = fixture(undefined, cardCapabilities, undefined, readyWorldbooks());
  assert.throws(() => window.getCharWorldbookNames('another-character'), unavailable);
  assert.throws(() => window.getChatWorldbookName('another-chat'), unavailable);
  await assert.rejects(window.getWorldbook('Global-only'), unavailable);
  for (const name of [null, '', '  ', 1, 'nul\u0000name', 'x'.repeat(4097)]) {
    await assert.rejects(window.getWorldbook(name), error => error.code === 'invalid');
  }
  for (const character of [{primary: 'missing', additional: []}, {primary: 'Primary', additional: ['Primary']}, {additional: []}]) {
    const f = fixture(undefined, cardCapabilities, undefined, {...readyWorldbooks(), character});
    assert.throws(() => f.window.getCharWorldbookNames(), unavailable);
  }
  for (const chat of [{status: 'unavailable', name: null}, {status: 'ready', name: 'Global-only'}, {status: 'ready'}]) {
    const f = fixture(undefined, cardCapabilities, undefined, {...readyWorldbooks(), chat});
    assert.throws(() => f.window.getChatWorldbookName(), unavailable);
  }
});

test('worldbook.get sends only selected name and returns copied partial DTO or the host failure', async () => {
  const calls = [], dto = [{uid: 1, content: 'Selected entry', strategy: {type: 'constant'}}];
  const {window} = fixture(async (method, params) => { calls.push({method, params}); return page(dto); }, cardCapabilities, undefined, readyWorldbooks());
  const result = await window.getWorldbook('Primary');
  assert.deepEqual(plain(calls), [{method: 'resource.worldbook.get', params: {name: 'Primary', offset: 0}}]);
  result[0].strategy.type = 'changed'; result.push({uid: 2});
  assert.deepEqual(dto, [{uid: 1, content: 'Selected entry', strategy: {type: 'constant'}}]);
  const failure = Object.assign(new Error('host unavailable'), {code: 'unavailable'});
  const failed = fixture(() => { throw failure; }, cardCapabilities, undefined, readyWorldbooks());
  await assert.rejects(failed.window.getWorldbook('Primary'), error => error === failure);
  for (const result of [null, {}, [null], ['fake entry']]) {
    const f = fixture(async () => result, cardCapabilities, undefined, readyWorldbooks());
    await assert.rejects(f.window.getWorldbook('Primary'));
  }
});

test('worldbook cache updates and close revoke synchronous reads and late asynchronous results', async () => {
  let finish;
  const {window, bridge} = fixture(() => new Promise(resolve => { finish = resolve; }), cardCapabilities, undefined, readyWorldbooks());
  const pending = window.getWorldbook('Primary');
  assert.equal(bridge.syncSnapshot(withWorldbooks(1, {status: 'unavailable'})), true);
  assert.throws(() => window.getWorldbookNames(), unavailable);
  finish(page([{uid: 1}]));
  await assert.rejects(pending, unavailable);
  const changed = {status: 'ready', names: ['New'], character: {primary: 'New', additional: []}, chat: {status: 'ready', name: null}};
  assert.equal(bridge.syncSnapshot(withWorldbooks(2, changed)), true);
  assert.deepEqual(plain(window.getWorldbookNames()), ['New']);
  await assert.rejects(window.getWorldbook('Primary'), unavailable);
  const late = window.getWorldbook('New');
  bridge.close();
  for (const read of [() => window.getWorldbookNames(), () => window.getCharWorldbookNames(), () => window.getChatWorldbookName()]) {
    assert.throws(read, unavailable);
  }
  finish(page([{uid: 2}]));
  await assert.rejects(late, unavailable);
});

test('card worldbook writes reject without RPC or running the update callback', async () => {
  const calls = [], {window} = fixture(async (method, params) => {
    calls.push({method, params});
    return page([{uid: 1, name: 'A', content: 'old', enabled: true}]);
  }, cardCapabilities, undefined, readyWorldbooks());
  assert.throws(() => window.getGlobalWorldbookNames(), unsupported);
  assert.equal(window.getNyxCapabilities()['worldbook.replace'], 'unsupported');
  await assert.rejects(window.replaceWorldbook('Primary', [{uid: 1, name: 'A', content: 'new', enabled: true}]), unsupported);
  let invoked = false;
  await assert.rejects(window.updateWorldbookWith('Primary', entries => { invoked = true; return entries; }), unsupported);
  assert.equal(invoked, false);
  assert.deepEqual(calls, []);
  assert.equal((await window.getWorldbook('Primary'))[0].content, 'old');
  assert.deepEqual(calls.map(c => c.method), ['resource.worldbook.get']);
  const generic = fixture();
  assert.equal(generic.window.getNyxCapabilities()['worldbook.get'], 'unknown');
  assert.equal(generic.window.getNyxCapabilities()['worldbook.names'], 'unknown');
  assert.throws(() => generic.window.getWorldbookNames(), unavailable);
});

test('author bridge dispatch honors disabled events even for local names', async () => {
  const {window, bridge} = fixture(undefined, cardCapabilities);
  const events = [];
  window.eventOn('local', () => events.push('local'));
  window.eventOnce(window.iframe_events.GENERATION_STARTED, () => events.push('started'));
  assert.throws(() => bridge.dispatch('local', []), unsupported);
  assert.throws(() => bridge.dispatch(window.iframe_events.GENERATION_STARTED, ['forged']), unsupported);
  await assert.rejects(window.eventEmit('local'), unsupported);
  assert.deepEqual(events, []);
});

test('generic and enabled local emitters cannot manufacture host lifecycle events', async () => {
  for (const caps of [{}, {'events.emit': true}]) {
    const calls = [], {window, bridge} = fixture(async method => { calls.push(method); }, caps);
    const events = [];
    const reserved = [window.iframe_events.GENERATION_STARTED, window.iframe_events.GENERATION_ENDED,
      window.tavern_events.MESSAGE_UPDATED, window.tavern_events.CHAT_CHANGED, 'js_generation_stopped'];
    for (const type of reserved) {
      window.eventOn(type, () => events.push(type));
      assert.throws(() => bridge.dispatch(type, ['forged']), unsupported);
      await assert.rejects(window.eventEmit(type, 'forged'), unsupported);
      assert.throws(() => window.eventEmitAndWait(type, 'forged'), unsupported);
    }
    assert.deepEqual(events, []);
    assert.deepEqual(calls, []);
    window.eventOn('author.local', value => events.push(value));
    await bridge.dispatch('author.local', ['local-only']);
    assert.deepEqual(events, ['local-only']);
    assert.deepEqual(calls, [], 'local dispatch is not a host RPC');
  }
});

test('closing during awaited local delivery clears once listeners and cannot revive delivery', async () => {
  const {window, bridge} = fixture();
  const events = [];
  let resume;
  window.eventOn('local', () => { events.push('first'); return new Promise(resolve => { resume = resolve; }); });
  window.eventOnce('local', () => events.push('late-once'));
  const delivering = bridge.dispatch('local', []);
  assert.deepEqual(events, ['first']);
  bridge.close();
  resume();
  await delivering;
  assert.deepEqual(events, ['first']);
  assert.throws(() => bridge.dispatch('local', []), unavailable);
  assert.equal(Object.getOwnPropertyDescriptor(bridge, 'close').writable, false);
});


test('worldbook paging collects 542 entries serially with one opaque revision and detached results', async () => {
  const entries = Array.from({length: 542}, (_, uid) => ({uid, content: '界'.repeat(350),
    strategy: {keys: ['a', 'b', 'c', 'd', 'e']}}));
  const calls = []; let active = 0, peak = 0;
  const {window} = fixture(async (method, params) => {
    calls.push(plain(params)); peak = Math.max(peak, ++active);
    await Promise.resolve(); active--;
    const next = Math.min(params.offset + 64, entries.length);
    return page(entries.slice(params.offset, next), {total: entries.length,
      nextOffset: next === entries.length ? null : next, revision: 'opaque no parse required'});
  }, cardCapabilities, undefined, readyWorldbooks());
  const result = await window.getWorldbook('Primary');
  assert.equal(peak, 1); assert.equal(calls.length, 9);
  assert.deepEqual(calls[0], {name: 'Primary', offset: 0});
  assert.deepEqual(calls.slice(1).map(c => c.offset), [64,128,192,256,320,384,448,512]);
  assert.ok(calls.slice(1).every(c => c.revision === 'opaque no parse required'));
  assert.deepEqual(plain(result), entries);
  result[0].strategy.keys[0] = 'changed';
  assert.equal(entries[0].strategy.keys[0], 'a');
});

test('worldbook empty paging and generic unknown capability retain strict page contract', async () => {
  const calls = [], {window} = fixture(async (method, params) => { calls.push(params); return page([]); }, {}, undefined, readyWorldbooks());
  assert.equal(window.getNyxCapabilities()['worldbook.get'], 'unknown');
  assert.deepEqual(plain(await window.getWorldbook('Primary')), []);
  assert.deepEqual(plain(calls), [{name: 'Primary', offset: 0}]);
  const old = fixture(async () => [{uid: 0}], {}, undefined, readyWorldbooks());
  await assert.rejects(old.window.getWorldbook('Primary'), error => error.code === 'invalid');
});

test('worldbook pagination rejects inconsistent totals offsets revisions UIDs and malformed envelopes', async () => {
  const cases = [
    page([{uid: 1}], {total: 2, nextOffset: 0}),
    page([{uid: 1}], {total: 2, nextOffset: 2}),
    page([{uid: 1}], {total: 2, nextOffset: null}),
    page([], {total: 1, nextOffset: 0}),
    page([{uid: 1}], {total: 1, nextOffset: 1}),
    page([{uid: -1}]), page([{uid: '1'}]), page([{uid: 1}, {uid: 1}]),
    page([{}]), page([], {total: -1}), page([], {revision: ''}),
    page([], {revision: 'x'.repeat(257)}), page([], {revision: null}),
    {...page([]), hidden: true}, {entries: [], nextOffset: null, total: 0},
    page(Array.from({length: 65}, (_, uid) => ({uid}))),
  ];
  for (const response of cases) {
    let calls = 0;
    const f = fixture(async () => { calls++; return response; }, cardCapabilities, undefined, readyWorldbooks());
    await assert.rejects(f.window.getWorldbook('Primary'));
    assert.equal(calls, 1);
  }
  for (const last of [
    page([{uid: 1}], {total: 3}), page([{uid: 1}], {total: 2, revision: 'other-book'}),
    page([{uid: 0}], {total: 2}),
  ]) {
    let calls = 0;
    const f = fixture(async () => ++calls === 1 ? page([{uid: 0}], {total: 2, nextOffset: 1}) : last,
      cardCapabilities, undefined, readyWorldbooks());
    await assert.rejects(f.window.getWorldbook('Primary'));
    assert.equal(calls, 2);
  }
});

test('worldbook errors revocation and changed cache on later pages never return accumulated entries', async () => {
  for (const mode of ['error', 'close', 'selection']) {
    let calls = 0, release, signal;
    const f = fixture((method, params, options) => {
      if (++calls === 1) return Promise.resolve(page([{uid: 0}], {total: 2, nextOffset: 1}));
      signal = options.signal;
      return new Promise((resolve, reject) => { release = mode === 'error' ? reject : resolve; });
    }, cardCapabilities, undefined, readyWorldbooks());
    const pending = f.window.getWorldbook('Primary');
    const rejected = assert.rejects(pending);
    await drain();
    assert.equal(calls, 2);
    if (mode === 'close') { f.bridge.close(); assert.equal(signal.aborted, true); }
    if (mode === 'selection') f.bridge.syncSnapshot(withWorldbooks(1, {status: 'unavailable'}));
    release(mode === 'error' ? Object.assign(new Error('page failed'), {code: 'unavailable'}) : page([{uid: 1}], {total: 2}));
    await rejected;
    assert.equal(calls, 2);
  }
});

test('worldbook page and aggregate budgets cap bytes nodes entries and page count', async () => {
  for (const response of [page([{uid: 0, content: 'x'.repeat(256 * 1024)}]),
    page([{uid: 0, keys: Array(16384).fill(1)}]), page([], {total: 1001})]) {
    const f = fixture(async () => response, cardCapabilities, undefined, readyWorldbooks());
    await assert.rejects(f.window.getWorldbook('Primary'), error => error.code === 'limit');
  }
  for (const mode of ['bytes', 'pages']) {
    let calls = 0;
    const f = fixture(async (method, params) => {
      calls++;
      const total = mode === 'bytes' ? 50 : 257, offset = params.offset;
      return page([{uid: offset, content: mode === 'bytes' ? '界'.repeat(70000) : ''}],
        {total, nextOffset: offset + 1 < total ? offset + 1 : null});
    }, cardCapabilities, undefined, readyWorldbooks());
    await assert.rejects(f.window.getWorldbook('Primary'), error => error.code === 'limit');
    assert.equal(calls, mode === 'bytes' ? 40 : 256);
  }
});

test('worldbook paging refuses getter and toJSON execution or cyclic host values', async () => {
  let executed = 0;
  const getter = Object.defineProperty({}, 'uid', {enumerable: true, get() { executed++; return 1; }});
  const serializer = {uid: 1, toJSON() { executed++; return {uid: 1}; }};
  const cyclic = {uid: 1}; cyclic.self = cyclic;
  for (const entry of [getter, serializer, cyclic]) {
    const f = fixture(async () => page([entry]), cardCapabilities, undefined, readyWorldbooks());
    await assert.rejects(f.window.getWorldbook('Primary'), error => error.code === 'invalid');
  }
  assert.equal(executed, 0);
});
