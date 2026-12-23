// 在助手插件内解释公开角色文档中的脚本树，统一读取、校验与定位可写脚本。
import {isObject, object} from './protocol.js';
export const cardFields = value => {
  if (value?.format === 'nyxcard') return isObject(value.card) ? value.card : {};
  if (['chara_card_v2', 'chara_card_v3'].includes(value?.spec)) return isObject(value.data) ? value.data : {};
  return object(value);
};
export function helperEntry(document, create = false) {
  const fields = cardFields(document), extensions = fields.extensions ?? (create ? (fields.extensions = {}) : null);
  if (!extensions) return null;
  object(extensions);
  let helper = extensions.tavern_helper;
  if (Array.isArray(helper)) {
    const pair = helper.find(item => Array.isArray(item) && item.length === 2 && item[0] === 'scripts');
    if (!pair) {
      if (!create) return null;
      const created = ['scripts', []]; helper.push(created);
      return {trees: created[1], write: trees => { created[1] = trees; }};
    }
    if (!Array.isArray(pair[1])) pair[1] = [];
    return {trees: pair[1], write: trees => { pair[1] = trees; }};
  }
  if (helper == null && create) helper = extensions.tavern_helper = {scripts: []};
  if (!helper) return null;
  object(helper);
  if (!Array.isArray(helper.scripts)) helper.scripts = [];
  return {trees: helper.scripts, write: trees => { helper.scripts = trees; }};
}
export function flatten(trees, inherited = true, result = [], ids = new Set(), folder = false) {
  if (!Array.isArray(trees)) return result;
  for (const entry of trees) {
    if (!entry || typeof entry !== 'object' || Array.isArray(entry) ||
        typeof entry.id !== 'string' || !entry.id || ids.has(entry.id)) continue;
    ids.add(entry.id);
    if (entry.type === 'folder') {
      flatten(entry.scripts, inherited && entry.enabled !== false, result, ids, true);
    } else if (entry.type === 'script') {
      result.push({...entry, enabled: inherited && entry.enabled !== false});
    }
  }
  return result;
}
export function findScript(trees, id) {
  for (const entry of trees) {
    if (entry.type === 'script' && entry.id === id) return entry;
    if (entry.type === 'folder') {
      const result = findScript(entry.scripts, id);
      if (result) return result;
    }
  }
  return null;
}
