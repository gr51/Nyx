// 验证酒馆输入框适配的真实草稿回填、跨帧生命周期及冲突保护，绝不触发发送或生成。
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.resolve(__dirname, '../../../../../lib/features/tavern_helper_plugin/data/services/tavern_composer_script.dart'), 'utf8');
const script = source.split("static const source = r'''")[1].split("''';")[0];
const turn = () => new Promise(resolve => setImmediate(resolve));

function fixture() {
  const nodes = new Map(), intervals = new Map(), calls = [], errors = [];
  let draft = {text: 'existing draft', draftRevision: 4};
  const doc = {visibilityState: 'visible', getElementById: id => nodes.get(id) ?? null};
  doc.createElement = tag => {
    const handlers = new Map();
    return {tagName: tag.toUpperCase(), value: '', ownerDocument: doc,
      setAttribute() {},
      addEventListener(type, listener) { handlers.set(type, listener); },
      removeEventListener(type, listener) { if (handlers.get(type) === listener) handlers.delete(type); },
      input() { handlers.get('input')?.(); },
      remove() { nodes.delete(this.id); },
    };
  };
  doc.body = {appendChild(node) { nodes.set(node.id, node); }};
  const parent = {document: doc,
    setInterval(fn) { const token = {}; intervals.set(token, fn); return token; },
    clearInterval(token) { intervals.delete(token); },
  };
  const context = vm.createContext({console: {error(...args) { errors.push(args); }}});
  vm.runInContext(script, context);
  let barrier;
  const request = async (method, params) => {
    calls.push({method, params});
    if (method === 'chat.draft.get') { if (barrier) await barrier; return {...draft}; }
    assert.equal(method, 'chat.draft.set');
    assert.equal(params.expectedDraftRevision, draft.draftRevision, 'stale draft rejected');
    draft = {text: params.text, draftRevision: draft.draftRevision + 1};
    return {...draft};
  };
  function mount(enabled = true) {
    let live = true;
    const release = context.createTavernComposerAdapter({parent}, request, () => live, enabled);
    return () => { live = false; release(); };
  }
  return {parent, doc, nodes, calls, intervals, errors, mount,
    get draft() { return draft; },
    type(text) { draft = {text, draftRevision: draft.draftRevision + 1}; },
    block(promise) { barrier = promise; },
    async drain() { await parent.__nyxTavernHelperComposer?.tail; },
  };
}

test('choice input writes through to authoritative draft without send or generation', async () => {
  const f = fixture(), close = f.mount();
  try {
    await f.drain();
    const textarea = f.doc.getElementById('send_textarea');
    assert.equal(textarea.tagName, 'TEXTAREA');
    assert.equal(textarea.value, 'existing draft');
    textarea.value = 'Choose the quiet path'; textarea.input();
    await f.drain();
    assert.deepEqual(f.draft, {text: 'Choose the quiet path', draftRevision: 5});
    assert.equal(f.calls.filter(call => call.method === 'chat.draft.set').length, 1);
    assert.ok(f.calls.every(call => call.method.startsWith('chat.draft.')));
    assert.equal(f.errors.length, 0);
  } finally { close(); }
  assert.equal(f.nodes.size, 0); assert.equal(f.intervals.size, 0);
});

test('shared frame teardown preserves live adapter then removes it at final close', async () => {
  const f = fixture(), first = f.mount(), second = f.mount();
  await f.drain();
  assert.equal(f.nodes.size, 1); assert.equal(f.intervals.size, 1);
  const node = f.doc.getElementById('send_textarea'); first();
  node.value = 'still live'; node.input(); await f.drain();
  assert.equal(f.draft.text, 'still live');
  second();
  assert.equal(f.nodes.size, 0); assert.equal(f.intervals.size, 0);
  assert.equal(f.parent.__nyxTavernHelperComposer, undefined);
});

test('stale mirror never overwrites text just typed by the user', async () => {
  const f = fixture(), close = f.mount();
  try {
    await f.drain(); f.type('new user draft');
    const node = f.doc.getElementById('send_textarea');
    node.value = 'stale choice'; node.input(); await f.drain();
    assert.equal(f.draft.text, 'new user draft');
    assert.equal(node.value, 'new user draft');
    assert.equal(f.errors.length, 1);
    assert.ok(f.calls.every(call => call.method.startsWith('chat.draft.')));
  } finally { close(); }
});

test('revoked owner cannot publish an input queued behind a read', async () => {
  const f = fixture(); let unblock;
  f.block(new Promise(resolve => { unblock = resolve; }));
  const close = f.mount(); await turn();
  const node = f.doc.getElementById('send_textarea');
  node.value = 'late write'; node.input();
  close(); unblock(); await turn(); await turn();
  assert.equal(f.draft.text, 'existing draft');
  assert.equal(f.calls.filter(call => call.method === 'chat.draft.set').length, 0);
});

test('missing capability or a real upstream textarea is not replaced', () => {
  const f = fixture(), close = f.mount(false); close();
  assert.equal(f.nodes.size, 0); assert.equal(f.intervals.size, 0);
  const original = f.doc.createElement('textarea'); original.id = 'send_textarea';
  f.doc.body.appendChild(original);
  f.mount()();
  assert.equal(f.doc.getElementById('send_textarea'), original);
  assert.equal(f.intervals.size, 0); assert.equal(f.calls.length, 0);
});
