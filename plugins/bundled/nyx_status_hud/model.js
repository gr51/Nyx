// 校验增强状态栏七种声明式节点、变量路径及动作预算。
import {map, list, key, text, number, clone} from './runtime.js';
export function parseConfig(raw) {
  const json = map(raw); if (!json) throw new Error('状态栏配置必须是对象');
  if (!Array.isArray(json.nodes) || !json.nodes.length) throw new Error('状态栏至少需要一个节点');
  let budget = 0;
  function fields(raw, required) {
    if (raw == null) return [];
    if (!Array.isArray(raw) || raw.length > 24) throw new Error('items 最多 24 项');
    return raw.map(item => {
      const value = map(item), label = text(value?.label, 24), path = value?.key;
      if (!label || required && path == null || path != null && !key(path)) throw new Error('items 需要有效 label 与 key');
      return {label, key:path ?? null};
    });
  }
  function node(raw, depth, path) {
    if (++budget > 128) throw new Error('状态栏节点过多');
    const value = map(raw); if (!value) throw new Error(`${path} 必须是对象`);
    const result = {kind:value.kind, label:text(value.label, 40), min:number(value.min) ?? 0, id:path};
    const requireLabel = () => { if (!result.label) throw new Error(`${path} 需要 label`); };
    const variable = (name = 'key', required = false) => {
      const data = value[name]; if (data != null && !key(data) || required && data == null) throw new Error(`${path} 的 ${name} 无效`);
      return data ?? null;
    };
    switch (value.kind) {
      case 'statBar':
        requireLabel(); result.key = variable('key', true); result.maxKey = variable('maxKey'); result.max = number(value.max);
        if (result.max == null && !result.maxKey) throw new Error(`${path} 需要 max 或 maxKey`); break;
      case 'keyValueGrid':
        result.fields = fields(value.items, true); if (!result.fields.length) throw new Error(`${path} 需要 items`); break;
      case 'badgeRow':
        result.fields = fields(value.items, false); result.key = variable();
        if (!result.fields.length && !result.key) throw new Error(`${path} 需要 key 或 items`); break;
      case 'choiceChips':
        requireLabel(); result.key = variable('key', true); result.multiple = value.multiple === true;
        if (!Array.isArray(value.options) || !value.options.length || value.options.length > 24) throw new Error(`${path} 需要 1 到 24 个 options`);
        result.choices = value.options.map(item => {
          const choice = map(item), label = text(choice?.label, 24), data = choice?.value;
          if (!label || !['string','number','boolean'].includes(typeof data) || typeof data === 'number' && !Number.isFinite(data)) throw new Error(`${path} 的选项需要 label 与标量 value`);
          if (typeof data === 'string' && data.length > 8192) throw new Error('选项值过长');
          return {label, value:data};
        }); break;
      case 'actionButton': {
        requireLabel(); result.icon = text(value.icon, 24); result.set = Object.create(null); result.add = Object.create(null);
        const set = map(value.set) || {}, add = map(value.add) || {};
        if (Object.keys(set).length + Object.keys(add).length > 128) throw new Error('状态动作变量过多');
        for (const [path, data] of Object.entries(set)) { if (!key(path)) throw new Error('set 变量键无效'); result.set[path] = clone(data); }
        for (const [path, spec] of Object.entries(add)) {
          const item = map(spec), by = number(item ? item.by : spec);
          if (!key(path) || by == null) throw new Error('add 条目无效');
          result.add[path] = {by, min:number(item?.min), max:number(item?.max)};
        }
        result.toggle = list(value.toggle, 16); if (result.toggle.some(path => !key(path))) throw new Error('toggle 变量键无效');
        result.event = value.event ?? null;
        if (result.event != null && (typeof result.event !== 'string' || !/^[a-zA-Z0-9_.-]{1,64}$/.test(result.event))) throw new Error('event 无效');
        if (!Object.keys(set).length && !Object.keys(add).length && !result.toggle.length && !result.event) throw new Error('动作需要 set、add、toggle 或 event');
        break;
      }
      case 'collapsible':
        requireLabel(); if (depth >= 4) throw new Error('状态栏嵌套过深');
        if (!Array.isArray(value.children) || !value.children.length) throw new Error('折叠节点需要 children');
        result.initiallyExpanded = value.initiallyExpanded !== false;
        result.children = value.children.map((child, i) => node(child, depth + 1, `${path}.${i}`)); break;
      case 'inventoryGrid': result.key = variable('key', true); break;
      default: throw new Error(`${path} 的 kind 不受支持`);
    }
    return result;
  }
  const compact = json.compact ?? [];
  if (!Array.isArray(compact) || compact.length > 6) throw new Error('compact 最多 6 项');
  return {title:text(json.title, 40) || '状态', nodes:json.nodes.map((n, i) => node(n, 1, String(i))), compact:compact.map(item => {
    const value = map(item), label = text(value?.label, 16);
    if (!label || !key(value?.key) || value.maxKey != null && !key(value.maxKey)) throw new Error('compact 条目需要有效 label 与 key');
    return {label, key:value.key, min:number(value.min) ?? 0, max:number(value.max), maxKey:value.maxKey ?? null};
  })};
}
export function findNode(nodes, id) {
  for (const node of nodes) { if (node.id === id) return node; const child = node.children && findNode(node.children, id); if (child) return child; }
  return null;
}
