// 通过当前请求公共 SDK 分发资源 CRUD、绑定与完整镜像，所有读改写携带 owner CAS。
import {fail, own, object, keys, text, integer, documentBytes} from './protocol.js';
import {helperEntry} from './script-documents.js';
import {prepareScriptVariables} from './scoped-variables.js';
import {characterDto, characterInput, characterPortraitBytes, characterFields, personaDto, personaInput, resolvePersonaAvatar, presetDto, presetInput,
  worldbookDto, worldbookInput, regexDto, regexFromSource, regexToSource, regexInput,
  resourceByName, resourceExpected, assertExpected} from './resources.js';

const clone = value => JSON.parse(JSON.stringify(value));
const scopeOf = args => {
  const scope = args.scope ?? args.expected?.scope ?? 'session';
  if (!['session', 'global'].includes(scope)) fail('invalid');
  return scope;
};
const array = (value, max = 1000) => { if (!Array.isArray(value) || value.length > max) fail('invalid'); return value; };
const same = (left, right) => JSON.stringify(left) === JSON.stringify(right);
function digest(value) {
  const source = JSON.stringify(value);
  let first = 2166136261, second = 5381;
  for (let index = 0; index < source.length; index++) {
    const unit = source.charCodeAt(index);
    first = Math.imul(first ^ unit, 16777619); second = Math.imul(second, 33) ^ unit;
  }
  return `${source.length}-${(first >>> 0).toString(36)}-${(second >>> 0).toString(36)}`;
}
function withoutExpected(dto) {
  const result = clone(dto); delete result.expected; delete result.scope;
  return result;
}
async function characterDocument(context, name = 'current', required = true) {
  const rows = await context.document('characters.list');
  let target = name;
  if (name !== 'current') {
    const exact = rows.filter(row => row.id === name), matches = exact.length ? exact : rows.filter(row => row.name === name);
    if (matches.length > 1) fail('conflict');
    if (!matches.length) { if (required) fail('not_found'); return null; }
    target = matches[0].id;
  }
  const result = await context.document('characters.documents.read', {idOrName: text(target, 256, false)});
  if (!result && required) fail('not_found');
  return result;
}
function bindingNames(bindings, selection, worldbooks) {
  const byId = new Map(worldbooks.map(book => [book.id, book.name]));
  const name = id => (id == null ? null : (byId.get(id) ?? null));
  const names = ids => (Array.isArray(ids) ? ids.map(name).filter(Boolean) : []);
  const preferredIds = [];
  const pushId = id => { if (typeof id === 'string' && id && !preferredIds.includes(id)) preferredIds.push(id); };
  pushId(selection.characterWorldbookId);
  for (const id of selection.characterAdditionalWorldbookIds ?? []) pushId(id);
  for (const id of selection.worldbookIds ?? []) pushId(id);
  for (const id of bindings.defaultWorldbookIds ?? []) pushId(id);
  return {catalogRevision: bindings.catalogRevision, global: names(bindings.defaultWorldbookIds),
    characters: Object.fromEntries(Object.entries(bindings.characterWorldbookBindings ?? {}).map(([id, value]) =>
      [id, {primary: name(value?.primaryId), additional: names(value?.additionalIds)}])),
    primary: name(selection.characterWorldbookId), additional: names(selection.characterAdditionalWorldbookIds),
    chat: names(selection.worldbookIds), preferredIds};
}
async function resourceSnapshot(context, args) {
  keys(args, ['revisionToken']);
  // 会话资源在读取过程中可能被写入推进修订；整次重读直到拿到一致视图。
  for (let attempt = 1; ; attempt++) {
    try { return await resourceSnapshotOnce(context, args); }
    catch (error) {
      const retryable = error?.code === 'conflict' || error?.code === 'resource_conflict' || error?.code === 'invalid_state';
      if (!retryable || attempt >= 5) {
        console.error('[TavernHelper snapshot] code=' + (error?.code ?? '') + ' message=' + (error?.message ?? String(error)));
        throw error;
      }
    }
  }
}
async function mapBatched(items, limit, worker) {
  const results = new Array(items.length);
  for (let start = 0; start < items.length; start += limit) {
    const slice = items.slice(start, start + limit);
    const batch = await Promise.all(slice.map((item, offset) => worker(item, start + offset)));
    for (let offset = 0; offset < batch.length; offset++) results[start + offset] = batch[offset];
  }
  return results;
}
async function resourceSnapshotOnce(context, args) {
  const [session, global, selection, bindings, personaCatalog, currentPersona, characterRows, globalBooks, sessionBooks, active] = await Promise.all([
    context.call('resources.catalog', {scope: 'session'}),
    context.call('resources.catalog', {scope: 'global'}),
    context.document('resources.selection'),
    context.document('resources.bindings'),
    context.document('personas.catalog'),
    context.document('personas.current'),
    context.document('characters.list'),
    context.call('resources.list', {kind: 'worldbook', scope: 'global'}),
    context.call('resources.list', {kind: 'worldbook', scope: 'session'}),
    context.document('resources.currentPreset'),
  ]);
  const currentCharacter = selection.characterId;
  const characters = [], characterVersions = [];
  for (const row of characterRows) {
    context.check();
    const revision = typeof row.documentRevision === 'string' ? row.documentRevision : null;
    let contentDigest, regexes = [];
    if (revision == null) {
      // 没有文档修订的宿主才回读全文；当前宿主用目录行修订判断变化。
      const stored = await context.characterDocument(row.id);
      if (!stored) { console.error('[resourceSnapshot] character doc missing', row.id, row.name); fail('conflict'); }
      contentDigest = await digest(stored.content);
      regexes = (characterFields(stored.content).extensions?.regex_scripts ?? []).map(regexFromSource);
    } else {
      contentDigest = revision;
      // 当前角色的正则随快照提供；使用 'current' 键与变量快照共享同一在途投影读取。
      if (row.id === currentCharacter) {
        const stored = await (context.characterExtensions ?? context.characterDocument)('current');
        if (stored) regexes = (characterFields(stored.content).extensions?.regex_scripts ?? []).map(regexFromSource);
      }
    }
    characters.push({...row, regexes, contentDigest});
    characterVersions.push([row.id, row.name, contentDigest, row.avatarPath]);
  }
  const {sessionRevision: _ignoredSessionRev, ...stableSelection} = selection ?? {};
  const metadata = {session, global, selection: stableSelection, bindings, personaCatalog, currentPersona, currentCharacter,
    characters: characterVersions};
  const revisionToken = digest(metadata);
  if (args.revisionToken === revisionToken) return {unchanged: true, revisionToken};
  // 已有缓存的同类资源（preset/regex）按 (kind, id, revision) 跨 scope 复用，避免同一正则在 session/global 重复拉取。
  const resourceDocCache = context.resourceDocCache;
  const storeCachedDoc = (kind, id, revision, document) => {
    if (!resourceDocCache) return;
    const prefix = `${kind}:${id}:`;
    const key = `${prefix}${revision}`;
    for (const existing of resourceDocCache.keys()) {
      if (existing !== key && existing.startsWith(prefix)) resourceDocCache.delete(existing);
    }
    resourceDocCache.set(key, document);
  };
  const cachedDoc = async (scope, kind, id, revision, expectedCatalogRevision) => {
    const key = `${kind}:${id}:${revision}`;
    const hit = resourceDocCache?.get(key);
    if (hit) {
      return {...hit, catalogRevision: expectedCatalogRevision};
    }
    const document = await context.document('resources.get', {kind, id, scope});
    if (!document || document.catalogRevision !== expectedCatalogRevision || document.content.revision !== revision) {
      return null;
    }
    storeCachedDoc(kind, id, revision, document);
    return document;
  };
  const allBooks = [...globalBooks, ...sessionBooks]
    .filter((row, index, rows) => rows.findIndex(item => item.id === row.id) === index);
  // selection.regexRules 包含宿主全量正则正文，已在下方 result.regexes / globalRegexes 单独提供；
  // 去掉该重复字段可把 initialData 体积砍半，同时保留 selection 其他元数据。
  const {regexRules: _omittedRegexRules, ...lightSelection} = selection ?? {};
  const result = {revisionToken, catalog: {session, global}, selection: lightSelection, bindings: null,
    presets: [], worldbooks: [], regexes: [], globalRegexes: [],
    characters, currentCharacter,
    personas: personaCatalog.items.map(personaDto), persona: personaDto(currentPersona),
    personaRevision: personaCatalog.revision, defaultPersonaId: personaCatalog.defaultPersonaId,
    currentPresetId: null};
  const activePresetId = active?.content?.id ?? null;
  const sessionPresetRows = [];
  for (const row of session.resources) {
    if (row.kind === 'worldbook') {
      result.worldbooks.push({id: row.id, name: row.name,
        expected: {id: row.id, revision: row.revision, catalogRevision: session.catalogRevision, scope: 'session'}});
      continue;
    }
    if (row.kind === 'preset') {
      if (active && row.id === activePresetId) {
        result.presets.push({...presetDto(active), expected: resourceExpected(active)});
      } else {
        sessionPresetRows.push(row);
      }
      continue;
    }
  }
  const fetchDocsMany = async (scope, kind, rows, expectedCatalogRevision) => {
    const out = new Array(rows.length);
    const missing = [];
    for (let i = 0; i < rows.length; i++) {
      const row = rows[i];
      const hit = resourceDocCache?.get(`${kind}:${row.id}:${row.revision}`);
      if (hit) out[i] = {...hit, catalogRevision: expectedCatalogRevision};
      else missing.push({index: i, row});
    }
    if (!missing.length) return out;
    try {
      const batch = await context.document('resources.getMany', {
        kind, scope, ids: missing.map(item => item.row.id),
        // 共享目录也包含角色和预设正则，全局镜像只需要它们的修订信息。
        ...(kind === 'regex' && scope === 'global' ? {contentScriptType: 'global'} : {}),
      });
      const fetched = batch?.items;
      if (!Array.isArray(fetched) || fetched.length !== missing.length) fail('invalid_response');
      for (let i = 0; i < missing.length; i++) {
        const {index, row} = missing[i];
        const document = fetched[i];
        if (!document || document.catalogRevision !== expectedCatalogRevision || document.content.revision !== row.revision) {
          console.error('[resourceSnapshot] batch resource mismatch', scope, kind, row.id,
            expectedCatalogRevision, row.revision);
          fail('conflict');
        }
        if (!document.contentOmitted) storeCachedDoc(kind, row.id, row.revision, document);
        out[index] = document;
      }
      return out;
    } catch (error) {
      if (!['unavailable', 'unsupported', 'invalid_arguments'].includes(error?.code)) throw error;
      const fallback = await mapBatched(missing, 12, async ({row}) => {
        const document = await cachedDoc(scope, kind, row.id, row.revision, expectedCatalogRevision);
        if (!document) {
          console.error('[resourceSnapshot] fallback resource mismatch', scope, kind, row.id,
            expectedCatalogRevision, row.revision);
          fail('conflict');
        }
        return document;
      });
      for (let i = 0; i < missing.length; i++) out[missing[i].index] = fallback[i];
      return out;
    }
  };
  const globalRegexRows = global.resources.filter(item => item.kind === 'regex');
  // 并发批量拉取非当前预设与 global 正则；客户端仅消费 globalRegexes，跳过无用的 session regexes 拉取。
  const [sessionPresetDocs, globalRegexDocs] = await Promise.all([
    fetchDocsMany('session', 'preset', sessionPresetRows, session.catalogRevision),
    fetchDocsMany('global', 'regex', globalRegexRows, global.catalogRevision),
  ]);
  for (const document of sessionPresetDocs) {
    result.presets.push({...presetDto(document), expected: resourceExpected(document)});
  }
  for (const document of globalRegexDocs) {
    if (document.content.scriptType === 'global') result.globalRegexes.push({...regexDto(document), expected: resourceExpected(document)});
  }
  if (active) {
    result.currentPresetId = active.content.id;
    result.currentPreset = {...presetDto(active), expected: resourceExpected(active)};
  } else result.currentPreset = null;
  result.bindings = bindingNames(bindings, selection, allBooks);
  context.check();
  return result;
}
async function resourceWrite(context, kind, args, mode) {
  const scope = scopeOf(args), name = text(args.name, 256, false);
  const existing = kind === 'preset' && name === 'in_use'
    ? await context.document('resources.currentPreset') : await resourceByName(context, kind, name, scope, false);
  if (existing && mode === 'create') return {created: false};
  if (!existing && mode === 'update') fail('not_found');
  if (name === 'in_use' && !existing) fail('not_found');
  let content;
  if (existing) {
    try { assertExpected(existing, args.expected); } catch (error) {
      if (error?.code === 'conflict') console.error('[TavernHelper cas] pre name=' + name + ' scope=' + scope +
        ' expected=' + JSON.stringify(args.expected) + ' existing=' + JSON.stringify({id: existing.content.id,
          revision: existing.content.revision, catalogRevision: existing.catalogRevision, scope: existing.scope}));
      throw error;
    }
  }
  if (kind === 'preset') content = presetInput(object(args.preset ?? {}), existing?.content);
  else content = {entries: worldbookInput(array(args.entries ?? []), existing?.content)};
  if (!existing) {
    const catalog = await context.call('resources.catalog', {scope});
    if (catalog.catalogRevision !== integer(args.expectedCatalogRevision)) fail('conflict');
    await context.document('resources.create', {kind, scope, contentBytes: documentBytes({...content, name}),
      expectedCatalogRevision: catalog.catalogRevision});
    return {created: true};
  }
  try {
    await context.document('resources.update', {kind, scope, id: existing.content.id,
      contentBytes: documentBytes(content), expectedRevision: args.expected.revision,
      expectedCatalogRevision: args.expected.catalogRevision});
  } catch (error) {
    if (error?.code === 'conflict') console.error('[TavernHelper cas] update name=' + name + ' scope=' + scope +
      ' id=' + existing.content.id + ' expectedRevision=' + args.expected.revision +
      ' expectedCatalogRevision=' + args.expected.catalogRevision + ' existingCatalogRevision=' + existing.catalogRevision);
    throw error;
  }
  return {created: false};
}
async function deleteResource(context, kind, args) {
  if (kind === 'preset' && args.name === 'in_use') fail('invalid');
  const scope = scopeOf(args), document = await resourceByName(context, kind, text(args.name, 256, false), scope, false);
  if (!document) return false;
  assertExpected(document, args.expected);
  await context.call('resources.delete', {kind, scope, id: document.content.id,
    expectedRevision: args.expected.revision, expectedCatalogRevision: args.expected.catalogRevision});
  return true;
}
async function worldbookBindings(context, args, type) {
  const names = array(args.names ?? [], 128);
  if (new Set(names).size !== names.length) fail('invalid');
  const scope = type === 'chat' ? 'session' : 'global';
  const ids = [];
  for (const name of names) ids.push((await resourceByName(context, 'worldbook', text(name, 256, false), scope)).content.id);
  if (type === 'chat') {
    const selection = await context.document('resources.selection');
    if (selection.sessionRevision !== integer(args.expectedSessionRevision)) fail('conflict');
    await context.call('resources.setSelection', {contentBytes: documentBytes({worldbookIds: ids}),
      expectedSessionRevision: selection.sessionRevision});
  } else if (type === 'global') {
    await context.call('resources.setGlobalBindings', {ids, expectedCatalogRevision: integer(args.expectedCatalogRevision)});
  } else {
    const document = await characterDocument(context, args.character ?? 'current');
    let primaryId = null;
    if (args.primary != null) primaryId = (await resourceByName(context, 'worldbook', text(args.primary, 256, false), 'global')).content.id;
    await context.call('resources.setCharacterBindings', {characterId: document.characterId,
      primaryId, additionalIds: ids, expectedCatalogRevision: integer(args.expectedCatalogRevision)});
  }
  return null;
}
async function characterWrite(context, args, mode) {
  const name = text(args.name, 256, false), dto = object(args.character ?? {});
  let stored = await characterDocument(context, name, false);
  if (stored && mode === 'create') return {created: false};
  if (!stored && mode === 'update') fail('not_found');
  let existingAvatarPath = null;
  if (stored) {
    const summary = await context.document('characters.get', {idOrName: stored.characterId});
    existingAvatarPath = summary?.avatarPath ?? null;
  }
  const portraitBytes = characterPortraitBytes(stored?.content ?? null, dto, {avatarPath: existingAvatarPath});
  if (own(dto, 'worldbook')) {
    const bindings = await context.document('resources.bindings');
    const rows = await context.call('resources.list', {kind: 'worldbook', scope: 'global'});
    const currentId = stored ? bindings.characterWorldbookBindings[stored.characterId]?.primaryId ?? null : null;
    const currentName = rows.find(row => row.id === currentId)?.name ?? null;
    // 正文和绑定分属不同 CAS owner，单次角色替换不能伪装跨 owner 原子提交。
    if ((dto.worldbook ?? null) !== currentName) fail('unavailable');
  }
  if (!stored) {
    if (name === 'current') fail('invalid');
    const draft = characterInput({format: 'nyxcard', version: 1, card: {name}}, dto);
    const fields = characterFields(draft);
    const receipt = await context.document('characters.create', {name,
      character: {description: fields.description ?? '', personality: fields.personality ?? '', scenario: fields.scenario ?? '',
        first_messages: [fields.first_mes ?? '']}});
    if (receipt.created !== true) return {created: false};
    stored = await characterDocument(context, receipt.id);
    const next = characterInput(stored.content, dto);
    const settings = helperEntry(next);
    if (settings) await prepareScriptVariables(stored.characterId, helperEntry(stored.content)?.trees ?? [], settings.trees);
    await context.document('characters.documents.replace', {characterId: stored.characterId,
      contentBytes: documentBytes(next), expectedBytes: documentBytes(stored.content),
      ...(portraitBytes ? {portraitBytes} : {})});
    return {created: true, id: stored.characterId};
  }
  const expected = object(args.expected);
  if (expected.characterId !== stored.characterId || !same(expected.content, stored.content)) fail('conflict');
  const next = characterInput(stored.content, dto, {avatarPath: existingAvatarPath});
  const settings = helperEntry(next);
  if (settings) await prepareScriptVariables(stored.characterId, helperEntry(stored.content)?.trees ?? [], settings.trees);
  await context.document('characters.documents.replace', {characterId: stored.characterId,
    contentBytes: documentBytes(next), expectedBytes: documentBytes(expected.content),
    ...(portraitBytes ? {portraitBytes} : {})});
  return {created: false, id: stored.characterId};
}
async function personaWrite(context, args, mode) {
  const catalog = await context.document('personas.catalog');
  if (catalog.revision !== integer(args.expectedRevision)) fail('conflict');
  let name = text(args.name, 256, false);
  if (name === 'current') {
    const current = await context.document('personas.current');
    if (!current) fail('not_found');
    name = current.id;
  }
  const exact = catalog.items.filter(row => row.id === name || row.avatarId === name);
  const matches = exact.length ? exact : catalog.items.filter(row => row.name === name);
  if (matches.length > 1) fail('conflict');
  const existing = matches[0];
  if (existing && mode === 'create') return {created: false};
  if (!existing && mode === 'update') fail('not_found');
  const rawPersona = object(args.persona ?? {});
  if (existing && rawPersona.id != null && rawPersona.id !== existing.id) fail('invalid');
  if (!existing && rawPersona.id != null) fail('invalid');
  if (existing && rawPersona.is_default === false && existing.isDefault === true) fail('unavailable');
  const resolved = await resolvePersonaAvatar(context, rawPersona, existing ?? null);
  const persona = personaInput(existing?.name ?? name, resolved, existing ?? null);
  await context.document(existing ? 'personas.update' : 'personas.create',
    {persona, ...(existing ? {idOrName: existing.id} : {}), expectedRevision: catalog.revision});
  return {created: !existing};
}
async function regexOperation(context, args, write) {
  const option = object(args.option);
  keys(option, ['type', 'name']);
  if (!['global', 'character', 'preset'].includes(option.type)) fail('invalid');
  if (option.type === 'global') {
    const catalog = await context.call('resources.catalog', {scope: 'global'});
    if (write && integer(object(args.expected).catalogRevision) !== catalog.catalogRevision) fail('conflict');
    const rows = await context.call('resources.list', {kind: 'regex', scope: 'global'}), documents = [];
    const resourceDocCache = context.resourceDocCache;
    const fetched = await mapBatched(rows, 8, async row => {
      const key = `regex:${row.id}:${row.revision}`;
      const hit = resourceDocCache?.get(key);
      if (hit) return {...hit, catalogRevision: catalog.catalogRevision};
      const document = await context.document('resources.get', {kind: 'regex', id: row.id, scope: 'global'});
      if (!document || document.catalogRevision !== catalog.catalogRevision) fail('conflict');
      resourceDocCache?.set(key, document);
      return document;
    });
    for (const document of fetched) {
      if (document.content.scriptType === 'global') documents.push(document);
    }
    if (!write) return {regexes: documents.map(regexDto), expected: {catalogRevision: catalog.catalogRevision}};
    const ids = new Set(), originals = new Map(documents.map(document => [document.content.id, document.content]));
    const items = array(args.regexes, 128).map(dto => {
      if (ids.has(dto.id)) fail('invalid'); ids.add(dto.id);
      const original = originals.get(dto.id), normalized = {...dto};
      delete normalized.scope;
      if (original && same(regexDto({content: original}), normalized)) return clone(original);
      return {...original, ...regexInput(dto, original, 'global'), id: dto.id, revision: original?.revision ?? 0};
    });
    return context.document('resources.replaceCollection', {kind: 'regex', scope: 'global',
      itemsBytes: documentBytes(items), expectedCatalogRevision: catalog.catalogRevision});
  }
  if (option.type === 'character') {
    const stored = await characterDocument(context, option.name ?? 'current');
    const fields = characterFields(stored.content), previous = fields.extensions?.regex_scripts ?? [];
    const expected = {characterId: stored.characterId, content: stored.content};
    if (!write) return {regexes: array(previous, 128).map(regexFromSource), expected};
    if (!same(expected, args.expected)) fail('conflict');
    const next = clone(stored.content), target = characterFields(next);
    const ids = new Set();
    target.extensions = {...target.extensions, regex_scripts: array(args.regexes, 128).map(dto => {
      if (ids.has(dto.id)) fail('invalid'); ids.add(dto.id);
      return regexToSource(dto, previous.find(raw => raw.id === dto.id));
    })};
    await context.document('characters.documents.replace', {characterId: stored.characterId,
      contentBytes: documentBytes(next), expectedBytes: documentBytes(stored.content)});
    return null;
  }
  const name = option.name ?? 'in_use', scope = scopeOf(args);
  const document = name === 'in_use' ? await context.document('resources.currentPreset') : await resourceByName(context, 'preset', name, scope);
  if (!document) fail('not_found');
  const dto = presetDto(document), regexes = dto.extensions.regex_scripts ?? [];
  if (!write) return {regexes: array(regexes, 128).map(regexFromSource), expected: resourceExpected(document)};
  assertExpected(document, args.expected);
  const ids = new Set();
  dto.extensions.regex_scripts = array(args.regexes, 128).map(row => {
    if (ids.has(row.id)) fail('invalid'); ids.add(row.id);
    return regexToSource(row, regexes.find(previous => previous.id === row.id));
  });
  await context.document('resources.update', {kind: 'preset', scope: document.scope, id: document.content.id,
    contentBytes: documentBytes(presetInput(dto, document.content)), expectedRevision: args.expected.revision,
    expectedCatalogRevision: args.expected.catalogRevision});
  return null;
}

export async function resourceOperation(context, envelope, method, args) {
  context.check();
  let value;
  switch (method) {
    case 'resource.snapshot': value = await resourceSnapshot(context, args); break;
    case 'preset.names':
      keys(args, []); value = (await context.call('resources.list', {kind: 'preset', scope: 'session'})).map(row => row.name); break;
    case 'preset.get': {
      keys(args, ['name', 'scope']);
      const document = args.name == null || args.name === 'in_use' ? await context.document('resources.currentPreset')
        : await resourceByName(context, 'preset', args.name, scopeOf(args));
      if (!document) fail('not_found');
      value = {...presetDto(document), expected: resourceExpected(document)}; break;
    }
    case 'preset.create': case 'preset.upsert': case 'preset.replace':
      keys(args, ['name', 'preset', 'expected', 'expectedCatalogRevision', 'scope']);
      value = await resourceWrite(context, 'preset', args, {'preset.create': 'create', 'preset.upsert': 'upsert', 'preset.replace': 'update'}[method]); break;
    case 'preset.delete':
      keys(args, ['name', 'expected', 'scope']); value = await deleteResource(context, 'preset', args); break;
    case 'preset.rename': {
      keys(args, ['name', 'newName', 'expected', 'scope']);
      if (args.name === 'in_use' || args.newName === 'in_use') fail('invalid');
      const scope = scopeOf(args), document = await resourceByName(context, 'preset', args.name, scope, false);
      if (!document) { value = false; break; }
      assertExpected(document, args.expected);
      const name = text(args.newName, 256, false), duplicate = await resourceByName(context, 'preset', name, scope, false);
      if (duplicate && duplicate.content.id !== document.content.id) { value = false; break; }
      await context.document('resources.update', {kind: 'preset', scope, id: document.content.id,
        contentBytes: documentBytes({name}), expectedRevision: args.expected.revision,
        expectedCatalogRevision: args.expected.catalogRevision}); value = true; break;
    }
    case 'preset.session': {
      keys(args, ['name', 'expectedSessionRevision']);
      const document = await resourceByName(context, 'preset', args.name);
      await context.call('resources.setSelection', {contentBytes: documentBytes({presetMode: 'selected', presetId: document.content.id}),
        expectedSessionRevision: integer(args.expectedSessionRevision)}); value = true; break;
    }
    case 'preset.default': {
      keys(args, ['name', 'expectedCatalogRevision']);
      const document = args.name == null ? null : await resourceByName(context, 'preset', args.name, 'global');
      await context.call('resources.setDefaultPreset', {id: document?.content.id ?? null,
        expectedCatalogRevision: integer(args.expectedCatalogRevision)}); value = true; break;
    }
    default: return resourceOtherOperation(context, envelope, method, args);
  }
  context.check();
  return {handled: true, value: value ?? null};
}

async function resourceOtherOperation(context, envelope, method, args) {
  let value;
  switch (method) {
    case 'worldbook.names':
      keys(args, []); value = (await context.call('resources.list', {kind: 'worldbook', scope: 'session'})).map(row => row.name); break;
    case 'worldbook.get': {
      keys(args, ['name', 'scope']);
      const document = await resourceByName(context, 'worldbook', args.name, scopeOf(args));
      value = {id: document.content.id, name: document.content.name, entries: worldbookDto(document), expected: resourceExpected(document)}; break;
    }
    case 'worldbook.create': case 'worldbook.upsert': case 'worldbook.replace':
      keys(args, ['name', 'entries', 'expected', 'expectedCatalogRevision', 'scope']);
      value = await resourceWrite(context, 'worldbook', args, {'worldbook.create': 'create', 'worldbook.upsert': 'upsert', 'worldbook.replace': 'update'}[method]); break;
    case 'worldbook.delete':
      keys(args, ['name', 'expected', 'scope']); value = await deleteResource(context, 'worldbook', args); break;
    case 'worldbook.bindChat':
      keys(args, ['name', 'names', 'expectedSessionRevision']);
      value = await worldbookBindings(context, {...args, names: args.names ?? (args.name == null ? [] : [args.name])}, 'chat'); break;
    case 'worldbook.bindGlobal':
      keys(args, ['names', 'expectedCatalogRevision']); value = await worldbookBindings(context, args, 'global'); break;
    case 'worldbook.bindCharacter':
      keys(args, ['character', 'primary', 'names', 'expectedCatalogRevision']); value = await worldbookBindings(context, args, 'character'); break;
    case 'worldbook.bindings': {
      keys(args, []);
      const bindings = await context.document('resources.bindings'), selection = await context.document('resources.selection');
      value = bindingNames(bindings, selection, await context.call('resources.list', {kind: 'worldbook', scope: 'session'})); break;
    }
    case 'character.catalog': keys(args, []); value = await context.document('characters.list'); break;
    case 'character.get': {
      keys(args, ['name']); const stored = await characterDocument(context, args.name ?? 'current');
      const summary = await context.document('characters.get', {idOrName: stored.characterId});
      value = {dto: characterDto(stored.content, {avatarPath: summary?.avatarPath ?? null}), expected: {characterId: stored.characterId, content: stored.content}}; break;
    }
    case 'character.create': case 'character.upsert': case 'character.update':
      keys(args, ['name', 'character', 'expected']);
      value = await characterWrite(context, args, {'character.create': 'create', 'character.upsert': 'upsert', 'character.update': 'update'}[method]); break;
    case 'character.delete': {
      keys(args, ['name', 'deleteChats']);
      if (args.deleteChats != null && typeof args.deleteChats !== 'boolean') fail('invalid');
      const stored = await characterDocument(context, args.name, false);
      value = stored ? await context.call('characters.delete', {idOrName: stored.characterId, deleteChats: args.deleteChats === true}) : false; break;
    }
    default: return resourcePersonaOperation(context, method, args);
  }
  context.check();
  return {handled: true, value: value ?? null};
}

async function resourcePersonaOperation(context, method, args) {
  let value;
  switch (method) {
    case 'persona.catalog': {
      keys(args, []); const catalog = await context.document('personas.catalog');
      value = {...catalog, items: catalog.items.map(personaDto)}; break;
    }
    case 'persona.get': {
      keys(args, ['name']); const raw = args.name == null || args.name === 'current' ? await context.document('personas.current')
        : await context.document('personas.get', {idOrName: args.name, scope: 'global'});
      if (!raw) fail('not_found'); value = personaDto(raw); break;
    }
    case 'persona.create': case 'persona.upsert': case 'persona.update':
      keys(args, ['name', 'persona', 'expectedRevision']);
      value = await personaWrite(context, args, {'persona.create': 'create', 'persona.upsert': 'upsert', 'persona.update': 'update'}[method]); break;
    case 'persona.delete':
      keys(args, ['name', 'expectedRevision']); value = await context.call('personas.delete', {idOrName: text(args.name, 256, false), expectedRevision: integer(args.expectedRevision)}); break;
    case 'persona.default':
      keys(args, ['name', 'expectedRevision']); value = personaDto(await context.document('personas.setDefault',
        {idOrName: args.name == null ? null : text(args.name, 256, false), expectedRevision: integer(args.expectedRevision)})); break;
    case 'persona.session':
      keys(args, ['name']); value = personaDto(await context.document('personas.setSession',
        {idOrName: args.name == null ? null : text(args.name, 256, false)})); break;
    case 'regex.get':
      keys(args, ['option', 'scope']); value = await regexOperation(context, args, false); break;
    case 'regex.replace':
      keys(args, ['option', 'regexes', 'expected', 'scope']); value = await regexOperation(context, args, true); break;
    default: return {handled: false};
  }
  context.check();
  return {handled: true, value: value ?? null};
}
