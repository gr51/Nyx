// 渲染编队筛选、角色详情、加入移出操作及人数约束的交互面板。
import {esc, emptyPanel} from './runtime.js';
import {canToggle} from './model.js';
export function panel(state) {
  const {config, party, filters} = state;
  if (!config) return emptyPanel('角色编队', state.configError);
  const members = config.pool.filter(m => !filters.length || filters.includes(m.role) || m.tags.some(t => filters.includes(t)));
  return `<h1>${esc(config.title)} <small>${party.length}/${config.maxActive}</small></h1>${state.error ? `<p role="alert">${esc(state.error)}</p>` : ''}${config.filterTags.length > 1 ? `<div class="chips" role="group" aria-label="筛选">${config.filterTags.map((tag, i) => `<button data-action="filter" data-value="${i}" aria-pressed="${filters.includes(tag)}">${esc(tag)}</button>`).join('')}</div>` : ''}${members.map(m => {
    const active = party.includes(m.id), allowed = canToggle(config, party, m);
    return `<details><summary>${esc(m.name)} · ${active ? '在场' : '未上场'}${m.role ? ` · ${esc(m.role)}` : ''}</summary>${m.tags.length ? `<p class="muted">${esc(m.tags.join(' · '))}</p>` : ''}${m.summary ? `<p>${esc(m.summary)}</p>` : ''}${Object.keys(m.stats).length ? `<dl>${Object.entries(m.stats).map(([k,v]) => `<div><dt>${esc(k)}</dt><dd>${esc(v)}</dd></div>`).join('')}</dl>` : ''}<div class="actions"><button data-action="toggle" data-id="${esc(m.id)}"${allowed ? '' : ' disabled'}>${m.locked ? '固定在场' : active ? '移出队伍' : party.length >= config.maxActive ? '队伍已满' : '加入队伍'}</button></div></details>`;
  }).join('')}${members.length ? '' : '<p class="muted">没有符合筛选的角色</p>'}`;
}
