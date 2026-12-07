// 通过公共 SDK 实现开场配置读取、选择持久化、会话层交互及开局提示处理。
import {Runtime, clone, write} from './runtime.js';
import {parseConfig, restore, fragment} from './model.js';
import {panel} from './panel.js';
export async function activate({sdk: nyx, root}) {
  const runtime = new Runtime(nyx, root, 'nyx.opening-selector.ui');
  const state = {config:null, configError:null, confirmed:null, draft:Object.create(null), writtenKeys:[], settings:{}, started:false};
  const resetDraft = () => { state.draft = Object.create(null); for (const d of state.config?.dimensions || []) state.draft[d.id] = [...state.confirmed?.[d.id] || d.defaults]; };
  const summary = () => state.config?.dimensions.flatMap(d => d.options.filter(o => state.confirmed?.[d.id]?.includes(o.id)).map(o => o.label)).join(' · ');
  async function renderHud() {
    const value = state.confirmed ? summary() : !state.started ? '待选择' : null;
    if (!state.config || value == null) { await runtime.remove('hud'); return; }
    await runtime.keep('hud', nyx.ui.register({id:'opening.status', slot:'chatStatusHud', label:'开局', iconName:'star', priority:30,
      metadata:{kind:'badge', value}, onAction:() => nyx.extensions.present('opening-selector')}));
  }
  async function refreshStarted(context) {
    const messages = await nyx.chat.readMessages(64); runtime.check(context);
    state.started = messages.some(message => message.role === 'user' && !message.hidden);
    await renderHud(); runtime.changed();
  }
  async function configure(context) {
    runtime.check(context);
    if (state.config || state.configError) {
      if (!runtime.handles.has('layer/opening-selector')) await runtime.layer('opening-selector', '开场选择', 'star');
    } else {
      await runtime.remove('layer/opening-selector');
    }
    runtime.check(context);
    if (!state.config) {
      await runtime.remove('hud'); runtime.check(context);
      await runtime.remove('prompt'); runtime.check(context);
      return;
    }
    if (!runtime.handles.has('prompt')) await runtime.keep('prompt', nyx.extensions.registerPromptProcessor({id:'opening-selection', priority:20, callback:({fragments}) => {
      const extra = runtime.active && state.settings.injectPrompt !== false ? fragment(state.config, state.confirmed) : null;
      return extra ? [...fragments, extra] : fragments;
    }}));
    runtime.check(context);
  }
  let presented = false;
  async function reload(context, preserveDraft = false) {
    try {
      const raw = await runtime.config('nyx_opening_selector', 'nyx.opening_selector', context);
      let config = null, error = null;
      if (raw != null) try { config = parseConfig(raw); } catch (failure) { error = failure.message; }
      const unchanged = preserveDraft && config && JSON.stringify(config) === JSON.stringify(state.config);
      state.config = config; state.configError = error;
      if (!unchanged) {
        state.confirmed = null; state.writtenKeys = [];
        if (config) {
          const stored = restore(config, await runtime.call('storage.get', {key:'opening.state'}, context));
          if (stored) { state.confirmed = stored.selection; state.writtenKeys = stored.writtenKeys; }
        }
        resetDraft();
      }
      if (!config) presented = false;
      await configure(context); await refreshStarted(context); runtime.check(context);
      runtime.error = null; runtime.changed();
      if (config && !state.confirmed && !state.started && !presented) {
        presented = true; nyx.extensions.present('opening-selector').catch(() => {});
      }
    } catch (error) {
      runtime.check(context);
      state.config = null; state.configError = error.message; state.confirmed = null; state.writtenKeys = []; presented = false; resetDraft();
      await configure(context); runtime.changed(); throw error;
    }
  }
  runtime.render = () => panel({...state, error:runtime.error});
  runtime.action = async (message, context) => {
    if (message.action === 'reload') { await reload(context); return; }
    const config = state.config; if (!config) throw new Error('当前角色卡未配置开场选择');
    if (message.action === 'select') {
      const dimension = config.dimensions.find(d => d.id === message.id);
      if (!dimension?.options.some(o => o.id === message.value)) throw new Error('选项不存在');
      const current = state.draft[dimension.id] || [], selected = current.includes(message.value);
      if (dimension.multiple) state.draft[dimension.id] = selected ? current.filter(id => id !== message.value) : [...current, message.value].slice(0, dimension.limit);
      else state.draft[dimension.id] = selected && !dimension.required ? [] : [message.value];
      return;
    }
    if (message.action === 'reset') {
      await runtime.update('chat', scope => { for (const path of new Set([...state.writtenKeys, config.selectionVariable])) write(scope, path, null); return scope; }, context);
      await runtime.call('storage.set', {key:'opening.state', value:'{}'}, context); runtime.check(context);
      state.confirmed = null; state.writtenKeys = []; resetDraft();
    } else if (message.action === 'confirm') {
      if (config.dimensions.some(d => d.required && !state.draft[d.id]?.length)) throw new Error('请选择必选项');
      const selection = Object.create(null), patch = Object.create(null);
      for (const d of config.dimensions) {
        selection[d.id] = d.options.filter(o => state.draft[d.id]?.includes(o.id)).map(o => o.id).slice(0, d.limit);
        for (const o of d.options) if (selection[d.id].includes(o.id)) Object.assign(patch, o.variables);
      }
      const written = [...Object.keys(patch), config.selectionVariable];
      await runtime.update('chat', scope => {
        for (const path of state.writtenKeys) write(scope, path, null);
        for (const [path, value] of Object.entries(patch)) write(scope, path, value);
        write(scope, config.selectionVariable, selection); return scope;
      }, context);
      await runtime.call('storage.set', {key:'opening.state', value:JSON.stringify({selection, writtenKeys:written})}, context); runtime.check(context);
      state.confirmed = clone(selection); state.writtenKeys = written;
    } else throw new Error('操作不受支持');
    await renderHud();
  };
  try {
    await runtime.sandbox(); await runtime.settingsEntry('开场选择设置');
    state.settings = await runtime.call('settings.read');
    await runtime.settings(async () => { state.settings = await runtime.call('settings.read'); runtime.changed(); });
    await runtime.subscribe('chat.message.accepted', () => refreshStarted());
    await runtime.subscribe('resources.changed', () => reload(undefined, true));
    await runtime.keep('card', nyx.extensions.registerCardRuntime({protocols:['nyx.opening_selector'], attach:() => runtime.serial(() => reload(undefined, true))}));
    await runtime.serial(() => reload(undefined, true));
    return runtime.dispose;
  } catch (error) { await runtime.dispose(); throw error; }
}
