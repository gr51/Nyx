// 呈现状态数值、徽章、物品与可交互选择和动作；所有数据使用文本转义。
import {map, list, own, read, number, integer, text, display, esc, emptyPanel} from './runtime.js';
const icons = Object.assign(Object.create(null), {
  add:'＋', remove:'−', check:'✓', edit:'✎', favorite:'♡', info:'ⓘ', star:'☆', shield:'🛡',
  heal:'🩹', bag:'🎒', map:'🗺', people:'👥', flag:'⚑', refresh:'↻',
});
function icon(name, fallback) {
  return `<span aria-hidden="true">${esc(icons[name] || fallback)}</span> `;
}
export function metric(item, variables) {
  const value = number(read(variables, item.key)), max = number(read(variables, item.maxKey)) ?? item.max, min = item.min ?? 0;
  const format = value => Number.isInteger(value) ? String(value) : value.toFixed(1);
  if (value == null) return {kind:'value', label:item.label, displayText:'—'};
  if (max == null || max <= min) return {kind:'value', label:item.label, value, displayText:format(value)};
  return {kind:'bar', label:item.label, value, displayText:`${format(value)}/${format(max)}`, progress:Math.max(0, Math.min(1, (value - min) / (max - min)))};
}
function stat(item, variables) {
  const value = metric(item, variables);
  return `<div><div class="row"><strong>${esc(value.label)}</strong><span>${esc(value.displayText)}</span></div>${value.kind === 'bar' ? `<progress value="${value.progress}" max="1" aria-label="${esc(`${value.label} ${value.displayText}`)}" title="${esc(value.displayText)}"></progress>` : ''}</div>`;
}
function badges(node, variables) {
  const result = [], raw = read(variables, node.key);
  if (Array.isArray(raw)) result.push(...raw.slice(0, 24).filter(v => v != null).map(display));
  else if (raw != null && raw !== false && raw !== '') result.push(display(raw));
  for (const field of node.fields) {
    const value = read(variables, field.key);
    if (!field.key || value === true) result.push(field.label);
    else if (value != null && value !== false && value !== '') result.push(`${field.label} ${display(value)}`);
  }
  return result;
}
function inventory(raw) {
  if (map(raw)) return Object.entries(raw).slice(0, 200).map(([name, count]) => ({name:text(name, 40), count:integer(count) ?? 0})).filter(i => i.name && i.count > 0);
  return list(raw, 200).map(item => {
    if (text(item, 40)) return {name:text(item, 40), count:1};
    const value = map(item); if (!value) return null;
    return {name:text(value.name, 40), count:own(value, 'count') ? integer(value.count) ?? 0 : 1, description:text(value.description, 400), icon:text(value.icon, 24)};
  }).filter(i => i?.name && i.count > 0);
}
function renderNode(node, variables) {
  const heading = node.label ? `<h2>${esc(node.label)}</h2>` : '';
  switch (node.kind) {
    case 'statBar': return `<section>${stat(node, variables)}</section>`;
    case 'keyValueGrid': return `<section>${heading}<dl>${node.fields.map(f => `<div><dt>${esc(f.label)}</dt><dd>${esc(display(read(variables, f.key)))}</dd></div>`).join('')}</dl></section>`;
    case 'badgeRow': return `<section>${heading}<div class="chips">${badges(node, variables).map(t => `<span class="badge">${esc(t)}</span>`).join('')}</div></section>`;
    case 'choiceChips': {
      const raw = read(variables, node.key), selected = Array.isArray(raw) ? raw : raw == null ? [] : [raw];
      return `<fieldset><legend>${esc(node.label)}</legend><div class="chips">${node.choices.map((choice, index) => `<button data-action="choose" data-id="${node.id}" data-value="${index}" aria-pressed="${selected.includes(choice.value)}">${esc(choice.label)}</button>`).join('')}</div></fieldset>`;
    }
    case 'actionButton': return `<section><button data-action="run" data-id="${node.id}">${node.icon ? icon(node.icon, 'ϟ') : ''}${esc(node.label)}</button></section>`;
    case 'collapsible': return `<details${node.initiallyExpanded ? ' open' : ''}><summary>${esc(node.label)}</summary>${node.children.map(child => renderNode(child, variables)).join('')}</details>`;
    case 'inventoryGrid': {
      const items = inventory(read(variables, node.key));
      return `<section>${heading}${items.length ? `<dl>${items.map(i => `<div><dt>${icon(i.icon, '▣')}${esc(i.name)} × ${i.count}</dt><dd>${esc(i.description || '')}</dd></div>`).join('')}</dl>` : '<p class="muted">暂无物品</p>'}</section>`;
    }
    default: return '';
  }
}
export function panel(state) {
  if (!state.config) return emptyPanel('状态面板', state.configError);
  return `<h1>${esc(state.config.title)}</h1>${state.error ? `<p role="alert">${esc(state.error)}</p>` : ''}${state.config.compact.length ? `<section>${state.config.compact.map(item => stat(item, state.variables)).join('')}</section>` : ''}${state.config.nodes.map(node => renderNode(node, state.variables)).join('')}<div class="actions"><button data-action="refresh">刷新状态</button></div>`;
}
