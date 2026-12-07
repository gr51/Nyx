// 渲染手机消息、联系人、动态和备忘四页，操作经当前沙箱租约提交。
import {esc, display, read} from './runtime.js';
export function panel(owner) {
  const {state, config, variables, tab, openContactId} = owner;
  const unread = state.contacts.reduce((sum, c) => sum + (c.unread || 0), 0);
  const tabs = [['messages','消息'],['contacts','联系人'],['moments','动态'],['notes','备忘']];
  let body = '';
  const avatar = contact => {
    const seed = config.contacts.find(c => c.id === contact.id);
    return `<span class="badge"${seed?.color ? ` style="border-color:${seed.color}"` : ''}>${esc(seed?.avatar || contact.name.slice(0, 1))}</span>`;
  };
  if (tab === 'messages') {
    const contact = state.contacts.find(c => c.id === openContactId);
    if (contact) body = `<div class="row"><button data-action="close">返回</button>${avatar(contact)}<h2>${esc(contact.name)}</h2></div><div class="thread">${(state.threads[contact.id] || []).map(m => `<div class="bubble ${m.s === 'u' ? 'user' : ''}"><small>${esc(m.s === 'u' ? config.owner : contact.name)}</small><div>${esc(m.t)}</div></div>`).join('') || '<p class="muted">还没有消息</p>'}</div><form data-action="send" data-id="${esc(contact.id)}"><label>消息<textarea name="text" maxlength="500" required></textarea></label><div class="actions"><button class="primary" type="submit">发送</button></div></form>`;
    else body = state.contacts.map(c => {
      const latest = state.threads[c.id]?.at(-1);
      return `<section>${avatar(c)} <strong>${esc(c.name)}</strong>${c.unread ? ` <span class="badge">${c.unread} 条未读</span>` : ''}<p class="muted">${esc(latest?.t || c.note || '还没有消息')}</p><button data-action="open" data-id="${esc(c.id)}">打开会话</button></section>`;
    }).join('');
  } else if (tab === 'contacts') body = state.contacts.map(c => {
    const affinity = read(variables, c.var), status = read(variables, c.status);
    return `<section>${avatar(c)} <strong>${esc(c.name)}</strong><p class="muted">${esc([c.note, c.online ? '在线' : '离线', status == null ? '' : `状态：${display(status)}`].filter(Boolean).join(' · '))}</p>${affinity == null ? '' : `<p>好感 ${esc(display(affinity))}</p>`}<button data-action="open" data-id="${esc(c.id)}">发消息</button></section>`;
  }).join('');
  else if (tab === 'moments') body = `<form data-action="post"><label>发布动态<textarea name="text" maxlength="500" required></textarea></label><div class="actions"><button type="submit">发布</button></div></form>${state.moments.map(m => `<section><strong>${esc(m.author)}</strong><p>${esc(m.text)}</p><button data-action="like" data-id="${esc(m.id)}" aria-pressed="${m.liked}">${m.liked ? '已点赞' : '点赞'}</button>${m.comments.map(c => `<p><small>${esc(c.a)}</small> ${esc(c.t)}</p>`).join('')}<form data-action="comment" data-id="${esc(m.id)}"><label>评论<input name="text" maxlength="500" required></label><button type="submit">评论</button></form></section>`).join('') || '<p class="muted">还没有动态</p>'}`;
  else if (tab === 'notes') body = `<form data-action="note"><label>标题<input name="title" maxlength="32"></label><label>内容<textarea name="text" maxlength="500" required></textarea></label><label>类型<select name="kind"><option value="memo">备忘</option><option value="photo">照片记录</option></select></label><div class="actions"><button type="submit">添加</button></div></form>${state.notes.map(n => `<section><h2>${esc(n.title || (n.kind === 'photo' ? '照片记录' : '备忘'))}</h2><p>${esc(n.text)}</p><button data-action="removeNote" data-id="${esc(n.id)}">删除</button></section>`).join('')}`;
  return `<div${config.accent ? ` style="--accent:${config.accent}"` : ''}><h1>${esc(config.title)}${unread ? ` <small>${unread} 条未读</small>` : ''}</h1>${owner.error ? `<p role="alert">${esc(owner.error)} <button data-action="retry">重试</button></p>` : ''}<nav class="chips" aria-label="手机应用">${tabs.map(([key, label]) => `<button data-action="tab" data-id="${key}" aria-pressed="${tab === key}">${label}</button>`).join('')}</nav>${body}</div>`;
}
