// 校验剧情事件与历史记录，提供标签处理和正式资源目录导入映射。
import {map, list} from './runtime.js';
export const styles = ['温柔发糖', '奇遇冒险', '悬疑伏笔'];
export const count = value => typeof value === 'number' && Number.isFinite(value) ? Math.trunc(Math.max(0, Math.min(1000000000, value))) : 0;
export const record = scope => map(scope.dynamicStoryEvents) || {};
export const eventPattern = () => /<story-event>([\s\S]{1,400}?)<\/story-event>/g;
export function history(value) {
  return list(value.history, 1024).filter(map).filter(item => typeof item.title === 'string' && item.title.length <= 80 && typeof item.event === 'string' && item.event.length <= 1200).slice(0, 16).map(item => ({title:item.title, event:item.event, turn:count(item.turn), ...(styles.includes(item.style) ? {style:item.style} : {}), intensity:Math.max(1, Math.min(5, count(item.intensity)))}));
}
export function settings(value) {
  const bounded = (key, fallback, max, min = 1) => typeof value[key] === 'number' && Number.isFinite(value[key]) ? Math.max(min, Math.min(max, Math.trunc(value[key]))) : fallback;
  return {enabled:value.enabled !== false, interval:bounded('interval', 3, 50), intensity:bounded('intensity', 2, 5), style:styles.includes(value.style) ? value.style : styles[0], promptDepth:bounded('promptDepth', 0, 32, 0)};
}
export function parseEvent(output) {
  if (typeof output !== 'string' || output.length > 8192) throw new Error('推演输出过长');
  let source = output.trim(); if (source.startsWith('```json\n') && source.endsWith('```')) source = source.slice(8, -3).trim();
  const json = map(JSON.parse(source));
  if (!json || Object.keys(json).length !== 2 || typeof json.title !== 'string' || typeof json.event !== 'string') throw new Error('推演输出格式无效');
  const title = json.title.trim(), event = json.event.trim();
  if (!title || title.length > 80 || !event || event.length > 1200 || /[\x00-\x08\x0b\x0c\x0e-\x1f]/.test(title + event)) throw new Error('推演内容无效');
  return {title, event};
}
export function importEvents(bytes) {
  if (!Array.isArray(bytes) || bytes.length > 262144) return null;
  let json; try { json = JSON.parse(new TextDecoder('utf-8', {fatal:true}).decode(new Uint8Array(bytes))); } catch (_) { return null; }
  if (!map(json) || json.format !== 'nyx.story-events' || !Array.isArray(json.events)) return null;
  const phrases = json.events.filter(map).slice(0, 64).filter(item => typeof item.title === 'string' && item.title.trim() && item.title.length <= 80 && typeof item.event === 'string' && item.event.trim() && item.event.length <= 1200).map(item => ({id:crypto.randomUUID().replace(/-/g, ''), name:item.title.trim(), actionName:item.title.trim(), text:item.event.trim(), revision:1}));
  return phrases.length ? {catalog:{version:12, revision:1, defaultPresetId:null, defaultWorldbookIds:[], characterWorldbookBindings:{}, presets:[], worldbooks:[], regexRules:[], quickPhrases:phrases}} : null;
}
