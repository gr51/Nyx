// 执行真实测高前导脚本与静态准备逻辑，验证流式伸缩、定位壳、内部滚动和有界观察器。
'use strict';
const assert = require('node:assert/strict');
const vm = require('node:vm');
const {test} = require('node:test');
const {literal, scope, origin, prelude: documentPrelude} = require('./compatibility_runtime_test_support.cjs');

const bootstrap = literal('CompatibilityBootstrap', 'fun compatibilityBootstrap(');
const prelude = documentPrelude();
const staticMeasure = bootstrap.slice(bootstrap.indexOf('const measure ='), bootstrap.indexOf('const schedule ='));

function style(values = {}) {
  const entries = new Map(Object.entries(values)), writes = [];
  return {entries, writes,
    setProperty(key, value, priority) { entries.set(key, value); writes.push([key, value, priority]); },
    getPropertyValue: key => entries.get(key) || '',
    removeProperty(key) { entries.delete(key); },
  };
}
function geometry({flow = 900, top = 0, margin = 0, padding = 0, descendants = []} = {}) {
  let flowHeight = flow, scrollHeight = flow, visits = 0;
  const html = {style: style(), scrollHeight: 30000, scrollWidth: 320};
  // 新测高逻辑按真实流式节点和直接文本计算；夹具提供实际几何，而非只伪造 body.scrollHeight。
  const content = {tagName: 'DIV', computed: {position: 'static', overflowY: 'visible'}, children: [],
    getBoundingClientRect: () => ({top: top + padding, bottom: top + flowHeight, height: Math.max(0, flowHeight - padding)}),
  };
  const body = {style: style(), computed: {marginBottom: `${margin}px`, paddingTop: `${padding}px`},
    children: [content, ...descendants], childNodes: [],
    get scrollHeight() { return scrollHeight; },
    get offsetHeight() { return flowHeight; },
    getBoundingClientRect: () => ({top, height: flowHeight}),
  };
  const document = {body, documentElement: html,
    querySelectorAll: selector => selector === '*' ? body.children : [],
    createTreeWalker() { let index = 0; return {nextNode() { visits++; return descendants[index++] || null; }}; },
  };
  const win = {scrollY: 0, innerHeight: 600,
    getComputedStyle: element => element.computed || {},
  };
  return {document, body, html, win, descendants,
    setFlow(value) { flowHeight = value; scrollHeight = value; },
    setScroll(value) { scrollHeight = value; },
    visits: () => visits,
  };
}
function positioned(position, height = 600) {
  return {style: style(), computed: {position, display: 'block', visibility: 'visible'},
    getBoundingClientRect: () => ({width: 320, height}),
  };
}
function childFixture(options) {
  const geom = geometry(options), events = {}, domEvents = {}, posts = [], timers = new Map(), raf = new Map();
  let sequence = 0, mutation, resize;
  class Mutations {
    constructor(fn) { this.fn = fn; mutation = this; }
    observe(target, config) { this.target = target; this.config = config; }
    disconnect() { this.disconnected = true; }
  }
  class Resize {
    constructor(fn) { this.fn = fn; resize = this; }
    observe() {} disconnect() { this.disconnected = true; }
  }
  geom.document.addEventListener = (type, fn) => domEvents[type] = fn;
  const parent = {postMessage: value => posts.push(value)};
  const window = {...geom.win, parent, MutationObserver: Mutations, ResizeObserver: Resize,
    addEventListener: (type, fn) => events[type] = fn,
  };
  const context = vm.createContext({window, document: geom.document, MutationObserver: Mutations, ResizeObserver: Resize,
    TextEncoder, URL, getComputedStyle: window.getComputedStyle, performance: {now: () => 0},
    setTimeout(fn, ms) {const id = ++sequence; timers.set(id, {fn, ms}); return id;},
    clearTimeout: id => timers.delete(id),
    requestAnimationFrame(fn) { const id = ++sequence; raf.set(id, fn); return id; },
    cancelAnimationFrame: id => raf.delete(id),
  });
  vm.runInContext(prelude, context);
  // 与浏览器中的真实父页一样，先完成同源作用域与 mount 握手，再交付视口消息。
  events.message({source: parent, origin, data: {marker: 'nyx-card-v1', ...scope, kind: 'mount', mount: 1}});
  const flush = () => { const work = [...raf.values()]; raf.clear(); work.forEach(fn => fn()); };
  const viewport = height => events.message({source: parent, origin,
    data: {marker: 'nyx-card-v1', ...scope, mount: 1, kind: 'viewport', height}});
  const heights = () => posts.filter(item => item.kind === 'height').map(item => item.height);
  return {geom, events, posts, timers, raf, flush, viewport, heights,
    ready() {domEvents.DOMContentLoaded(); flush();},
    mutate() { mutation.fn([]); },
    mutation: () => mutation, resize: () => resize,
    fireMutationTimer() { const entry = [...timers.entries()].find(([,item]) => item.ms === 100);
      assert.ok(entry, 'one bounded layout timer expected'); timers.delete(entry[0]); entry[1].fn(); flush(); },
  };
}
function staticFixture(options) {
  const geom = geometry(options), writes = [], frameStyle = {};
  Object.defineProperty(frameStyle, 'height', {set(value) { writes.push(value); }, get() { return writes.at(-1); }});
  const slot = {loaded: true, height: 600, viewport: null, rootScroll: false,
    frame: {style: frameStyle, clientWidth: 320, contentDocument: geom.document, contentWindow: geom.win}};
  const issues = [];
  const context = vm.createContext({scriptsEnabled: false, viewport: 600, dirty: false, issue: (_, code) => issues.push(code)});
  vm.runInContext(staticMeasure + '\nglobalThis.measureFrame = measure;', context);
  return {geom, slot, writes, issues, measure: () => context.measureFrame(slot)};
}

test('normal flow shrinks and identical resizes quiesce in script and static modes', () => {
  const child = childFixture({flow: 900, top: 8, margin: 8});
  child.ready(); assert.deepEqual(child.heights(), [916]);
  child.geom.setFlow(100); child.events.resize(); child.flush();
  assert.deepEqual(child.heights(), [916, 116]);
  for (let i = 0; i < 30; i++) { child.events.resize(); child.flush(); }
  assert.deepEqual(child.heights(), [916, 116]);
  assert.equal(child.raf.size, 0); assert.equal(child.timers.size, 0);
  const stat = staticFixture({flow: 900, top: 8, margin: 8});
  assert.equal(stat.measure().height, 916);
  stat.geom.setFlow(100); assert.equal(stat.measure().height, 116);
  for (let i = 0; i < 30; i++) stat.measure();
  assert.deepEqual(stat.writes, ['916px', '116px'], 'static mode must not shrink to viewport then regrow every measure');
});

test('pure fixed and absolute roots retain host viewport without height feedback', () => {
  for (const position of ['fixed', 'absolute']) {
    const child = childFixture({flow: 0, descendants: [positioned(position)]});
    child.ready(); child.viewport(720); child.flush();
    assert.deepEqual(child.heights(), [600, 720]);
    child.geom.setScroll(9000);
    for (let i = 0; i < 30; i++) { child.events.resize(); child.flush(); }
    assert.deepEqual(child.heights(), [600, 720], `${position} scrollHeight must not grow outer frame repeatedly`);
    assert.equal(child.geom.html.style.getPropertyValue('overflow-y'), 'auto');
    assert.equal(child.geom.body.style.getPropertyValue('overflow'), 'visible');
    const stat = staticFixture({flow: 0, descendants: [positioned(position)]});
    stat.geom.setScroll(9000);
    assert.equal(stat.measure().height, 600);
    assert.equal(stat.geom.html.style.getPropertyValue('overflow-y'), 'auto');
    assert.deepEqual(stat.writes, [], 'already-correct viewport requires no height write');
  }
});

test('padding does not disguise an otherwise empty positioning shell and later flow can shrink', () => {
  const child = childFixture({flow: 30, padding: 30, descendants: [positioned('fixed')]});
  child.ready(); assert.deepEqual(child.heights(), [600]);
  child.geom.setFlow(150); child.mutate(); child.fireMutationTimer();
  assert.deepEqual(child.heights(), [600, 150]);
  assert.equal(child.geom.html.style.getPropertyValue('overflow-y'), 'hidden');
});

test('invisible positioned nodes do not force empty documents to viewport height', () => {
  const hidden = positioned('fixed'); hidden.computed.visibility = 'hidden';
  const child = childFixture({flow: 0, descendants: [hidden]});
  child.ready(); assert.deepEqual(child.heights(), [1]);
  const stat = staticFixture({flow: 0, descendants: [hidden]});
  assert.equal(stat.measure().height, 1);
  assert.deepEqual(stat.writes, ['1px']);
});

test('layout mutations are coalesced, scan work is bounded, and close drains observers', () => {
  const child = childFixture({flow: 100}); child.ready();
  const config = child.mutation().config;
  assert.deepEqual([...config.attributeFilter], ['class', 'style', 'hidden', 'open', 'width', 'height']);
  assert.equal(config.subtree, true); assert.equal(config.childList, true);
  child.geom.setFlow(250);
  for (let i = 0; i < 1000; i++) child.mutate();
  assert.equal(child.timers.size, 1);
  child.fireMutationTimer(); assert.deepEqual(child.heights(), [100, 250]);
  for (let i = 0; i < 1000; i++) child.mutate();
  child.fireMutationTimer(); assert.deepEqual(child.heights(), [100, 250]);
  child.mutate(); child.events.pagehide({isTrusted: true});
  assert.equal(child.timers.size, 0); assert.equal(child.raf.size, 0);
  assert.equal(child.mutation().disconnected, true); assert.equal(child.resize().disconnected, true);
  child.mutate(); assert.equal(child.timers.size, 0, 'closed layout cannot schedule more work');
  const bounded = childFixture({flow: 0, descendants: Array.from({length: 1000}, () => positioned('static'))});
  bounded.ready(); assert.ok(bounded.geom.visits() <= 257);
  assert.deepEqual(bounded.heights(), [600], 'scan budget exhaustion gets stable conservative viewport');
});

test('very tall flow keeps maximum frame height and a root scroll escape', () => {
  const child = childFixture({flow: 50000}); child.ready();
  assert.deepEqual(child.heights(), [32768]);
  assert.equal(child.geom.html.style.getPropertyValue('overflow-y'), 'auto');
  const stat = staticFixture({flow: 50000});
  assert.equal(stat.measure().height, 32768);
  assert.ok(stat.issues.includes('layout_overflow'));
});

test('static preparation preserves authored textarea and nested panel geometry', () => {
  const elements = ['textarea', 'panel'].map(tag => ({tag, attributes: [],
    style: style({'height': '90px', 'max-height': '130px', 'overflow-y': 'auto'}),
    matches: () => false, hasAttribute: () => false,
  }));
  const geom = geometry({flow: 300});
  Object.assign(geom.document, {styleSheets: [],
    querySelectorAll: selector => selector === '*' ? elements : [],
    createTreeWalker: () => ({nextNode: () => null}), addEventListener() {},
  });
  const context = vm.createContext({window: {}, viewport: 600, stylesheet: null, NodeFilter: {SHOW_TEXT: 4},
    own: () => false, clone: value => value, issue() {}, resource() {}, mapImage() {},
    styleRules() {}, cssResources() {}, attachCardActions() {}, schedule() {},
  });
  const prepare = bootstrap.slice(bootstrap.indexOf('const prepare ='), bootstrap.indexOf('const destroy ='));
  vm.runInContext(prepare + '\nglobalThis.prepareFrame = prepare;', context);
  context.prepareFrame({frame: {contentDocument: geom.document, contentWindow: geom.win}, variables: {}});
  for (const element of elements) {
    assert.deepEqual([...element.style.entries], [['height', '90px'], ['max-height', '130px'], ['overflow-y', 'auto']]);
    assert.deepEqual(element.style.writes, [], `${element.tag} must not be flattened`);
  }
  assert.match(bootstrap, /frame\.setAttribute\('scrolling', 'auto'\)/);
  assert.match(bootstrap, /sandbox', scriptsEnabled \? 'allow-scripts allow-same-origin allow-modals' : 'allow-same-origin'/);
  assert.doesNotMatch(bootstrap, /allow-top-navigation|allow-popups|allow-forms/);
});
