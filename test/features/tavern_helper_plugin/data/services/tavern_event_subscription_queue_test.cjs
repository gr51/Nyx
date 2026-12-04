// 宿主事件订阅必须有序限速；作者事件保留本地对象引用，不占用原生桥请求槽。
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const {runtime} = require('./tavern_runtime_test_support.cjs');
const turn = () => new Promise(setImmediate);

test('a burst of host listener registrations and removals keeps a paced in-order wire', async () => {
  let active = 0, peak = 0, busy = 0, now = 0;
  const received = [], errors = [];
  const bridge = {request(method, params) {
    if (active >= 4) { busy++; return Promise.reject(Object.assign(Error('busy'), {code: 'busy'})); }
    active++; peak = Math.max(peak, active); received.push({method, event: params.event, listenerId: params.listenerId, now});
    return new Promise(resolve => setImmediate(() => { active--; resolve({}); }));
  }};
  const parent = {document: {}, performance: {now: () => now}, setTimeout(callback, delay) {
    return setImmediate(() => { now += delay; callback(); });
  }};
  const window = {parent, __nyxCompatBridge: bridge, addEventListener() {}};
  const config = {abi: 1, version: 'test', hostCapabilities: {'event.subscribe': true, 'event.unsubscribe': true, 'event.emit': true}, state: {revision: 0, messages: [], variables: {chat: {}}, context: {}}};
  const context = vm.createContext({window, config, console: {...console, error: error => errors.push(error)}, Error, AbortController, TextEncoder, setTimeout, clearTimeout});
  vm.runInContext('(function(config){"use strict";\n' + runtime + '\n})(config);', context);
  try {
    // 生命周期只能订阅，不能用 eventEmit 伪造；其订阅仍必须经过原生授权。
    for (let i = 0; i < 40; i++) window.eventOn(window.tavern_events.MESSAGE_RECEIVED, () => {});
    const value = {changed: false};
    window.eventOn('author-only', received => { assert.equal(received, value); received.changed = true; });
    await window.eventEmit('author-only', value);
    assert.equal(value.changed, true);
    assert.equal(received.some(item => item.event === 'author-only'), false);
    for (let i = 0; i < 500 && received.length < 40; i++) await turn();
    assert.equal(received.length, 40);
    assert.equal(busy, 0);
    assert.equal(peak, 1);
    window.eventClearAll();
    for (let i = 0; i < 500 && received.length < 80; i++) await turn();
    assert.equal(received.length, 80);
    assert.equal(errors.length, 0);
    assert.deepEqual(received.slice(0, 40).map(item => item.method), Array(40).fill('event.subscribe'));
    assert.deepEqual(received.slice(40).map(item => item.method), Array(40).fill('event.unsubscribe'));
    assert.deepEqual(received.slice(0, 40).map(item => item.listenerId), received.slice(40).map(item => item.listenerId));
    assert.ok(received.every(item => item.event === window.tavern_events.MESSAGE_RECEIVED));
    assert.ok(received.slice(1).every((item, index) => item.now - received[index].now >= 50));
  } finally { bridge.close(); }
});
