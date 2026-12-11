// 将酒馆角色 JSON、PNG 和 CHARX 转换为 NyxCard，保留原始兼容字段与静态素材。
import {decodeJson, isObject, limits} from './values.js';
import {byteView, decodeBase64} from './binary.js';
import {cleanPortrait, isPng, readCharacterPng} from './png.js';
import {isCharacterZip, readCharacterZip, storedZipEntrySize, writeStoredZip} from './zip.js';
import {importWorldbook} from './worldbook.js';
import {importRegex} from './regex.js';

const characterSpecs = new Set(['chara_card_v2', 'chara_card_v3']);
const otherFormats = new Set([
  'nyxcard', 'nyx.quick-phrases', 'nyx-resource-catalog', 'nyx-model-configuration',
  'nyx-model-backup', 'nyx-backup', 'tables@1',
]);
const tavernApiCall = /\b(?:TavernHelper|SillyTavern)\s*(?:\.|\[)|\b(?:getChatMessages|setChatMessages|createChatMessages|deleteChatMessages|rotateChatMessages|getVariables|getAllVariables|replaceVariables|insertOrAssignVariables|updateVariablesWith|injectPrompts|uninjectPrompts|generateRaw|generate|stopGenerationById|eventOn|eventOnce|eventEmit|eventMakeFirst|eventMakeLast|triggerSlash|getWorldbook|replaceWorldbook|updateWorldbookWith|getLorebookEntries|getWorldbookNames)\s*\(/i;
const frontendMarkup = /<!doctype\s+html\b|<(?:script|html|head|body|iframe|style|div|section|article|button|input|textarea|form|table|details|summary|svg|canvas|video|audio|link)\b/i;
const stringFields = ['description', 'first_mes', 'personality', 'scenario'];
const cardEntry = 'card.json';
const coverEntry = '_nyx/portrait.png';
const embeddedPng = 'data:image/png;base64,';
const maxMetadataBytes = 32 * 1024 * 1024;
const maxNyxCardDepth = 16;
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

function validateDepth(value, depth = 1) {
  if (value === null || typeof value !== 'object') return;
  if (depth > maxNyxCardDepth) throw new Error('character_document_depth');
  for (const child of Object.values(value)) validateDepth(child, depth + 1);
}

function nyxCard(fields) {
  const card = {...fields};
  if (typeof card.creator_notes !== 'string' || !card.creator_notes) {
    if (typeof card.creatorcomment === 'string') card.creator_notes = card.creatorcomment;
  }
  const document = {format: 'nyxcard', version: 1, origin: 'tavern', card};
  if (isObject(card.extensions?.depth_prompt)) card.depth_prompt = {...card.extensions.depth_prompt};
  const resources = characterResources(card);
  if (resources) document.resources = resources;
  if (requiresTavernRuntime(card)) {
    document.runtime = {protocol: 'tavernCompatibility'};
  }
  return document;
}

function characterResources(card) {
  const book = card.character_book;
  const scripts = card.extensions?.regex_scripts;
  if (book == null && scripts == null) return null;
  let nextEntry = 0;
  let worldbook = null;
  if (book != null) {
    try {
      worldbook = importWorldbook(book, `${card.name} 的世界书`, {
        newId: prefix => prefix === 'entry' ? `entry-${nextEntry++}` : 'character-worldbook',
      });
    } catch (_) {
      // 原文保留在卡体，宿主通过无效资源占位报告附带世界书失败。
    }
    worldbook ??= {};
  }
  const regexSource = scripts == null ? [] : Array.isArray(scripts) && scripts.length <= 256 ? scripts : [null];
  const regexRules = regexSource.map((raw, index) => {
    const rule = importRegex([raw], `${card.name} 的正则 ${index + 1}`, {
      newId: () => `character-regex-${index}`,
    })[0];
    return rule ? {...rule, scriptType: 'scoped', enabled: raw?.disabled !== true} : null;
  });
  return {version: 1, worldbook, regexRules};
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

  const fields = characterFields(decodeJson(documentBytes).value);
  if (!fields) return null;
  const document = nyxCard(fields);
  const avatar = document.card.avatar;
  if (typeof avatar === 'string' && avatar.startsWith(embeddedPng)) {
    delete document.card.avatar;
    if (!portrait) {
      try {
        portrait = cleanPortrait(decodeBase64(avatar.slice(embeddedPng.length)));
      } catch (_) {
        // 无效的可选内嵌头像不妨碍导入角色正文。
      }
    }
  }
  validateDepth(document);
  const cardBytes = encoder.encode(JSON.stringify(document));
  if (cardBytes.length > limits.inputBytes) return null;

  let budget = limits.inputBytes - 22 - storedZipEntrySize(cardEntry, cardBytes.length);
  const portraitSize = portrait ? storedZipEntrySize(coverEntry, portrait.length) : 0;
  const hasPortrait = portraitSize > 0 && portraitSize <= budget;
  if (hasPortrait) budget -= portraitSize;
  const assets = archive ? await archiveAssets(archive, fields.assets, budget - 12) : null;
  if (!hasPortrait && !assets?.files.size) return {character: cardBytes};

  const files = new Map();
  if (assets?.files.size) {
    document.assets = assets.declarations;
    files.set(cardEntry, encoder.encode(JSON.stringify(document)));
    for (const [path, contents] of assets.files) files.set(path, contents);
  } else {
    files.set(cardEntry, cardBytes);
  }
  if (hasPortrait) files.set(coverEntry, portrait);
  return {character: writeStoredZip(files, limits.inputBytes)};
}
