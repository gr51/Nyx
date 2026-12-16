// 解析有界手机协议、合并联系人消息与动态，并构造下一轮手机上下文。
import {map, list} from './runtime.js';
import {clean, validId, normalize} from './model.js';
export const fresh = () => globalThis.crypto.randomUUID().replace(/-/g, '').slice(0, 20);
export function parse(text) {
  if (typeof text !== 'string' || !text.includes('<nyx-phone>')) return [];
  const actions = []; let blocks = 0;
  for (const match of text.matchAll(/<nyx-phone>([\s\S]*?)<\/nyx-phone>/g)) {
    if (++blocks > 8) break;
    let body = match[1].trim();
    if (body.startsWith('```')) { const start = body.indexOf('\n'), end = body.lastIndexOf('```'); if (start >= 0 && end > start) body = body.slice(start + 1, end).trim(); }
    if (!body || body.length > 8192) continue;
    let json; try { json = JSON.parse(body); } catch (_) { continue; }
    const items = Array.isArray(json) ? json : Array.isArray(json?.actions) ? json.actions : map(json) ? [json] : [];
    for (const raw of items) {
      if (actions.length >= 16) return actions;
      if (!map(raw)) continue;
      const action = raw.action ?? raw.type, text = clean(raw.text, 500);
      if (action === 'message') {
        const contact = clean(raw.from ?? raw.contact, 32); if (contact && text) actions.push({action, contact, text});
      } else if (action === 'moment') {
        const author = clean(raw.author ?? raw.from, 32), reply = raw.reply_to ?? raw.replyTo;
        const comments = list(raw.comments, 10).filter(map).map(c => ({a:clean(c.author, 32), t:clean(c.text, 500)})).filter(c => c.a && c.t);
        const replyTo = validId(reply) ? reply : null;
        if (author && (text || replyTo && comments.length)) actions.push({action, author, text, replyTo, comments});
      } else if (action === 'contact_update') {
        const contact = clean(raw.contact ?? raw.id ?? raw.name, 32), online = raw.online ?? raw.status;
        if (contact) actions.push({action, contact, name:clean(raw.rename ?? (raw.contact != null ? raw.name : null), 32), note:clean(raw.note, 80), online:[true,'online'].includes(online) ? true : [false,'offline'].includes(online) ? false : null});
      } else if (action === 'note' && text) actions.push({action, title:clean(raw.title, 32), text, photo:raw.kind === 'photo'});
    }
  }
  return actions;
}
export function apply(state, actions, openId) {
  const next = JSON.parse(JSON.stringify(state));
  const resolve = key => {
    let contact = next.contacts.find(c => c.id === key || c.name === key);
    if (!contact && next.contacts.length >= 24) return next.contacts.at(-1);
    if (!contact) { contact = {id:`c-${fresh()}`, name:key, note:'', online:true, unread:0}; next.contacts.push(contact); }
    return contact;
  };
  for (const action of actions) {
    const at = Date.now();
    if (action.action === 'message') {
      const contact = resolve(action.contact);
      next.threads[contact.id] = [...(next.threads[contact.id] || []), {id:fresh(), s:'c', t:action.text, at, sy:true}].slice(-40);
      if (contact.id !== openId) contact.unread = Math.min(999, (contact.unread || 0) + 1);
    } else if (action.action === 'moment') {
      const comments = action.comments.map(c => ({...c, at, u:false, sy:true})), target = next.moments.find(m => m.id === action.replyTo);
      if (target) target.comments.push(...comments);
      else if (action.text) next.moments.unshift({id:fresh(), author:action.author, text:action.text, at, liked:false, user:false, sy:true, comments});
    } else if (action.action === 'contact_update') {
      const contact = resolve(action.contact);
      if (action.name) contact.name = action.name;
      if (action.note) contact.note = action.note;
      if (action.online != null) contact.online = action.online;
    } else if (action.action === 'note') next.notes.unshift({id:fresh(), title:action.title, text:action.text, at, kind:action.photo ? 'photo' : 'memo'});
  }
  return normalize(next);
}
export const unsynced = state => Object.values(state.threads).some(thread => thread.some(m => !m.sy)) || state.moments.some(m => !m.sy || m.comments.some(c => !c.sy));
export function markSynced(state) {
  return {...state, threads:Object.fromEntries(Object.entries(state.threads).map(([id, thread]) => [id, thread.map(m => ({...m, sy:true}))])), moments:state.moments.map(m => ({...m, sy:true, comments:m.comments.map(c => ({...c, sy:true}))}))};
}
export function prompt(state, config, settings) {
  if (!config.autoInject || settings.autoInject === false) return null;
  const recent = state.contacts.flatMap(contact => (state.threads[contact.id] || []).map(message => ({contact, message}))).sort((a,b) => a.message.at - b.message.at);
  if (!recent.length && !state.moments.length && !config.declared) return null;
  const limit = Math.max(0, Math.min(20, Math.trunc(settings.contextMessages ?? 6))), lines = ['[小手机动态]'];
  const window = limit ? recent.slice(-limit) : [];
  if (window.length) {
    lines.push('手机聊天（按时间）：');
    for (const {contact, message:m} of window) lines.push(m.s === 'u' ? `- ${config.owner} → ${contact.name}：${m.t}${m.sy ? '' : '（未回复）'}` : `- ${contact.name} → ${config.owner}：${m.t}`);
  }
  if (state.moments.length) {
    lines.push('近期动态：');
    for (const m of state.moments.slice(0, 3)) {
      lines.push(`- [${m.id}] ${m.author}：${m.text}${m.liked ? `，${config.owner}已点赞` : ''}`);
      for (const c of m.comments.slice(-3)) lines.push(`  · ${c.a}评论：${c.t}`);
    }
  }
  lines.push('角色可在回复末尾用 <nyx-phone>{"action":"message","from":"联系人","text":"内容"}</nyx-phone> 发送手机消息；action 还可为 moment（author、text，或 reply_to 与 comments 评论已有动态）、contact_update（contact、note、online）、note（title、text）。正文照常叙述，不要复述本段说明。');
  return lines.join('\n');
}
export async function fingerprint(text, messageId) {
  const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text)));
  return `${messageId}:${Array.from(hash).map(b => b.toString(16).padStart(2, '0')).join('').slice(0, 24)}`;
}
