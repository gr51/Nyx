// 执行生产父页浮动入口布局，验证入口避让表单按钮、恢复原位以及不改写作者弹层/transform。
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.resolve(__dirname, '../../../../../../main/kotlin/app/nyx/nyx/compatibility/CompatibilityBootstrap.kt'), 'utf8');
const layout = source.slice(source.indexOf('const overlayFrames ='), source.indexOf('const interactiveScroll ='));
const box = (left, top, width, height) => ({left, top, width, height, right: left + width, bottom: top + height});
function node(rect, position = 'fixed', translate = '') {
  const entries = new Map(translate ? [['translate', translate]] : []), writes = [];
  return {
    rect, position, writes,
    style: {
      getPropertyValue: key => entries.get(key) || '', getPropertyPriority: () => '',
      setProperty(key, value) {entries.set(key, value); writes.push([key, value]);},
      removeProperty(key) {entries.delete(key); writes.push([key, null]);},
    },
    getBoundingClientRect() {
      const value = entries.get('translate') || '';
      const offset = /^0px ([\d.e+-]+)px$/.exec(value);
      return box(this.rect.left, this.rect.top + (offset ? Number(offset[1]) : 0), this.rect.width, this.rect.height);
    },
    matches: () => true, querySelectorAll: () => [], querySelector: () => null, contains: () => false,
    getAttribute: () => null, hasAttribute: () => false,
  };
}
function fixture({top = 0, height = 640, authoredTranslate = ''} = {}) {
  const next = node(box(27, 509, 322, 46), 'static');
  const floating = node(box(246, 492, 112, 46), 'fixed', authoredTranslate);
  const modal = node(box(0, 0, 376, 640));
  const roots = [floating, modal], shellRoot = {contains: () => false};
  const computed = item => ({position: item.position, display: 'block', visibility: 'visible', translate: item.style.getPropertyValue('translate') || 'none'});
  const frame = {
    contentDocument: {querySelectorAll: () => [next]},
    contentWindow: {innerWidth: 376, getComputedStyle: computed},
    getBoundingClientRect: () => box(0, 0, 376, 640),
  };
  const context = vm.createContext({slots: new Map([['opening', {loaded: true, frame}]]),
    topLevelNodes: () => roots, shellNodes: new Set(), shellRoot, getComputedStyle: computed,
    viewportUnits: value => value, scriptsEnabled: true,
    innerWidth: 376, visibleTop: top, visibleHeight: height,
  });
  vm.runInContext(layout + '\nglobalThis.fit = fitFloatingControls; globalThis.fitOverlays = fitSurfaceOverlays;', context);
  return {context, next, floating, modal, roots, fit: () => context.fit(),
    fitOverlays: bounds => context.fitOverlays(bounds)};
}

test('floating panel moves off the next button and repeated checks quiesce', () => {
  const f = fixture(); f.fit();
  assert.ok(f.floating.getBoundingClientRect().bottom <= f.next.rect.top - 8);
  const count = f.floating.writes.length;
  for (let i = 0; i < 30; i++) f.fit();
  assert.equal(f.floating.writes.length, count);
  assert.deepEqual(f.modal.writes, [], 'full-screen author panels stay under their own controller');
});

test('navigation changes restore the original floating position without replacing author transform', () => {
  const f = fixture(); f.floating.style.setProperty('transform', 'scale(0.9)');
  f.fit(); f.next.rect = box(20, 100, 320, 46); f.fit();
  assert.equal(f.floating.style.getPropertyValue('translate'), '');
  assert.equal(f.floating.style.getPropertyValue('transform'), 'scale(0.9)');
  assert.equal(f.floating.getBoundingClientRect().top, 492);
});

test('several floating controls avoid each other and stay inside the visible fragment', () => {
  const f = fixture({top: 300, height: 300});
  const other = node(box(240, 492, 110, 46)); f.roots.unshift(other); f.fit();
  const a = f.floating.getBoundingClientRect(), b = other.getBoundingClientRect();
  assert.ok(a.bottom <= b.top - 7 || b.bottom <= a.top - 7);
  for (const rect of [a, b]) {assert.ok(rect.top >= 304); assert.ok(rect.bottom <= 596);}
});

test('author translate is not replaced and later ownership changes are respected', () => {
  const authored = fixture({authoredTranslate: '5px 0px'}); authored.fit();
  assert.equal(authored.floating.style.getPropertyValue('translate'), '5px 0px');
  const f = fixture(); f.fit(); f.floating.style.setProperty('translate', '5px 10px'); f.fit();
  assert.equal(f.floating.style.getPropertyValue('translate'), '5px 10px');
});

test('nested fixed panels fit the visible fragment without resizing their static wrapper or form controls', () => {
  const f = fixture(), panel = node(box(8, 325, 360, 760));
  const textarea = node(box(24, 500, 320, 90), 'static');
  const wrapper = node(box(0, 1410, 376, 0), 'static');
  wrapper.querySelectorAll = selector => selector === '*' ? [panel, textarea] : [];
  f.roots.splice(0, f.roots.length, wrapper);
  panel.style.setProperty('transform', 'translateX(0px)');
  f.fitOverlays({top: 700, height: 640, width: 376});
  assert.equal(panel.style.getPropertyValue('top'), '700px');
  assert.equal(panel.style.getPropertyValue('height'), '640px');
  assert.equal(panel.style.getPropertyValue('max-height'), '640px');
  assert.equal(panel.style.getPropertyValue('transform'), 'translateX(0px)');
  assert.deepEqual(wrapper.writes, []); assert.deepEqual(textarea.writes, []);
  const writes = panel.writes.length;
  for (let i = 0; i < 30; i++) f.fitOverlays({top: 700, height: 640, width: 376});
  assert.equal(panel.writes.length, writes, 'unchanged status samples must not rewrite styles');
  f.fitOverlays({top: 200, height: 480, width: 376});
  assert.equal(panel.style.getPropertyValue('top'), '200px');
  assert.equal(panel.style.getPropertyValue('height'), '480px');
});

test('overlay scan ignores hidden and small nested controls and keeps layout reads bounded', () => {
  const f = fixture(), small = node(box(240, 492, 112, 46));
  const hidden = node(box(8, 325, 0, 0));
  const wrapper = node(box(0, 0, 376, 0), 'static');
  let reads = 0;
  const descendants = Array.from({length: 1000}, () => {
    const item = node(box(0, 0, 10, 10), 'static');
    item.getBoundingClientRect = () => {reads++; return item.rect;};
    return item;
  });
  wrapper.querySelectorAll = selector => selector === '*' ? [small, hidden, ...descendants] : [];
  f.roots.splice(0, f.roots.length, wrapper);
  f.fitOverlays({top: 0, height: 640, width: 376});
  assert.deepEqual(small.writes, []); assert.deepEqual(hidden.writes, []);
  assert.ok(reads <= 256, 'status sampling must not measure an unbounded author DOM');
});
