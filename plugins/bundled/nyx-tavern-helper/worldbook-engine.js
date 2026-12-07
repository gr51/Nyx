// 纯函数计算世界书激活、递归和字符预算，输出带书与条目身份的有序注入块。
const positions = {before_character_definition: 'beforePrompt', beforeCharacter: 'beforePrompt',
  before: 'beforePrompt', beforePrompt: 'beforePrompt', 0: 'beforePrompt', 2: 'beforePrompt',
  after_character_definition: 'afterPrompt', afterCharacter: 'afterPrompt',
  after: 'afterPrompt', afterPrompt: 'afterPrompt', 1: 'afterPrompt', 3: 'afterPrompt',
  at_depth: 'inChat', atDepth: 'inChat', inChat: 'inChat', 4: 'inChat'};
const logics = {andAny: 'and_any', andAll: 'and_all', notAny: 'not_any', notAll: 'not_all',
  0: 'and_any', 1: 'not_all', 2: 'not_any', 3: 'and_all'};
const rank = {beforePrompt: 0, inChat: 1, afterPrompt: 2};
const roleRank = {assistant: 0, user: 1, system: 2};
const lookup = (values, key) => Object.prototype.hasOwnProperty.call(values, key) ? values[key] : undefined;
const number = (value, fallback, maximum) => Number.isFinite(value)
  ? Math.max(0, Math.min(maximum, Math.trunc(value))) : fallback;
const keywords = value => Array.isArray(value)
  ? value.filter(item => typeof item === 'string' && item.trim()).map(item => item.trim().toLowerCase()) : [];

function hash(value) {
  let result = 2166136261;
  for (let index = 0; index < value.length; index++) result = Math.imul(result ^ value.charCodeAt(index), 16777619);
  result ^= result >>> 16;
  result = Math.imul(result, 2246822507);
  result ^= result >>> 13;
  return (result ^ result >>> 16) >>> 0;
}

function normalize(entry, index, scanDepth) {
  if (!entry || entry.enabled === false || entry.disable === true) return null;
  const strategy = entry.strategy ?? {}, placement = typeof entry.position === 'object' && entry.position
    ? entry.position : {type: entry.position ?? 'before_character_definition'};
  const position = lookup(positions, placement.type);
  const text = entry.content;
  if (!position || typeof text !== 'string' || !text.trim() || text.length > 65536 || strategy.type === 'vectorized') return null;
  const secondary = strategy.keys_secondary ?? {};
  const logic = secondary.logic ?? entry.logic ?? entry.selectiveLogic ?? 'and_any';
  const recursion = entry.recursion ?? {};
  const delay = recursion.delay_until ?? (entry.delayUntilRecursion ? entry.delayUntilRecursion : null);
  const role = placement.role ?? entry.role ?? 'system';
  return {index, bookId: entry.bookId ?? '', entryId: entry.uid ?? entry.id ?? index, text, position,
    depth: position === 'inChat' ? number(placement.depth ?? entry.depth, 4, 999) : 0,
    order: number(placement.order ?? entry.order, 100, 99999),
    role: ['system', 'user', 'assistant'].includes(role) ? role : {0: 'system', 1: 'user', 2: 'assistant'}[role] ?? 'system',
    constant: strategy.type === 'constant' || entry.constant === true,
    keys: keywords(strategy.keys ?? entry.keys ?? entry.key),
    secondary: entry.selective === false ? [] : keywords(secondary.keys ?? entry.secondaryKeys ?? entry.keysecondary),
    logic: lookup(logics, logic) ?? String(logic).toLowerCase(),
    scanDepth: number(strategy.scan_depth ?? entry.scanDepth, scanDepth, 1000),
    probability: entry.useProbability === false ? 100 : number(entry.probability, 100, 100),
    preventIncoming: recursion.prevent_incoming ?? entry.excludeRecursion ?? false,
    preventOutgoing: recursion.prevent_outgoing ?? entry.preventRecursion ?? false,
    delay: delay == null || delay === false ? 0 : Math.max(1, number(delay === true ? 1 : delay, 1, 10000))};
}

function matches(entry, source) {
  if (!entry.keys.some(key => source.includes(key))) return false;
  if (!entry.secondary.length) return true;
  const any = entry.secondary.some(key => source.includes(key));
  const all = entry.secondary.every(key => source.includes(key));
  return {and_any: any, and_all: all, not_any: !any, not_all: !all}[entry.logic] === true;
}

export function activateWorldbook(entries = [], messages = [], userText = '', settings = {}) {
  if (!Array.isArray(entries) || !entries.length) return [];
  settings = settings ?? {};
  const scanDepth = number(settings.scanDepth, 2, 1000);
  const budget = number(settings.budget, 32768, 1000000);
  const maxBlocks = number(settings.maxBlocks, 128, 128);
  const maxDepth = settings.recursive === false ? 0 : number(settings.maxRecursionDepth, 8, 32);
  const history = (Array.isArray(messages) ? messages : []).filter(message => message && message.hidden !== true)
    .map(message => typeof message === 'string' ? message : message.text ?? message.content ?? message.mes ?? '')
    .filter(message => typeof message === 'string');
  if (typeof userText === 'string') history.push(userText);
  const candidates = entries.map((entry, index) => normalize(entry, index, scanDepth)).filter(Boolean)
    .sort((left, right) => Number(right.constant) - Number(left.constant) || right.order - left.order || left.index - right.index);
  const attempted = new Set(), accepted = [], recursion = [];
  const sources = new Map();
  const seed = settings.seed ?? JSON.stringify(history);
  let used = 0;
  for (let level = 0; level <= maxDepth && accepted.length < maxBlocks; level++) {
    const additions = [];
    sources.clear();
    for (const entry of candidates) {
      if (attempted.has(entry.index) || entry.delay > level || level > 0 && entry.preventIncoming) continue;
      if (!entry.constant) {
        if (!sources.has(entry.scanDepth)) sources.set(entry.scanDepth, entry.scanDepth === 0
          ? '' : [...history.slice(-entry.scanDepth), ...recursion].join('\n').toLowerCase());
        if (!matches(entry, sources.get(entry.scanDepth))) continue;
      }
      attempted.add(entry.index);
      if (hash(JSON.stringify([seed, entry.bookId, entry.entryId, entry.index])) / 4294967296 * 100 >= entry.probability) continue;
      const cost = entry.text.length + (accepted.length ? 1 : 0);
      if (used + cost > budget) continue;
      used += cost;
      accepted.push(entry);
      if (!entry.preventOutgoing) additions.push(entry.text);
      if (accepted.length === maxBlocks) break;
    }
    recursion.push(...additions);
    if (!additions.length && !candidates.some(entry => !attempted.has(entry.index) && !entry.preventIncoming && entry.delay > level)) break;
  }
  return accepted.sort((left, right) => rank[left.position] - rank[right.position] || right.depth - left.depth ||
    left.order - right.order || (left.position === 'inChat' ? roleRank[left.role] - roleRank[right.role] : 0) || left.index - right.index)
    .map(({bookId, entryId, text, position, depth, order, role}) => ({bookId, entryId, text, position, depth, order, role}));
}
