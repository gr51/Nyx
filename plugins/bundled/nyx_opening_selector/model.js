// 解析开场维度配置并校验变量映射、默认选项及恢复的确认状态。
import {map, list, id, key, text, integer, clone} from './runtime.js';
export function parseConfig(raw) {
  const value = map(raw); if (!value) throw new Error('开场选择配置必须是对象');
  if (!Array.isArray(value.dimensions) || !value.dimensions.length || value.dimensions.length > 16) throw new Error('开场维度需为 1 到 16 项');
  const dimensions = [], seen = new Set();
  for (const item of value.dimensions) {
    const d = map(item), label = text(d?.label, 40);
    if (!d || !id(d.id) || seen.has(d.id) || !label) throw new Error('开场维度缺少唯一 id 或 label');
    seen.add(d.id);
    if (!Array.isArray(d.options) || !d.options.length || d.options.length > 32) throw new Error(`维度 ${d.id} 的选项需为 1 到 32 项`);
    const ids = new Set(), options = [];
    for (const rawOption of d.options) {
      const o = map(rawOption), name = text(o?.label, 40);
      if (!o || !id(o.id) || ids.has(o.id) || !name) throw new Error(`维度 ${d.id} 的选项缺少唯一 id 或 label`);
      ids.add(o.id); const variables = Object.create(null);
      if (o.variables != null) {
        const entries = map(o.variables); if (!entries || Object.keys(entries).length > 32) throw new Error('选项变量需为不超过 32 项的对象');
        for (const [path, data] of Object.entries(entries)) { if (!key(path)) throw new Error(`变量键无效：${path}`); variables[path] = clone(data); }
      }
      if (o.prompt != null && !text(o.prompt, 2000)) throw new Error('选项 prompt 无效或超过 2000 字');
      options.push({id:o.id, label:name, description:text(o.description, 200), prompt:text(o.prompt, 2000), variables});
    }
    const mode = d.mode ?? 'single'; if (!['single', 'multiple'].includes(mode)) throw new Error(`维度 ${d.id} 的 mode 无效`);
    const max = d.max == null ? null : integer(d.max, 1, options.length);
    if (d.max != null && max == null) throw new Error(`维度 ${d.id} 的 max 无效`);
    const limit = mode === 'single' ? 1 : max ?? options.length;
    dimensions.push({id:d.id, label, description:text(d.description, 200), options, multiple:mode === 'multiple', required:d.required !== false, limit,
      defaults:list(d.defaults, options.length).filter(option => ids.has(option)).slice(0, limit)});
  }
  const selectionVariable = value.selectionVariable ?? 'opening'; if (!key(selectionVariable)) throw new Error('selectionVariable 无效');
  return {dimensions, title:text(value.title, 40) || '开场选择', description:text(value.description, 400), selectionVariable, promptHeader:text(value.promptHeader, 40) || '开局设定'};
}
export function restore(config, raw) {
  try {
    const state = map(JSON.parse(raw)), selection = map(state?.selection); if (!selection) return null;
    const result = Object.create(null);
    for (const dimension of config.dimensions) result[dimension.id] = list(selection[dimension.id], dimension.options.length).filter(value => dimension.options.some(option => option.id === value)).slice(0, dimension.limit);
    return Object.values(result).some(ids => ids.length) ? {selection:result, writtenKeys:list(state.writtenKeys, 256).filter(key)} : null;
  } catch (_) { return null; }
}
export function fragment(config, selection) {
  if (!config || !selection) return null;
  const lines = [];
  for (const dimension of config.dimensions) {
    const options = dimension.options.filter(option => selection[dimension.id]?.includes(option.id));
    if (!options.length) continue;
    lines.push(`- ${dimension.label}：${options.map(option => option.label).join('、')}`);
    for (const option of options) if (option.prompt) lines.push(`  ${option.prompt}`);
  }
  return lines.length ? `[${config.promptHeader}]\n${lines.join('\n')}` : null;
}
