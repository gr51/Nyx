// 将脚本变量存回角色脚本 data，将扩展变量存入插件共享文档；两者各自维护 CAS 与幂等回执。
import {fail, object, keys, text, integer, documentBytes} from './protocol.js';
import {digest, variableValues} from './preset-variables.js';
import {helperEntry, flatten, findScript} from './script-documents.js';

const namespace = 'tavern-helper.extensions', metadataKey = 'nyx_variable_state', maxReceipts = 256;
const clone = value => JSON.parse(JSON.stringify(value));
const validDigest = value => typeof value === 'string' && /^[a-f0-9]{64}$/.test(value);
const identity = value => {
  text(value, 128, false);
  if (/[\x00-\x1f\x7f]/.test(value)) fail('invalid');
  return value;
};
async function scriptScope(characterId, script) {
  const owner = `script:${text(characterId, 256, false)}:${identity(script.id)}`;
  const values = variableValues(script.data ?? {}), metadata = script[metadataKey] == null ? {} : object(script[metadataKey]);
  if (!Object.keys(metadata).length) return {owner, values, revision: 0, receipts: []};
  const revision = integer(metadata.revision), valuesDigest = await digest(values);
  if (metadata.version !== 1 || typeof metadata.ownerId !== 'string' || !metadata.ownerId.startsWith('script:') ||
      metadata.valuesDigest !== valuesDigest || !Array.isArray(metadata.receipts) || metadata.receipts.length > maxReceipts) fail('conflict');
  let previous = -1;
  const seen = new Set();
  for (const receipt of metadata.receipts) {
    object(receipt);
    const expected = integer(receipt.expectedRevision);
    if (!validDigest(receipt.key) || !validDigest(receipt.requestDigest) || !validDigest(receipt.valuesDigest) ||
        seen.has(receipt.key) || expected <= previous || expected >= revision) fail('invalid');
    seen.add(receipt.key); previous = expected;
  }
  const last = metadata.receipts.at(-1);
  if (last && (last.expectedRevision !== revision - 1 || last.valuesDigest !== valuesDigest)) fail('invalid');
  // 导入到另一张卡片时沿用 data，但不能沿用原角色的修订与幂等身份。
  if (metadata.ownerId !== owner) return {owner, values, revision: 0, receipts: []};
  return {owner, values, revision, receipts: metadata.receipts};
}
export async function prepareScriptVariables(characterId, previous, next) {
  const old = new Map(flatten(previous).map(script => [script.id, script]));
  for (const script of flatten(next)) {
    const target = findScript(next, script.id), stored = old.get(script.id);
    const values = variableValues(script.data ?? {});
    if (!stored) {
      delete target[metadataKey];
      target.data = values;
      continue;
    }
    const before = await scriptScope(characterId, stored), valuesDigest = await digest(values);
    target.data = values;
    if (await digest(before.values) === valuesDigest) {
      if (stored[metadataKey] == null) delete target[metadataKey];
      else target[metadataKey] = clone(stored[metadataKey]);
      continue;
    }
    if (before.revision === Number.MAX_SAFE_INTEGER) fail('limit');
    target[metadataKey] = {version: 1, ownerId: before.owner, revision: before.revision + 1, valuesDigest, receipts: []};
  }
}
export function createScopedVariables() {
  let closed = false;
  const check = context => { context.check(); if (closed) fail('stale_context'); };
  const read = async context => {
    check(context);
    const document = await context.characterDocument('current');
    const scripts = flatten(document?.content ? helperEntry(document.content)?.trees ?? [] : []);
    const entries = [];
    for (const script of scripts) {
      const scope = await scriptScope(document.characterId, script);
      entries.push([`script:${script.id}`, scope]);
    }
    const rows = await context.document('sharedDocuments.list', {namespace});
    if (!Array.isArray(rows) || rows.length > 256) fail('invalid_response');
    const ids = new Set();
    for (const row of rows) {
      object(row); identity(row.id);
      if (ids.has(row.id)) fail('invalid_response'); ids.add(row.id);
      entries.push([`extension:${row.id}`, {owner: `extension:${row.id}`,
        revision: integer(row.revision), values: variableValues(row.values)}]);
    }
    check(context);
    return {document, entries};
  };
  const snapshot = async (context, base) => {
    check(context);
    const before = base ?? object(await context.document('conversation.snapshot'));
    const first = await read(context), second = await read(context);
    const signature = value => value.entries.map(([key, scope]) => [key, scope.owner, scope.revision, scope.values]);
    if (await digest(signature(first)) !== await digest(signature(second))) fail('conflict');
    const [after, selection] = await Promise.all([
      context.document('conversation.snapshot'),
      before.presetCatalogRevision != null
        ? context.document('resources.selection')
        : Promise.resolve(null),
    ]);
    if (object(after).revision !== before.revision || after.context?.sessionId !== before.context?.sessionId ||
        after.context?.characterId !== before.context?.characterId ||
        second.document && second.document.characterId !== before.context?.characterId) fail('conflict');
    if (before.presetCatalogRevision != null) {
      if (object(selection).catalogRevision !== before.presetCatalogRevision || selection.sessionRevision !== before.revision) fail('conflict');
    }
    const result = clone(before);
    for (const collection of ['variables', 'scopeRevisions', 'scopeOwners']) {
      result[collection] ??= {};
      for (const key of Object.keys(result[collection])) if (/^(script|extension):/.test(key)) delete result[collection][key];
    }
    for (const [key, scope] of second.entries) {
      result.variables[key] = scope.values;
      result.scopeRevisions[key] = scope.revision;
      result.scopeOwners[key] = scope.owner;
    }
    const trees = second.document?.content ? helperEntry(second.document.content)?.trees ?? [] : [];
    result.scriptTrees = {character: trees};
    result.scripts = flatten(trees);
    check(context);
    return result;
  };
  const commit = async (context, args) => {
    check(context);
    const change = object(args.change);
    keys(change, ['type', 'scope', 'scopeId', 'values', 'expectedScopeRevision', 'expectedScopeOwner']);
    if (change.type !== 'variables.replace' || !['script', 'extension'].includes(change.scope)) fail('invalid');
    const id = identity(change.scopeId), values = variableValues(change.values);
    const expectedRevision = integer(args.expectedRevision), expected = integer(change.expectedScopeRevision);
    const operationId = text(args.operationId, 128, false), owner = text(change.expectedScopeOwner, 512, false);
    const before = object(await context.document('conversation.snapshot'));
    if (before.revision !== expectedRevision) fail('conflict');
    const requestDigest = await digest({expectedRevision, change: {...change, values}});
    if (change.scope === 'extension') {
      if (owner !== `extension:${id}`) fail('conflict');
      const receipt = await context.document('sharedDocuments.replace', {namespace, id, expectedRevision: expected,
        expectedSessionRevision: expectedRevision, operationId, requestDigest, valuesBytes: documentBytes(values)});
      check(context);
      return {ok: true, replay: receipt.replay === true, scopeRevision: integer(receipt.revision)};
    }
    const document = await context.characterDocument('current');
    if (!document?.content) fail('not_found');
    const settings = helperEntry(document.content), inventory = flatten(settings?.trees ?? []);
    const script = inventory.find(entry => entry.id === id);
    if (!script) fail('not_found');
    const scope = await scriptScope(document.characterId, script);
    if (owner !== scope.owner) fail('conflict');
    const info = object(await context.call('host.info'));
    if (!validDigest(info.digest)) fail('invalid_response');
    const key = await digest([text(info.pluginId, 512, false), info.digest, operationId]), valuesDigest = await digest(values);
    const replay = scope.receipts.find(receipt => receipt.key === key);
    if (replay) {
      if (replay.requestDigest !== requestDigest || replay.valuesDigest !== valuesDigest || replay.expectedRevision !== expected) fail('invalid');
      return {ok: true, replay: true, scopeRevision: scope.revision};
    }
    if (scope.revision !== expected) fail('conflict');
    if (scope.revision === Number.MAX_SAFE_INTEGER) fail('limit');
    const next = clone(document.content), target = findScript(helperEntry(next).trees, id);
    if (!target) fail('not_found');
    target.data = values;
    target[metadataKey] = {version: 1, ownerId: owner, revision: expected + 1, valuesDigest,
      receipts: [...scope.receipts.slice(-(maxReceipts - 1)), {key, requestDigest, valuesDigest, expectedRevision: expected}]};
    await context.document('characters.documents.replace', {characterId: document.characterId,
      contentBytes: documentBytes(next), expectedBytes: documentBytes(document.content), expectedSessionRevision: expectedRevision});
    context.invalidateCharacterDocuments();
    check(context);
    return {ok: true, replay: false, scopeRevision: expected + 1};
  };
  return {snapshot, commit, dispose() { closed = true; }};
}
