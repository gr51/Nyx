// 初始化时大量事件注册必须有序排队，不能挤爆原生桥的有限并发请求槽。
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.resolve(__dirname, '../../../../../lib/features/tavern_helper_plugin/data/services/jsr_compat_bridge_script.dart'), 'utf8');
const runtime = source.split("static const _runtime = r'''")[1].split("''';")[0];

test('a burst of native listener registrations and removals keeps a bounded in-order wire', async () => {
  let active = 0, peak = 0, busy = 0;
  const received = [], errors = [];
  const bridge = {request(method, params) {
    if (active >= 4) { busy++; return Promise.reject(Object.assign(Error('busy'), {code: 'busy'})); }
    active++; peak = Math.max(peak, active); received.push({method, event: params.event});
    return new Promise(resolve => setImmediate(() => { active--; resolve({}); }));
  }};
  const window = {parent: {document: {}}, __nyxCompatBridge: bridge, addEventListener() {}};
  const config = {abi: 1, version: 'test', hostCapabilities: {'event.subscribe': true, 'event.unsubscribe': true, 'event.emit': true}, state: {revision: 0, messages: [], variables: {chat: {}}, context: {}}};
  const context = vm.createContext({window, config, console: {...console, error: error => errors.push(error)}, Error, AbortController, TextEncoder, setTimeout, clearTimeout});
  vm.runInContext('(function(config){"use strict";\n' + runtime + '\n})(config);', context);
  try {
    for (let i = 0; i < 40; i++) window.eventOn('author-' + i, () => {});
    const publication = window.eventEmit('author-0');
    await publication;
    assert.equal(busy, 0);
    assert.equal(received.length, 41);
    assert.equal(received[40].method, 'event.emit');
    assert.equal(peak, 1);
    window.eventClearAll();
    for (let i = 0; i < 100 && received.length < 81; i++) await new Promise(setImmediate);
    assert.equal(received.length, 81);
    assert.equal(errors.length, 0);
    assert.deepEqual(received.slice(0,40).map(item => item.method), Array(40).fill('event.subscribe'));
    assert.deepEqual(received.slice(41).map(item => item.method), Array(40).fill('event.unsubscribe'));
    assert.deepEqual(received.slice(0,40).map(item => item.event), received.slice(41).map(item => item.event));
  } finally { bridge.close(); }
});
