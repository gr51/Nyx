// 定义纯 JS 内核的有界 JSON、快照结构和跨语言校验值，不接触 DOM 或网络。
export const ABI = 1;
export const LIMITS = Object.freeze({bytes: 262144, pending: 16, operations: 4096, timeout: 10000});
export const FEATURES = Object.freeze([
  'state.v1', 'chat.read.v1', 'vars.v1', 'events.v1',
  'resources.read.v1', 'macros.read.v1', 'slash.read.v1', 'helper.version.v1',
]);
export const TAVERN_EVENTS = Object.freeze({
  MESSAGE_SENT: 'message_sent', GENERATION_STARTED: 'generation_started',
  STREAM_TOKEN_RECEIVED: 'stream_token_received', MESSAGE_RECEIVED: 'message_received',
  CHARACTER_MESSAGE_RENDERED: 'character_message_rendered',
  GENERATION_ENDED: 'generation_ended', GENERATION_STOPPED: 'generation_stopped',
});
const codes = new Set(['denied', 'stale', 'invalid', 'unavailable', 'limit']);
const forbidden = new Set(['__proto__', 'prototype', 'constructor']);
const encoder = new TextEncoder();
export const token = value => typeof value === 'string' && /^[A-Za-z0-9_.:-]{1,128}$/.test(value);
export const revision = value => Number.isSafeInteger(value) && value >= 0;
export const eventName = value => typeof value === 'string' &&
  (Object.values(TAVERN_EVENTS).includes(value) || (value.startsWith('th:') && token(value.slice(3))));

export class KernelFailure extends Error {
  constructor(code) {
    super('KernelFailure(<redacted>)');
    this.name = 'KernelFailure';
    this.code = codes.has(code) ? code : 'unavailable';
  }
}
export function fail(code) { throw new KernelFailure(code); }
export function keys(value, expected) {
  if (!value || typeof value !== 'object' || Array.isArray(value) ||
      Object.keys(value).length !== expected.length || expected.some(key => !Object.hasOwn(value, key))) {
    fail('invalid');
  }
}
export function copyJson(input) {
  let nodes = 0, bytes = 0;
  const addBytes = count => { bytes += count; if (bytes > LIMITS.bytes) { fail('limit'); } };
  const addString = text => addBytes(encoder.encode(JSON.stringify(text)).length);
  const visit = (value, depth) => {
    if (++nodes > 16384 || depth > 24) { fail('limit'); }
    if (value === null || typeof value === 'boolean') { addBytes(value === false ? 5 : 4); return value; }
    if (typeof value === 'number') {
      if (!Number.isFinite(value) || Math.abs(value) > Number.MAX_SAFE_INTEGER) { fail('invalid'); }
      addBytes(JSON.stringify(value).length);
      return value === 0 ? 0 : value;
    }
    if (typeof value === 'string') {
      if (value.length > 65536) { fail('limit'); }
      addString(value);
      return value;
    }
    if (Array.isArray(value)) {
      if (value.length > 2048) { fail('limit'); }
      addBytes(2 + Math.max(0, value.length - 1));
      const result = [];
      for (let i = 0; i < value.length; i++) {
        const descriptor = Object.getOwnPropertyDescriptor(value, String(i));
        if (!descriptor || !Object.hasOwn(descriptor, 'value')) { fail('invalid'); }
        result.push(visit(descriptor.value, depth + 1));
      }
      return result;
    }
    if (value && typeof value === 'object' &&
        [null, Object.prototype].includes(Object.getPrototypeOf(value))) {
      const names = Reflect.ownKeys(value);
      if (names.length > 1024) { fail('limit'); }
      if (names.some(key => typeof key !== 'string')) { fail('invalid'); }
      addBytes(2 + Math.max(0, names.length * 2 - 1));
      const result = {};
      for (const key of names.sort()) {
        const descriptor = Object.getOwnPropertyDescriptor(value, key);
        if (!key.length || key.length > 128 || forbidden.has(key) ||
            !descriptor.enumerable || !Object.hasOwn(descriptor, 'value')) { fail('invalid'); }
        addString(key);
        result[key] = visit(descriptor.value, depth + 1);
      }
      return result;
    }
    fail('invalid');
  };
  const result = visit(input, 0);
  if (encoder.encode(JSON.stringify(result)).length > LIMITS.bytes) { fail('limit'); }
  return result;
}
export function encode(value) { return JSON.stringify(copyJson(value)); }

// JSON.parse 前拒绝转义后的重复键与超深输入，固定错误不包含原文。
export function decode(raw) {
  if (typeof raw !== 'string') { fail('invalid'); }
  if (raw.length > LIMITS.bytes || encoder.encode(raw).length > LIMITS.bytes) { fail('limit'); }
  let offset = 0, nodes = 0;
  const space = () => { while (offset < raw.length && /[ \t\r\n]/.test(raw[offset])) { offset++; } };
  const string = () => {
    const start = offset++;
    while (offset < raw.length) {
      const char = raw[offset++];
      if (char === '\\') { offset++; }
      else if (char === '"') { return JSON.parse(raw.slice(start, offset)); }
    }
    fail('invalid');
  };
  const value = depth => {
    if (depth > 24 || ++nodes > 16384) { fail('limit'); }
    space();
    if (offset >= raw.length) { fail('invalid'); }
    const char = raw[offset];
    if (char === '"') { string(); return; }
    if (char === '{' || char === '[') {
      const object = char === '{', end = object ? '}' : ']', seen = new Set();
      offset++;
      space();
      if (raw[offset] === end) { offset++; return; }
      while (true) {
        space();
        if (object) {
          if (raw[offset] !== '"') { fail('invalid'); }
          const key = string();
          if (seen.has(key)) { fail('invalid'); }
          seen.add(key);
          space();
          if (raw[offset++] !== ':') { fail('invalid'); }
        }
        value(depth + 1);
        space();
        const separator = raw[offset++];
        if (separator === end) { return; }
        if (separator !== ',') { fail('invalid'); }
      }
    }
    const start = offset;
    while (offset < raw.length && !/[,\]} \t\r\n]/.test(raw[offset])) { offset++; }
    if (start === offset) { fail('invalid'); }
    JSON.parse(raw.slice(start, offset));
  };
  try {
    value(0);
    space();
    if (offset !== raw.length) { fail('invalid'); }
    return copyJson(JSON.parse(raw));
  } catch (error) {
    if (error instanceof KernelFailure) { throw error; }
    fail('invalid');
  }
}

export function targetKey(target, snapshot) {
  keys(target, ['type', 'messageId', 'swipeId']);
  if (target.type === 'chat' || target.type === 'character') {
    if (target.messageId !== null || target.swipeId !== null) { fail('invalid'); }
    return target.type;
  }
  if (target.type !== 'message' || !token(target.messageId) ||
      !revision(target.swipeId) || target.swipeId > 127) { fail('invalid'); }
  const message = snapshot.messages.find(entry => entry.id === target.messageId);
  if (!message || target.swipeId >= message.swipes.length) { fail('stale'); }
  return `message:${target.messageId}:${target.swipeId}`;
}

export function snapshotFromWire(wire) {
  keys(wire, ['revision', 'messages', 'variables', 'checksum']);
  const snapshot = copyJson({revision: wire.revision, messages: wire.messages, variables: wire.variables});
  if (!revision(snapshot.revision) || !Array.isArray(snapshot.messages) || !snapshot.variables ||
      typeof snapshot.variables !== 'object' || Array.isArray(snapshot.variables)) { fail('invalid'); }
  const ids = new Set(), scopes = new Set(['chat', 'character']);
  for (const message of snapshot.messages) {
    keys(message, ['id', 'role', 'name', 'mes', 'hidden', 'swipes', 'swipeId']);
    if (!token(message.id) || ids.has(message.id) || !['system', 'user', 'assistant'].includes(message.role) ||
        typeof message.name !== 'string' || message.name.length > 256 || typeof message.mes !== 'string' ||
        typeof message.hidden !== 'boolean' || !Array.isArray(message.swipes) ||
        message.swipes.length < 1 || message.swipes.length > 128 ||
        message.swipes.some(text => typeof text !== 'string') || !revision(message.swipeId) ||
        message.swipeId >= message.swipes.length || message.mes !== message.swipes[message.swipeId]) { fail('invalid'); }
    ids.add(message.id);
    message.swipes.forEach((_, index) => scopes.add(`message:${message.id}:${index}`));
  }
  for (const [scope, values] of Object.entries(snapshot.variables)) {
    if (!scopes.has(scope) || !values || typeof values !== 'object' || Array.isArray(values)) { fail('invalid'); }
  }
  if (typeof wire.checksum !== 'string' || wire.checksum !== checksum(snapshot)) { fail('stale'); }
  return snapshot;
}

// 与 Dart KernelSnapshot 使用相同的类型标签、UTF-8、IEEE754 big-endian 和 FNV-1a。
export function checksum(snapshot) {
  let hash = 0x811c9dc5;
  const add = bytes => { for (const byte of bytes) { hash = Math.imul(hash ^ byte, 0x01000193) >>> 0; } };
  const size = number => { const bytes = new Uint8Array(4); new DataView(bytes.buffer).setUint32(0, number); add(bytes); };
  const visit = value => {
    if (value === null) { add([0]); }
    else if (typeof value === 'boolean') { add([value ? 2 : 1]); }
    else if (typeof value === 'number') {
      add([3]);
      const bytes = new Uint8Array(8);
      new DataView(bytes.buffer).setFloat64(0, value === 0 ? 0 : value);
      add(bytes);
    } else if (typeof value === 'string') {
      add([4]); const bytes = encoder.encode(value); size(bytes.length); add(bytes);
    } else if (Array.isArray(value)) {
      add([5]); size(value.length);
      for (const entry of value) { visit(entry); }
    } else {
      const names = Object.keys(value).sort();
      add([6]); size(names.length);
      for (const key of names) { visit(key); visit(value[key]); }
    }
  };
  visit(snapshot);
  return hash.toString(16).padStart(8, '0');
}
