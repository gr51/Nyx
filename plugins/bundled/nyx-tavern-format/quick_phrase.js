// 将酒馆 QR 集合中的纯文本条目映射为快捷短语，沿用命令和自动执行项的过滤规则。
import {freshId, isObject} from './values.js';

const setFields = new Set([
  'version', 'name', 'qrList', 'disableSend', 'placeBeforeInput', 'injectInput',
  'color', 'onlyBorderColor', 'idIndex',
]);
const triggers = [
  'executeOnStartup', 'executeOnUser', 'executeOnAi', 'executeOnChatChange',
  'executeOnGroupMemberDraft', 'executeOnNewChat', 'executeBeforeGeneration',
];
const replyFields = new Set([
  'id', 'icon', 'showLabel', 'label', 'title', 'message', 'contextList',
  'preventAutoExecute', 'isHidden', 'automationId', ...triggers,
]);
const has = (object, key) => Object.prototype.hasOwnProperty.call(object, key);
const labelControls = /[\x00-\x1f\x7f]/;
const textControls = /[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/;
const unsafeText = /(^|[\r\n|\u2028\u2029])\s*\/|\{\{|\}\}|\{:|:\}|[<>]|```|javascript\s*:|vbscript\s*:/i;

function wellFormed(value) {
  for (let index = 0; index < value.length; index++) {
    const unit = value.charCodeAt(index);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      const next = value.charCodeAt(++index);
      if (!(next >= 0xdc00 && next <= 0xdfff)) return false;
    } else if (unit >= 0xdc00 && unit <= 0xdfff) {
      return false;
    }
  }
  return true;
}

function validReply(value) {
  if (!isObject(value) || Object.keys(value).some(key => !replyFields.has(key)) ||
      triggers.some(key => has(value, key) && value[key] !== false) ||
      (has(value, 'automationId') && value.automationId !== '') ||
      (has(value, 'contextList') && (!Array.isArray(value.contextList) || value.contextList.length))) {
    return false;
  }
  return typeof value.label === 'string' && value.label.trim().length > 0 &&
    !labelControls.test(value.label) && wellFormed(value.label) &&
    typeof value.message === 'string' && value.message.trim().length > 0 &&
    !textControls.test(value.message) && wellFormed(value.message) && !unsafeText.test(value.message);
}

export function importQuickPhrases(root, {newId = freshId} = {}) {
  if (!isObject(root) || root.version !== 2 || typeof root.name !== 'string' ||
      !Array.isArray(root.qrList) || Object.keys(root).some(key => !setFields.has(key))) {
    return null;
  }
  return root.qrList.filter(validReply).map(reply => ({
    id: newId('phrase'), name: reply.label, revision: 1,
    actionName: reply.label, text: reply.message,
  }));
}
