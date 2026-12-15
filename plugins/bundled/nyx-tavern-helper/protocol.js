// 校验沙箱请求与公开 DTO，在当前请求租约内解码文档并限制所有参数和回执。
export const fail = code => { throw Object.assign(new Error(code), {code}); };
export const own = (value, key) => Object.prototype.hasOwnProperty.call(value, key);
export const isObject = value => value !== null && typeof value === 'object' && !Array.isArray(value);
export function bounded(value) {
  return value;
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
export function text(value, _max = Infinity, empty = true) {
  if (typeof value !== 'string' || (!empty && !value.trim())) fail('invalid');
  return value;
}
export function integer(value, min = 0, max = Number.MAX_SAFE_INTEGER) {
  if (!Number.isSafeInteger(value) || value < min || value > max) fail('invalid');
  return value;
}
export function decodeDocument(value) {
  if (!Array.isArray(value) && !(value instanceof Uint8Array)) return value;
  if (Array.isArray(value) && value.some(byte => !Number.isInteger(byte) || byte < 0 || byte > 255)) {
    console.error('[nyx-plugin] decodeDocument non-byte array len=' + value.length + ' head=' + typeof value[0]);
    fail('invalid_response');
  }
  try { return JSON.parse(new TextDecoder('utf-8', {fatal: true}).decode(value instanceof Uint8Array ? value : new Uint8Array(value))); }
  catch (error) {
    console.error('[nyx-plugin] decodeDocument json failed len=' + value.length + ' error=' + (error?.message ?? error));
    fail('invalid_response');
  }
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
