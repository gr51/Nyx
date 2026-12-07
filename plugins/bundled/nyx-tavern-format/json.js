// 严格读取有界资源 JSON，拒绝重复键、超深结构和非有限数值，保留原型键为惰性普通数据。
export function parseJson(source, {maxDepth = 32, maxNodes = 120000} = {}) {
  let offset = 0, nodes = 0;
  const space = () => { while (offset < source.length && /[\t\n\r ]/.test(source[offset])) offset++; };
  const take = token => { space(); if (source.startsWith(token, offset)) { offset += token.length; return true; } return false; };
  const need = token => { if (!take(token)) throw new Error('invalid_json'); };
  function string() {
    space();
    const start = offset;
    if (source[offset++] !== '"') throw new Error('invalid_json');
    while (offset < source.length) {
      const char = source[offset++];
      if (char === '\\') offset++;
      else if (char === '"') return JSON.parse(source.slice(start, offset));
    }
    throw new Error('invalid_json');
  }
  function value(depth) {
    if (++nodes > maxNodes || depth > maxDepth) throw new Error('json_limit');
    space();
    if (source[offset] === '"') return string();
    if (take('{')) {
      const result = {}, keys = new Set();
      if (take('}')) return result;
      do {
        const key = string();
        if (keys.has(key)) throw new Error('duplicate_key');
        keys.add(key); need(':');
        Object.defineProperty(result, key, {value: value(depth + 1), enumerable: true, writable: true, configurable: true});
      } while (take(','));
      need('}'); return result;
    }
    if (take('[')) {
      const result = [];
      if (take(']')) return result;
      do { result.push(value(depth + 1)); } while (take(','));
      need(']'); return result;
    }
    const start = offset;
    while (offset < source.length && !/[\t\n\r ,\]}]/.test(source[offset])) offset++;
    if (start === offset) throw new Error('invalid_json');
    const result = JSON.parse(source.slice(start, offset));
    if (result !== null && typeof result !== 'boolean' && !(typeof result === 'number' && Number.isFinite(result))) {
      throw new Error('invalid_json_scalar');
    }
    return result;
  }
  const result = value(0);
  space();
  if (offset !== source.length) throw new Error('invalid_json');
  return result;
}
