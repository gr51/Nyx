// 将角色变量、脚本变量存回角色文档，将扩展变量存入插件共享文档；各自维护 CAS 与幂等回执。
import {fail, own, object, keys, text, integer, documentBytes} from './protocol.js';
import {digest, variableValues} from './preset-variables.js';
import {cardFields, helperEntry, flatten, findScript} from './script-documents.js';

const namespace = 'tavern-helper.extensions', metadataKey = 'nyx_variable_state',
  characterMetadataKey = 'nyx_tavern_character_variables', maxReceipts = 256;
const clone = value => JSON.parse(JSON.stringify(value));
const validDigest = value => typeof value === 'string' && /^[a-f0-9]{64}$/.test(value);
const identity = value => {
  text(value, 128, false);
  if (/[\x00-\x1f\x7f]/.test(value)) fail('invalid');
  return value;
};
function readCharacterVariableValues(extensions) {
  let rawValues;
  if (own(extensions, 'tavern_helper')) {
    const helper = extensions.tavern_helper;
    if (helper == null) {
      rawValues = null;
    } else if (Array.isArray(helper)) {
      const matches = helper.filter(item => Array.isArray(item) && item.length === 2 && item[0] === 'variables');
      if (matches.length > 1) fail('invalid');
      rawValues = matches[0]?.[1];
    } else {
      rawValues = object(helper).variables;
    }
  } else {
    rawValues = extensions.TavernHelper_characterScriptVariables;
  }
  return variableValues(rawValues == null ? {} : rawValues);
}
function writeCharacterVariableValues(extensions, values) {
  const helper = extensions.tavern_helper;
  if (Array.isArray(helper)) {
    const index = helper.findIndex(item => Array.isArray(item) && item.length === 2 && item[0] === 'variables');
    const next = helper.slice();
    if (index < 0) next.push(['variables', values]);
    else next[index] = ['variables', values];
    extensions.tavern_helper = next;
  } else {
    extensions.tavern_helper = {...(helper == null ? {} : object(helper)), variables: values};
  }
}
async function characterScope(characterId, content) {
  const owner = `character:${text(characterId, 256, false)}`;
  const fields = cardFields(content);
  const extensions = fields.extensions == null ? {} : object(fields.extensions);
  const values = readCharacterVariableValues(extensions);
  const metadata = extensions[characterMetadataKey] == null ? {} : object(extensions[characterMetadataKey]);
  if (!Object.keys(metadata).length) return {owner, values, revision: 0, receipts: []};
  const revision = integer(metadata.revision), valuesDigest = await digest(values);
  if (metadata.version !== 1 || typeof metadata.ownerId !== 'string' || !metadata.ownerId.startsWith('character:') ||
      !Array.isArray(metadata.receipts) || metadata.receipts.length > maxReceipts) fail('conflict');
  let previous = -1;
  const seen = new Set();
  for (const receipt of metadata.receipts) {
    object(receipt);
    const expected = integer(receipt.expectedRevision);
    if (!validDigest(receipt.key) || !validDigest(receipt.requestDigest) || !validDigest(receipt.valuesDigest) ||
        seen.has(receipt.key) || expected <= previous || expected >= revision) fail('invalid');
    seen.add(receipt.key); previous = expected;
  }
  if (metadata.ownerId !== owner) return {owner, values, revision: 0, receipts: []};
  if (metadata.valuesDigest !== valuesDigest) {
    return {owner, values, revision: Math.min(revision + 1, Number.MAX_SAFE_INTEGER), receipts: []};
  }
  const last = metadata.receipts.at(-1);
  if (last && (last.expectedRevision !== revision - 1 || last.valuesDigest !== valuesDigest)) fail('invalid');
  return {owner, values, revision, receipts: metadata.receipts};
}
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
    const document = await (context.characterExtensions ?? context.characterDocument)('current');
    const scripts = flatten(document?.content ? helperEntry(document.content)?.trees ?? [] : []);
    const entries = [];
    let character = null;
    if (document?.content) {
      character = await characterScope(document.characterId, document.content);
    }
    for (const script of scripts) {
      const scope = await scriptScope(document.characterId, script);
      entries.push([`script:${script.id}`, scope]);
    }
    const rows = await context.document('sharedDocuments.list', {namespace});
    if (!Array.isArray(rows)) fail('invalid_response');
    const ids = new Set();
    for (const row of rows) {
      object(row); identity(row.id);
      if (ids.has(row.id)) fail('invalid_response'); ids.add(row.id);
      entries.push([`extension:${row.id}`, {owner: `extension:${row.id}`,
        revision: integer(row.revision), values: variableValues(row.values)}]);
    }
    check(context);
    return {document, character, entries};
  };
  const snapshot = async (context, base) => {
    check(context);
    const before = base ?? object(await context.document('conversation.snapshot'));
    const data = await read(context);
    if (data.document && data.document.characterId !== before.context?.characterId) fail('conflict');
    const result = {
      ...before,
      variables: {...(before.variables ?? {})},
      scopeRevisions: {...(before.scopeRevisions ?? {})},
      scopeOwners: {...(before.scopeOwners ?? {})},
    };
    for (const collection of ['variables', 'scopeRevisions', 'scopeOwners']) {
      for (const key of Object.keys(result[collection])) if (/^(script|extension):/.test(key)) delete result[collection][key];
    }
    if (data.character) {
      result.variables.character = data.character.values;
      result.scopeRevisions.character = data.character.revision;
      result.scopeOwners.character = data.character.owner;
    }
    for (const [key, scope] of data.entries) {
      result.variables[key] = scope.values;
      result.scopeRevisions[key] = scope.revision;
      result.scopeOwners[key] = scope.owner;
    }
    const trees = data.document?.content ? helperEntry(data.document.content)?.trees ?? [] : [];
    result.scriptTrees = {character: trees};
    check(context);
    return result;
  };
  const commit = async (context, args) => {
    check(context);
    const change = object(args.change);
    if (change.type !== 'variables.replace' || !['character', 'script', 'extension'].includes(change.scope)) fail('invalid');
    const expectedRevision = integer(args.expectedRevision), expected = integer(change.expectedScopeRevision);
    const operationId = text(args.operationId, 128, false), owner = text(change.expectedScopeOwner, 512, false);
    const values = variableValues(change.values);
    const before = object(await context.document('conversation.snapshot'));
    if (before.revision !== expectedRevision) fail('conflict');
    if (change.scope === 'character') {
      keys(change, ['type', 'scope', 'values', 'expectedScopeRevision', 'expectedScopeOwner']);
      const requestDigest = await digest({expectedRevision, change: {...change, values}});
      const document = await context.characterDocument('current');
      if (!document?.content) fail('not_found');
      const scope = await characterScope(document.characterId, document.content);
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
      const next = clone(document.content);
      const fields = cardFields(next);
      const extensions = fields.extensions == null ? (fields.extensions = {}) : object(fields.extensions);
      writeCharacterVariableValues(extensions, values);
      extensions[characterMetadataKey] = {version: 1, ownerId: owner, revision: expected + 1, valuesDigest,
        receipts: [...scope.receipts.slice(-(maxReceipts - 1)), {key, requestDigest, valuesDigest, expectedRevision: expected}]};
      await context.document('characters.documents.replace', {characterId: document.characterId,
        contentBytes: documentBytes(next), expectedBytes: documentBytes(document.content), expectedSessionRevision: expectedRevision});
      context.invalidateCharacterDocuments();
      check(context);
      return {ok: true, replay: false, scopeRevision: expected + 1};
    }
    keys(change, ['type', 'scope', 'scopeId', 'values', 'expectedScopeRevision', 'expectedScopeOwner']);
    const id = identity(change.scopeId);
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
