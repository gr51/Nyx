// 解析编队角色池、锁定队员、人数约束与提示摘要，保持配置和变量有界。
import {map, list, id, key, text, integer, display} from './runtime.js';
export function parseConfig(raw) {
  const json = map(raw); if (!json) throw new Error('编队配置必须是对象');
  if (!Array.isArray(json.pool) || !json.pool.length || json.pool.length > 64) throw new Error('角色池需要 1 到 64 名角色');
  const seen = new Set(), pool = [];
  for (const item of json.pool) {
    const m = map(item), name = text(m?.name, 40);
    if (!m || !id(m.id) || seen.has(m.id) || !name) throw new Error('角色池条目缺少唯一 id 或 name');
    seen.add(m.id); const stats = Object.create(null);
    for (const [label, value] of Object.entries(map(m.stats) || {}).slice(0, 12)) {
      const title = text(label, 24);
      if (title && ['string', 'number', 'boolean'].includes(typeof value)) stats[title] = text(display(value), 40) || '—';
    }
    pool.push({id:m.id, name, role:text(m.role, 24), tags:list(m.tags, 8).map(t => text(t, 16)).filter(Boolean), summary:text(m.summary, 600), stats, locked:m.locked === true});
  }
  const maxActive = integer(json.maxActive, 1, pool.length), minActive = json.minActive == null ? 0 : integer(json.minActive, 0, maxActive ?? pool.length);
  if (maxActive == null || minActive == null) throw new Error('maxActive 或 minActive 无效');
  const locked = pool.filter(m => m.locked).map(m => m.id);
  if (locked.length > maxActive) throw new Error('锁定角色数量超过 maxActive');
  const partyVariable = json.partyVariable ?? 'party_members', partyNamesVariable = json.partyNamesVariable ?? null;
  if (!key(partyVariable) || partyNamesVariable != null && !key(partyNamesVariable) || partyVariable === partyNamesVariable) throw new Error('partyVariable 或 partyNamesVariable 无效');
  const defaults = [...locked];
  for (const value of list(json.defaultParty, 64)) if (seen.has(value) && !defaults.includes(value)) defaults.push(value);
  return {pool, maxActive, minActive, locked, partyVariable, partyNamesVariable, defaultParty:defaults.slice(0, maxActive), title:text(json.title, 40) || '编队', promptHeader:text(json.promptHeader, 40) || '当前在场角色',
    filterTags:[...new Set(pool.flatMap(m => [m.role, ...m.tags]).filter(Boolean))].slice(0, 24)};
}
export function normalize(config, ids) {
  const next = [...config.locked];
  for (const value of ids) if (config.pool.some(m => m.id === value) && !next.includes(value)) next.push(value);
  return next.slice(0, config.maxActive);
}
export function canToggle(config, party, member) {
  if (!member || member.locked) return false;
  return party.includes(member.id) ? party.length > config.minActive : party.length < config.maxActive;
}
export function fragment(config, party) {
  if (!config || !party.length) return null;
  const lines = [];
  for (const id of party) {
    const member = config.pool.find(m => m.id === id); if (!member) continue;
    const stats = Object.entries(member.stats).map(([k, v]) => `${k} ${v}`).join('，');
    lines.push(`- ${member.name}${member.role ? `（${member.role}）` : ''}${stats ? `：${stats}` : ''}`);
    if (member.summary) lines.push(`  ${member.summary}`);
  }
  return `[${config.promptHeader}]\n${lines.join('\n')}`;
}
