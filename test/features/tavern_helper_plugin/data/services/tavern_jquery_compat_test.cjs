// 验证后台变量脚本的 jQuery 节点集合和真实 DOM 属性语义，空选择不阻断初始化。
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const vm = require('node:vm');
const {runtime} = require('./tavern_runtime_test_support.cjs');

function fixture(matches = []) {
  const root = {nodeType: 1, querySelectorAll: () => matches};
  const document = {querySelectorAll: () => [root]};
  const bridge = {request: async () => ({})};
  const window = {document, parent: {document: {}}, __nyxCompatBridge: bridge, addEventListener() {}};
  const config = {abi: 1, version: 'test', hostCapabilities: {}, state: {revision: 0, messages: [], variables: {chat: {}}, context: {}}};
  const context = vm.createContext({window, document, config, console, Error, AbortController, TextEncoder, setTimeout, clearTimeout});
  vm.runInContext('(function(config){"use strict";\n' + runtime + '\n})(config);', context);
  return {window, bridge};
}

test('a background script can extract every node from a jQuery find result in order', () => {
  const first = {nodeType: 1}, second = {nodeType: 1};
  const {window, bridge} = fixture([first, second]);
  try {
    const nodes = window.$('body').find('style').toArray();
    assert.ok(Array.isArray(nodes));
    assert.equal(nodes.length, 2);
    assert.equal(nodes[0], first);
    assert.equal(nodes[1], second);
  } finally { bridge.close(); }
});

test('toArray returns an independent snapshot without changing the selection', () => {
  const node = {nodeType: 1};
  const {window, bridge} = fixture([node]);
  try {
    const selected = window.$('body').find('style');
    const snapshot = selected.toArray();
    snapshot.length = 0;
    assert.equal(selected.length, 1);
    assert.equal(selected.toArray()[0], node);
  } finally { bridge.close(); }
});

test('a background script can initialize with an empty jQuery find result', () => {
  const {window, bridge} = fixture();
  try {
    const nodes = window.$('body').find('style').toArray();
    assert.ok(Array.isArray(nodes));
    assert.equal(nodes.length, 0);
  } finally { bridge.close(); }
});

test('MVU notification preference reads checkbox state, not its HTML attribute', () => {
  const input = {nodeType: 1, checked: false, getAttribute: () => 'checked'};
  const {window, bridge} = fixture([input]);
  try {
    const selected = window.$('body').find('input');
    assert.equal(selected.attr('checked'), 'checked');
    assert.equal(selected.prop('checked'), false);
    assert.equal(selected.prop('checked', true), selected);
    assert.equal(input.checked, true);
    assert.equal(selected.prop('checked'), true);
    assert.equal(selected.attr('checked'), 'checked');
  } finally { bridge.close(); }
});

test('prop handles empty selections, HTML names, functional setters and removal', () => {
  const first = {nodeType: 1, checked: true}, second = {nodeType: 1, checked: false};
  const text = {nodeType: 3};
  const {window, bridge} = fixture([first, second, text]);
  try {
    const $ = window.$, selected = $('body').find('input');
    assert.equal(selected.prop('checked', function(index, old) {
      assert.equal(this, [first, second][index]);
      return !old;
    }), selected);
    assert.equal(first.checked, false);
    assert.equal(second.checked, true);
    assert.equal(text.checked, undefined);
    selected.prop({class: 'enabled', readonly: true, answer: 42});
    assert.equal(first.className, 'enabled');
    assert.equal(first.readOnly, true);
    assert.equal(second.answer, 42);
    assert.equal(selected.removeProp('answer'), selected);
    assert.equal(Object.hasOwn(first, 'answer'), false);
    assert.equal(Object.hasOwn(second, 'answer'), false);
    const empty = $(null);
    assert.equal(empty.prop('checked'), undefined);
    assert.equal(empty.prop('checked', true), empty);
    const svg = {nodeType: 1, namespaceURI: 'http://www.w3.org/2000/svg'};
    $(svg).prop('class', 'literal');
    assert.equal(svg.class, 'literal');
    assert.equal(svg.className, undefined);
  } finally { bridge.close(); }
});
