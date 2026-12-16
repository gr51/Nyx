// 保存 JSON 节点的原始文本，合并编辑时保留未变数字、未知字段和缺省字段。
export function parseChatJson(source, {maxNodes = 65536} = {}) {
  let offset = 0;
  let nodes = 0;
  function space() {
    while (offset < source.length && /[\t\n\r ]/.test(source[offset])) offset++;
  }
  function string() {
    const start = offset;
    if (source[offset++] !== '"') throw new Error('invalid_json');
    while (offset < source.length) {
      const character = source[offset++];
      if (character === '\\') offset++;
      else if (character === '"') return JSON.parse(source.slice(start, offset));
    }
    throw new Error('invalid_json');
  }
  function value(depth) {
    if (++nodes > maxNodes || depth > 64) throw new Error('chat_json_limit');
    space();
    const start = offset;
    const character = source[offset];
    let node;
    if (character === '{') {
      offset++;
      const fields = new Map();
      space();
      if (source[offset] !== '}') {
        while (true) {
          space();
          const key = string();
          space();
          if (source[offset++] !== ':') throw new Error('invalid_json');
          fields.set(key, value(depth + 1));
          if (fields.size > 8192) throw new Error('chat_json_limit');
          space();
          if (source[offset] !== ',') break;
          offset++;
        }
      }
      if (source[offset++] !== '}') throw new Error('invalid_json');
      node = {kind: 'object', fields};
    } else if (character === '[') {
      offset++;
      const items = [];
      space();
      if (source[offset] !== ']') {
        while (true) {
          items.push(value(depth + 1));
          if (items.length > 8192) throw new Error('chat_json_limit');
          space();
          if (source[offset] !== ',') break;
          offset++;
        }
      }
      if (source[offset++] !== ']') throw new Error('invalid_json');
      node = {kind: 'array', items};
    } else if (character === '"') {
      node = {kind: 'string', value: string()};
    } else {
      while (offset < source.length && !/[\t\n\r ,\]}]/.test(source[offset])) offset++;
      const raw = source.slice(start, offset);
      if (raw === 'true' || raw === 'false' || raw === 'null') {
        node = {kind: raw === 'null' ? 'null' : 'boolean', value: JSON.parse(raw)};
      } else if (/^-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?$/.test(raw) &&
          Number.isFinite(Number(raw))) {
        node = {kind: 'number'};
      } else {
        throw new Error('invalid_json');
      }
    }
    node.raw = source.slice(start, offset);
    return node;
  }
  const result = value(0);
  space();
  if (offset !== source.length) throw new Error('invalid_json');
  return result;
}

export function jsonNode(value) {
  return parseChatJson(JSON.stringify(value));
}

export function jsonObject(fields = []) {
  return {kind: 'object', fields: new Map(fields)};
}

export function jsonArray(items) {
  return {kind: 'array', items};
}

export function field(node, key) {
  return node?.kind === 'object' ? node.fields.get(key) : undefined;
}

export function scalar(node) {
  return node?.kind === 'number' ? Number(node.raw) : node?.value;
}

export function renderJson(node, uniqueKeys = false) {
  if (!uniqueKeys && node.raw !== undefined) return node.raw;
  if (node.kind === 'object') {
    return '{' + [...node.fields].map(([key, value]) =>
      JSON.stringify(key) + ':' + renderJson(value, uniqueKeys)).join(',') + '}';
  }
  if (node.kind === 'array') {
    return '[' + node.items.map(value => renderJson(value, uniqueKeys)).join(',') + ']';
  }
  return node.raw;
}

export function sameJson(left, right) {
  if (left === right) return true;
  if (!left || !right || left.kind !== right.kind) return false;
  if (left.kind === 'object') {
    return left.fields.size === right.fields.size && [...left.fields].every(
      ([key, value]) => sameJson(value, right.fields.get(key)));
  }
  if (left.kind === 'array') {
    return left.items.length === right.items.length && left.items.every(
      (value, index) => sameJson(value, right.items[index]));
  }
  return left.kind === 'number' ? left.raw === right.raw : left.value === right.value;
}

export function mergeJson(original, baseline, current) {
  if (sameJson(baseline, current)) return original;
  if (original?.kind === 'object' && baseline?.kind === 'object' && current?.kind === 'object') {
    const result = jsonObject(original.fields);
    for (const key of new Set([...baseline.fields.keys(), ...current.fields.keys()])) {
      const after = current.fields.get(key);
      if (after === undefined) result.fields.delete(key);
      else {
        const merged = mergeJson(original.fields.get(key), baseline.fields.get(key), after);
        if (merged === undefined) result.fields.delete(key);
        else result.fields.set(key, merged);
      }
    }
    return result;
  }
  if (original?.kind === 'array' && baseline?.kind === 'array' && current?.kind === 'array' &&
      original.items.length === baseline.items.length && baseline.items.length === current.items.length) {
    return jsonArray(current.items.map((value, index) =>
      mergeJson(original.items[index], baseline.items[index], value)));
  }
  return current;
}
