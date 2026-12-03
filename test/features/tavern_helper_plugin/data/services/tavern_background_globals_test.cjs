// 验证生产桥共享真实脚本对象，不提供虚构的 Mvu；关闭发布者即撤回引用。
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.resolve(__dirname, '../../../../../lib/features/tavern_helper_plugin/data/services/jsr_compat_bridge_script.dart'), 'utf8');
const runtime = source.split("static const _runtime = r'''")[1].split("''';")[0];
function fixture(parent = {document: {}}, backgroundScriptId) {
  const bridge = {request: async () => ({})};
  const window = {parent, __nyxCompatBridge: bridge, addEventListener() {}};
  if (backgroundScriptId !== undefined) Object.defineProperty(window, '__nyxBackgroundScriptId', {value: backgroundScriptId});
  const config = {abi: 1, version: 'test', hostCapabilities: {}, state: {revision: 0, messages: [], variables: {chat: {}}, context: {}}};
  const context = vm.createContext({window, config, console, Error, AbortController, TextEncoder, setTimeout, clearTimeout});
  vm.runInContext('(function(config){"use strict";\n' + runtime + '\n})(config);', context);
  return {window, bridge, context};
}

test('waiter resolves only after an actual background script publishes its original object', async () => {
  const parent = {document: {}};
  const publisher = fixture(parent, 'background-test');
  const reader = fixture(parent);
  assert.equal(reader.window.Mvu, undefined);
  let initialized = false;
  const wait = reader.window.waitGlobalInitialized('Mvu').then(() => { initialized = true; });
  await Promise.resolve();
  assert.equal(initialized, false);
  const mvu = {getMvuData() { return {stat_data: {score: 42}}; }};
  assert.equal(publisher.window.initializeGlobal('Mvu', mvu), undefined);
  await wait;
  assert.equal(reader.window.Mvu, mvu);
  assert.equal(reader.window.Mvu.getMvuData().stat_data.score, 42);
  publisher.bridge.close();
  assert.equal(reader.window.Mvu, undefined);
  reader.bridge.close();
});

test('publishing a replacement survives the previous publisher closing', async () => {
  const parent = {document: {}};
  const previous = fixture(parent, 'old');
  const replacement = fixture(parent, 'new');
  const reader = fixture(parent);
  previous.window.initializeGlobal('Mvu', {version: 1});
  await reader.window.waitGlobalInitialized('Mvu');
  const current = {version: 2};
  replacement.window.initializeGlobal('Mvu', current);
  previous.bridge.close();
  assert.equal(reader.window.Mvu, current);
  replacement.bridge.close();
  assert.equal(reader.window.Mvu, undefined);
  reader.bridge.close();
});

test('accepts the upstream parent.Mvu assignment and observes its removal', async () => {
  const parent = {document: {}};
  const reader = fixture(parent);
  const waiting = reader.window.waitGlobalInitialized('Mvu');
  await Promise.resolve();
  const mvu = {getMvuData() { return {stat_data: {score: 42}}; }};
  parent.Mvu = mvu;
  await waiting;
  assert.equal(reader.window.Mvu, mvu);
  delete parent.Mvu;
  assert.equal(reader.window.Mvu, undefined);
  reader.bridge.close();
});

test('keeps a shared dependency when one frame closes', async () => {
  const parent = {document: {}};
  const first = fixture(parent, 'first');
  const second = fixture(parent, 'second');
  const reader = fixture(parent);
  const lodash = () => 'ok';
  const zod = {object() { return 'schema'; }};
  first.window.initializeGlobal('_', lodash);
  first.window.initializeGlobal('z', zod);
  second.window.initializeGlobal('_', lodash);
  second.window.initializeGlobal('z', zod);
  await reader.window.waitGlobalInitialized('_');
  await reader.window.waitGlobalInitialized('z');
  assert.equal(reader.window._, lodash);
  assert.equal(reader.window.z, zod);
  second.bridge.close();
  assert.equal(reader.window._, lodash);
  assert.equal(reader.window.z, zod);
  first.bridge.close();
  assert.equal(reader.window._, undefined);
  assert.equal(reader.window.z, undefined);
  reader.bridge.close();
});

test('another session cannot see globals or receive its initialization', async () => {
  const publisher = fixture();
  const reader = fixture();
  publisher.window.initializeGlobal('Mvu', {real: true});
  await assert.rejects(reader.window.waitGlobalInitialized('Mvu', 5), {code: 'timeout'});
  assert.equal(reader.window.Mvu, undefined);
  publisher.bridge.close();
  reader.bridge.close();
});

test('closing a waiting frame rejects once and does not bind a late publication', async () => {
  const parent = {document: {}};
  const publisher = fixture(parent);
  const reader = fixture(parent);
  const waiting = reader.window.waitGlobalInitialized('Mvu');
  reader.bridge.close();
  await assert.rejects(waiting, {code: 'closed'});
  publisher.window.initializeGlobal('Mvu', {late: true});
  assert.equal(reader.window.Mvu, undefined);
  publisher.bridge.close();
});

test('reads Mvu directly on window and attached child frame without calling waitGlobalInitialized', () => {
  const parent = {document: {}};
  const reader = fixture(parent);
  const child = {
    document: {readyState: 'loading', addEventListener() {}, removeEventListener() {}},
    addEventListener() {},
    removeEventListener() {},
  };
  reader.bridge.attachFrame(child);
  assert.equal(reader.window.Mvu, undefined);
  assert.equal(child.Mvu, undefined);
  const mvu = {getMvuData() { return {stat_data: {hp: 100}}; }};
  parent.Mvu = mvu;
  assert.equal(reader.window.Mvu, mvu);
  assert.equal(child.Mvu, mvu);
  assert.equal(child.Mvu.getMvuData().stat_data.hp, 100);
  delete parent.Mvu;
  assert.equal(reader.window.Mvu, undefined);
  assert.equal(child.Mvu, undefined);
  reader.bridge.close();
});

test('invalid names never replace prototype properties', async () => {
  const {window, bridge} = fixture();
  for (const name of ['__proto__', 'prototype', 'constructor', 'invalid.name', '']) {
    assert.throws(() => window.initializeGlobal(name, {}), {code: 'invalid'});
    await assert.rejects(window.waitGlobalInitialized(name), {code: 'invalid'});
  }
  bridge.close();
});
