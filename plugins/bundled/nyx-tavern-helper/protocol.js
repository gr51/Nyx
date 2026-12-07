// 校验沙箱请求与公开 DTO，在当前请求租约内解码文档并限制所有参数和回执。
export const fail = code => { throw Object.assign(new Error(code), {code}); };
export const own = (value, key) => Object.prototype.hasOwnProperty.call(value, key);
export const isObject = value => value !== null && typeof value === 'object' && !Array.isArray(value);
export function bounded(value, maxUnits = 60 * 1024) {
  let nodes = 0, units = 0;
  const active = new Set();
  function copy(item, depth) {
    if (++nodes > 8000 || depth > 24) fail('limit');
    if (item === null || typeof item === 'boolean') return item;
    if (typeof item === 'string') {
      units += item.length;
      if (units > maxUnits) fail('limit');
      return item;
    }
    if (typeof item === 'number') {
      if (!Number.isFinite(item) || (Number.isInteger(item) && !Number.isSafeInteger(item))) fail('invalid');
      return item;
    }
    if (!item || typeof item !== 'object' || active.has(item)) fail('invalid');
    active.add(item);
    try {
      if (Array.isArray(item)) {
        if (item.length > 2048) fail('limit');
        return item.map(value => copy(value, depth + 1));
      }
      if (![Object.prototype, null].includes(Object.getPrototypeOf(item))) fail('invalid');
      const result = {};
      for (const [key, value] of Object.entries(item)) {
        if (!key || key.length > 256 || ['__proto__', 'prototype', 'constructor'].includes(key)) fail('invalid');
        units += key.length;
        if (units > maxUnits) fail('limit');
        result[key] = copy(value, depth + 1);
      }
      return result;
    } finally { active.delete(item); }
  }
  const result = copy(value, 0);
  if (new TextEncoder().encode(JSON.stringify(result)).length > 60 * 1024) fail('limit');
  return result;
}
export function object(value) {
  if (!isObject(value)) fail('invalid');
  return value;
}
export function keys(value, allowed) {
  object(value);
  if (Object.keys(value).some(key => !allowed.includes(key))) fail('unsupported');
  return value;
}
export function text(value, max = 65536, empty = true) {
  if (typeof value !== 'string' || value.length > max || (!empty && !value.trim())) fail('invalid');
  return value;
}
export function integer(value, min = 0, max = Number.MAX_SAFE_INTEGER) {
  if (!Number.isSafeInteger(value) || value < min || value > max) fail('invalid');
  return value;
}
export function decodeDocument(value) {
  if (!Array.isArray(value) && !(value instanceof Uint8Array)) return value;
  if (value.length > 16 * 1024 * 1024 || value.some(byte => !Number.isInteger(byte) || byte < 0 || byte > 255)) fail('invalid_response');
  try { return JSON.parse(new TextDecoder('utf-8', {fatal: true}).decode(new Uint8Array(value))); }
  catch (_) { fail('invalid_response'); }
}
export const documentBytes = value => new TextEncoder().encode(JSON.stringify(value));
export function requestContext(request, signal, isLive) {
  if (typeof request.call !== 'function') fail('unsupported');
  const check = () => {
    if (!isLive() || signal?.aborted) fail('stale_context');
  };
  const call = async (operation, args = {}) => {
    check();
    const task = request.call(operation, args);
    const cancel = () => { Promise.resolve(task.cancel?.()).catch(() => {}); };
    signal?.addEventListener('abort', cancel, {once: true});
    try { const value = await task; check(); return value; }
    finally { signal?.removeEventListener('abort', cancel); }
  };
  return {check, call, document: async (operation, args) => decodeDocument(await call(operation, args))};
}
