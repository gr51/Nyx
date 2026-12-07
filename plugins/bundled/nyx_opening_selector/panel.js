// 构造开场选择的有界交互表单，文本转义后进入显式脚本沙箱。
import {esc, emptyPanel} from './runtime.js';
export function panel(state) {
  const {config, draft, confirmed, error, configError} = state;
  if (!config) return emptyPanel('开场选择', configError);
  const missing = config.dimensions.filter(d => d.required && !draft[d.id]?.length).map(d => d.label);
  const dirty = !confirmed || config.dimensions.some(d => JSON.stringify([...(draft[d.id] || [])].sort()) !== JSON.stringify([...(confirmed[d.id] || [])].sort()));
  return `<h1>${esc(config.title)}</h1>${config.description ? `<p>${esc(config.description)}</p>` : ''}${error ? `<p role="alert">${esc(error)}</p>` : ''}${config.dimensions.map(d => `<fieldset><legend>${esc(d.label)}${d.multiple ? `（可选 ${d.limit} 项）` : d.required ? '' : '（可不选）'}</legend>${d.description ? `<p class="muted">${esc(d.description)}</p>` : ''}<div class="chips">${d.options.map(o => {
    const selected = draft[d.id]?.includes(o.id);
    return `<button data-action="select" data-id="${esc(d.id)}" data-value="${esc(o.id)}" aria-pressed="${!!selected}"${o.description ? ` title="${esc(o.description)}"` : ''}${!selected && (draft[d.id]?.length || 0) >= d.limit && d.multiple ? ' disabled' : ''}>${esc(o.label)}</button>`;
  }).join('')}</div>${d.options.filter(o => draft[d.id]?.includes(o.id) && o.description).map(o => `<p class="muted">${esc(o.description)}</p>`).join('')}</fieldset>`).join('')}${missing.length ? `<p class="muted">还需选择：${esc(missing.join('、'))}</p>` : ''}<div class="actions">${confirmed ? '<button data-action="reset">重置重选</button>' : ''}<button class="primary" data-action="confirm"${missing.length || !dirty ? ' disabled' : ''}>${confirmed ? '更新开局' : '确认开局'}</button></div>`;
}
