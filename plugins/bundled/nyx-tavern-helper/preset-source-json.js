// 按原文片段读写预设 JSON，保留未修改的数字与未知字段。
import {fail} from './protocol.js';

export function readPresetJson(source) {
  const bom = source.charCodeAt(0) === 0xfeff ? 1 : 0;
  const value = JSON.parse(source.slice(bom));
  let offset = bom;
  const space = () => {
    while (offset < source.length && /[\t\n\r ]/.test(source[offset])) offset++;
  };
  const need = token => {
    space();
    if (source[offset++] !== token) fail('invalid');
  };
  const string = () => {
    space();
    const start = offset;
    need('"');
    while (offset < source.length) {
      const character = source[offset++];
      if (character === '\\') offset++;
      else if (character === '"') return JSON.parse(source.slice(start, offset));
    }
    fail('invalid');
  };
  const read = (value, depth) => {
    if (depth > 256) fail('limit');
    space();
    const start = offset;
    let members, elements;
    if (value !== null && typeof value === 'object' && !Array.isArray(value)) {
      need('{'); members = new Map(); space();
      while (source[offset] !== '}') {
        const keyStart = offset, key = string();
        if (members.has(key)) fail('invalid');
        need(':');
        members.set(key, {start: keyStart, value: read(value[key], depth + 1)});
        space();
        if (source[offset] !== ',') break;
        offset++; space();
      }
      need('}');
    } else if (Array.isArray(value)) {
      need('['); elements = [];
      for (let index = 0; index < value.length; index++) {
        if (index) need(',');
        elements.push(read(value[index], depth + 1));
      }
      need(']');
    } else if (typeof value === 'string') string();
    else while (offset < source.length && !/[\t\n\r ,\]}]/.test(source[offset])) offset++;
    return {start, end: offset, value, members, elements};
  };
  const root = read(value, 0);
  space();
  if (offset !== source.length) fail('invalid');
  return {source, root};
}

export function canonicalPresetJson(document, node = document.root) {
  if (node.elements) return `[${node.elements.map(item => canonicalPresetJson(document, item)).join(',')}]`;
  if (node.members) return `{${[...node.members.keys()].sort().map(key =>
    `${JSON.stringify(key)}:${canonicalPresetJson(document, node.members.get(key).value)}`).join(',')}}`;
  return typeof node.value === 'number'
    ? document.source.slice(node.start, node.end) : JSON.stringify(node.value);
}

export function writePresetJson(document, value, node = document.root) {
  const source = document.source;
  const write = (node, value) => {
    if (!node) return JSON.stringify(value);
    // 同一 JS Number 可能对应不同整数低位；值相同时沿用原 token，避免镜像写回损失精度。
    if (node.value === value) return source.slice(node.start, node.end);
    const replace = replacements => {
      let offset = node.start, result = '';
      for (const [child, replacement] of replacements) {
        result += source.slice(offset, child.start) + replacement;
        offset = child.end;
      }
      return result + source.slice(offset, node.end);
    };
    if (Array.isArray(value) && node.elements) {
      const replacements = value.map((item, index) => write(node.elements[index], item));
      if (value.length === node.elements.length) return replace(node.elements.map((item, index) =>
        [item, replacements[index]]));
      return `[${replacements.join(',')}]`;
    }
    if (value !== null && typeof value === 'object' && !Array.isArray(value) && node.members) {
      const names = Object.keys(value);
      if (names.length === node.members.size && names.every(key => node.members.has(key))) {
        return replace([...node.members].map(([key, member]) => [member.value, write(member.value, value[key])]));
      }
      return `{${names.map(key => {
        const member = node.members.get(key);
        return member ? source.slice(member.start, member.value.start) + write(member.value, value[key])
          : `${JSON.stringify(key)}:${JSON.stringify(value[key])}`;
      }).join(',')}}`;
    }
    return JSON.stringify(value);
  };
  const result = write(node, value);
  return node === document.root
    ? source.slice(0, node.start) + result + source.slice(node.end) : result;
}
