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
function keyPart(value) {
  const source = String(value), encoded = source.replace(/[^A-Za-z0-9_.:-]/g, character => `_${character.charCodeAt(0).toString(16)}_`);
  let hash = 2166136261;
  for (let index = 0; index < source.length; index++) hash = Math.imul(hash ^ source.charCodeAt(index), 16777619);
  return `${encoded.slice(0, 39)}_${(hash >>> 0).toString(16)}`;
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
    process({fragments}, guard, signal) {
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
          const [settings, turn] = await Promise.all([sdk.settings.read(), sdk.chat.turn()]);
          check();
          if (settings.semanticsTakeover === false || !turn || !cardId()) return result;
          const [messages, selection] = await Promise.all([sdk.chat.readMessages(1024), sdk.resources.selection()]);
          check();
          if (selection.characterId !== cardId()) return result;
          if (effectsCard !== selection.characterId) { effectsCard = selection.characterId; effects.clear(); }
          const sessionIds = selection.worldbookIds ?? [];
          const ids = [...new Set([
            ...(selection.characterWorldbookId && !sessionIds.includes(selection.characterWorldbookId) ? [selection.characterWorldbookId] : []),
            ...(selection.characterAdditionalWorldbookIds ?? []), ...(selection.defaultWorldbookIds ?? []), ...sessionIds,
          ])];
          const entries = [];
          for (const id of ids) {
            const document = await sdk.resources.get('worldbook', id, {scope: 'session'});
            check();
            if (document) entries.push(...worldbookDto(document)
              .filter(entry => typeof entry.content === 'string' && encoder.encode(JSON.stringify(entry.content)).length <= 60 * 1024)
              .map(entry => ({...entry, bookId: id, position: {...entry.position,
                type: enginePositions.get(entry.position.type) ?? entry.position.type}})));
          }
          const history = scanHistory(messages, turn);
          const scanSettings = selection.worldbookSettings?.effective ?? selection.worldbookSettings ?? {};
          const characterLimit = Math.min(budgetLimit(settings.worldbookBudget, 32768),
            budgetLimit(scanSettings.characterBudget, 65536), 65536);
          const tokenLimit = Math.min(budgetLimit(settings.worldbookTokenBudget, 8192),
            budgetLimit(scanSettings.tokenBudget, 65536), 65536);
          const pendingEffects = new Map(effects);
          // sdk.settings 键：semanticsTakeover 默认开启，显式 false 关闭；worldbookScanDepth=2、worldbookBudget=32768（UTF-16 字符）；
          // worldbookRecursive=true、worldbookMaxRecursionDepth=8、worldbookMinActivations=0、worldbookMinActivationsDepthMax=0。
          const blocks = activateWorldbook(entries, history.messages, history.userText, {
            scanDepth: settings.worldbookScanDepth ?? scanSettings.scanDepth, budget: 1000000,
            recursive: settings.worldbookRecursive ?? scanSettings.recursive, maxRecursionDepth: settings.worldbookMaxRecursionDepth,
            caseSensitive: settings.worldbookCaseSensitive ?? settings.case_sensitive ?? scanSettings.caseSensitive,
            matchWholeWords: settings.worldbookMatchWholeWords ?? settings.match_whole_words ?? scanSettings.matchWholeWords,
            useGroupScoring: settings.worldbookUseGroupScoring ?? scanSettings.useGroupScoring,
            minimumActivations: settings.worldbookMinActivations ?? settings.min_activations ?? scanSettings.minimumActivations,
            minimumDepthMax: settings.worldbookMinActivationsDepthMax ?? settings.max_depth ?? scanSettings.minimumDepthMax,
            state: pendingEffects, turn: turn.messageCount, seed: Math.random(),
          });
          let usedCharacters = Math.max(0, blocks.length - 1), usedTokens = 0;
          const measured = [];
          for (const block of blocks) {
            let tokens;
            try { tokens = await sdk.chat.countTokens(block.text); } catch (_) { tokens = Math.ceil(block.text.length / 4); }
            check();
            if (!Number.isFinite(tokens) || tokens < 0) tokens = Math.ceil(block.text.length / 4);
            usedCharacters += block.text.length;
            usedTokens += tokens;
            measured.push({block, tokens});
          }
          const discarded = new Set();
          for (const {block, tokens} of measured.slice().sort((left, right) => left.block.order - right.block.order)) {
            if (usedCharacters <= characterLimit && usedTokens <= tokenLimit) break;
            discarded.add(block);
            result.unappliedEntryIds.push(block.entryId);
            usedCharacters -= block.text.length + (discarded.size < blocks.length ? 1 : 0);
            usedTokens -= tokens;
          }
          const latest = await sdk.resources.selection();
          check();
          if (JSON.stringify(selection) !== JSON.stringify(latest)) return result;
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
          if (!sameTurn(turn, await sdk.chat.turn())) throw new Error('stale_context');
          check();
          for (const block of kept) {
            const effectKey = `${block.bookId}:${block.entryId}`;
            if (pendingEffects.has(effectKey)) effects.set(effectKey, pendingEffects.get(effectKey));
          }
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
