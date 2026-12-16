// 呈现剧情推演控制、最近回复标签与可复用的事件历史。
import {esc} from './runtime.js';
export function panel(state) {
  return `<h1>剧情事件</h1>${state.notice ? `<p${state.failed ? ' role="alert"' : ''}>${esc(state.notice)}</p>` : ''}<div class="actions"><button data-action="trigger"${state.busy ? ' disabled' : ''}>${state.busy ? '正在推演…' : '推演下一轮事件'}</button><button data-action="cancel">取消推演并撤回线索</button></div>${state.events.length ? `<section><h2>最近回复</h2>${state.events.map(event => `<p>${esc(event)}</p>`).join('')}</section>` : ''}${state.history.length ? state.history.slice().reverse().map(item => `<section><h2>${esc(item.title)}</h2><p>${esc(item.event)}</p><small>回合 ${item.turn}${item.style ? ` · ${esc(item.style)}` : ''}</small></section>`).join('') : '<p class="muted">暂无剧情事件</p>'}${state.attachedCard ? `<p class="muted">角色卡：${esc(state.attachedCard)}</p>` : ''}`;
}
