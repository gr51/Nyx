// 保留酒馆正则脚本原文和全部目标投影；导入默认停用，不把未知 placement 转为可执行目标。
import {isObject, label, bounded, freshId, unique} from './values.js';
const placements = Object.freeze({1: 'userInput', 2: 'aiOutput', 3: 'slashCommand', 5: 'worldInfo', 6: 'reasoning'});
function depth(value) {
  return typeof value === 'number' && Number.isFinite(value) && value >= 0 ? bounded(value, 0, 9999) : null;
}
export function importRegex(root, fallback, {newId = freshId, preserveEnabled = false} = {}) {
  const result = [];
  for (const raw of Array.isArray(root) ? root : [root]) {
    if (!isObject(raw) || typeof raw.findRegex !== 'string' || !raw.findRegex.length || raw.findRegex.includes('\0')
        || (raw.replaceString != null && typeof raw.replaceString !== 'string') || raw.replaceString?.includes('\0')) continue;
    const numbers = Array.isArray(raw.placement) ? raw.placement.filter(Number.isInteger) : [];
    const retired = numbers.includes(0), display = retired || raw.markdownOnly === true, prompt = retired || raw.promptOnly === true;
    const targets = retired && numbers.length === 1 ? ['userInput', 'aiOutput', 'worldInfo']
      : unique(numbers.filter(value => Object.prototype.hasOwnProperty.call(placements, value)).map(value => placements[value]));
    result.push({id: newId('regex'), name: label(raw.scriptName, fallback), revision: 1,
      pattern: raw.findRegex, replacement: raw.replaceString ?? '',
      trim: Array.isArray(raw.trimStrings) ? unique(raw.trimStrings.filter(value => typeof value === 'string' && value.length && !value.includes('\0'))) : [],
      placements: targets, scriptPlacements: targets,
      scriptType: raw.scriptType == null || raw.scriptType === 0 || raw.scriptType === 'GLOBAL' ? 'global'
        : raw.scriptType === 1 || raw.scriptType === 'SCOPED' ? 'scoped'
        : raw.scriptType === 2 || raw.scriptType === 'PRESET' ? 'preset' : 'unknown',
      scriptSource: {document: JSON.stringify(raw), fallbackName: label(null, fallback)},
      scope: display ? prompt ? 'displayAndPrompt' : 'display' : prompt ? 'prompt' : 'message',
      enabled: preserveEnabled ? raw.enabled !== false && raw.disabled !== true : raw.disabled !== true, runOnEdit: raw.runOnEdit === true, literalReplacement: false,
      macros: raw.substituteRegex === 1 || raw.substituteRegex === true ? 'raw' : raw.substituteRegex === 2 ? 'escaped' : 'none',
      minDepth: depth(raw.minDepth), maxDepth: depth(raw.maxDepth)});
  }
  return result;
}
