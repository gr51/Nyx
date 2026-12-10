// 在助手插件内解释预设变量，以公开资源 CAS 同时持久化变量、修订和幂等回执。
import {fail, own, object, keys, text, integer, documentBytes} from './protocol.js';
import {readPresetJson, canonicalPresetJson, writePresetJson} from './preset-source-json.js';

const metadataKey = 'nyx_tavern_preset_variables';
const sourceDigestFormat = 'source-json';
const maxReceipts = 256;
const digestPattern = /^[a-f0-9]{64}$/;
const clone = value => JSON.parse(JSON.stringify(value));
const validDigest = value => typeof value === 'string' && digestPattern.test(value);
const canonicalJson = value => {
  if (Array.isArray(value)) return `[${value.map(canonicalJson).join(',')}]`;
  if (value !== null && typeof value === 'object') return `{${Object.keys(value).sort()
    .map(key => `${JSON.stringify(key)}:${canonicalJson(value[key])}`).join(',')}}`;
  return JSON.stringify(value);
};
async function digestText(value) {
  const bytes = new TextEncoder().encode(value);
  const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
  return Array.from(hash, byte => byte.toString(16).padStart(2, '0')).join('');
}
export const digest = value => digestText(canonicalJson(value));
export function variableValues(values) {
  object(values);
  let nodes = 0;
  const active = new Set();
  const copy = (value, depth) => {
    if (++nodes > 8192 || depth > 16) fail('limit');
    if (value === null || typeof value === 'boolean') return value;
    if (typeof value === 'string') {
      if (value.length > 65536) fail('limit');
      return value;
    }
    if (typeof value === 'number') {
      if (!Number.isFinite(value)) fail('invalid');
      return value;
    }
    if (!value || typeof value !== 'object' || active.has(value)) fail('invalid');
    active.add(value);
    try {
      if (Array.isArray(value)) {
        if (value.length > 1024) fail('limit');
        return value.map(item => copy(item, depth + 1));
      }
      if (![Object.prototype, null].includes(Object.getPrototypeOf(value))) fail('invalid');
      const names = Object.keys(value).sort();
      if (names.length > 1024) fail('limit');
      const result = {};
      for (const key of names) {
        if (key.length > 256) fail('limit');
        if (!key || ['__proto__', 'prototype', 'constructor'].includes(key) || /[\x00-\x1f\x7f]/.test(key)) fail('invalid');
        result[key] = copy(value[key], depth + 1);
      }
      return result;
    } finally { active.delete(value); }
  };
  const result = copy(values, 0);
  if (documentBytes(result).length > 256 * 1024) fail('limit');
  return result;
}
function presetIdentity(document) {
  object(document);
  if (document.kind !== 'preset' || document.scope !== 'session') fail('invalid_response');
  const content = object(document.content);
  return {id: text(content.id, 512, false), scope: document.scope,
    catalogRevision: integer(document.catalogRevision)};
}
const sameIdentity = (left, right) => left.id === right.id && left.scope === right.scope &&
  left.catalogRevision === right.catalogRevision;
const ownerId = identity => text(`${identity.scope}:preset:${identity.id}`, 512, false);
const sameSelection = (left, right) => left == null || right == null ? left == null && right == null
  : sameIdentity(presetIdentity(left), presetIdentity(right)) && left.content.revision === right.content.revision;
function sourceDocument(document) {
  const source = document.content.stSource;
  if (source == null) return null;
  const raw = object(source).document;
  if (typeof raw !== 'string' || !raw) fail('unavailable');
  try {
    const parsed = readPresetJson(raw);
    object(parsed.root.value);
    return parsed;
  }
  catch (error) { if (error.code) throw error; fail('invalid'); }
}
function helperVariables(helper) {
  if (helper?.value == null) return {values: {}, node: null};
  let node;
  if (helper.elements) {
    const matches = helper.elements.filter(item => Array.isArray(item.value) && item.value[0] === 'variables');
    if (matches.length > 1 || matches.some(item => item.value.length !== 2)) fail('invalid');
    node = matches[0]?.elements[1];
  } else { object(helper.value); node = helper.members.get('variables')?.value; }
  return node?.value == null ? {values: {}, node: null} : {values: object(node.value), node};
}
async function scopeDocument(document) {
  const identity = presetIdentity(document), source = sourceDocument(document);
  if (source === null) return null;
  const extensions = source.root.value.extensions == null ? {} : object(source.root.value.extensions);
  const helper = source.root.members.get('extensions')?.value.members?.get('tavern_helper')?.value;
  const variables = helperVariables(helper), values = variableValues(variables.values), valuesNode = variables.node;
  const revision = integer(document.content.revision);
  const metadata = extensions[metadataKey] == null ? {} : object(extensions[metadataKey]);
  if (!Object.keys(metadata).length) return {identity, source, values, valuesNode, revision, metadata, receipts: []};
  const storedRevision = integer(metadata.revision);
  if (metadata.version !== 1 || metadata.ownerId !== ownerId(identity) ||
      storedRevision > revision || !validDigest(metadata.valuesDigest) ||
      own(metadata, 'valuesDigestFormat') && metadata.valuesDigestFormat !== sourceDigestFormat) fail('invalid');
  // 旧 Dart owner 的 v1 摘要保留 double 与大整数表示，原文数字 token 可重建它。
  if (storedRevision === revision) {
    const storedDigest = valuesNode ? await digestText(canonicalPresetJson(source, valuesNode)) : await digest(values);
    if (metadata.valuesDigest !== storedDigest && (metadata.valuesDigestFormat === sourceDigestFormat ||
        metadata.valuesDigest !== await digest(values))) fail('conflict');
  }
  if (!Array.isArray(metadata.receipts) || metadata.receipts.length > maxReceipts) fail('invalid');
  const identities = new Set();
  let lastRevision = -1;
  for (const raw of metadata.receipts) {
    const row = object(raw), expected = integer(row.expectedRevision);
    if (!validDigest(row.key) || !validDigest(row.requestDigest) || !validDigest(row.valuesDigest) ||
        identities.has(row.key) || expected <= lastRevision || expected >= storedRevision) fail('invalid');
    identities.add(row.key); lastRevision = expected;
  }
  const last = metadata.receipts[metadata.receipts.length - 1];
  if (last && (last.expectedRevision !== storedRevision - 1 || last.valuesDigest !== metadata.valuesDigest)) fail('invalid');
  return {identity, source, values, valuesNode, revision, metadata, receipts: metadata.receipts};
}
function replaceScope(document, scope, values, metadata) {
  const content = clone(document.content), source = scope.source.root.value;
  const extensions = {...(source.extensions ?? {})};
  const helper = extensions.tavern_helper;
  if (Array.isArray(helper)) {
    const index = helper.findIndex(item => Array.isArray(item) && item.length === 2 && item[0] === 'variables');
    const next = helper.slice();
    if (index < 0) next.push(['variables', values]);
    else next[index] = ['variables', values];
    extensions.tavern_helper = next;
  } else extensions.tavern_helper = {...(helper == null ? {} : object(helper)), variables: values};
  extensions[metadataKey] = metadata;
  content.stSource.document = writePresetJson(scope.source, {...source, extensions});
  return content;
}
function snapshotSession(snapshot) {
  object(snapshot); integer(snapshot.revision);
  object(snapshot.variables);
  if (snapshot.scopeRevisions != null) object(snapshot.scopeRevisions);
  if (snapshot.scopeOwners != null) object(snapshot.scopeOwners);
  return text(object(snapshot.context).sessionId, 512, false);
}

export function createPresetVariables() {
  const pins = new Map();
  let closed = false;
  const check = context => { context.check(); if (closed) fail('stale_context'); };
  const snapshot = async (context, before, requiredIdentity) => {
    check(context);
    before ??= await context.document('conversation.snapshot');
    const sessionId = snapshotSession(before);
    const [selection, document] = await Promise.all([
      context.document('resources.selection'),
      context.document('resources.currentPreset'),
    ]);
    const presetCatalogRevision = integer(object(selection).catalogRevision);
    if (selection.sessionId !== sessionId || selection.sessionRevision !== before.revision) fail('conflict');
    const scope = document == null ? null : await scopeDocument(document);
    if (requiredIdentity && (!scope || !sameIdentity(requiredIdentity, scope.identity))) fail('stale_context');
    const [after, selected, selectedAfter] = await Promise.all([
      context.document('conversation.snapshot'),
      context.document('resources.currentPreset'),
      context.document('resources.selection'),
    ]);
    if (snapshotSession(after) !== sessionId || after.revision !== before.revision) fail('conflict');
    if (!sameSelection(document, selected)) fail('conflict');
    if (object(selectedAfter).sessionId !== sessionId || selectedAfter.sessionRevision !== after.revision ||
        selectedAfter.catalogRevision !== presetCatalogRevision) fail('conflict');
    check(context);
    const variables = {...after.variables}, scopeRevisions = {...after.scopeRevisions}, scopeOwners = {...after.scopeOwners};
    delete variables.preset; delete scopeRevisions.preset; delete scopeOwners.preset;
    if (scope) {
      variables.preset = scope.values; scopeRevisions.preset = scope.revision;
      scopeOwners.preset = ownerId(scope.identity);
      pins.set(sessionId, {...scope.identity, presetCatalogRevision});
    } else pins.delete(sessionId);
    return {...after, variables, scopeRevisions, scopeOwners, presetCatalogRevision};
  };
  const commit = async (context, args) => {
    check(context);
    const expectedRevision = integer(args.expectedRevision, 0, Number.MAX_SAFE_INTEGER - 1);
    const operationId = text(args.operationId, 128, false);
    if (/[\x00-\x1f\x7f]/.test(operationId)) fail('invalid');
    const change = keys(args.change, ['type', 'scope', 'values', 'expectedScopeRevision', 'expectedScopeOwner', 'expectedPresetCatalogRevision']);
    if (change.type !== 'variables.replace' || change.scope !== 'preset') fail('invalid');
    if (!own(change, 'expectedScopeRevision') || !own(change, 'expectedScopeOwner') || !own(change, 'expectedPresetCatalogRevision')) fail('conflict');
    const expectedScopeOwner = text(change.expectedScopeOwner, 512, false);
    const expectedPresetCatalogRevision = integer(change.expectedPresetCatalogRevision);
    const expectedScopeRevision = integer(change.expectedScopeRevision), values = variableValues(change.values);
    const info = object(await context.call('host.info'));
    const sessionId = text(info.sessionId, 512, false), pluginId = text(info.pluginId, 512, false);
    if (!validDigest(info.digest)) fail('invalid_response');
    const pin = pins.get(sessionId);
    if (!pin || ownerId(pin) !== expectedScopeOwner) fail('stale_context');
    if (pin.presetCatalogRevision !== expectedPresetCatalogRevision) fail('conflict');
    const before = await context.document('conversation.snapshot');
    if (snapshotSession(before) !== sessionId) fail('stale_context');
    const selection = object(await context.document('resources.selection'));
    if (selection.sessionId !== sessionId || selection.sessionRevision !== before.revision ||
        selection.catalogRevision !== expectedPresetCatalogRevision) fail('conflict');
    const document = await context.document('resources.currentPreset');
    if (document == null) fail('unavailable');
    const scope = await scopeDocument(document);
    if (!scope) fail('unavailable');
    if (ownerId(scope.identity) !== expectedScopeOwner) fail('stale_context');
    const requestDigest = await digest([expectedRevision, change]);
    const key = await digest([pluginId, info.digest, operationId]);
    check(context);
    const previous = scope.receipts.find(receipt => receipt.key === key);
    if (previous) {
      // 请求摘要绑定完整 payload；存储摘要还包含从原文沿用的数字表示。
      if (previous.requestDigest !== requestDigest || previous.expectedRevision !== expectedScopeRevision) fail('invalid');
      const current = await snapshot(context, before, scope.identity);
      return {revision: current.revision, snapshot: current};
    }
    if (!sameIdentity(pin, scope.identity)) fail('stale_context');
    if (before.revision !== expectedRevision || scope.revision !== expectedScopeRevision) fail('conflict');
    if (scope.revision === Number.MAX_SAFE_INTEGER) fail('limit');
    const storedValues = readPresetJson(writePresetJson(scope.source, values, scope.valuesNode));
    const valuesDigest = await digestText(canonicalPresetJson(storedValues));
    const metadata = {...scope.metadata, version: 1, ownerId: ownerId(scope.identity), revision: scope.revision + 1,
      valuesDigestFormat: sourceDigestFormat, valuesDigest, receipts: [...scope.receipts.slice(scope.receipts.length === maxReceipts ? 1 : 0),
        {key, requestDigest, expectedRevision: expectedScopeRevision, valuesDigest}]};
    check(context);
    const saved = await context.document('resources.update', {kind: 'preset', scope: document.scope,
      id: scope.identity.id, contentBytes: documentBytes(replaceScope(document, scope, values, metadata)),
      expectedRevision: scope.revision, expectedCatalogRevision: scope.identity.catalogRevision,
      expectedSessionRevision: expectedRevision});
    check(context);
    const savedIdentity = presetIdentity(saved);
    if (savedIdentity.id !== scope.identity.id || integer(saved.content.revision) <= scope.revision) fail('invalid_response');
    pins.set(sessionId, {...savedIdentity, presetCatalogRevision: expectedPresetCatalogRevision});
    const current = await snapshot(context, undefined, savedIdentity);
    return {revision: current.revision, snapshot: current};
  };
  return {snapshot, commit, dispose() { closed = true; pins.clear(); }};
}
