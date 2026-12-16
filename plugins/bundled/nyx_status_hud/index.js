// 通过公共 SDK 注册原生蓝图 HUD、增强状态栏、七种节点交互与会话层。
import {Runtime, read, write, number} from './runtime.js';
import {parseConfig, findNode} from './model.js';
import {panel, metric} from './panel.js';
export async function activate({sdk: nyx, root}) {
  const runtime = new Runtime(nyx, root, 'nyx.status-hud.ui');
  const state = {config:null, configError:null, variables:{}, settings:{}, nativeHud:[]};
  const nativeShown = new Map();
  async function renderCompact() {
    if (!state.config?.compact.length || state.settings.showCompact === false) { await runtime.remove('hud'); return; }
    await runtime.keep('hud', nyx.ui.register({id:'status.compact', slot:'chatStatusHud', label:state.config.title, iconName:'info', priority:40,
      metadata:{kind:'group', layout:'wrap', children:state.config.compact.map(item => metric(item, state.variables))}, onAction:() => nyx.extensions.present('status-hud')}));
  }
  async function clearNativeHud() {
    const handles = [...runtime.handles.keys()].filter(name => name.startsWith('native/'));
    nativeShown.clear();
    for (const name of handles) await runtime.remove(name);
  }
  async function renderHud(context) {
    await renderCompact(); runtime.check(context);
    const visible = state.settings.showCompact === false ? [] : state.nativeHud;
    const next = new Map(visible.map(item => [item.key, item]));
    for (const key of nativeShown.keys()) if (!next.has(key)) {
      await runtime.remove(`native/${key}`); nativeShown.delete(key); runtime.check(context);
    }
    for (let index = 0; index < visible.length; index++) {
      const metadata = visible[index], signature = `${index}:${JSON.stringify(metadata)}`;
      if (nativeShown.get(metadata.key) === signature) continue;
      await runtime.keep(`native/${metadata.key}`, nyx.ui.register({id:`native.${metadata.key}`, slot:'chatStatusHud', label:metadata.label, iconName:'info', priority:-index, metadata}));
      runtime.check(context); nativeShown.set(metadata.key, signature);
    }
    await runtime.remove('native-retry');
  }
  async function showNativeFailure(context) {
    await clearNativeHud(); runtime.check(context);
    if (state.settings.showCompact === false) return;
    await runtime.keep('native-retry', nyx.ui.register({id:'native:retry', slot:'chatStatusHud', label:'状态读取失败，重试', iconName:'info', onAction:() => runtime.serial(() => refresh())}));
  }
  async function refresh(context) {
    try {
      const presentation = await runtime.readDocument('characters.documents.presentation', {}, context);
      const variables = state.config ? await runtime.call('variables.readScope', {scope:'chat'}, context) : {};
      runtime.check(context); state.variables = variables; state.nativeHud = presentation.statusHud;
      await renderHud(context); runtime.check(context); runtime.error = null; runtime.changed();
    } catch (error) {
      runtime.check(context); state.nativeHud = [];
      await showNativeFailure(context); runtime.check(context);
      runtime.error = error?.message || '状态读取失败，请重试'; runtime.changed(); throw error;
    }
  }
  async function configure(context) {
    runtime.check(context);
    if (state.config || state.configError) {
      if (!runtime.handles.has('layer/status-hud')) await runtime.layer('status-hud', '状态面板', 'info');
    } else {
      await runtime.remove('layer/status-hud');
    }
    runtime.check(context);
    if (!state.config) {
      state.variables = {};
      await runtime.remove('hud'); runtime.check(context);
    }
  }
  async function reload(context) {
    state.config = null; state.configError = null;
    try {
      const raw = await runtime.config('nyx_status_hud', 'nyx.status_hud', context);
      if (raw != null) try { state.config = parseConfig(raw); } catch (error) { state.configError = error.message; }
    } catch (error) {
      runtime.check(context); state.config = null; state.configError = error.message; state.variables = {};
    }
    await configure(context);
    await refresh(context); runtime.check(context); runtime.error = null;
  }
  runtime.render = () => panel({...state, error:runtime.error});
  runtime.action = async (message, context) => {
    if (message.action === 'reload') { await reload(context); return; }
    if (message.action === 'refresh') { await refresh(context); return; }
    const node = state.config && findNode(state.config.nodes, message.id);
    if (!node) throw new Error('状态节点不存在');
    if (message.action === 'choose' && node.kind === 'choiceChips') {
      const index = Number(message.value), choice = Number.isInteger(index) ? node.choices[index] : null;
      if (!choice) throw new Error('选项不存在');
      await runtime.update('chat', scope => {
        const raw = read(scope, node.key), selected = Array.isArray(raw) ? raw : raw == null ? [] : [raw];
        const values = selected.includes(choice.value) ? selected.filter(v => v !== choice.value) : node.multiple ? [...selected, choice.value] : [choice.value];
        const ordered = node.choices.filter(c => values.includes(c.value)).map(c => c.value);
        write(scope, node.key, node.multiple ? ordered : ordered[0] ?? null); return scope;
      }, context);
    } else if (message.action === 'run' && node.kind === 'actionButton') {
      if (Object.keys(node.set).length || Object.keys(node.add).length || node.toggle.length) await runtime.update('chat', scope => {
        for (const [path, value] of Object.entries(node.set)) write(scope, path, value);
        for (const [path, increment] of Object.entries(node.add)) {
          let value = (number(read(scope, path)) ?? 0) + increment.by;
          if (increment.min != null) value = Math.max(increment.min, value);
          if (increment.max != null) value = Math.min(increment.max, value);
          if (!Number.isFinite(value)) throw new Error('数值超过有效范围');
          write(scope, path, value);
        }
        for (const path of node.toggle) write(scope, path, read(scope, path) !== true);
        return scope;
      }, context);
      runtime.check(context);
      if (node.event) await runtime.call('events.publish', {topic:node.event, payload:{label:node.label}}, context);
    } else throw new Error('操作不受支持');
    await refresh(context);
  };
  try {
    await runtime.sandbox(); await runtime.settingsEntry('增强状态栏设置');
    state.settings = await runtime.call('settings.read');
    await runtime.settings(async () => { state.settings = await runtime.call('settings.read'); await renderHud(); runtime.changed(); });
    await runtime.subscribe('chat.session.changed', () => refresh());
    await runtime.subscribe('resources.changed', () => reload());
    await runtime.keep('card', nyx.extensions.registerCardRuntime({protocols:['nyx.status_hud'], attach:() => runtime.serial(() => reload())}));
    try { await runtime.serial(() => reload()); }
    catch (error) { runtime.check(); if (runtime.error == null) throw error; }
    return runtime.dispose;
  } catch (error) { await runtime.dispose(); throw error; }
}
