// 在插件内解释角色卡脚本树，元数据更新通过完整公开角色文档 CAS 持久化。
import {fail, object, text, isObject, documentBytes, bounded} from './protocol.js';

function fields(document) {
  if (document.format === 'nyxcard') return object(document.card);
  return object(['chara_card_v2', 'chara_card_v3'].includes(document.spec) ? document.data : document);
}
function helperSettings(document, optional = false) {
  const extensions = fields(document).extensions;
  const extension = extensions == null ? null : object(extensions).tavern_helper;
  if (extension == null && optional) return null;
  if (Array.isArray(extension)) {
    const pairs = extension.filter(item => Array.isArray(item) && item.length === 2 && item[0] === 'scripts');
    if (pairs.length === 0 && optional) return null;
    if (pairs.length !== 1) fail('invalid');
    return {trees: pairs[0][1], write(value) { pairs[0][1] = value; }};
  }
  object(extension);
  return {trees: extension.scripts, write(value) { extension.scripts = value; }};
}
function inventory(trees) {
  if (!Array.isArray(trees)) fail('invalid');
  const ids = new Set(), scripts = [];
  const read = (entry, folder) => {
    object(entry); text(entry.id, 128, false); text(entry.name, 65536);
    if (ids.size >= 256 || ids.has(entry.id) || typeof entry.enabled !== 'boolean') fail('invalid');
    ids.add(entry.id);
    if (entry.type === 'folder' && !folder) {
      if (!Array.isArray(entry.scripts)) fail('invalid');
      entry.scripts.forEach(child => read(child, entry));
    } else if (entry.type === 'script') {
      text(entry.content, 16 * 1024 * 1024);
      if (entry.info != null) text(entry.info, 65536);
      if (entry.data != null) object(entry.data);
      if (entry.export_with != null) {
        object(entry.export_with);
        if (typeof entry.export_with.data !== 'boolean' || typeof entry.export_with.button !== 'boolean') fail('invalid');
      }
      if (entry.button != null) {
        object(entry.button);
        if (typeof entry.button.enabled !== 'boolean' || !Array.isArray(entry.button.buttons) || entry.button.buttons.length > 64) fail('invalid');
        for (const button of entry.button.buttons) {
          object(button); text(button.name, 256, false);
          if (typeof button.visible !== 'boolean') fail('invalid');
        }
      }
      scripts.push({entry, enabled: entry.enabled && (folder?.enabled ?? true)});
    } else fail('unsupported');
  };
  trees.forEach(entry => read(entry, null));
  return scripts;
}

export function backgroundScripts(document) {
  if (!document) return [];
  const settings = helperSettings(document, true);
  if (settings?.trees == null) return [];
  const encoder = new TextEncoder();
  return inventory(settings.trees)
    .filter(script => script.enabled)
    .map(({entry}) => ({
      id: entry.id,
      sourceBytes: encoder.encode(entry.content),
      initialData: entry.data ?? {},
    }));
}

export async function scriptOperation(context, sourceId, method, args) {
  if (typeof sourceId !== 'string' || !sourceId) fail('unsupported');
  const document = await context.document('characters.documents.read', {idOrName: 'current'});
  if (!document || !isObject(document.content)) fail('not_found');
  const settings = helperSettings(document.content), scripts = inventory(settings.trees);
  const script = scripts.find(({entry}) => entry.id === sourceId)?.entry;
  if (!script) fail('not_found');
  if (method === 'script.read') return {id: sourceId, name: script.name, info: script.info ?? '', trees: settings.trees};
  const next = JSON.parse(JSON.stringify(document.content));
  const target = helperSettings(next);
  if (method === 'script.info') {
    inventory(target.trees).find(({entry}) => entry.id === sourceId).entry.info = text(args.info);
  } else if (method === 'script.replace') {
    if (JSON.stringify(args.expected) !== JSON.stringify(settings.trees)) fail('conflict');
    bounded(args.trees);
    inventory(args.trees);
    target.write(args.trees);
  } else fail('unsupported');
  const receipt = method === 'script.info' ? {id: sourceId, info: args.info} : {ok: true};
  bounded(receipt);
  await context.document('characters.documents.replace', {characterId: document.characterId,
    contentBytes: documentBytes(next), expectedBytes: documentBytes(document.content)});
  return receipt;
}
