// 验证真实卡片桥中的 jQuery 集合可供后台变量脚本提取节点快照，且空结果不阻断初始化。
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.resolve(__dirname, '../../../../../lib/features/tavern_helper_plugin/data/services/jsr_compat_bridge_script.dart'), 'utf8');
const runtime = source.split("static const _runtime = r'''")[1].split("''';")[0];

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
