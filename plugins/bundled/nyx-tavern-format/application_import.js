// 注册可在应用导入入口调用的酒馆角色卡、聊天和资源解析器。
import {decodeJson, catalog, label, isObject, limits} from './values.js';
import {importPreset} from './preset.js';
import {importWorldbook} from './worldbook.js';
import {importRegex} from './regex.js';
import {importQuickPhrases} from './quick_phrase.js';
import {importCharacter} from './character.js';
import {decodeChat} from './chat.js';

export function importResources(fileName, bytes) {
  const {value, source} = decodeJson(bytes);
  if (isObject(value)) {
    if (Object.prototype.hasOwnProperty.call(value, 'format')) return null;
    if (Object.prototype.hasOwnProperty.call(value, 'spec') && value.spec !== 'lorebook_v3') return null;
    if (value.type === 'script' && typeof value.name === 'string' && typeof value.content === 'string') return null;
    if (typeof value.name === 'string' && typeof value.description === 'string' && typeof value.first_mes === 'string') return null;
    if (typeof value.user_name === 'string' && typeof value.character_name === 'string' && isObject(value.chat_metadata)) return null;
  }
  const name = label(typeof fileName === 'string' ? fileName.replace(/\.[^.]*$/, '') : '', '导入资源');
  const output = catalog();
  const phrases = importQuickPhrases(value);
  if (phrases !== null) {
    output.quickPhrases.push(...phrases);
    return phrases.length ? {catalog: output} : null;
  }
  const preset = importPreset(value, source, name);
  if (preset) output.presets.push(preset);
  else {
    const book = importWorldbook(value, name);
    if (book) output.worldbooks.push(book);
    else output.regexRules.push(...importRegex(value, name));
  }
  if (!output.presets.length && !output.worldbooks.length && !output.regexRules.length) return null;
  return {catalog: output};
}

const helperScriptNotice = Object.freeze({
  label: '酒馆助手 (JSR) 脚本',
  message:
    '这是酒馆助手 (JSR) 脚本（如数据库本体、TSE、MieMie-Hub），不会在导入时自动执行外部代码。\n' +
    '可按需在「原生规则与变量」页面静态分析并提取变量草案，' +
    '或启用酒馆助手兼容插件后按需运行。',
  requiresCompatibilityMode: true,
});

function detectHelperScriptNotice(bytes) {
  try {
    const {value} = decodeJson(bytes);
    if (!isObject(value) || Object.prototype.hasOwnProperty.call(value, 'format') ||
        Object.prototype.hasOwnProperty.call(value, 'spec')) {
      return null;
    }
    if (value.type === 'script' && typeof value.name === 'string' && typeof value.content === 'string') {
      return {notice: helperScriptNotice};
    }
  } catch (_) {
    return null;
  }
  return null;
}

export async function activate({sdk}) {
  // 会话脚本宿主可能不授予应用导入能力；拒绝时跳过该导入器，不让整个包加载失败。
  const register = async value => {
    try {
      await sdk.extensions.registerImporter(value);
    } catch (error) {
      console.warn('[nyx-tavern-format] importer unavailable', value.id, error && error.message);
    }
  };
  await register({
    id: 'st-chat-jsonl', label: '酒馆聊天记录', priority: 0,
    callback: ({fileName, bytes}) => {
      if (typeof fileName !== 'string' || !/\.jsonl$/i.test(fileName)) return null;
      try {
        const result = decodeChat(bytes);
        return result ? {chat: result} : {status: 'rejected', kind: 'chat', reason: 'invalid_chat_jsonl'};
      } catch (_) {
        return {status: 'rejected', kind: 'chat', reason: 'invalid_chat_jsonl'};
      }
    },
  });
  await register({
    id: 'st-character', label: '酒馆角色卡', priority: 0,
    callback: async ({bytes}) => {
      try {
        const result = await importCharacter(bytes);
        if (!result) console.warn('[nyx-tavern-format] character import skipped', bytes?.length, limits.inputBytes);
        return result;
      } catch (error) {
        console.warn('[nyx-tavern-format] character import failed', error && error.message);
        if (error && error.message === 'invalid_character_runtime') {
          return {status: 'rejected', kind: 'character', reason: 'invalid_character_runtime'};
        }
        return null;
      }
    },
  });
  await register({
    id: 'st-resources', label: '酒馆预设、世界书、正则与快捷短语', priority: 0,
    callback: ({fileName, bytes}) => {
      try {
        const result = importResources(fileName, bytes);
        if (!result) return null;
        return {catalog: new TextEncoder().encode(JSON.stringify(result.catalog))};
      } catch (error) {
        if (error && error.message === 'invalid_preset_order') {
          return {status: 'rejected', kind: 'resource', reason: 'invalid_preset_order'};
        }
        return null;
      }
    },
  });
  await register({
    id: 'st-helper-script', label: '酒馆助手脚本提示', priority: -10,
    callback: ({bytes}) => detectHelperScriptNotice(bytes),
  });
}
