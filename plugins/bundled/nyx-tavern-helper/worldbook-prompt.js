// 在本轮处理器内读取会话世界书并异步注入，清理失败或取消后遗留的一次性片段。
import {activateWorldbook} from './worldbook-engine.js';
import {worldbookDto} from './resources.js';

const prefix = 'tavern-worldbook:';
const enginePositions = new Map([
  ['before_char_defs', 'beforePrompt'], ['after_char_defs', 'afterPrompt'],
  ['before_example_messages', 5], ['after_example_messages', 6],
  ['examplesTop', 5], ['examplesBottom', 6],
]);
const budgetLimit = (value, fallback) => Number.isFinite(value) ? Math.max(0, Math.trunc(value)) : fallback;
const sameTurn = (left, right) => left && right && left.userText === right.userText &&
  left.generationMode === right.generationMode && left.messageCount === right.messageCount;
const positionRank = {beforePrompt: 0, inChat: 1, afterPrompt: 2};
const roleRank = {assistant: 0, user: 1, system: 2};
function perBookSettings(source) {
  const settings = new Map();
  let parsed;
  try { parsed = JSON.parse(source ?? '{}'); } catch (_) { return settings; }
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return settings;
  for (const [key, value] of Object.entries(parsed)) {
    if (!value || typeof value !== 'object' || Array.isArray(value)) continue;
    const overrides = {};
    for (const field of ['scanDepth', 'budget', 'tokenBudget', 'maxRecursionDepth', 'minActivations']) {
      if (Number.isFinite(value[field])) overrides[field] = budgetLimit(value[field], 0);
    }
    if (typeof value.recursive === 'boolean') overrides.recursive = value.recursive;
    if (Object.keys(overrides).length) settings.set(key, overrides);
  }
  return settings;
}
function keyPart(value) {
  const source = String(value), encoded = source.replace(/[^A-Za-z0-9_.:-]/g, character => `_${character.charCodeAt(0).toString(16)}_`);
  let hash = 2166136261;
  for (let index = 0; index < source.length; index++) hash = Math.imul(hash ^ source.charCodeAt(index), 16777619);
  return `${encoded.slice(0, 39)}_${(hash >>> 0).toString(16)}`;
}

async function expandPromptMacros(sdk, text, context) {
  if (typeof sdk.macros?.expand !== 'function') return text;
  let marker = '\u0000tavern-macro:';
  while (text.includes(marker)) marker += ':';
  const names = [];
  const source = text.replace(/\{\{\s*(user|char)\s*\}\}/gi, (macro, name) => {
    const value = context[name.toLowerCase() === 'user' ? 'userName' : 'characterName'];
    names.push(typeof value === 'string' ? value : macro);
    return `${marker}${names.length - 1}\u0000`;
  });
  const expanded = await sdk.macros.expand(source);
  return expanded.replace(new RegExp(`${marker}(\\d+)\u0000`, 'g'), (macro, index) => names[index] ?? macro);
}

function scanHistory(messages, turn) {
  const visible = messages.filter(message => !message.hidden && typeof message.text === 'string' && message.text.length);
  if (turn.generationMode === 'continue') return {messages: visible, userText: null};
  const count = Math.max(0, turn.messageCount - 1);
  if (!count) return {messages: [], userText: turn.userText};
  if (messages.length < 1024) return {messages: visible.slice(0, count), userText: turn.userText};
  const recent = visible.slice();
  if (turn.generationMode === 'regenerate' && recent[recent.length - 1]?.role === 'assistant') recent.pop();
  if (recent[recent.length - 1]?.role === 'user' && recent[recent.length - 1].text === turn.userText) recent.pop();
  return {messages: recent.slice(-count), userText: turn.userText};
}

export function createWorldbookPromptProcessor(sdk, isCurrent, cardId) {
  const ownedKeys = new Set();
  const effects = new Map();
  let effectsCard = null;
  const encoder = new TextEncoder();
  let cachedBookSettings;
  const readBookSettings = async () => {
    let source = null;
    try { source = await sdk.storage.get('worldbook.perBook'); } catch (_) {}
    if (!cachedBookSettings || cachedBookSettings.source !== source) {
      cachedBookSettings = {source, values: perBookSettings(source)};
    }
    return cachedBookSettings;
  };
  let serial = 0;
  let tail = Promise.resolve();
  const enqueue = work => {
    const result = tail.then(work);
    tail = result.catch(() => {});
    return result;
  };
  const clear = async () => {
    for (const key of [...ownedKeys]) {
      try { await sdk.prompt.uninject(key); ownedKeys.delete(key); } catch (_) {}
    }
  };
  return {
    clear() { serial++; return enqueue(clear); },
    process(input, guard, signal) {
      const fragments = Array.isArray(input) ? input : input?.fragments ?? [];
      const currentSerial = ++serial;
      return enqueue(async () => {
        const result = {fragments, unappliedEntryIds: []};
        const check = () => {
          guard?.();
          if (!isCurrent() || currentSerial !== serial || signal?.aborted) throw new Error('stale_context');
        };
        const inserted = [];
        try {
          check();
          await clear();
          check();
          if (ownedKeys.size) return result;
          const [settings, turn, bookSettings] = await Promise.all([
            sdk.settings.read(), sdk.chat.turn(), readBookSettings(),
          ]);
          check();
          if (settings.semanticsTakeover === false || !turn || !cardId()) return result;
          const snapshotPromise = typeof sdk.macros?.expand === 'function' &&
            typeof sdk.conversation?.snapshot === 'function'
              ? sdk.conversation.snapshot().catch(() => null) : Promise.resolve(null);
          let messages = [];
          let selection = {};
          let snapshot = null;
          try { messages = await sdk.chat.readMessages(1024); } catch (_) {}
          try { selection = await sdk.resources.selection(); } catch (_) {}
          try { snapshot = await snapshotPromise; } catch (_) {}
          check();
          if (selection.characterId !== cardId()) return result;
          const context = snapshot?.context ?? {};
          let expandedFragments = fragments;
          if (typeof sdk.macros?.expand === 'function') {
            expandedFragments = [];
            for (const fragment of fragments) {
              expandedFragments.push(await expandPromptMacros(sdk, fragment, context));
              check();
            }
          }
          if (effectsCard !== selection.characterId) { effectsCard = selection.characterId; effects.clear(); }
          const sessionIds = selection.worldbookIds ?? [];
          const ids = [...new Set([
            ...(selection.characterWorldbookId && !sessionIds.includes(selection.characterWorldbookId) ? [selection.characterWorldbookId] : []),
            ...(selection.characterAdditionalWorldbookIds ?? []), ...(selection.defaultWorldbookIds ?? []), ...sessionIds,
          ])];
          const books = [];
          for (const id of ids) {
            const document = await sdk.resources.get('worldbook', id, {scope: 'session'});
            check();
            if (document) books.push({id,
              overrides: bookSettings.values.get(id) ?? bookSettings.values.get(document.content.name),
              entries: worldbookDto(document)
              .filter(entry => typeof entry.content === 'string' && encoder.encode(JSON.stringify(entry.content)).length <= 60 * 1024)
              .map(entry => ({...entry, bookId: id, position: {...entry.position,
                type: enginePositions.get(entry.position.type) ?? entry.position.type}})),
            });
          }
          const history = scanHistory(messages, turn);
          const scanSettings = selection.worldbookSettings?.effective ?? selection.worldbookSettings ?? {};
          const sessionCharacterLimit = Math.min(budgetLimit(scanSettings.characterBudget, 65536), 65536);
          const sessionTokenLimit = Math.min(budgetLimit(scanSettings.tokenBudget, 65536), 65536);
          const defaultCharacterLimit = Math.min(budgetLimit(settings.worldbookBudget, 32768), sessionCharacterLimit);
          const defaultTokenLimit = Math.min(budgetLimit(settings.worldbookTokenBudget, 8192), sessionTokenLimit);
          const hasCharacterOverrides = books.some(book => book.overrides?.budget !== undefined);
          const hasTokenOverrides = books.some(book => book.overrides?.tokenBudget !== undefined);
          const characterLimit = hasCharacterOverrides ? sessionCharacterLimit : defaultCharacterLimit;
          const tokenLimit = hasTokenOverrides ? sessionTokenLimit : defaultTokenLimit;
          const pendingEffects = new Map(effects);
          // sdk.settings 键：semanticsTakeover 默认开启，显式 false 关闭；worldbookScanDepth=2、worldbookBudget=32768（UTF-16 字符）；
          // worldbookRecursive=true、worldbookMaxRecursionDepth=8、worldbookMinActivations=0、worldbookMinActivationsDepthMax=0。
          const activationSettings = {
            scanDepth: settings.worldbookScanDepth ?? scanSettings.scanDepth, budget: 1000000,
            recursive: settings.worldbookRecursive ?? scanSettings.recursive, maxRecursionDepth: settings.worldbookMaxRecursionDepth,
            caseSensitive: settings.worldbookCaseSensitive ?? settings.case_sensitive ?? scanSettings.caseSensitive,
            matchWholeWords: settings.worldbookMatchWholeWords ?? settings.match_whole_words ?? scanSettings.matchWholeWords,
            useGroupScoring: settings.worldbookUseGroupScoring ?? scanSettings.useGroupScoring,
            minimumActivations: settings.worldbookMinActivations ?? settings.min_activations ?? scanSettings.minimumActivations,
            minimumDepthMax: settings.worldbookMinActivationsDepthMax ?? settings.max_depth ?? scanSettings.minimumDepthMax,
            state: pendingEffects, turn: turn.messageCount, seed: Math.random(),
          };
          const configured = books.filter(book => ['scanDepth', 'recursive', 'maxRecursionDepth', 'minActivations']
            .some(field => book.overrides?.[field] !== undefined));
          const configuredIds = new Set(configured.map(book => book.id));
          const groups = configured.length ? [
            {entries: books.filter(book => !configuredIds.has(book.id)).flatMap(book => book.entries)}, ...configured,
          ] : [{entries: books.flatMap(book => book.entries)}];
          const bookOrder = new Map(books.map((book, index) => [book.id, index]));
          const blocks = groups.flatMap(({entries, overrides = {}}) => activateWorldbook(entries, history.messages, history.userText, {
            ...activationSettings,
            scanDepth: overrides.scanDepth ?? activationSettings.scanDepth,
            recursive: overrides.recursive ?? activationSettings.recursive,
            maxRecursionDepth: overrides.maxRecursionDepth ?? activationSettings.maxRecursionDepth,
            minimumActivations: overrides.minActivations ?? activationSettings.minimumActivations,
          })).sort((left, right) => positionRank[left.position] - positionRank[right.position] || right.depth - left.depth ||
            left.order - right.order || (left.position === 'inChat' ? roleRank[left.role] - roleRank[right.role] : 0) ||
            bookOrder.get(left.bookId) - bookOrder.get(right.bookId));
          let usedCharacters = Math.max(0, blocks.length - 1), usedTokens = 0;
          const bookUsage = new Map(books.map(book => [book.id, {
            characterLimit: Math.min(budgetLimit(book.overrides?.budget, defaultCharacterLimit), sessionCharacterLimit),
            tokenLimit: Math.min(budgetLimit(book.overrides?.tokenBudget, defaultTokenLimit), sessionTokenLimit),
            characters: 0, tokens: 0, count: 0,
          }]));
          const measured = [];
          for (const block of blocks) {
            block.text = await expandPromptMacros(sdk, block.text, context);
            check();
            let tokens;
            try { tokens = await sdk.chat.countTokens(block.text); } catch (_) { tokens = Math.ceil(block.text.length / 4); }
            check();
            if (!Number.isFinite(tokens) || tokens < 0) tokens = Math.ceil(block.text.length / 4);
            usedCharacters += block.text.length;
            usedTokens += tokens;
            const usage = bookUsage.get(block.bookId);
            usage.characters += block.text.length + (usage.count++ ? 1 : 0);
            usage.tokens += tokens;
            measured.push({block, tokens});
          }
          const discarded = new Set();
          const discard = ({block, tokens}) => {
            discarded.add(block);
            result.unappliedEntryIds.push(block.entryId);
            usedCharacters -= block.text.length + (discarded.size < blocks.length ? 1 : 0);
            usedTokens -= tokens;
            const usage = bookUsage.get(block.bookId);
            usage.characters -= block.text.length + (--usage.count ? 1 : 0);
            usage.tokens -= tokens;
          };
          const ordered = measured.slice().sort((left, right) => left.block.order - right.block.order);
          for (const item of ordered) {
            const usage = bookUsage.get(item.block.bookId);
            if (hasCharacterOverrides && usage.characters > usage.characterLimit ||
                hasTokenOverrides && usage.tokens > usage.tokenLimit) discard(item);
          }
          for (const item of ordered) {
            if (usedCharacters <= characterLimit && usedTokens <= tokenLimit && blocks.length - discarded.size <= 128) break;
            if (!discarded.has(item.block)) discard(item);
          }
          const [latest, latestBookSettings] = await Promise.all([sdk.resources.selection(), readBookSettings()]);
          check();
          if (JSON.stringify(selection) !== JSON.stringify(latest) || latestBookSettings !== bookSettings) return result;
          const kept = blocks.filter(block => !discarded.has(block));
          for (const block of kept) {
            if (!sameTurn(turn, await sdk.chat.turn())) throw new Error('stale_context');
            check();
            const key = `${prefix}${keyPart(block.bookId)}:${keyPart(block.entryId)}`;
            ownedKeys.add(key);
            inserted.push(key);
            await sdk.prompt.inject({key, content: block.text, position: block.position,
              role: block.position === 'inChat' ? block.role : 'system', depth: block.depth, order: block.order, ephemeral: true});
            check();
          }
          if (!sameTurn(turn, await sdk.chat.turn()) || await readBookSettings() !== bookSettings) throw new Error('stale_context');
          check();
          for (const block of kept) {
            const effectKey = `${block.bookId}:${block.entryId}`;
            if (pendingEffects.has(effectKey)) effects.set(effectKey, pendingEffects.get(effectKey));
          }
          result.fragments = expandedFragments;
        } catch (_) {
          for (const key of inserted) {
            try { await sdk.prompt.uninject(key); ownedKeys.delete(key); } catch (_) {}
          }
        }
        return result;
      });
    },
  };
}
