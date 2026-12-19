// 解析酒馆角色 JSON、PNG 和 CHARX，保留 V1/V2/V3 原文并返回标准角色投影。
import {decodeJson, isObject, limits} from './values.js';
import {byteView, decodeBase64} from './binary.js';
import {cleanPortrait, isPng, readCharacterPng} from './png.js';
import {isCharacterZip, readCharacterZip, storedZipEntrySize} from './zip.js';
import {importWorldbook} from './worldbook.js';
import {importRegex} from './regex.js';

const characterSpecs = new Set(['chara_card_v2', 'chara_card_v3']);
const otherFormats = new Set([
  'nyxcard', 'nyx.quick-phrases', 'nyx-resource-catalog', 'nyx-model-configuration',
  'nyx-model-backup', 'nyx-backup', 'tables@1',
]);
const tavernApiCall = /\b(?:TavernHelper|SillyTavern)\s*(?:\.|\[)|\b(?:getChatMessages|setChatMessages|createChatMessages|deleteChatMessages|rotateChatMessages|getVariables|getAllVariables|replaceVariables|insertOrAssignVariables|updateVariablesWith|injectPrompts|uninjectPrompts|generateRaw|generate|stopGenerationById|eventOn|eventOnce|eventEmit|eventMakeFirst|eventMakeLast|triggerSlash|getWorldbook|replaceWorldbook|updateWorldbookWith|getLorebookEntries|getWorldbookNames)\s*\(/i;
const frontendMarkup = /<!doctype\s+html\b|<(?:script|html|head|body|iframe|style|div|span|section|article|button|input|textarea|form|img|table|details|summary|svg|canvas|video|audio|link|p|br)\b/i;
const stringFields = ['description', 'first_mes', 'personality', 'scenario'];
const cardEntry = 'card.json';
const embeddedPng = 'data:image/png;base64,';
const maxMetadataBytes = 32 * 1024 * 1024;
const encoder = new TextEncoder();
const has = (object, key) => Object.prototype.hasOwnProperty.call(object, key);

function characterFields(value) {
  if (!isObject(value) || otherFormats.has(value.format)) return null;
  let fields;
  if (characterSpecs.has(value.spec)) {
    fields = value.data;
  } else if (!has(value, 'format') && (value.spec === 'chara_card_v1' || !has(value, 'spec'))) {
    if (typeof value.description !== 'string' || typeof value.first_mes !== 'string') return null;
    fields = value;
  }
  if (!isObject(fields) || typeof fields.name !== 'string' || !fields.name.trim()) return null;
  if (stringFields.some(key => fields[key] != null && typeof fields[key] !== 'string')) return null;
  return fields;
}

function requiresTavernRuntime(card) {
  if (typeof card.first_mes === 'string' && frontendMarkup.test(card.first_mes)) return true;
  if (Array.isArray(card.alternate_greetings) &&
      card.alternate_greetings.some(item => typeof item === 'string' && frontendMarkup.test(item))) {
    return true;
  }
  const extensions = card.extensions;
  if (!isObject(extensions)) return false;
  const helperKeys = ['tavern_helper', 'TavernHelper_scripts', 'tavern_helper_scripts', 'xiaobaix-tasks', 'rvr_update'];
  if (helperKeys.some(key => has(extensions, key))) return true;
  return Array.isArray(extensions.regex_scripts) && extensions.regex_scripts.some(script =>
    isObject(script) && typeof script.replaceString === 'string' &&
    (tavernApiCall.test(script.replaceString) || frontendMarkup.test(script.replaceString)));
}

const encoded = value => encoder.encode(JSON.stringify(value));
const optionalText = value => typeof value === 'string' ? value : '';
const displayLabel = value => typeof value === 'number' ? String(value) : optionalText(value).trim();

function projectCharacter(root, fields) {
  const rawGreetings = typeof fields.alternate_greetings === 'string'
    ? [fields.alternate_greetings] : fields.alternate_greetings;
  const alternateGreetings = Array.isArray(rawGreetings)
    ? rawGreetings.filter(value => typeof value === 'string' && (!value.length || value.trim().length)) : [];
  const rawDepth = fields.extensions?.depth_prompt;
  let depthPrompt = null;
  if (isObject(rawDepth) && typeof rawDepth.prompt === 'string' && rawDepth.prompt.trim()) {
    const raw = typeof rawDepth.depth === 'string' && /^[-+]?\d+$/.test(rawDepth.depth.trim())
      ? Number(rawDepth.depth.trim()) : rawDepth.depth;
    const depth = typeof raw === 'number' && Number.isFinite(raw) ? Math.trunc(raw) : 4;
    depthPrompt = {prompt: rawDepth.prompt, depth: Math.max(0, Math.min(999, depth)),
      role: ['user', 'assistant'].includes(rawDepth.role) ? rawDepth.role : 'system'};
  }
  const expressionSprites = {};
  if (Array.isArray(fields.assets)) {
    for (const raw of fields.assets) {
      const asset = assetDeclaration(raw);
      if (!asset || !['emotion', 'expression'].includes(asset.declaration.type) || typeof raw.name !== 'string') continue;
      if (!has(expressionSprites, raw.name)) Object.defineProperty(expressionSprites, raw.name,
        {value: asset.path, enumerable: true});
    }
  }
  const embedded = requiresTavernRuntime(fields);
  let runtimeProtocol = embedded ? 'tavernCompatibility' : 'nyxNative';
  let declaredRuntimeProtocol = null;
  if (has(root, 'runtime')) {
    const protocol = root.runtime?.protocol;
    if (typeof protocol !== 'string' || protocol.length > 128 || !/^[A-Za-z][A-Za-z0-9_.-]*$/.test(protocol)) {
      throw new Error('invalid_character_runtime');
    }
    runtimeProtocol = protocol;
    declaredRuntimeProtocol = protocol;
  }
  return {name: fields.name.trim(), description: optionalText(fields.description),
    openingMessage: optionalText(fields.first_mes), personality: optionalText(fields.personality),
    scenario: optionalText(fields.scenario), systemPrompt: optionalText(fields.system_prompt),
    postHistoryInstructions: optionalText(fields.post_history_instructions), messageExample: optionalText(fields.mes_example),
    alternateGreetings, depthPrompt, creatorNotes: optionalText(fields.creator_notes) || optionalText(fields.creatorcomment),
    creator: displayLabel(fields.creator), characterVersion: displayLabel(fields.character_version),
    tags: Array.isArray(fields.tags) ? fields.tags.filter(value => typeof value === 'string').map(value => value.trim()).filter(Boolean) : [],
    hasLorebook: Array.isArray(fields.character_book?.entries) && fields.character_book.entries.length > 0,
    hasEmbeddedScripts: embedded, runtimeProtocol, declaredRuntimeProtocol, expressionSprites};
}

function characterResources(card) {
  const resources = [];
  const issues = {worldbookLost: false, regexLost: false};
  if (card.character_book != null) {
    try {
      let nextEntry = 0;
      const worldbook = importWorldbook(card.character_book, `${card.name} 的世界书`, {
        newId: prefix => prefix === 'entry' ? `entry-${nextEntry++}` : 'character-worldbook',
      });
      if (!worldbook) throw new Error('invalid_worldbook');
      const projected = {...worldbook, source: null, entries: worldbook.entries.map(entry => ({
        ...entry,
        compatibility: {...entry.compatibility, document: null},
      }))};
      resources.push({kind: 'worldbook', resource: encoded(projected)});
    } catch (_) {
      issues.worldbookLost = true;
    }
  }
  const scripts = card.extensions?.regex_scripts;
  if (scripts != null) {
    if (!Array.isArray(scripts) || scripts.length > 256) issues.regexLost = true;
    else for (const [index, raw] of scripts.entries()) {
      const rule = importRegex([raw], `${card.name} 的正则 ${index + 1}`, {
        newId: () => `character-regex-${index}`,
      })[0];
      if (!rule) { issues.regexLost = true; continue; }
      resources.push({kind: 'regex', index,
        resource: encoded({...rule, scriptType: 'scoped', enabled: raw.disabled !== true})});
    }
  }
  return {resources, issues};
}

function characterSuggestions(fields, document) {
  const statusHudSources = [];
  const extensions = fields.extensions;
  if (isObject(extensions)) {
    for (const key of ['status_bar', 'statusBar', 'statusbar']) {
      if (typeof extensions[key] === 'string' && extensions[key].trim()) {
        statusHudSources.push(encoder.encode(extensions[key]));
        break;
      }
    }
    if (Array.isArray(extensions.regex_scripts)) {
      for (const rule of extensions.regex_scripts) {
        if (typeof rule?.replaceString === 'string') statusHudSources.push(encoder.encode(rule.replaceString));
      }
    }
  }
  return {statusHudSources, ruleSources: [document],
    worldbookEntryCount: Array.isArray(fields.character_book?.entries) ? fields.character_book.entries.length : 0,
    regexSourceCount: Array.isArray(extensions?.regex_scripts) ? extensions.regex_scripts.length : 0};
}

const imageTypes = new Set(['icon', 'image', 'background', 'emotion', 'expression']);
const imageExtensions = new Set(['png', 'jpg', 'jpeg', 'webp', 'gif']);
const fontExtensions = new Set(['woff', 'woff2']);
const assetPath = /^[A-Za-z0-9_-][A-Za-z0-9_.-]*(?:\/[A-Za-z0-9_-][A-Za-z0-9_.-]*)*$/;

function assetDeclaration(value) {
  if (!isObject(value) || typeof value.uri !== 'string') return null;
  const path = value.uri.trim().replace(/^(?:embedd?ed:\/\/|__asset:|\.\/|\/(?=assets\/))/i, '');
  const lower = path.toLowerCase();
  if (path.length > 230 || !assetPath.test(path) || path.split('/').some(part => part.endsWith('.')) ||
      lower.startsWith('_nyx/') || lower.startsWith('native/') || lower.startsWith(`${cardEntry}/`)) return null;
  const dot = path.lastIndexOf('.');
  if (dot <= path.lastIndexOf('/')) return null;
  const extension = path.slice(dot + 1);
  const rawType = typeof value.type === 'string' ? value.type.toLowerCase() : '';
  let type;
  if (fontExtensions.has(extension)) type = 'font';
  else if (imageExtensions.has(extension)) type = imageTypes.has(rawType) ? rawType : 'image';
  else return null;
  const name = typeof value.name === 'string' && value.name.toLowerCase() === 'main' ? 'main' : value.name;
  return {
    path,
    declaration: {uri: `embedded://${path}`, type, ext: extension, ...(typeof name === 'string' ? {name} : {})},
  };
}

function prepareAsset(extension, bytes) {
  const tag = (start, stop) => String.fromCharCode(...bytes.subarray(start, stop));
  if (extension === 'png') return cleanPortrait(bytes);
  if (extension === 'jpg' || extension === 'jpeg') {
    return bytes.length >= 4 && bytes[0] === 255 && bytes[1] === 216 &&
      bytes[bytes.length - 2] === 255 && bytes[bytes.length - 1] === 217 ? bytes : null;
  }
  if (extension === 'webp') {
    const firstChunk = tag(12, 16);
    const staticImage = bytes.length >= 21 && tag(0, 4) === 'RIFF' && tag(8, 12) === 'WEBP' &&
      byteView(bytes).getUint32(4, true) === bytes.length - 8 &&
      (firstChunk === 'VP8 ' || firstChunk === 'VP8L' || (firstChunk === 'VP8X' && (bytes[20] & 2) === 0));
    return staticImage ? bytes : null;
  }
  if (extension === 'gif') {
    return /^GIF8[79]a$/.test(tag(0, 6)) && isSingleFrameGif(bytes) ? bytes : null;
  }
  const isWoff = extension === 'woff';
  const view = byteView(bytes);
  return bytes.length >= (isWoff ? 44 : 48) && tag(0, 4) === (isWoff ? 'wOFF' : 'wOF2') &&
    view.getUint32(8) === bytes.length && view.getUint16(12) && view.getUint16(14) === 0 ? bytes : null;
}

function isSingleFrameGif(bytes) {
  const colorTableSize = flags => (flags & 128) ? 3 << ((flags & 7) + 1) : 0;
  let offset = 13 + colorTableSize(bytes[10]);
  let image = false;
  while (offset < bytes.length) {
    const tag = bytes[offset++];
    if (tag === 0x3b) return image && offset === bytes.length;
    if (tag === 0x21) {
      if (![0xf9, 0xff, 0xfe].includes(bytes[offset++])) return false;
    } else if (tag === 0x2c && !image && offset + 9 < bytes.length) {
      image = true;
      offset += 10 + colorTableSize(bytes[offset + 8]);
    } else {
      return false;
    }
    // 图像和扩展的正文都由以零长度结尾的子块组成。
    while (offset < bytes.length && bytes[offset]) offset += 1 + bytes[offset];
    offset++;
  }
  return false;
}

async function archiveAssets(archive, values, maxBytes) {
  const files = new Map();
  const declarations = [];
  if (!Array.isArray(values)) return {files, declarations};
  const candidates = values.map(assetDeclaration).filter(Boolean);
  // 优先保留封面，其余素材按原有声明顺序处理。
  const isCover = ({declaration}) => declaration.type === 'icon' && declaration.name === 'main';
  const ordered = [...candidates.filter(isCover), ...candidates.filter(asset => !isCover(asset))];
  const names = new Set();
  for (const {path, declaration} of ordered) {
    const size = archive.sizeOf(path);
    const name = path.toLowerCase();
    if (!size || names.has(name)) continue;
    const declarationBytes = encoder.encode(JSON.stringify(declaration)).length + 1;
    if (storedZipEntrySize(path, size) + declarationBytes > maxBytes) continue;
    try {
      const bytes = prepareAsset(declaration.ext, await archive.readFile(path, size));
      if (!bytes) continue;
      files.set(path, bytes);
      declarations.push(declaration);
      names.add(name);
      maxBytes -= storedZipEntrySize(path, bytes.length) + declarationBytes;
    } catch (_) {
      // 当可选素材不可读时，仍保留卡片中的原始声明。
    }
  }
  return {files, declarations};
}

export async function importCharacter(input) {
  if (!(input instanceof Uint8Array) && !Array.isArray(input)) return null;
  if (!input.length || input.length > limits.inputBytes) return null;
  if (Array.isArray(input) && input.some(byte => !Number.isInteger(byte) || byte < 0 || byte > 255)) return null;
  const bytes = input instanceof Uint8Array ? input : Uint8Array.from(input);
  let documentBytes = bytes;
  let portrait;
  let archive;
  if (isPng(bytes)) {
    const png = await readCharacterPng(bytes, maxMetadataBytes);
    if (!png) return null;
    documentBytes = png.document;
    portrait = png.portrait;
  } else if (isCharacterZip(bytes)) {
    archive = readCharacterZip(bytes);
    documentBytes = await archive.readFile(cardEntry, limits.inputBytes);
  }

  const parsed = decodeJson(documentBytes);
  const root = parsed.value;
  if (isObject(root) && otherFormats.has(root.format)) return null;
  const recognizedSpec = typeof root?.spec === 'string' && root.spec.startsWith('chara_card_');
  const format = root?.spec === 'chara_card_v3' ? 'v3'
    : root?.spec === 'chara_card_v2' ? 'v2'
    : !has(root ?? {}, 'format') && (root?.spec === 'chara_card_v1' || !has(root ?? {}, 'spec')) ? 'v1' : null;
  if (!format) {
    return recognizedSpec ? {status: 'rejected', kind: 'character', reason: 'unsupported_character_spec'} : null;
  }
  const fields = characterFields(root);
  if (!fields) {
    return recognizedSpec ? {status: 'rejected', kind: 'character', reason: 'invalid_character_card'} : null;
  }
  if (!portrait && typeof fields.avatar === 'string' && fields.avatar.startsWith(embeddedPng)) {
    try {
      portrait = cleanPortrait(decodeBase64(fields.avatar.slice(embeddedPng.length)));
    } catch (_) {
      // 可选内嵌头像失败时保留角色字段，交由 UI 显示无头像。
    }
  }
  const serialized = encoder.encode(parsed.source);
  if (serialized.length > limits.inputBytes) return null;
  const budget = limits.inputBytes - storedZipEntrySize(cardEntry, serialized.length) - 22;
  const assets = archive ? await archiveAssets(archive, fields.assets, budget) : null;
  const offlineAssets = [];
  if (assets) for (const [path, bytes] of assets.files) offlineAssets.push({path, bytes});
  const attached = characterResources({...fields, name: fields.name});
  const fieldsProjection = projectCharacter(root, fields);
  const document = new Uint8Array(serialized);
  const portraitFormat = portrait ? 'png' : null;
  return {characterProjection: {
    format, document, portrait, portraitFormat, offlineAssets,
    resources: attached.resources, resourceIssues: attached.issues,
    suggestions: characterSuggestions(fields, document),
    card: encoder.encode(JSON.stringify(fieldsProjection)),
  }};
}
