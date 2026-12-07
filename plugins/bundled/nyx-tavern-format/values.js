// 为酒馆资源交换限制 JSON 深度、节点、输入字节与标识，避免非有限值或原型键改变对象语义。
import {parseJson} from './json.js';
export const limits = Object.freeze({inputBytes: 16 * 1024 * 1024, nodes: 120000, depth: 32});
export const isObject = value => value !== null && typeof value === 'object' && !Array.isArray(value);
export const controls = /[\x00-\x1f\x7f]/g;
export const line = value => typeof value === 'string' ? value.replace(controls, ' ').trim() : '';
export const label = (value, fallback) => line(value) || line(fallback) || '未命名';
export const text = (value, fallback = '') => typeof value === 'string' ? value.replaceAll('\0', '') : fallback;
export const bounded = (value, fallback, max, min = 0) => typeof value === 'number' && Number.isFinite(value)
  ? Math.max(min, Math.min(max, Math.round(value))) : fallback;
export const finite = (value, min, max) => typeof value === 'number' && Number.isFinite(value)
  ? Math.max(min, Math.min(max, value)) : null;
export const unique = values => [...new Set(values)];
export const validId = value => typeof value === 'string' && /^[a-zA-Z0-9][a-zA-Z0-9_-]{0,95}$/.test(value);
export function freshId(prefix = 'import') {
  const bytes = new Uint8Array(16);
  if (!globalThis.crypto?.getRandomValues) throw new Error('secure_random_unavailable');
  globalThis.crypto.getRandomValues(bytes);
  return `${prefix}-${Array.from(bytes, byte => byte.toString(16).padStart(2, '0')).join('')}`;
}
export function decodeJson(bytes) {
  if (!(bytes instanceof Uint8Array) && !Array.isArray(bytes)) throw new Error('invalid_bytes');
  if (!bytes.length || bytes.length > limits.inputBytes) throw new Error('input_limit');
  if (Array.isArray(bytes) && bytes.some(byte => !Number.isInteger(byte) || byte < 0 || byte > 255)) {
    throw new Error('invalid_bytes');
  }
  const document = new TextDecoder('utf-8', {fatal: true, ignoreBOM: true}).decode(new Uint8Array(bytes));
  const source = document.replace(/^﻿/, '');
  let depth = 0, quoted = false, escaped = false;
  for (const char of source) {
    if (quoted) {
      if (escaped) escaped = false;
      else if (char === '\\') escaped = true;
      else if (char === '"') quoted = false;
    } else if (char === '"') quoted = true;
    else if (char === '[' || char === '{') { if (++depth > limits.depth) throw new Error('depth_limit'); }
    else if (char === ']' || char === '}') { if (--depth < 0) throw new Error('invalid_json'); }
  }
  const value = parseJson(source, {maxDepth: limits.depth, maxNodes: limits.nodes});
  return {value, source: document};
}
export function catalog() {
  return {version: 12, revision: 1, defaultPresetId: null, defaultWorldbookIds: [],
    characterWorldbookBindings: {}, presets: [], worldbooks: [], regexRules: [], quickPhrases: []};
}
