// 验证后台脚本获得会话隔离的真实脚本 DOM 清单，使用父页 jQuery 上下文，并随实例关闭清理。
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.resolve(__dirname, '../../../../../lib/features/tavern_helper_plugin/data/services/jsr_compat_bridge_script.dart'), 'utf8');
const runtime = source.split("static const _runtime = r'''")[1].split("''';")[0];

function element(tag) {
  const attrs = new Map();
  const node = {
    nodeType: 1, tagName: tag, children: [], parentNode: null,
    setAttribute: (name, value) => attrs.set(name, String(value)),
    getAttribute: name => attrs.get(name) ?? null,
    hasAttribute: name => attrs.has(name),
    get childElementCount() { return node.children.length; },
    appendChild(child) {
      child.remove(); child.parentNode = node; node.children.push(child); return child;
    },
    remove() {
      if (node.parentNode) node.parentNode.children = node.parentNode.children.filter(child => child !== node);
      node.parentNode = null;
    },
    querySelectorAll(selector) {
      const matches = candidate => selector.startsWith('#') ? candidate.id === selector.slice(1)
        : selector === 'div[data-script-id]' ? candidate.tagName === 'div' && candidate.hasAttribute('data-script-id')
        : candidate.tagName === selector;
      return node.children.flatMap(child => [...(matches(child) ? [child] : []), ...child.querySelectorAll(selector)]);
    },
    cloneNode(deep) {
      const copy = element(tag);
      for (const [name, value] of attrs) copy.setAttribute(name, value);
      if (deep) node.children.forEach(child => copy.appendChild(child.cloneNode(true)));
      return copy;
    },
  };
  return node;
}
function document() {
  const body = element('body');
  return {nodeType: 9, body, createElement: element,
    getElementById: id => body.querySelectorAll('#' + id)[0] ?? null,
    querySelectorAll: selector => selector === 'body' ? [body] : body.querySelectorAll(selector)};
}
function fixture(parent = {document: document()}, backgroundScriptId) {
  const localDocument = document();
  const bridge = {request: async () => ({})};
  const window = {document: localDocument, parent, __nyxCompatBridge: bridge, addEventListener() {}};
  if (backgroundScriptId !== undefined) Object.defineProperty(window, '__nyxBackgroundScriptId', {value: backgroundScriptId});
  const config = {abi: 1, version: 'test', hostCapabilities: {}, state: {revision: 0, messages: [], variables: {chat: {}}, context: {}}};
  const context = vm.createContext({window, document: localDocument, config, console, Error, AbortController, TextEncoder, setTimeout, clearTimeout});
  vm.runInContext('(function(config){"use strict";\n' + runtime + '\n})(config);', context);
  return {window, bridge, document: localDocument};
}

test('only mounted background scripts appear in the current-session helper DOM', () => {
  const parent = {document: document()};
  const reader = fixture(parent);
  assert.equal(parent.document.getElementById('tavern_helper'), null);
  const background = fixture(parent, 'real-script');
  try {
    const root = parent.document.getElementById('tavern_helper');
    assert.equal(root.hidden, true);
    const rows = background.window.$('#tavern_helper').find('div[data-script-id]').toArray();
    assert.equal(rows.length, 1);
    assert.equal(background.window.$(rows[0]).attr('data-script-id'), background.window.getScriptId());
    const otherSession = fixture();
    assert.equal(otherSession.window.$('#tavern_helper').length, 0);
    otherSession.bridge.close();
  } finally { background.bridge.close(); reader.bridge.close(); }
  assert.equal(parent.document.getElementById('tavern_helper'), null);
});

test('closing one background instance preserves the others and final close removes its container', () => {
  const parent = {document: document()};
  const first = fixture(parent, 'first'), second = fixture(parent, 'second');
  const root = parent.document.getElementById('tavern_helper');
  assert.equal(root.children.length, 2);
  first.bridge.close();
  assert.equal(parent.document.getElementById('tavern_helper'), root);
  assert.equal(root.children.length, 1);
  assert.equal(root.children[0].getAttribute('data-script-id'), 'second');
  second.bridge.close(); second.bridge.close();
  assert.equal(parent.document.getElementById('tavern_helper'), null);
});

test('background jQuery defaults to the parent but honors an explicit local document', () => {
  const parent = {document: document()};
  const background = fixture(parent, 'context-script');
  const parentStyle = element('style'), localStyle = element('style');
  parent.document.body.appendChild(parentStyle); background.document.body.appendChild(localStyle);
  try {
    assert.equal(background.window.$('style').toArray()[0], parentStyle);
    assert.equal(background.window.$('style', background.document).toArray()[0], localStyle);
  } finally { background.bridge.close(); }
});

test('jQuery can clone a stylesheet collection and append it to a target', () => {
  const {window, bridge, document: doc} = fixture();
  try {
    const style = element('style'), target = element('div');
    const clone = window.$(style).clone();
    window.$(target).append(clone);
    assert.equal(target.children.length, 1);
    assert.notEqual(target.children[0], style);
    assert.equal(target.children[0].tagName, 'style');
    assert.equal(style.parentNode, null);
    const moved = element('style');
    doc.body.appendChild(target); target.id = 'target';
    const collection = window.$(moved);
    assert.equal(collection.appendTo('#target'), collection);
    assert.equal(target.children[1], moved);
  } finally { bridge.close(); }
});
