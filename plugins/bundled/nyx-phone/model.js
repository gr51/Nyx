// 编解码小手机 v1 私有状态及角色配置，保持原有键名、容量和裁剪策略。
import {map, list, integer} from './runtime.js';
export const limits = {contacts:24, messages:40, moments:24, comments:10, notes:30, bytes:32768, characters:8192};
export const clean = (value, limit) => typeof value === 'string' ? value.replace(/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/g, '').trim().slice(0, limit) : '';
export const validId = value => typeof value === 'string' && /^[A-Za-z0-9_.:-]{1,48}$/.test(value);
const validText = (value, limit, empty = false) => typeof value === 'string' && value.length <= limit && (empty || clean(value, limit)) ? clean(value, limit) : null;
const time = value => Number.isSafeInteger(value) && value >= 0 && value < 8640000000000000 ? value : null;
const variableKey = value => typeof value === 'string' && value && value.length <= 128 && !/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(value) ? value : null;
const maps = value => Array.isArray(value) ? value.filter(map) : [];
export const empty = () => ({v:1, contacts:[], threads:Object.create(null), moments:[], notes:[], seen:[]});
export function normalize(state) {
  const contacts = state.contacts.slice(0, 24), ids = new Set(contacts.map(c => c.id));
  return {v:1, contacts, threads:Object.fromEntries(Object.entries(state.threads).filter(([id]) => ids.has(id)).map(([id, thread]) => [id, thread.slice(-40)])),
    moments:state.moments.slice(0, 24).map(m => ({...m, comments:m.comments.slice(-10)})), notes:state.notes.slice(0, 30), seen:state.seen.slice(-32)};
}
export function decode(raw) {
  if (!raw || typeof raw !== 'string' || raw.length > limits.bytes) return empty();
  try {
    const json = map(JSON.parse(raw)); if (!json || json.v !== 1) return empty();
    const state = empty(), ids = new Set();
    for (const c of maps(json.contacts).slice(0, 24)) {
      const name = validText(c.name, 32); if (!validId(c.id) || !name || ids.has(c.id)) continue;
      ids.add(c.id); state.contacts.push({id:c.id, name, note:validText(c.note, 80, true) || '', online:c.online !== false, var:variableKey(c.var), status:variableKey(c.status), unread:integer(c.unread, 0, 999) ?? 0});
    }
    for (const [id, rawThread] of Object.entries(map(json.threads) || {})) {
      if (!ids.has(id)) continue;
      state.threads[id] = maps(rawThread).filter(m => validId(m.id) && validText(m.t, 500) && time(m.at) != null && ['u','c'].includes(m.s)).map(m => ({id:m.id, s:m.s, t:clean(m.t, 500), at:m.at, sy:m.sy === true})).slice(-40);
    }
    state.moments = maps(json.moments).slice(0, 24).filter(m => validId(m.id) && validText(m.author, 32) && validText(m.text, 500) && time(m.at) != null).map(m => ({id:m.id, author:clean(m.author, 32), text:clean(m.text, 500), at:m.at, liked:m.liked === true, user:m.user === true, sy:m.sy !== false,
      comments:maps(m.comments).filter(c => validText(c.a, 32) && validText(c.t, 500) && time(c.at) != null).map(c => ({a:clean(c.a, 32), t:clean(c.t, 500), at:c.at, u:c.u === true, sy:c.sy !== false})).slice(-10)}));
    state.notes = maps(json.notes).slice(0, 30).filter(n => validId(n.id) && validText(n.title, 32, true) != null && validText(n.text, 500) && time(n.at) != null).map(n => ({id:n.id, title:clean(n.title, 32), text:clean(n.text, 500), at:n.at, kind:n.kind === 'photo' ? 'photo' : 'memo'}));
    state.seen = list(json.seen, 4096).filter(s => typeof s === 'string' && s.length <= 96).slice(-32);
    return state;
  } catch (_) { return empty(); }
}
function compact(state) {
  return {
    v:1,
    contacts:state.contacts.map(contact => ({
      id:contact.id,
      name:contact.name,
      note:contact.note || undefined,
      online:contact.online === false ? false : undefined,
      var:contact.var ?? undefined,
      status:contact.status ?? undefined,
      unread:contact.unread > 0 ? contact.unread : undefined,
    })),
    threads:Object.fromEntries(Object.entries(state.threads).filter(([, thread]) => thread.length).map(([id, thread]) => [id, thread.map(message => ({
      id:message.id,
      s:message.s,
      t:message.t,
      at:message.at,
      sy:message.sy ? true : undefined,
    }))])),
    moments:state.moments.map(moment => ({
      id:moment.id,
      author:moment.author,
      text:moment.text,
      at:moment.at,
      liked:moment.liked ? true : undefined,
      user:moment.user ? true : undefined,
      sy:moment.sy === false ? false : undefined,
      comments:moment.comments.length ? moment.comments.map(comment => ({
        a:comment.a,
        t:comment.t,
        at:comment.at,
        u:comment.u ? true : undefined,
        sy:comment.sy === false ? false : undefined,
      })) : undefined,
    })),
    notes:state.notes.map(note => ({
      id:note.id,
      title:note.title,
      text:note.text,
      at:note.at,
      kind:note.kind === 'photo' ? 'photo' : undefined,
    })),
    seen:state.seen.length ? state.seen : undefined,
  };
}
export function encode(state) {
  const encoder = new TextEncoder();
  let next = normalize(state), output = JSON.stringify(compact(next));
  while (output.length > limits.characters || encoder.encode(output).length > limits.bytes) {
    const longest = Object.entries(next.threads).sort((a, b) => b[1].length - a[1].length)[0];
    if (longest && longest[1].length > 1) next.threads[longest[0]] = longest[1].slice(1);
    else if (next.moments.length) next.moments = next.moments.slice(0, -1);
    else if (next.notes.length) next.notes = next.notes.slice(0, -1);
    else return JSON.stringify(compact(empty()));
    output = JSON.stringify(compact(next));
  }
  return output;
}
export const fallback = () => ({title:'小手机', owner:'我', accent:null, contacts:[{id:'char', name:'TA', note:'当前角色', online:true}], autoInject:true, declared:false});
export function color(value) {
  let n = null;
  if (Number.isInteger(value) && value >= 0 && value <= 0xffffffff) n = value;
  if (typeof value === 'string' && /^#?([\da-f]{6}|[\da-f]{8})$/i.test(value.trim())) {
    const raw = value.trim().replace(/^#/, ''); n = parseInt(raw, 16); if (raw.length === 6) n += 0xff000000;
  }
  return n == null ? null : `#${(n & 0xffffff).toString(16).padStart(6,'0')}${Math.floor(n / 0x1000000).toString(16).padStart(2,'0')}`;
}
export function config(chat, character) {
  const raw = map(chat?.nyxPhone) || map(character?.nyxPhone); if (!raw) return fallback();
  const contacts = [], ids = new Set();
  for (const c of maps(raw.contacts).slice(0, 24)) {
    const name = clean(c.name, 32); if (!name || !validId(c.id) || ids.has(c.id)) continue; ids.add(c.id);
    const variable = clean(c.var ?? c.affinityVar, 128), status = clean(c.statusVar, 128);
    contacts.push({id:c.id, name, note:clean(c.note, 80), avatar:clean(c.avatar, 2), color:color(c.color), online:c.online !== false,
      var:variable && !variable.includes(' ') ? variable : null, status:status && !status.includes(' ') ? status : null});
  }
  return {title:clean(raw.title, 32) || '小手机', owner:clean(raw.owner, 32) || '我', accent:color(raw.accent), contacts:contacts.length ? contacts : fallback().contacts, autoInject:raw.autoInject !== false, declared:true};
}
export function seed(state, config) {
  const next = {...state, contacts:state.contacts.map(c => ({...c}))};
  for (const c of config.contacts) {
    const old = next.contacts.find(item => item.id === c.id);
    if (old) { if (c.var) old.var = c.var; if (c.status) old.status = c.status; }
    else next.contacts.push({id:c.id, name:c.name, note:c.note, online:c.online, var:c.var ?? null, status:c.status ?? null, unread:0});
  }
  return normalize(next);
}
