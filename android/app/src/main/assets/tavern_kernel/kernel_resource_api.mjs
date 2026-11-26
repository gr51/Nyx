// 安装真实资源快照的 TH 只读函数与同步宏子集，不暴露宿主、凭据或写入能力。
import {copyJson, fail} from './kernel_protocol.mjs';

export const RESOURCE_FEATURES = Object.freeze([
  'resources.read.v1', 'macros.read.v1', 'slash.read.v1', 'helper.version.v1',
]);
export const READONLY_HELPER_VERSION = '0.1.0-nyx-readonly';

const aliases = Object.freeze({
  char: 'char', group: 'char', charifnotgroup: 'char', user: 'user', notchar: 'user',
  persona: 'persona', description: 'description', chardescription: 'description',
  personality: 'personality', charpersonality: 'personality',
  scenario: 'scenario', charscenario: 'scenario', charprompt: 'charprompt',
  charinstruction: 'charinstruction', charjailbreak: 'charinstruction',
  mesexamples: 'mesexamplesraw', mesexamplesraw: 'mesexamplesraw',
  chardepthprompt: 'chardepthprompt', creatornotes: 'creatornotes', charcreatornotes: 'creatornotes',
  greeting: 'greeting', charfirstmessage: 'greeting', charversion: 'charversion',
  version: 'charversion', char_version: 'charversion',
});
const writes = new Set(['setvar', 'setglobalvar', 'incvar', 'decvar', 'incglobalvar', 'decglobalvar']);
const reads = new Set(['getvar', 'getglobalvar', 'get_message_variable']);
const slashNames = new Set(['pass', 'return', 'getvar', 'getchatvar', 'getglobalvar']);
const own = (object, key) => Object.prototype.hasOwnProperty.call(object, key);
const text = value => { if (typeof value !== 'string') fail('invalid'); copyJson(value); return value; };
const selector = value => { text(value); if (!value.length) fail('invalid'); return value; };

/** Host-only factory. readSnapshot returns resource.snapshot's `snapshot`, not
 * the RPC envelope. Callbacks must check renderer/session lifetime on every
 * access. Missing message/variable/regex ports are unavailable, not empty data.
 * Only the returned public functions may be handed to card code. */
export function createKernelResourceApi({request, readSnapshot, requireFeature,
  readMessages, readVariables, messageId, formatRegex}) {
  if (typeof request !== 'function' || typeof readSnapshot !== 'function' ||
      typeof requireFeature !== 'function' ||
      (readMessages !== undefined && typeof readMessages !== 'function') ||
      (readVariables !== undefined && typeof readVariables !== 'function') ||
      (formatRegex !== undefined && typeof formatRegex !== 'function') ||
      (messageId !== undefined && (!Number.isSafeInteger(messageId) || messageId < 0))) fail('invalid');

  function snapshot() {
    requireFeature('resources.read.v1');
    const state = readSnapshot();
    if (!state || typeof state.sessionId !== 'string') fail('unavailable');
    return state;
  }
  function unique(items, name, ignoreCase = false) {
    const matches = items.filter(item => ignoreCase
      ? item.name.toLowerCase() === name.toLowerCase() : item.name === name);
    if (matches.length !== 1) fail('unavailable');
    return matches[0];
  }
  function persona(name) {
    const state = snapshot();
    if (name === 'current') {
      const found = state.personas.find(item => item.key === state.currentPersonaKey);
      if (!found) fail('unavailable');
      return found;
    }
    return unique(state.personas, name, true);
  }
  function floors() {
    requireFeature('chat.read.v1');
    if (!readMessages) fail('unavailable');
    const messages = readMessages();
    if (!Array.isArray(messages)) fail('unavailable');
    return messages;
  }
  function lastMessageId() {
    const items = floors();
    if (!items.length) return -1;
    const id = items[items.length - 1].message_id;
    if (!Number.isSafeInteger(id) || id < 0) fail('unavailable');
    return id;
  }
  function variable(name, key) {
    requireFeature('vars.v1');
    if (!readVariables) fail('unavailable');
    if (!key.trim()) fail('invalid');
    const type = name === 'getglobalvar' ? 'global' : name === 'getvar' ? 'chat' : 'message';
    if (type === 'message' && messageId === undefined) fail('unavailable');
    const values = copyJson(readVariables({type, ...(type === 'message' ? {message_id: messageId} : {})}));
    if (!values || typeof values !== 'object' || Array.isArray(values)) fail('unavailable');
    let value = type === 'message' ? readPath(values, key.trim())
      : own(values, key.trim()) ? values[key.trim()] : undefined;
    if (type === 'message') value = withoutMetadata(value);
    return value == null ? '' : typeof value === 'string' ? value : JSON.stringify(value);
  }
  function substitute(input) {
    requireFeature('macros.read.v1');
    text(input);
    const values = snapshot().macros;
    let evaluations = 0;
    const active = new Set();
    function expand(source, depth = 0) {
      if (depth > 12) fail('limit');
      // Escaped braces are not adjacent pairs; keep them until the final pass.
      const protectedText = source.replace(/<(user|char|bot)>/gi,
        (_, name) => `{{${name.toLowerCase() === 'user' ? 'user' : 'char'}}}`);
      let output = '', cursor = 0;
      while (cursor < protectedText.length) {
        const open = protectedText.indexOf('{{', cursor);
        if (open < 0) { output += protectedText.slice(cursor); break; }
        output += protectedText.slice(cursor, open);
        let nesting = 1, end = open + 2;
        while (end < protectedText.length && nesting) {
          if (protectedText.startsWith('{{', end)) { nesting++; end += 2; }
          else if (protectedText.startsWith('}}', end)) { nesting--; if (nesting) end += 2; }
          else end++;
        }
        if (nesting) { output += protectedText.slice(open); break; }
        if (++evaluations > 16384) fail('limit');
        const body = protectedText.slice(open + 2, end);
        const match = /^\s*([A-Za-z_][A-Za-z0-9_]*)([\s\S]*?)\s*$/.exec(body);
        const name = match?.[1].toLowerCase(), rest = match?.[2] ?? '';
        let replacement;
        if (writes.has(name)) fail('denied');
        if (reads.has(name)) {
          if (!rest.startsWith('::') || rest.slice(2).includes('::')) fail('unavailable');
          replacement = variable(name, expand(rest.slice(2), depth + 1));
        } else if (!rest.trim()) {
          if (own(aliases, name)) {
            const key = aliases[name];
            if (!own(values, key)) fail('unavailable');
            if (active.has(key)) replacement = '';
            else {
              active.add(key);
              replacement = expand(values[key], depth + 1).trim();
              active.delete(key);
            }
          } else if (name === 'lastmessageid') replacement = String(lastMessageId());
          else if (name === 'messageid') {
            requireFeature('chat.read.v1');
            if (messageId === undefined) fail('unavailable');
            replacement = String(messageId);
          } else if (['lastmessage', 'lastusermessage', 'lastcharmessage'].includes(name)) {
            const role = name === 'lastusermessage' ? 'user' : name === 'lastcharmessage' ? 'assistant' : null;
            const item = [...floors()].reverse().find(item => role === null || item.role === role);
            replacement = item ? text(item.message) : '';
          } else if (name === 'noop') replacement = '';
          else if (name === 'newline') replacement = '\n';
          else if (name === 'space') replacement = ' ';
        }
        if (body.trimStart().startsWith('//')) replacement = '';
        // Unsupported time/random/custom macros stay as text; never eval.
        output += replacement ?? `{{${expand(body, depth + 1)}}}`;
        if (output.length > 65536) fail('limit');
        cursor = end + 2;
      }
      return output;
    }
    const result = expand(input)
      .replaceAll('\\{\\{', '{{').replaceAll('\\}\\}', '}}');
    text(result);
    return result;
  }

  async function rpc(method, params, field) {
    const sessionId = snapshot().sessionId;
    const result = await request(method, params);
    if (snapshot().sessionId !== sessionId) fail('stale');
    if (!result || !own(result, field)) fail('unavailable');
    return copyJson(result[field]);
  }
  const api = {
    getWorldbookNames: () => copyJson(snapshot().worldbookNames),
    getGlobalWorldbookNames() { snapshot(); fail('unavailable'); },
    getCharWorldbookNames(name) { selector(name); snapshot(); fail('unavailable'); },
    getChatWorldbookName(name) {
      if (name !== 'current') fail('invalid');
      const value = snapshot().chatWorldbook;
      if (!value?.available) fail('unavailable');
      return value.name;
    },
    async getWorldbook(name) {
      const entries = await rpc('worldbook.entries', {name: selector(name)}, 'entries');
      // Public TH keys admit RegExp. Hydrate syntax only; do not execute it.
      for (const entry of entries) {
        entry.strategy.keys = entry.strategy.keys.map(regexKey);
        entry.strategy.keys_secondary.keys = entry.strategy.keys_secondary.keys.map(regexKey);
      }
      return entries;
    },
    getCharacterNames: () => snapshot().characters.map(item => item.name),
    getCharacterIds() { snapshot(); fail('unavailable'); },
    getCurrentCharacterName: () => snapshot().currentCharacter?.name ?? null,
    getCurrentCharacterId() { snapshot(); fail('unavailable'); },
    getCharacter: name => rpc('character.get', {name: selector(name)}, 'character'),
    getPersonaNames: () => snapshot().personas.map(item => item.name),
    getPersonaIds() { snapshot(); fail('unavailable'); },
    getCurrentPersonaName() {
      const state = snapshot();
      return state.personas.find(item => item.key === state.currentPersonaKey)?.name ?? null;
    },
    getCurrentPersonaId() {
      if (snapshot().currentPersonaKey === null) return null;
      fail('unavailable');
    },
    getPersonaAvatarPath(name = 'current') { selector(name); snapshot(); fail('unavailable'); },
    getPersona: name => copyJson(persona(selector(name)).value),
    getPresetNames: () => snapshot().presets.map(item => item.name),
    getLoadedPresetName() {
      const name = snapshot().loadedPresetName;
      if (name === null) fail('unavailable');
      return name;
    },
    getPreset(name) {
      selector(name);
      const state = snapshot();
      const value = name === 'in_use' ? state.inUsePreset : unique(state.presets, name).value;
      if (value == null) fail('unavailable');
      return copyJson(value);
    },
    substitudeMacros: substitute,
    async triggerSlash(command) {
      requireFeature('slash.read.v1');
      const parsed = parseSlash(text(command));
      if (parsed.name === 'pass' || parsed.name === 'return') return substitute(parsed.argument);
      return variable(parsed.name === 'getglobalvar' ? 'getglobalvar' : 'getvar', substitute(parsed.argument).trim());
    },
    getTavernHelperVersion() { requireFeature('helper.version.v1'); return READONLY_HELPER_VERSION; },
    formatAsTavernRegexedString(value, source, destination, options = {}) {
      requireFeature('regex.format.v1');
      text(value);
      if (!['user_input', 'ai_output', 'slash_command', 'world_info', 'reasoning'].includes(source) ||
          !['display', 'prompt'].includes(destination) || !options || typeof options !== 'object' ||
          Array.isArray(options) || Object.keys(options).some(key => !['depth', 'character_name'].includes(key)) ||
          (options.depth !== undefined && (!Number.isSafeInteger(options.depth) || options.depth < 0)) ||
          (options.character_name !== undefined && typeof options.character_name !== 'string')) fail('invalid');
      if (!formatRegex) fail('unavailable');
      const result = formatRegex(value, source, destination, copyJson(options));
      // Never turn the declared synchronous API into a Promise-returning ABI.
      if (typeof result !== 'string') fail('unavailable');
      return text(result);
    },
  };
  return Object.freeze(api);
}

function regexKey(value) {
  if (typeof value !== 'string') fail('invalid');
  const match = /^\/([\s\S]*)\/([a-z]*)$/.exec(value);
  if (!match) return value;
  try { return new RegExp(match[1], match[2]); } catch (_) { return value; }
}
function readPath(value, path) {
  // Same deliberately limited path language as VariableStore: escaped dots,
  // backslashes and numeric brackets. No expressions or prototype traversal.
  const parts = [];
  let part = '', index = 0;
  while (index < path.length) {
    const character = path[index++];
    if (character === '\\') {
      if (index === path.length) fail('invalid');
      part += path[index++];
    } else if (character === '.') {
      if (!part) fail('invalid');
      parts.push(part); part = '';
    } else if (character === '[') {
      if (part) { parts.push(part); part = ''; }
      const end = path.indexOf(']', index), number = path.slice(index, end);
      if (end < 0 || !/^\d+$/.test(number)) fail('invalid');
      parts.push(number); index = end + 1;
      if (path[index] === '.') index++;
      else if (index < path.length && path[index] !== '[') fail('invalid');
    } else part += character;
  }
  if (part) parts.push(part);
  if (!parts.length) fail('invalid');
  for (const key of parts) {
    if (['__proto__', 'constructor', 'prototype'].includes(key) || key.startsWith('$')) return undefined;
    if (!value || typeof value !== 'object' || !own(value, key)) return undefined;
    value = value[key];
  }
  return value;
}
function withoutMetadata(value) {
  if (Array.isArray(value)) return value.map(withoutMetadata);
  if (value && typeof value === 'object') return Object.fromEntries(
    Object.entries(value).filter(([key]) => !key.startsWith('$')).map(([key, item]) => [key, withoutMetadata(item)]));
  return value;
}
function parseSlash(input) {
  const source = input.trim();
  if (/[|\n\r]/.test(source) || source.includes('{:') || source.includes(':}')) fail('denied');
  const match = /^\/([a-z]+)(?:\s+([\s\S]*))?$/.exec(source);
  if (!match) fail('invalid');
  const name = match[1];
  if (!slashNames.has(name)) fail('denied');
  let argument = match[2] ?? '';
  if (/^[A-Za-z_][A-Za-z0-9_]*=/.test(argument)) fail('unavailable');
  if (argument.startsWith('"') || argument.startsWith("'")) {
    const quote = argument[0];
    if (argument.length < 2 || !argument.endsWith(quote) || argument.includes('\\')) fail('invalid');
    argument = argument.slice(1, -1);
    if (argument.includes(quote)) fail('invalid');
  }
  return {name, argument};
}

/** Install the same functions globally and in TH/TavernHelper. The returned
 * host-only disposer restores prior descriptors without overwriting later
 * installs. It does not revoke a saved function: requireFeature must do that. */
export function installKernelResourceApi(target, api) {
  if (!target || (typeof target !== 'object' && typeof target !== 'function') || !api) fail('invalid');
  const previous = new Map();
  const base = target.TavernHelper ?? target.TH ?? {};
  const helper = Object.freeze({...base, ...api});
  const additions = {...api, TavernHelper: helper, TH: helper};
  for (const key of Object.keys(additions)) {
    const descriptor = Object.getOwnPropertyDescriptor(target, key);
    if (descriptor && !descriptor.configurable) fail('unavailable');
    previous.set(key, descriptor);
  }
  const installed = [];
  function restore() {
    for (const key of installed.reverse()) {
      const descriptor = Object.getOwnPropertyDescriptor(target, key);
      if (descriptor?.value !== additions[key]) continue;
      const old = previous.get(key);
      if (old) Object.defineProperty(target, key, old);
      else delete target[key];
    }
    installed.length = 0;
  }
  try {
    for (const [key, value] of Object.entries(additions)) {
      Object.defineProperty(target, key, {value, enumerable: true, configurable: true});
      installed.push(key);
    }
  } catch (_) { restore(); fail('unavailable'); }
  return restore;
}
