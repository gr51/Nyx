// 验证共享写协调器的跨帧完成事件在同步变量写入、重入快照与文档退休时保持顺序且不漏发。
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const {runtime} = require('./tavern_runtime_test_support.cjs');

const state = (revision, serial) => ({
  revision,
  messages: [{role: 'assistant', message: serial ? 'complete ' + serial : 'stream'}],
  variables: {chat: {count: 0}},
  context: {chatId: 'shared-test', generation: {
    completedSerial: serial,
    completedMessageIndex: serial ? 0 : null,
    generatingMessageIndex: serial ? null : 0,
  }},
});
function fixture(parent) {
  const bridge = {request: () => new Promise(() => {})};
  const window = {parent, __nyxCompatBridge: bridge, addEventListener() {}};
  const config = {abi: 1, version: 'test', state: state(0, 0), hostCapabilities: {
    'vars.replace': true, 'vars.read.chat': true, 'vars.write.chat': true,
    'worldbook.settings': false,
  }};
  const context = vm.createContext({window, config, console, Error, AbortController, TextEncoder});
  vm.runInContext('(function(config){"use strict";\n' + runtime + '\n})(config);', context);
  return window;
}

test('synchronous variable writes in one completion listener cannot consume another frame event', () => {
  const parent = {document: {}};
  const a = fixture(parent), b = fixture(parent);
  const received = {a: [], b: []};
  a.eventOn('message_received', index => {
    received.a.push(index);
    a.replaceVariables({count: 1}, {type: 'chat'});
    assert.equal(a.getVariables({type: 'chat'}).count, 1, 'setter updates its mirror synchronously');
    assert.equal(b.getVariables({type: 'chat'}).count, 1, 'other frames see the same optimistic write');
  });
  b.eventOn('message_received', index => received.b.push(index));
  a.__nyxCompatBridge.syncSnapshot(state(1, 1));
  assert.deepEqual(received, {a: [0], b: [0]});
  b.__nyxCompatBridge.syncSnapshot(state(1, 1));
  assert.deepEqual(received, {a: [0], b: [0]}, 'repeated completion snapshot is not dispatched again');
  a.__nyxCompatBridge.close();
  b.__nyxCompatBridge.close();
});

test('a nested newer completion is announced after every frame receives the current completion', () => {
  const parent = {document: {}};
  const a = fixture(parent), b = fixture(parent);
  const received = [];
  let nested = false;
  a.eventOn('message_received', () => {
    received.push('a');
    if (!nested) {
      nested = true;
      a.__nyxCompatBridge.syncSnapshot(state(2, 2));
    }
  });
  b.eventOn('message_received', () => received.push('b'));
  a.__nyxCompatBridge.syncSnapshot(state(1, 1));
  assert.deepEqual(received, ['a', 'b', 'a', 'b']);
  a.__nyxCompatBridge.close();
  b.__nyxCompatBridge.close();
});

test('a frame closed by an earlier completion listener never receives a queued announcement', () => {
  const parent = {document: {}};
  const a = fixture(parent), b = fixture(parent), c = fixture(parent);
  const received = [];
  a.eventOn('message_received', () => {
    received.push('a');
    b.__nyxCompatBridge.close();
  });
  b.eventOn('message_received', () => received.push('b'));
  c.eventOn('message_received', () => received.push('c'));
  a.__nyxCompatBridge.syncSnapshot(state(1, 1));
  assert.deepEqual(received, ['a', 'c']);
  a.__nyxCompatBridge.close();
  c.__nyxCompatBridge.close();
});
