// 执行官方 YAML 运行库，验证 MVU 文档解析、跨 iframe 对象、锚点、merge 和错误诊断均使用真实实现。
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const {pathToFileURL} = require('node:url');
const root = path.resolve(__dirname, '../../../../..');
const yamlModule = import(pathToFileURL(path.join(root, 'assets/compatibility/vendor/yaml-2.9.1.js')).href);
const foreign = source => vm.runInNewContext(source);
const plain = value => JSON.parse(JSON.stringify(value));

test('shared YAML accepts other documents’ ordinary nested objects', async () => {
  const yaml = await yamlModule;
  const data = foreign('({stat_data: {user: {age: 22}, phase: "ready"}, flags: [true, null]})');
  assert.deepEqual(yaml.parse(yaml.stringify(data)), plain(data));
  assert.equal(typeof yaml.Document, 'function');
  assert.equal(typeof yaml.parseAllDocuments, 'function');
});

test('MVU parseDocument with merge and toJS returns a real document', async () => {
  const yaml = await yamlModule;
  const doc = yaml.parseDocument('defaults: &d\n  age: 22\n  phase: ready\nstat_data:\n  user:\n    <<: *d\n    age: 23\n', {merge: true});
  assert.ok(doc instanceof yaml.Document);
  assert.deepEqual(doc.errors, []);
  assert.deepEqual(doc.toJS().stat_data.user, {age: 23, phase: 'ready'});
  doc.setIn(['stat_data', 'user', 'age'], 24);
  assert.equal(doc.toJS().stat_data.user.age, 24);
  assert.equal(yaml.parse(doc.toString(), {merge: true}).stat_data.user.age, 24);
});

test('anchors, repeated references, null prototypes, and non-finite numbers survive', async () => {
  const yaml = await yamlModule;
  const data = foreign('(()=>{const item=Object.create(null);item.value=Infinity;const root={item,again:item,missing:undefined};root.self=root;return root;})()');
  const result = yaml.parse(yaml.stringify(data));
  assert.equal(result.item.value, Infinity);
  assert.equal(result.item, result.again);
  assert.equal(result.self, result);
  assert.equal(result.missing, undefined);
  const literal = yaml.stringify({error: 'line one\nline two\n'}, {blockQuote: 'literal'});
  assert.match(literal, /error: \|/);
});

test('malformed documents, duplicate keys and alias limits are not replaced with fake success', async () => {
  const yaml = await yamlModule;
  const doc = yaml.parseDocument('value: [unterminated');
  assert.ok(doc.errors.length > 0);
  assert.throws(() => yaml.parse('value: [unterminated'), /Flow sequence/);
  assert.throws(() => yaml.parse('same: 1\nsame: 2\n'), /unique/);
  const aliases = yaml.parseDocument('item: &a [1]\nagain: [*a, *a]\n');
  assert.throws(() => aliases.toJS({maxAliasCount: 1}), /alias count/);
  assert.equal(yaml.parseAllDocuments('a: 1\n---\nb: 2\n').length, 2);
});

test('custom tags work across documents and prototype-like keys remain literal data', async () => {
  const yaml = await yamlModule;
  const options = {customTags: [{tag: '!upper', resolve: value => value.toUpperCase()}]};
  assert.equal(yaml.parseDocument('label: !upper ready', options).toJS().label, 'READY');
  const original = foreign('JSON.parse(\'{"__proto__":{"polluted":true},"constructor":"literal","key":"value"}\')');
  const result = yaml.parse(yaml.stringify(original));
  assert.equal(Object.hasOwn(result, '__proto__'), true);
  assert.equal(result.__proto__.polluted, true);
  assert.equal(result.constructor, 'literal');
  assert.equal(Object.getPrototypeOf(result), Object.prototype);
});
