// 将酒馆全部所有者顺序编译为共享提示词定义和原生顺序组，并保存原文绑定。
import {importRegex} from './regex.js';
import {isObject, label, text, bounded, finite, freshId, validId, unique} from './values.js';const slots = Object.freeze({main: 'main', worldInfoBefore: 'loreBefore', personaDescription: 'persona',
  charDescription: 'description', charPersonality: 'personality', scenario: 'scenario', worldInfoAfter: 'loreAfter',
  dialogueExamples: 'examples', chatHistory: 'history', jailbreak: 'postHistory'});
const triggers = Object.freeze({normal: 'normal', regenerate: 'regenerate', continue: 'continueReply', impersonate: 'impersonate'});
const hasText = slot => slot === null || slot === 'main' || slot === 'postHistory';
const allowsDepth = slot => slot !== 'examples' && slot !== 'history';
const own = (value, key) => Object.prototype.hasOwnProperty.call(value, key);
function validOrders(root) {
  if (!own(root, 'prompt_order')) return [];
  if (!Array.isArray(root.prompt_order)) throw new Error('invalid_preset_order');
  const owners = new Set();
  for (const item of root.prompt_order) {
    if (!isObject(item) || !(typeof item.character_id === 'string' || Number.isSafeInteger(item.character_id))
        || !String(item.character_id).length || String(item.character_id).length > 96
        || owners.has(String(item.character_id)) || !Array.isArray(item.order)) throw new Error('invalid_preset_order');
    owners.add(String(item.character_id));
    for (const entry of item.order) {
      if (!isObject(entry) || typeof entry.identifier !== 'string' || (own(entry, 'enabled') && typeof entry.enabled !== 'boolean')) {
        throw new Error('invalid_preset_order');
      }
    }
  }
  return root.prompt_order;
}
function sampling(root) {
  const zeroNull = value => value === 0 ? null : value;
  const max = root.openai_max_tokens, topK = root.top_k;
  const penalty = key => zeroNull(finite(root[key], -2, 2));
  const sample = {temperature: finite(root.temperature, 0, 2), topP: finite(root.top_p, 0, 1),
    frequencyPenalty: penalty('frequency_penalty'), presencePenalty: penalty('presence_penalty'),
    maxTokens: typeof max === 'number' && Number.isFinite(max) && max >= 1 ? bounded(max, 1, 131072, 1) : null};
  const extra = {};
  if (typeof topK === 'number' && Number.isFinite(topK) && topK >= 1) extra.topK = bounded(topK, 1, 1000, 1);
  const minP = zeroNull(finite(root.min_p, 0, 1)), repetition = finite(root.repetition_penalty, 0, 3);
  if (minP != null) extra.minP = minP;
  if (repetition != null && repetition !== 0 && repetition !== 1) extra.repetitionPenalty = repetition;
  for (const key of ['stopping_strings', 'stop']) {
    if (!Array.isArray(root[key])) continue;
    const values = root[key].filter(item => typeof item === 'string' && item.length).slice(0, 16).map(item => item.slice(0, 200));
    if (values.length) extra.stop = values;
    break;
  }
  if (Number.isSafeInteger(root.seed) && root.seed >= 0 && root.seed <= 0x7fffffff) extra.seed = root.seed;
  return {sample, extra};
}
export function importPreset(root, source, name) {
  if (!isObject(root) || !Array.isArray(root.prompts)) return null;
  const orders = validOrders(root), definitions = new Map(), ambiguous = new Set();
  for (const value of root.prompts) {
    if (!isObject(value) || typeof value.identifier !== 'string') continue;
    if (definitions.has(value.identifier)) ambiguous.add(value.identifier);
    else definitions.set(value.identifier, value);
  }
  const ids = new Set(), compiled = new Map(), promptIdentifiers = {};
  const fresh = () => {
    let value;
    do { value = freshId('prompt'); } while (definitions.has(value) || ids.has(value));
    ids.add(value); return value;
  };
  function prompt(identifier, definition, enabled) {
    if (compiled.has(identifier)) return compiled.get(identifier);
    const slot = own(slots, identifier) ? slots[identifier] : null;
    if (slot === null && (!definition || definition.marker === true)) return null;
    const value = definition ?? {};
    let supported = !ambiguous.has(identifier);
    if (slot === null && value.system_prompt === true) supported = false;
    let modes = [];
    if (value.injection_trigger != null && !(Array.isArray(value.injection_trigger) && value.injection_trigger.length === 0)) {
      modes = Array.isArray(value.injection_trigger) ? unique(value.injection_trigger
        .filter(item => typeof item === 'string' && own(triggers, item)).map(item => triggers[item])) : [];
      if (slot === 'history' || !modes.length) supported = false;
    }
    if (value.injection_position != null && value.injection_position !== 0 && value.injection_position !== 1) supported = false;
    if (value.injection_position === 1 && !allowsDepth(slot)) supported = false;
    for (const [key, max] of [['injection_depth', 999], ['injection_order', 9999]]) {
      if (value[key] != null && (!Number.isInteger(value[key]) || value[key] < 0 || value[key] > max)) supported = false;
    }
    for (const key of ['forbid_overrides', 'marker', 'system_prompt']) {
      if (value[key] != null && typeof value[key] !== 'boolean') supported = false;
    }
    if (value.role != null && !['system', 'user', 'assistant'].includes(value.role)) supported = false;
    if (value.content != null && typeof value.content !== 'string') supported = false;
    if (slot !== null && !hasText(slot) && typeof value.content === 'string' && value.content.length) supported = false;
    if (slot !== null && hasText(slot) && value.marker === true) supported = false;
    if (!supported && slot !== 'history') return null;
    const id = validId(identifier) && !ids.has(identifier) ? (ids.add(identifier), identifier) : fresh();
    const item = {id, name: label(value.name, identifier), slot, role: ['user', 'assistant'].includes(value.role) ? value.role : 'system',
      content: hasText(slot) ? text(value.content) : '', enabled: supported && enabled,
      depth: value.injection_position === 1 && allowsDepth(slot) ? bounded(value.injection_depth, 4, 999) : null,
      order: bounded(value.injection_order, 100, 9999), cardOverride: value.forbid_overrides !== true,
      ...(modes.length ? {generationTriggers: modes} : {})};
    if (slot === 'history' && (!item.enabled || modes.length)) {
      Object.assign(item, {content: '', role: 'system', enabled: true, depth: null, order: 100, cardOverride: true});
      delete item.generationTriggers;
    }
    compiled.set(identifier, item);
    promptIdentifiers[id] = identifier;
    return item;
  }

  function compileOrder(selected) {
    const entries = [], placed = new Set();
    function append(identifier, definition, enabled) {
      if (placed.has(identifier)) return;
      placed.add(identifier);
      const item = prompt(identifier, definition, enabled);
      if (item) entries.push({promptId: item.id, enabled: item.slot === 'history' || enabled});
    }
    for (const entry of selected) {
      append(entry.identifier, definitions.get(entry.identifier), entry.enabled !== false);
    }
    for (const [identifier, definition] of definitions) append(identifier, definition, false);
    if (!entries.some(entry => compiled.get('chatHistory')?.id === entry.promptId)) {
      const synthetic = !compiled.has('chatHistory');
      const item = prompt('chatHistory', null, true);
      if (synthetic) promptIdentifiers[item.id] = null;
      const closing = entries.findIndex(entry => compiled.get('jailbreak')?.id === entry.promptId);
      entries.splice(closing < 0 ? entries.length : closing, 0, {promptId: item.id, enabled: true});
    }
    return entries;
  }
  const shared = ['100001', '100000'].map(owner => orders.findIndex(value => String(value.character_id) === owner))
    .find(index => index >= 0) ?? -1;
  const defaultPromptOrderId = shared < 0 ? 'order-default' : `order-${shared}`;
  const promptOrders = [{id: defaultPromptOrderId, ownerId: shared < 0 ? null : String(orders[shared].character_id),
    entries: compileOrder(shared < 0 ? [] : orders[shared].order)}];
  for (const [index, order] of orders.entries()) {
    if (index !== shared) promptOrders.push({id: `order-${index}`, ownerId: String(order.character_id), entries: compileOrder(order.order)});
  }
  const prompts = [...compiled.values()];
  const {sample, extra} = sampling(root);
  // 预设自带正则：标准 extensions.regex_scripts，以及 SPreset 扩展绑定的正则（状态栏常放在这里）。
  const companions = [];
  const seenScripts = new Set();
  const presetScripts = [
    ...(Array.isArray(root.extensions?.regex_scripts) ? root.extensions.regex_scripts : []),
    ...(Array.isArray(root.extensions?.SPreset?.RegexBinding?.regexes) ? root.extensions.SPreset.RegexBinding.regexes : []),
  ];
  for (const script of presetScripts) {
    if (companions.length >= 256) break;
    if (!script || typeof script !== 'object') continue;
    const rule = importRegex([script], `${name} 的正则`, {preserveEnabled: true})[0];
    if (!rule) continue;
    const key = typeof script.id === 'string' && script.id
      ? `id:${script.id}`
      : `rule:${JSON.stringify({
          name: rule.name,
          findRegex: rule.findRegex,
          replaceString: rule.replaceString,
          trimStrings: rule.trimStrings,
          placement: rule.placement,
          enabled: rule.enabled,
          markdownOnly: rule.markdownOnly,
          promptOnly: rule.promptOnly,
          runOnEdit: rule.runOnEdit,
          substituteRegex: rule.substituteRegex,
          minDepth: rule.minDepth,
          maxDepth: rule.maxDepth,
        })}`;
    if (seenScripts.has(key)) continue;
    seenScripts.add(key);
    companions.push({index: companions.length, document: JSON.stringify(rule)});
  }
  return {id: freshId('preset'), name: label(name, '导入的预设'), revision: 1, prompts, promptOrders,
    defaultPromptOrderId, selectedPromptOrderId: defaultPromptOrderId,
    sampling: sample, ...(Object.keys(extra).length ? {samplingExtra: extra} : {}),
    contextTokens: Number.isInteger(root.openai_max_context) && root.openai_max_context >= 1 && root.openai_max_context <= 2000000
      ? root.openai_max_context : null,
    newChatPrompt: text(root.new_chat_prompt, '[Start a new Chat]'),
    newExampleChatPrompt: text(root.new_example_chat_prompt, '[Example Chat]'),
    squashSystemMessages: root.squash_system_messages === true,
    sourceArchive: {document: source, promptIds: prompts.map(value => value.id), characterId: null,
      bindingVersion: 'generationModes', promptIdentifiers, regexCompanions: companions}};
}
