// 按宿主修订缓存角色文档；并发读取去重并按 characterId 别名复用，正文变化才重新传输。
import {fail, text} from './protocol.js';

const maxCachedDocuments = 4;
const recheckMs = 3000;

export const extensionDocumentFields = Object.freeze([
  'format',
  'spec',
  'extensions',
  'data.extensions',
  'card.extensions',
]);

export function createCharacterDocuments() {
  const cache = new Map();
  const inflight = new Map();
  const prune = () => {
    while (cache.size > maxCachedDocuments * 2) cache.delete(cache.keys().next().value);
  };
  const keyOf = idOrName => text(idOrName == null ? 'current' : idOrName, 256, false);
  const fieldsTagOf = fields => Array.isArray(fields) && fields.length ? fields.join(',') : '';
  const cacheKeyOf = (key, fieldsTag) => fieldsTag ? `${key}#${fieldsTag}` : key;
  const store = (key, fieldsTag, revision, document) => {
    const entry = {revision, document, checkedAt: Date.now()};
    const fullKey = cacheKeyOf(key, fieldsTag);
    cache.delete(fullKey);
    cache.set(fullKey, entry);
    const charId = document?.characterId;
    if (typeof charId === 'string' && charId && charId !== key) {
      const charCacheKey = cacheKeyOf(charId, fieldsTag);
      cache.delete(charCacheKey);
      cache.set(charCacheKey, entry);
    }
    prune();
    return document;
  };
  const read = (context, idOrName = 'current', fields = null) => {
    const key = keyOf(idOrName);
    const fieldsTag = fieldsTagOf(fields);
    const cacheKey = cacheKeyOf(key, fieldsTag);
    const now = Date.now();
    const cached = cache.get(cacheKey);
    if (cached && now - cached.checkedAt < recheckMs) return Promise.resolve(cached.document);
    // 若完整文档已在有效期缓存中，直接复用完整文档，免去一次投影 RPC。
    if (fieldsTag) {
      const fullCached = cache.get(key);
      if (fullCached && now - fullCached.checkedAt < recheckMs) {
        return Promise.resolve(fullCached.document);
      }
    }
    if (inflight.has(cacheKey)) return inflight.get(cacheKey);
    const task = (async () => {
      let value;
      try {
        const args = {
          idOrName: key,
          revision: cached?.revision ?? null,
        };
        if (fieldsTag) args.fields = Array.from(fields);
        value = await context.document('characters.documents.readVersioned', args);
      } catch (error) {
        if (!['unavailable', 'unsupported', 'invalid_arguments'].includes(error?.code)) throw error;
        return store(key, '', null, await context.document('characters.documents.read', {idOrName: key}));
      }
      if (!value || typeof value !== 'object' || Array.isArray(value)) fail('invalid_response');
      if (value.unchanged === true) {
        if (!cached) fail('invalid_response');
        cached.checkedAt = Date.now();
        return cached.document;
      }
      return store(key, fieldsTag, value.revision ?? null, value.document ?? null);
    })();
    inflight.set(cacheKey, task);
    return task.finally(() => { if (inflight.get(cacheKey) === task) inflight.delete(cacheKey); });
  };
  return {
    read,
    invalidate() {
      cache.clear();
    },
  };
}
