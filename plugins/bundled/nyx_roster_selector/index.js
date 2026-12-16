// 通过公共 SDK 实现会话编队变量、角色筛选、在场摘要与交互会话层。
import {Runtime, read, write} from './runtime.js';
import {parseConfig, normalize, canToggle, fragment} from './model.js';
import {panel} from './panel.js';
export async function activate({sdk: nyx, root}) {
  const runtime = new Runtime(nyx, root, 'nyx.roster-selector.ui');
  const state = {config:null, configError:null, party:[], filters:[], settings:{}};
  async function renderHud() {
    const config = state.config;
    if (!config) { await runtime.remove('hud'); await runtime.remove('overlay'); return; }
    const names = state.party.map(id => config.pool.find(m => m.id === id)?.name).filter(Boolean).join('、'), count = `${state.party.length}/${config.maxActive}`;
    await runtime.keep('hud', nyx.ui.register({id:'roster.party', slot:'chatStatusHud', label:config.title, iconName:'favorite', priority:20,
      metadata:{kind:'value', value:names || '无人在场', displayText:`${names || '无人在场'}（${count}）`}, onAction:() => nyx.extensions.present('roster-selector')}));
    await runtime.keep('overlay', nyx.ui.register({id:'roster.overlay', slot:'chatOverlay', label:`${config.title} ${count}`, subtitle:names || '无人在场', iconName:'favorite', badge:String(state.party.length), metadata:{presentation:'bottomSheet'}, onAction:() => nyx.extensions.present('roster-selector')}));
  }
  async function sync(context) {
    if (!state.config) return;
    const scope = await runtime.call('variables.readScope', {scope:'chat'}, context);
    const saved = read(scope, state.config.partyVariable);
    state.party = Array.isArray(saved) ? normalize(state.config, saved) : [...state.config.defaultParty];
    await renderHud(); runtime.changed();
  }
  async function configure(context) {
    runtime.check(context);
    if (state.config || state.configError) {
      if (!runtime.handles.has('layer/roster-selector')) await runtime.layer('roster-selector', '角色编队', 'favorite');
    } else {
      await runtime.remove('layer/roster-selector');
    }
    runtime.check(context);
    if (!state.config) {
      for (const name of ['hud', 'overlay', 'prompt']) { await runtime.remove(name); runtime.check(context); }
      return;
    }
    if (!runtime.handles.has('prompt')) await runtime.keep('prompt', nyx.extensions.registerPromptProcessor({id:'roster-party', priority:15, callback:({fragments}) => {
      const extra = runtime.active && state.settings.injectPrompt !== false ? fragment(state.config, state.party) : null;
      return extra ? [...fragments, extra] : fragments;
    }}));
    runtime.check(context);
  }
  async function reload(context, preserveFilters = false) {
    try {
      const raw = await runtime.config('nyx_roster_selector', 'nyx.roster_selector', context);
      let config = null, error = null;
      if (raw != null) try { config = parseConfig(raw); } catch (failure) { error = failure.message; }
      state.config = config; state.configError = error; state.party = [];
      state.filters = preserveFilters && config ? state.filters.filter(tag => config.filterTags.includes(tag)) : [];
      await configure(context);
      if (config) await sync(context);
      runtime.check(context); runtime.error = null; runtime.changed();
    } catch (error) {
      runtime.check(context);
      state.config = null; state.configError = error.message; state.party = []; state.filters = [];
      await configure(context); runtime.changed(); throw error;
    }
  }
  runtime.render = () => panel({...state, error:runtime.error});
  runtime.action = async (message, context) => {
    if (message.action === 'reload') { await reload(context); return; }
    const config = state.config; if (!config) throw new Error('当前角色卡未配置角色编队');
    if (message.action === 'filter') {
      const tag = config.filterTags[Number(message.value)]; if (!tag) throw new Error('筛选项无效');
      state.filters = state.filters.includes(tag) ? state.filters.filter(t => t !== tag) : [...state.filters, tag]; return;
    }
    if (message.action !== 'toggle') throw new Error('操作不受支持');
    const member = config.pool.find(m => m.id === message.id);
    if (!canToggle(config, state.party, member)) throw new Error('当前队伍人数或锁定状态不允许此操作');
    let next;
    await runtime.update('chat', scope => {
      const current = read(scope, config.partyVariable), party = Array.isArray(current) ? normalize(config, current) : [...config.defaultParty];
      if (!canToggle(config, party, member)) throw new Error('队伍已变化，请重试');
      next = normalize(config, party.includes(member.id) ? party.filter(id => id !== member.id) : [...party, member.id]);
      write(scope, config.partyVariable, next);
      if (config.partyNamesVariable) write(scope, config.partyNamesVariable, next.map(id => config.pool.find(m => m.id === id).name));
      return scope;
    }, context);
    runtime.check(context); state.party = next; await renderHud();
  };
  try {
    await runtime.sandbox(); await runtime.settingsEntry('角色编队设置');
    state.settings = await runtime.call('settings.read');
    await runtime.settings(async () => { state.settings = await runtime.call('settings.read'); runtime.changed(); });
    await runtime.subscribe('chat.reply.completed', () => sync());
    await runtime.subscribe('resources.changed', () => reload(undefined, true));
    await runtime.keep('card', nyx.extensions.registerCardRuntime({protocols:['nyx.roster_selector'], attach:() => runtime.serial(() => reload(undefined, true))}));
    await runtime.serial(() => reload(undefined, true)); return runtime.dispose;
  } catch (error) { await runtime.dispose(); throw error; }
}
