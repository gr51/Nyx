// 在助手插件内解释公开角色文档中的脚本树，统一读取、校验与定位可写脚本。
import {fail, object, text} from './protocol.js';

const maxDocument = 16 * 1024 * 1024;
export const cardFields = value => value?.format === 'nyxcard' ? object(value.card)
  : ['chara_card_v2', 'chara_card_v3'].includes(value?.spec) ? object(value.data) : object(value);
export function helperEntry(document, create = false) {
  const fields = cardFields(document), extensions = fields.extensions ?? (create ? (fields.extensions = {}) : null);
  if (!extensions) return null;
  object(extensions);
  let helper = extensions.tavern_helper;
  if (Array.isArray(helper)) {
    const matches = helper.filter(item => Array.isArray(item) && item[0] === 'scripts');
    if (matches.length > 1 || matches.some(item => item.length !== 2)) fail('invalid');
    if (!matches.length) {
      if (!create) return null;
      const pair = ['scripts', []]; helper.push(pair); return {trees: pair[1], write: trees => { pair[1] = trees; }};
    }
    return {trees: matches[0][1], write: trees => { matches[0][1] = trees; }};
  }
  if (helper == null && create) helper = extensions.tavern_helper = {scripts: []};
  if (!helper) return null;
  object(helper);
  return {trees: helper.scripts ?? [], write: trees => { helper.scripts = trees; }};
}
export function flatten(trees, inherited = true, result = [], ids = new Set(), folder = false) {
  if (!Array.isArray(trees) || trees.length > 256) fail('invalid');
  for (const entry of trees) {
    object(entry); text(entry.id, 128, false); text(entry.name, 65536);
    if (typeof entry.enabled !== 'boolean' || ids.has(entry.id) || ids.size >= 256) fail('invalid');
    ids.add(entry.id);
    if (entry.type === 'folder' && !folder) flatten(entry.scripts, inherited && entry.enabled, result, ids, true);
    else if (entry.type === 'script') {
      text(entry.content, maxDocument);
      if (entry.info != null) text(entry.info, 65536);
      if (entry.button != null) {
        object(entry.button);
        if (typeof entry.button.enabled !== 'boolean' || !Array.isArray(entry.button.buttons) || entry.button.buttons.length > 64) fail('invalid');
        const names = new Set();
        for (const button of entry.button.buttons) {
          object(button); text(button.name, 256, false);
          if (typeof button.visible !== 'boolean' || names.has(button.name)) fail('invalid'); names.add(button.name);
        }
      }
      result.push({...entry, enabled: inherited && entry.enabled});
    } else fail('invalid');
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
