// 在插件内解释角色卡脚本树，元数据更新通过完整公开角色文档 CAS 持久化。
import {fail, object, text, isObject, documentBytes, bounded} from './protocol.js';

function fields(document) {
  if (document.format === 'nyxcard') return isObject(document.card) ? document.card : {};
  const target = ['chara_card_v2', 'chara_card_v3'].includes(document.spec) ? document.data : document;
  return isObject(target) ? target : {};
}
function helperSettings(document, optional = false) {
  const extensions = fields(document).extensions;
  const extension = extensions == null ? null : object(extensions).tavern_helper;
  if (extension == null && optional) return null;
  if (Array.isArray(extension)) {
    const pair = extension.find(item => Array.isArray(item) && item.length === 2 && item[0] === 'scripts');
    if (!pair && optional) return null;
    if (!pair) fail('invalid');
    if (!Array.isArray(pair[1])) pair[1] = [];
    return {trees: pair[1], write(value) { pair[1] = value; }};
  }
  object(extension);
  if (!Array.isArray(extension.scripts)) extension.scripts = [];
  return {trees: extension.scripts, write(value) { extension.scripts = value; }};
}
function inventory(trees) {
  const ids = new Set(), scripts = [];
  const read = (entry, folder) => {
    if (!entry || typeof entry !== 'object' || Array.isArray(entry) ||
        typeof entry.id !== 'string' || !entry.id || ids.has(entry.id)) return;
    ids.add(entry.id);
    if (entry.type === 'folder' && !folder) {
      if (Array.isArray(entry.scripts)) entry.scripts.forEach(child => read(child, entry));
      return;
    }
    if (entry.type !== 'script' || typeof entry.content !== 'string') return;
    scripts.push({entry, enabled: entry.enabled !== false && (folder?.enabled !== false)});
  };
  if (Array.isArray(trees)) trees.forEach(entry => read(entry, null));
  return scripts;
}

// 顶层 import/export/await 只能按 ES 模块执行；其余按经典脚本保留非严格模式语义。
const moduleSource = source => /(?:^\s*(?:import|export|await)\b|\bawait\s+import\s*\()/m.test(source);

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
      module: moduleSource(entry.content),
    }));
}

export function scriptButtons(document) {
  if (!document) return [];
  const settings = helperSettings(document, true);
  if (settings?.trees == null) return [];
  const result = [];
  for (const script of inventory(settings.trees)) {
    if (!script.enabled || script.entry.button?.enabled !== true) continue;
    const list = Array.isArray(script.entry.button.buttons) ? script.entry.button.buttons : [];
    for (const button of list) {
      if (!button || typeof button !== 'object' || button.visible !== true) continue;
      const name = typeof button.name === 'string' ? button.name.trim() : '';
      if (!name || name.length > 256) continue;
      result.push({
        scriptId: script.entry.id,
        name: button.name,
        event: `nyx_script_button:${encodeURIComponent(script.entry.id)}:${encodeURIComponent(button.name)}`,
      });
    }
  }
  return result;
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
