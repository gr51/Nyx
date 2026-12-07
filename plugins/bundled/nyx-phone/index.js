// 通过公共 SDK 实现小手机私有状态、四页交互、回复协议和上下文注入。
import {Runtime, clone} from './runtime.js';
import {empty, decode, encode, normalize, config as resolveConfig, fallback, seed, clean} from './model.js';
import {fresh, parse, apply, markSynced, unsynced, prompt, fingerprint} from './protocol.js';
import {panel} from './panel.js';
export async function activate({sdk: nyx, root}) {
  const runtime = new Runtime(nyx, root, 'nyx.phone.ui');
  const owner = {state:empty(), config:fallback(), settings:{}, variables:{}, tab:'messages', openContactId:null, error:null, loaded:false};
  let layerLabel = '';
  async function layers() {
    runtime.check();
    const unread = owner.state.contacts.reduce((sum, c) => sum + (c.unread || 0), 0), label = `${owner.config.title}${unread ? `，${unread} 条未读` : ''}`;
    if (layerLabel === label && runtime.handles.has('layer/phone') && runtime.handles.has('layer/phone-full')) return;
    await runtime.layer('phone', label, 'chat');
    runtime.check(); await runtime.layer('phone-full', `${owner.config.title}全屏${unread ? `，${unread} 条未读` : ''}`, 'chat', 'fullscreen');
    runtime.check(); layerLabel = label;
  }
  async function persist(next, context) {
    runtime.check(context); owner.state = normalize(next);
    if (!owner.loaded) { owner.error = '小手机记录未能读取'; runtime.changed(); return; }
    try {
      await runtime.call('storage.set', {key:'phone.state', value:encode(owner.state)}, context);
      runtime.check(context); owner.error = null;
    } catch (error) { runtime.check(context); owner.error = '小手机记录未能保存'; throw error; }
    finally { if (runtime.active && !context?.signal?.aborted) { await layers(); runtime.changed(); } }
  }
  const seedConfig = state => seed({...state, contacts:state.contacts.map(contact => ({...contact, var:null, status:null}))}, owner.config);
  async function readScope(scope, context) {
    try { return await runtime.call('variables.readScope', {scope}, context); }
    catch (error) { runtime.check(context); return {}; }
  }
  async function refreshConfig(context) {
    const chat = await readScope('chat', context), character = await readScope('character', context);
    owner.config = resolveConfig(chat, character); owner.variables = chat;
    // 刷新配置不重载私有记录；移除旧配置绑定后重新应用当前模板（无配置仍使用默认手机）。
    owner.state = seedConfig(owner.state);
    if (!owner.state.contacts.some(contact => contact.id === owner.openContactId)) owner.openContactId = null;
    await layers(); runtime.check(context); runtime.error = null; runtime.changed();
  }
  async function reload(context) {
    await refreshConfig(context);
    if (!owner.loaded) {
      try {
        const raw = await runtime.call('storage.get', {key:'phone.state'}, context);
        owner.state = seedConfig(decode(raw)); owner.loaded = true; owner.error = null;
      } catch (error) { runtime.check(context); owner.error = '小手机记录未能读取'; }
    }
    await layers(); runtime.check(context); runtime.changed();
  }
  async function refreshVariables() {
    try {
      const variables = await runtime.call('variables.readScope', {scope:'chat'});
      owner.variables = variables; runtime.changed();
    } catch (error) { runtime.check(); }
  }
  runtime.render = () => panel({...owner, error:owner.error || runtime.error});
  runtime.action = async (message, context) => {
    if (message.action === 'tab') {
      if (!['messages','contacts','moments','notes'].includes(message.id)) throw new Error('手机页面无效');
      owner.tab = message.id; return;
    }
    if (message.action === 'close') { owner.openContactId = null; return; }
    if (message.action === 'retry') { if (owner.loaded) await persist(owner.state, context); else await reload(context); return; }
    const state = clone(owner.state), fields = message.fields || {}, body = clean(fields.text, 500);
    if (message.action === 'open') {
      const contact = state.contacts.find(c => c.id === message.id); if (!contact) throw new Error('联系人不存在');
      owner.tab = 'messages'; owner.openContactId = contact.id;
      if (!contact.unread) return;
      contact.unread = 0;
    } else if (message.action === 'send') {
      if (!body || !state.contacts.some(c => c.id === message.id)) throw new Error('请选择联系人并填写消息');
      state.threads[message.id] = [...state.threads[message.id] || [], {id:fresh(), s:'u', t:body, at:Date.now(), sy:false}].slice(-40);
    } else if (message.action === 'post') {
      if (!body) throw new Error('请输入动态内容');
      state.moments.unshift({id:fresh(), author:owner.config.owner, text:body, at:Date.now(), liked:false, user:true, sy:false, comments:[]});
    } else if (message.action === 'like' || message.action === 'comment') {
      const moment = state.moments.find(m => m.id === message.id); if (!moment) throw new Error('动态不存在');
      if (message.action === 'like') { moment.liked = !moment.liked; moment.sy = false; }
      else { if (!body) throw new Error('请输入评论'); moment.comments.push({a:owner.config.owner, t:body, at:Date.now(), u:true, sy:false}); }
    } else if (message.action === 'note') {
      if (!body) throw new Error('请输入记录内容');
      state.notes.unshift({id:fresh(), title:clean(fields.title, 32), text:body, at:Date.now(), kind:fields.kind === 'photo' ? 'photo' : 'memo'});
    } else if (message.action === 'removeNote') state.notes = state.notes.filter(n => n.id !== message.id);
    else throw new Error('操作不受支持');
    await persist(state, context);
  };
  try {
    await runtime.sandbox(); await runtime.settingsEntry('小手机设置');
    owner.settings = await runtime.call('settings.read');
    await runtime.settings(async () => { owner.settings = await runtime.call('settings.read'); runtime.changed(); });
    await runtime.keep('prompt', nyx.extensions.registerPromptProcessor({id:'phone-context', priority:0, callback:({fragments}) => {
      const extra = runtime.active ? prompt(owner.state, owner.config, owner.settings) : null;
      return extra ? [...fragments, extra] : fragments;
    }}));
    await runtime.keep('reply', nyx.extensions.registerReplyProcessor({id:'phone-protocol', priority:0, callback:async context => {
      const actions = parse(context.text); if (!actions.length || !runtime.active) return;
      const hash = await fingerprint(context.text, context.messageId ?? context.serial); runtime.check();
      await runtime.serial(async () => {
        if (owner.state.seen.includes(hash)) return;
        const next = apply(owner.state, actions, owner.openContactId); next.seen = [...next.seen.filter(s => s !== hash), hash].slice(-32);
        await persist(next);
      });
    }}));
    await runtime.keep('card', nyx.extensions.registerCardRuntime({protocols:['nyx.phone'], attach:() => runtime.serial(() => reload())}));
    await runtime.subscribe('resources.changed', () => refreshConfig());
    await runtime.subscribe('chat.message.accepted', async () => { if (unsynced(owner.state)) await persist(markSynced(owner.state)); });
    await runtime.subscribe('chat.reply.completed', () => refreshVariables());
    await runtime.serial(() => reload()); return runtime.dispose;
  } catch (error) { await runtime.dispose(); throw error; }
}
