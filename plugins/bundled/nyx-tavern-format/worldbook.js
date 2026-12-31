// 将酒馆独立世界书的关键词、时序、筛选与原文归档投影为通用目录，不把未知策略放宽成无限制。
import {isObject, label, line, text, bounded, freshId, unique} from './values.js';
const matches = Object.freeze({characterDescription: ['matchCharacterDescription', 'match_character_description'],
  characterPersonality: ['matchCharacterPersonality', 'match_character_personality'],
  characterDepthPrompt: ['matchCharacterDepthPrompt', 'match_character_depth_prompt'],
  scenario: ['matchScenario', 'match_scenario'], creatorNotes: ['matchCreatorNotes', 'match_creator_notes'],
  personaDescription: ['matchPersonaDescription', 'match_persona_description']});
const keys = value => unique((Array.isArray(value) ? value : typeof value === 'string' ? value.split(',') : [])
  .filter(item => typeof item === 'string').map(line).filter(Boolean));
const timing = value => typeof value === 'number' && Number.isFinite(value) && value >= 1 ? bounded(value, 1, 10000, 1) : null;
function characterFilter(raw, extensions) {
  for (const [holder, key] of [[raw, 'characterFilter'], [raw, 'character_filter'], [extensions, 'character_filter'], [extensions, 'characterFilter']]) {
    const value = holder[key];
    if (value == null) continue;
    if (!isObject(value) || !Object.keys(value).length || Object.keys(value).some(name => !['isExclude', 'names', 'tags'].includes(name))
        || ('isExclude' in value && typeof value.isExclude !== 'boolean')) return true;
    const selectors = field => !(field in value) ? [] : Array.isArray(value[field])
      && value[field].every(item => typeof item === 'string' && item.trim().length && !/[\x00-\x1f\x7f]/.test(item)) ? value[field] : null;
    const names = selectors('names'), tags = selectors('tags');
    if (names === null || tags === null) return true;
    return names.length || tags.length ? {isExclude: value.isExclude === true, names, tags} : null;
  }
  return null;
}
function projectEntry(raw, sourceKey, newId) {
  const extensions = isObject(raw.extensions) ? raw.extensions : {};
  const field = (world, card = world) => raw[world] ?? extensions[card];
  const fromCard = !Object.prototype.hasOwnProperty.call(raw, 'key');
  const named = raw.position;
  const number = typeof named === 'number' ? named : extensions.position;
  const external = typeof named === 'number' ? named : extensions.position ?? named;
  let position = 'beforeCharacter';
  if (typeof number === 'number') {
    if (number === 1) position = 'afterCharacter';
    else if (number === 4) position = 'atDepth';
    else if (number === 5) position = 'examplesTop';
    else if (number === 6) position = 'examplesBottom';
  } else if (fromCard && named !== 'before_char') position = 'afterCharacter';
  const externalPosition = external === 2 ? 'beforeAuthorNote' : external === 3 ? 'afterAuthorNote' : external === 7 ? 'outlet'
    : external == null || ['before_char', 'after_char', 0, 1, 4, 5, 6].includes(external) ? null : 'unknown';
  const triggers = field('triggers'), delay = field('delayUntilRecursion', 'delay_until_recursion');
  const rawOutlet = field('outletName', 'outlet_name');
  const bool = value => typeof value === 'boolean' ? value : null;
  const compatibility = {document: JSON.stringify(raw), sourceKey, position: externalPosition,
    recursionDelayLevel: typeof delay === 'number' && Number.isFinite(delay) && delay > 0 ? Math.max(1, Math.min(10000, delay)) : null,
    useProbability: field('useProbability') !== false,
    matchSources: Object.entries(matches).filter(([, names]) => field(...names) === true).map(([key]) => key),
    automationId: line(field('automationId', 'automation_id')), vectorized: field('vectorized') === true,
    useGroupScoring: field('useGroupScoring', 'use_group_scoring') === true,
    characterFilter: characterFilter(raw, extensions), generationTypeFilter: Array.isArray(triggers) ? triggers.length > 0 : triggers != null,
    triggers: Array.isArray(triggers) ? unique(triggers.filter(value => typeof value === 'string' && value.length && !/[\x00-\x1f\x7f]/.test(value))) : [],
    outletName: typeof rawOutlet === 'string' && !/[\x00-\x1f\x7f]/.test(rawOutlet) ? rawOutlet : '', outletNameExact: true};
  return {id: newId('entry'), compatibility, name: line(raw.comment ?? raw.name), keys: keys(raw.key ?? raw.keys),
    secondaryKeys: raw.selective === true ? keys(raw.keysecondary ?? raw.secondary_keys) : [],
    logic: field('selectiveLogic') === 1 ? 'notAll' : field('selectiveLogic') === 2 ? 'notAny'
      : field('selectiveLogic') === 3 ? 'andAll' : 'andAny',
    content: text(raw.content), constant: raw.constant === true,
    enabled: typeof raw.disable === 'boolean' ? !raw.disable : !fromCard || raw.enabled === true,
    order: bounded(raw.order ?? raw.insertion_order, 100, 99999), position,
    depth: bounded(field('depth'), 4, 999), role: field('role') === 1 ? 'user' : field('role') === 2 ? 'assistant' : 'system',
    probability: bounded(field('probability'), 100, 100), caseSensitive: bool(field('caseSensitive', 'case_sensitive')),
    matchWholeWords: bool(field('matchWholeWords', 'match_whole_words')),
    scanDepth: typeof field('scanDepth', 'scan_depth') === 'number' && Number.isFinite(field('scanDepth', 'scan_depth'))
      ? bounded(field('scanDepth', 'scan_depth'), 0, 1000) : null,
    excludeRecursion: field('excludeRecursion', 'exclude_recursion') === true,
    preventRecursion: field('preventRecursion', 'prevent_recursion') === true,
    delayUntilRecursion: delay === true || typeof delay === 'number' && delay > 0,
    sticky: timing(field('sticky')), cooldown: timing(field('cooldown')), delay: timing(field('delay')),
    ignoreBudget: field('ignoreBudget', 'ignore_budget') === true, group: line(field('group')),
    groupOverride: field('groupOverride', 'group_override') === true, groupWeight: bounded(field('groupWeight', 'group_weight'), 100, 10000, 1)};
}
export function importWorldbook(root, name, {newId = freshId} = {}) {
  if (!isObject(root) || ['chara_card_v2', 'chara_card_v3'].includes(root.spec) || root.spec === 'nyx_card') return null;
  const book = root.entries != null ? root : isObject(root.data) && root.data.entries != null ? root.data : null;
  if (!book || !(Array.isArray(book.entries) || isObject(book.entries))) return null;
  const entries = Object.entries(book.entries).filter(([, raw]) => isObject(raw));
  const projectedName = label(book.name, name || '导入的世界书');
  return {id: newId('worldbook'), name: projectedName, revision: 1,
    source: {document: JSON.stringify(root), projectedName},
    entries: entries.map(([key, raw]) => projectEntry(raw, key, newId))};
}
