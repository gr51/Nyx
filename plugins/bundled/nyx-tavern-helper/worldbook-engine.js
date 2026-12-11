// 计算世界书激活、递归和字符预算，输出有序注入块、outlet 分组与跳过原因。
const positions = {before_character_definition: 'beforePrompt', beforeCharacter: 'beforePrompt',
  before: 'beforePrompt', beforePrompt: 'beforePrompt', 0: 'beforePrompt', 2: 'beforePrompt',
  after_character_definition: 'afterPrompt', afterCharacter: 'afterPrompt',
  after: 'afterPrompt', afterPrompt: 'afterPrompt', 1: 'afterPrompt', 3: 'afterPrompt', 5: 'examplesTop', 6: 'examplesBottom',
  at_depth: 'inChat', atDepth: 'inChat', inChat: 'inChat', 4: 'inChat', outlet: 'outlet', 7: 'outlet'};
const logics = {andAny: 'and_any', andAll: 'and_all', notAny: 'not_any', notAll: 'not_all',
  0: 'and_any', 1: 'not_all', 2: 'not_any', 3: 'and_all'};
const rank = {beforePrompt: 0, inChat: 1, afterPrompt: 2, outlet: 3};
const roleRank = {assistant: 0, user: 1, system: 2};
const lookup = (values, key) => Object.prototype.hasOwnProperty.call(values, key) ? values[key] : undefined;
const number = (value, fallback, maximum) => Number.isFinite(value)
  ? Math.max(0, Math.min(maximum, Math.trunc(value))) : fallback;
const inheritedFlag = (value, fallback) => typeof value === 'boolean' ? value : fallback === true;
const keywords = value => Array.isArray(value)
  ? value.filter(item => typeof item === 'string' && item.trim()).map(item => item.trim()) : [];
const escapeRegExp = value => value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const regexKey = key => {
  const match = /^\/(.+)\/([a-z]*)$/i.exec(key);
  if (!match) return null;
  try { return new RegExp(match[1], match[2].replace(/[gy]/g, '')); } catch (_) { return null; }
};
const wholeKey = key => {
  try { return new RegExp(`(?:^|\\W)${escapeRegExp(key)}(?=$|\\W)`); }
  catch (_) { return null; }
};
const keyHit = (entry, key, source) => {
  const regex = regexKey(key);
  if (regex) return regex.test(source.raw);
  const needle = entry.caseSensitive ? key : key.toLowerCase();
  const haystack = entry.caseSensitive ? source.raw : source.lower;
  if (entry.wholeWords && !/\s/.test(key)) {
    const whole = wholeKey(needle);
    if (whole) return whole.test(haystack);
  }
  return haystack.includes(needle);
};

function hash(value) {
  let result = 2166136261;
  for (let index = 0; index < value.length; index++) result = Math.imul(result ^ value.charCodeAt(index), 16777619);
  result ^= result >>> 16;
  result = Math.imul(result, 2246822507);
  result ^= result >>> 13;
  return (result ^ result >>> 16) >>> 0;
}

function normalize(entry, index, settings, skipped) {
  const skip = reason => { skipped.set(index, reason); return null; };
  if (!entry) return skip('invalid_entry');
  if (entry.enabled === false || entry.disable === true) return skip('disabled');
  const strategy = entry.strategy ?? {}, placement = typeof entry.position === 'object' && entry.position
    ? entry.position : {type: entry.position ?? 'before_character_definition'};
  const recursion = entry.recursion ?? {}, extra = entry.extra ?? {};
  if (strategy.type === 'vectorized' || entry.vectorized === true || extra.vectorized === true) return skip('vectorized');
  const constant = strategy.type === 'constant' || entry.constant === true;
  const keys = keywords(strategy.keys ?? entry.keys ?? entry.key);
  if (!constant && !keys.length) return skip('empty_keys');
  const position = lookup(positions, placement.type);
  const text = entry.content;
  if (!position) return skip('unsupported_position');
  if (typeof text !== 'string' || !text.trim()) return skip('invalid_content');
  const outletName = placement.outletName ?? entry.outletName ?? extra.outletName ?? '';
  if (position === 'outlet' && (typeof outletName !== 'string' || !outletName.length)) return skip('missing_outlet_name');
  const secondary = strategy.keys_secondary ?? {};
  const logic = secondary.logic ?? entry.logic ?? entry.selectiveLogic ?? 'and_any';
  const delay = recursion.delay_until ?? (entry.delayUntilRecursion ? entry.delayUntilRecursion : null);
  const group = entry.group ?? extra.group;
  const role = placement.role ?? entry.role ?? 'system';
  return {index, bookId: entry.bookId ?? '', entryId: entry.uid ?? entry.id ?? index, text, position, outletName,
    depth: position === 'inChat' ? number(placement.depth ?? entry.depth, 4, 999) : 0,
    order: number(placement.order ?? entry.order, 100, 99999),
    role: ['system', 'user', 'assistant'].includes(role) ? role : {0: 'system', 1: 'user', 2: 'assistant'}[role] ?? 'system',
    constant, keys,
    secondary: entry.selective === false ? [] : keywords(secondary.keys ?? entry.secondaryKeys ?? entry.keysecondary),
    logic: lookup(logics, logic) ?? String(logic).toLowerCase(),
    scanDepth: number(strategy.scan_depth ?? entry.scanDepth, null, 1000),
    probability: (entry.useProbability ?? extra.useProbability) === false ? 100 : number(entry.probability, 100, 100),
    caseSensitive: inheritedFlag(entry.caseSensitive ?? extra.caseSensitive, settings.caseSensitive ?? settings.case_sensitive),
    wholeWords: inheritedFlag(entry.matchWholeWords ?? extra.matchWholeWords, settings.matchWholeWords ?? settings.match_whole_words),
    sticky: number(entry.effect?.sticky ?? entry.sticky, 0, 10000),
    cooldown: number(entry.effect?.cooldown ?? entry.cooldown, 0, 10000),
    delay: number(entry.effect?.delay ?? entry.delay, 0, 10000),
    groups: typeof group === 'string' ? [...new Set(group.split(',').map(name => name.trim()).filter(Boolean))] : [],
    groupWeight: number(entry.groupWeight ?? extra.groupWeight, 100, 10000),
    groupOverride: (entry.groupOverride ?? extra.groupOverride) === true,
    groupScoring: inheritedFlag(entry.useGroupScoring ?? extra.useGroupScoring, settings.useGroupScoring ?? settings.use_group_scoring),
    preventIncoming: recursion.prevent_incoming ?? entry.excludeRecursion ?? false,
    preventOutgoing: recursion.prevent_outgoing ?? entry.preventRecursion ?? false,
    recursionDelay: delay == null || delay === false ? 0 : Math.max(1, number(delay === true ? 1 : delay, 1, 10000))};
}

function matches(entry, source) {
  if (!entry.keys.some(key => keyHit(entry, key, source))) return false;
  if (!entry.secondary.length) return true;
  const any = entry.secondary.some(key => keyHit(entry, key, source));
  const all = entry.secondary.every(key => keyHit(entry, key, source));
  return {and_any: any, and_all: all, not_any: !any, not_all: !all}[entry.logic] === true;
}

function selectGroups(entries, accepted, sticky, sourceFor, seed, pass) {
  const groups = new Map(), dropped = new Set();
  const taken = new Set(accepted.flatMap(entry => entry.groups));
  const scores = new Map();
  const score = entry => {
    if (!scores.has(entry)) {
      const source = sourceFor(entry);
      const primary = entry.keys.filter(key => keyHit(entry, key, source)).length;
      const secondary = entry.secondary.filter(key => keyHit(entry, key, source)).length;
      scores.set(entry, entry.keys.length ? primary + (entry.logic === 'and_any' ||
        entry.logic === 'and_all' && secondary === entry.secondary.length ? secondary : 0) : 0);
    }
    return scores.get(entry);
  };
  for (const entry of entries) for (const name of entry.groups) {
    if (!groups.has(name)) groups.set(name, []);
    groups.get(name).push(entry);
  }
  for (const [name, group] of groups) {
    let members = group.filter(entry => !dropped.has(entry));
    if (taken.has(name)) { for (const entry of members) dropped.add(entry); continue; }
    if (members.some(sticky)) {
      for (const entry of members) if (!sticky(entry)) dropped.add(entry);
      continue;
    }
    if (members.length < 2) continue;
    if (members.some(entry => entry.groupScoring)) {
      const best = Math.max(...members.map(score));
      for (const entry of members) if (entry.groupScoring && score(entry) < best) dropped.add(entry);
      members = members.filter(entry => !dropped.has(entry));
    }
    if (members.length < 2) continue;
    let winner = members.filter(entry => entry.groupOverride)
      .sort((left, right) => right.order - left.order || left.index - right.index)[0];
    if (!winner) {
      const total = members.reduce((sum, entry) => sum + entry.groupWeight, 0);
      let roll = hash(JSON.stringify([seed, 'group', name, pass])) / 4294967296 * total;
      for (const entry of members) {
        roll -= entry.groupWeight;
        if (roll < 0) { winner = entry; break; }
      }
      winner ??= members[0];
    }
    for (const entry of members) if (entry !== winner) dropped.add(entry);
  }
  return entries.filter(entry => !dropped.has(entry));
}

export function activateWorldbook(entries = [], messages = [], userText = '', settings = {}) {
  const result = Object.assign([], {outlets: Object.create(null), skipped: []});
  if (!Array.isArray(entries) || !entries.length) return result;
  settings = settings ?? {};
  const scanDepth = number(settings.scanDepth, 2, Number.MAX_SAFE_INTEGER);
  const budget = number(settings.budget, Number.MAX_SAFE_INTEGER, Number.MAX_SAFE_INTEGER);
  const maxBlocks = number(settings.maxBlocks, Number.MAX_SAFE_INTEGER, Number.MAX_SAFE_INTEGER);
  const maxDepth = settings.recursive === false ? 0 : number(settings.maxRecursionDepth, 8, 256);
  const minimumActivations = number(settings.minimumActivations ?? settings.minActivations ?? settings.min_activations, 0, Number.MAX_SAFE_INTEGER);
  const minimumDepthMax = number(settings.minimumDepthMax ?? settings.minActivationsDepthMax ?? settings.max_depth, 0, Number.MAX_SAFE_INTEGER);
  const history = (Array.isArray(messages) ? messages : []).filter(message => message && message.hidden !== true)
    .map(message => typeof message === 'string' ? message : message.text ?? message.content ?? message.mes ?? '')
    .filter(message => typeof message === 'string');
  if (typeof userText === 'string') history.push(userText);
  const skipped = new Map(), identities = new Set();
  const candidates = entries.map((entry, index) => normalize(entry, index, settings, skipped)).filter(entry => {
    if (!entry) return false;
    const identity = JSON.stringify([entry.bookId, entry.entryId]);
    if (identities.has(identity)) { skipped.set(entry.index, 'duplicate'); return false; }
    identities.add(identity);
    skipped.set(entry.index, 'max_blocks');
    return true;
  })
    .sort((left, right) => Number(right.constant) - Number(left.constant) || right.order - left.order || left.index - right.index);
  const attempted = new Set(), accepted = [], recursion = [];
  const sources = new Map();
  const seed = settings.seed ?? JSON.stringify(history);
  const effects = settings.state instanceof Map ? settings.state : new Map();
  const messageCount = (Array.isArray(messages) ? messages.length : 0) + (typeof userText === 'string' && userText.length ? 1 : 0);
  const turn = number(settings.turn, messageCount, 1000000000);
  const sticky = entry => {
    const effect = effects.get(`${entry.bookId}:${entry.entryId}`);
    return effect?.stickyUntil > 0 && turn <= effect.stickyUntil;
  };
  const delayLevels = [...new Set(candidates.map(entry => entry.recursionDelay).filter(Boolean))].sort((left, right) => left - right);
  const maximumScanDepth = Math.min(history.length, minimumDepthMax || 1000);
  let used = 0, depth = scanDepth, recursionPasses = 0, delayIndex = 0, pass = 0, recursing = false;
  while (accepted.length < maxBlocks) {
    const additions = [], matching = [];
    pass++;
    sources.clear();
    const sourceFor = entry => {
      const currentDepth = entry.scanDepth ?? depth;
      if (!sources.has(currentDepth)) {
        const raw = currentDepth === 0 ? '' : [...history.slice(-currentDepth), ...(recursing ? recursion : [])].join('\n');
        sources.set(currentDepth, {raw, lower: raw.toLowerCase()});
      }
      return sources.get(currentDepth);
    };
    for (const entry of candidates) {
      if (attempted.has(entry.index)) continue;
      if (turn < entry.delay) { skipped.set(entry.index, 'delay'); continue; }
      const effectKey = `${entry.bookId}:${entry.entryId}`, effect = effects.get(effectKey);
      const stickyActive = sticky(entry);
      if (!stickyActive) {
        if (effect?.cooldownUntil > 0 && turn <= effect.cooldownUntil) { skipped.set(entry.index, 'cooldown'); continue; }
        if (recursing ? entry.preventIncoming || entry.recursionDelay > (delayLevels[delayIndex] ?? 0) : entry.recursionDelay > 0) {
          skipped.set(entry.index, 'recursion'); continue;
        }
        if (!entry.constant && !matches(entry, sourceFor(entry))) { skipped.set(entry.index, 'no_match'); continue; }
      }
      skipped.set(entry.index, 'max_blocks');
      matching.push(entry);
    }
    matching.sort((left, right) => Number(sticky(right)) - Number(sticky(left)));
    const selected = selectGroups(matching, accepted, sticky, sourceFor, seed, pass);
    const selectedIndices = new Set(selected.map(entry => entry.index));
    for (const entry of matching) if (!selectedIndices.has(entry.index)) skipped.set(entry.index, 'group');
    for (const entry of selected) {
      attempted.add(entry.index);
      const stickyActive = sticky(entry);
      if (!stickyActive && hash(JSON.stringify([seed, entry.bookId, entry.entryId, entry.index])) / 4294967296 * 100 >= entry.probability) {
        skipped.set(entry.index, 'probability'); continue;
      }
      const cost = entry.text.length + (accepted.length ? 1 : 0);
      if (used + cost > budget) { skipped.set(entry.index, 'budget'); continue; }
      used += cost;
      accepted.push(entry);
      skipped.delete(entry.index);
      if (!stickyActive && (entry.sticky || entry.cooldown)) effects.set(`${entry.bookId}:${entry.entryId}`, {
        stickyUntil: entry.sticky ? turn + entry.sticky : 0,
        cooldownUntil: entry.cooldown ? turn + entry.cooldown : 0,
      });
      if (!entry.preventOutgoing) additions.push(entry.text);
      if (accepted.length === maxBlocks) break;
    }
    recursion.push(...additions);
    if (recursionPasses < maxDepth && (additions.length || !recursing && recursion.length)) {
      recursionPasses++;
      recursing = true;
      continue;
    }
    if (accepted.length < minimumActivations && depth < maximumScanDepth) {
      depth++;
      recursing = false;
      continue;
    }
    if (recursionPasses < maxDepth && recursion.length && delayIndex + 1 < delayLevels.length) {
      delayIndex++;
      recursionPasses++;
      recursing = true;
      continue;
    }
    break;
  }
  const ordered = accepted.sort((left, right) => rank[left.position] - rank[right.position] || right.depth - left.depth ||
    left.order - right.order || (left.position === 'inChat' ? roleRank[left.role] - roleRank[right.role] : 0) || left.index - right.index);
  for (const {bookId, entryId, text, position, depth, order, role, outletName} of ordered) {
    const block = {bookId, entryId, text, position, depth, order, role};
    if (position === 'outlet') (result.outlets[outletName] ??= []).push(block);
    else result.push(block);
  }
  result.skipped = [...skipped].sort(([left], [right]) => left - right)
    .map(([index, reason]) => ({id: entries[index]?.uid ?? entries[index]?.id ?? index, reason}));
  return result;
}
