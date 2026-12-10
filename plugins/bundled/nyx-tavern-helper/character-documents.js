// 按宿主修订缓存角色文档；轮询命中时只做轻量修订检查，正文变化才重新传输。
import {fail, text} from './protocol.js';

const maxCachedDocuments = 4;
const recheckMs = 3000;

export function createCharacterDocuments() {
  const cache = new Map();
  const prune = () => {
    while (cache.size > maxCachedDocuments) cache.delete(cache.keys().next().value);
  };
  const keyOf = idOrName => text(idOrName == null ? 'current' : idOrName, 256, false);
  const store = (key, revision, document) => {
    cache.delete(key);
    cache.set(key, {revision, document, checkedAt: Date.now()});
    prune();
    return document;
  };
  const read = async (context, idOrName = 'current') => {
    const key = keyOf(idOrName);
    const cached = cache.get(key);
    if (cached && Date.now() - cached.checkedAt < recheckMs) return cached.document;
    let value;
    try {
      value = await context.document('characters.documents.readVersioned', {
        idOrName: key,
        revision: cached?.revision ?? null,
      });
    } catch (error) {
      if (!['unavailable', 'unsupported', 'invalid_arguments'].includes(error?.code)) throw error;
      return store(key, null, await context.document('characters.documents.read', {idOrName: key}));
    }
    if (!value || typeof value !== 'object' || Array.isArray(value)) fail('invalid_response');
    if (value.unchanged === true) {
      if (!cached) fail('invalid_response');
      cached.checkedAt = Date.now();
      return cached.document;
    }
    return store(key, value.revision ?? null, value.document ?? null);
  };
  return {
    read,
    invalidate() {
      cache.clear();
    },
  };
}
