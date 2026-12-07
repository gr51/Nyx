// 管理插件独立租约、串行写入、正式 SDK 调用与可交互会话沙箱。
export const map = value => value && typeof value === 'object' && !Array.isArray(value) ? value : null;
export const list = (value, limit) => Array.isArray(value) ? value.slice(0, limit) : [];
export const own = (value, key) => Object.prototype.hasOwnProperty.call(value, key);
export const text = (value, limit) => typeof value === 'string' && value.trim() && value.trim().length <= limit && !/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(value) ? value.trim() : null;
export const id = value => typeof value === 'string' && /^[A-Za-z0-9_-]{1,64}$/.test(value);
export const key = value => typeof value === 'string' && /^[A-Za-z_][A-Za-z0-9_.-]{0,127}$/.test(value) && value.split('.').every(part => part && !['__proto__', 'constructor', 'prototype'].includes(part));
export const number = value => typeof value === 'number' && Number.isFinite(value) ? value : null;
export const integer = (value, min = 0, max = 1073741824) => Number.isSafeInteger(value) ? Math.max(min, Math.min(max, value)) : null;
export const esc = value => String(value ?? '').replace(/[&<>"']/g, item => ({'&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;'}[item]));
export function clone(value) {
  let count = 0, units = 0;
  function copy(item, depth) {
    if (++count > 16384 || depth > 24) throw new Error('配置过大或嵌套过深');
    if (item === null || typeof item === 'boolean') return item;
    if (typeof item === 'number' && Number.isFinite(item)) return item;
    if (typeof item === 'string') { units += item.length; if (units > 240000) throw new Error('配置文本过长'); return item; }
    if (Array.isArray(item)) return item.map(child => copy(child, depth + 1));
    if (map(item)) {
      const result = Object.create(null);
      for (const [name, child] of Object.entries(item)) { units += name.length; result[name] = copy(child, depth + 1); }
      return result;
    }
    throw new Error('配置值必须是 JSON');
  }
  return copy(value, 0);
}
export function read(scope, path) {
  if (!path || !map(scope)) return null;
  if (own(scope, path)) return scope[path];
  let current = scope;
  for (const part of path.split('.')) { if (!current || typeof current !== 'object' || !own(current, part)) return null; current = current[part]; }
  return current;
}
export function write(scope, path, value) {
  if (!key(path)) throw new Error('变量路径无效');
  if (own(scope, path) || !path.includes('.')) { if (value == null) delete scope[path]; else scope[path] = clone(value); return; }
  const parts = path.split('.'); let current = scope;
  for (const part of parts.slice(0, -1)) {
    if (!map(current[part])) { if (value == null) return; current[part] = Object.create(null); }
    current = current[part];
  }
  if (value == null) delete current[parts.at(-1)]; else current[parts.at(-1)] = clone(value);
}
export function display(value) {
  if (value == null) return '—';
  if (typeof value === 'boolean') return value ? '是' : '否';
  if (Array.isArray(value)) return value.slice(0, 200).map(display).join('、');
  return typeof value === 'object' ? JSON.stringify(value) : String(value);
}
export const style = `:root{color-scheme:light dark;font-family:system-ui,sans-serif;color:light-dark(#25252b,#ececf1);background:light-dark(#faf9fc,#17171d);--line:light-dark(#dad8e1,#47444f);--muted:light-dark(#62606c,#b6b2c2);--accent:light-dark(#635191,#c2afea)}*{box-sizing:border-box}body{margin:0;padding:16px}main{max-width:760px;margin:auto;overflow-wrap:anywhere}h1{font-size:20px;margin:0 0 12px}h2,legend{font-size:15px;font-weight:650}p{line-height:1.6;white-space:pre-wrap}.muted,small{color:var(--muted)}section,fieldset,details{margin:12px 0;padding:12px;border:1px solid var(--line);border-radius:12px}fieldset{min-width:0}.row,.chips,.actions{display:flex;flex-wrap:wrap;align-items:center;gap:8px}.actions{justify-content:flex-end;margin-top:16px}button,input,textarea,select{font:inherit;color:inherit}button{min-height:44px;padding:8px 14px;background:transparent;border:1px solid var(--line);border-radius:10px;cursor:pointer;-webkit-tap-highlight-color:transparent}button[aria-pressed=true],button.primary{background:var(--accent);color:light-dark(white,#211736);border-color:var(--accent)}button:disabled{opacity:.5;cursor:default}button:focus-visible,input:focus-visible,textarea:focus-visible,select:focus-visible,summary:focus-visible{outline:3px solid var(--accent);outline-offset:3px}button:active:not(:disabled){opacity:.75}input,textarea,select{width:100%;padding:10px;border:1px solid var(--muted);border-radius:8px;background:transparent}textarea{min-height:80px;resize:vertical}label{display:block;margin:8px 0}summary{cursor:pointer;min-height:36px}dl{display:grid;grid-template-columns:repeat(auto-fit,minmax(130px,1fr));gap:8px}dt{font-size:12px;color:var(--muted)}dd{margin:4px 0;white-space:pre-wrap}.badge{display:inline-block;padding:5px 10px;border:1px solid var(--line);border-radius:16px}progress{width:100%;accent-color:var(--accent)}[role=alert]{color:light-dark(#a02532,#ffa7ae)}form{margin:12px 0}.thread{display:grid;gap:8px}.bubble{padding:10px 14px;border:1px solid var(--line);border-radius:12px;white-space:pre-wrap}.bubble.user{margin-left:20%;background:light-dark(#ede7f5,#332843)}@media(hover:hover){button:hover:not(:disabled){border-color:var(--accent)}}@media(forced-colors:active){button[aria-pressed=true]{outline:2px solid Highlight}}`;

// 此函数在显式沙箱文档中执行，只通过 NyxSandbox 传递插件自有操作。
function sandboxClient() {
  const main = document.querySelector('main'), alert = document.querySelector('[role=alert]');
  let busy = false, revision = -1, ended = false, timer;
  const request = message => window.NyxSandbox.request(message);
  async function refresh(force = false) {
    if (ended) return;
    const status = await request({op:'revision'});
    if (!force && status.revision === revision) return;
    let html = '', offset = 0, expected;
    for (let page = 0; page < 160; page++) {
      const part = await request({op:'render', offset, revision:expected});
      if (offset && part.revision !== expected) { return refresh(true); }
      expected = part.revision; html += part.html; offset += part.html.length;
      if (part.done) { main.innerHTML = html; revision = expected; return; }
    }
    throw new Error('面板内容过长');
  }
  async function act(message) {
    if (busy) return; busy = true; alert.textContent = '';
    const focused = document.activeElement;
    try {
      await request({op:'action', ...message}); await refresh(true);
      if (focused?.dataset?.action) Array.from(main.querySelectorAll('[data-action]')).find(node => node.dataset.action === focused.dataset.action && node.dataset.id === focused.dataset.id && node.dataset.value === focused.dataset.value)?.focus();
    } catch (error) { alert.textContent = error?.message || '操作失败，请重试'; }
    finally { busy = false; }
  }
  main.addEventListener('click', event => {
    const button = event.target.closest('button[data-action]');
    if (!button || button.disabled) return;
    event.preventDefault(); act({...button.dataset});
  });
  main.addEventListener('submit', event => {
    const form = event.target; if (!form.dataset.action) return;
    event.preventDefault(); act({...form.dataset, fields:Object.fromEntries(new FormData(form))});
  });
  const tick = async () => {
    if (ended) return;
    if (!busy && !document.hidden && !main.contains(document.activeElement)) try { await refresh(); } catch (error) { alert.textContent = '面板连接中断，请重新打开'; }
    timer = setTimeout(tick, 2000);
  };
  refresh(true).catch(() => { alert.textContent = '面板加载失败，请重新打开'; });
  timer = setTimeout(tick, 2000);
  addEventListener('pagehide', () => { ended = true; clearTimeout(timer); }, {once:true});
}
export class Runtime {
  constructor(sdk, root, protocol) {
    this.sdk = sdk; this.root = root; this.protocol = protocol; this.active = true; this.revision = 0;
    this.handles = new Map(); this.unsubscribers = []; this.tail = Promise.resolve(); this.error = null;
    this.render = () => ''; this.action = async () => {}; this.dispose = this.dispose.bind(this);
    globalThis.addEventListener?.('pagehide', this.dispose, {once:true});
  }
  check(context) { if (!this.active || context?.signal?.aborted) throw new Error('会话已结束'); }
  serial(work, context) {
    const next = this.tail.then(() => { this.check(context); return work(); });
    this.tail = next.catch(() => {}); return next;
  }
  async call(operation, args = {}, context) {
    this.check(context);
    const value = context?.call ? await context.call(operation, args) : await this.sdk.call(operation, args);
    this.check(context); return value;
  }
  async readDocument(operation, args = {}, context) {
    const value = await this.call(operation, args, context);
    if (value == null || !Array.isArray(value)) return value;
    return JSON.parse(new TextDecoder('utf-8', {fatal:true}).decode(new Uint8Array(value)));
  }
  async update(scope, update, context) {
    this.check(context);
    const callbackId = this.sdk.callbacks.register(({current}) => { this.check(context); return update(clone(current)); });
    try { await this.call('variables.updateVariablesWith', {scope, callbackId}, context); this.check(context); }
    finally { this.sdk.callbacks.unregister(callbackId); }
  }
  async keep(name, promise) {
    const handle = await promise;
    if (!this.active) { await handle?.dispose?.().catch(() => {}); return handle; }
    this.handles.set(name, handle); return handle;
  }
  async remove(name) { const handle = this.handles.get(name); this.handles.delete(name); await handle?.dispose?.(); }
  async subscribe(topic, work) {
    const off = await this.sdk.events.subscribe(topic, {}, event => this.background(() => work(event)));
    if (this.active) this.unsubscribers.push(off); else await off();
  }
  async settings(work) {
    const off = await this.sdk.settings.subscribe(() => this.background(work));
    if (this.active) this.unsubscribers.push(off); else await off();
  }
  background(work) { this.serial(work).catch(error => { if (this.active) { this.error = error?.message || '操作失败，请重试'; this.changed(); } }); }
  changed() { if (this.active) this.revision++; }
  async config(pluginId, alias, context) {
    this.check(context);
    const document = await this.readDocument('characters.documents.read', {idOrName:'current'}, context); this.check(context);
    const content = map(document?.content);
    const native = map(content?.card?.native) || map(content?.data?.extensions?.nyxcard_native);
    const plugins = map(native?.plugins);
    const bound = plugins?.[pluginId] ?? plugins?.[alias];
    if (bound != null) return clone(bound);
    const scope = await this.call('variables.readScope', {scope:'chat'}, context);
    const fallback = map(scope.nativeCardPlugins);
    return fallback?.[pluginId] ?? fallback?.[alias] ?? null;
  }
  document() {
    return {type:'scriptSandbox', protocol:this.protocol, externalResourcesEnabled:false,
      html:`<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><style>${style}</style><body><div role="alert" aria-live="polite"></div><main>正在打开…</main><script>(${sandboxClient.toString()})();</script></body></html>`};
  }
  async sandbox() {
    await this.keep('sandbox', this.sdk.extensions.registerScriptSandbox({id:'panel', protocols:[this.protocol],
      onMessage:async (request, signal) => {
        this.check({signal});
        const message = request.message?.params?.message;
        if (!map(message)) throw new Error('面板请求无效');
        if (message.op === 'revision') return {revision:this.revision};
        if (message.op === 'render') {
          const offset = integer(message.offset, 0, 1000000);
          if (offset == null) throw new Error('面板位置无效');
          const html = this.render();
          return {html:html.slice(offset, offset + 6000), done:offset + 6000 >= html.length, revision:this.revision};
        }
        if (message.op === 'action') {
          if (!text(message.action, 64) || JSON.stringify(message).length > 8192) throw new Error('面板操作无效');
          const context = {call:request.call, signal};
          await this.serial(async () => { await this.action(message, context); this.check(context); this.error = null; this.changed(); }, context);
          return {ok:true};
        }
        throw new Error('面板操作不受支持');
      }}));
    if (this.root?.replaceChildren && this.root.ownerDocument) {
      const doc = this.root.ownerDocument, button = doc.createElement('button');
      button.textContent = '打开面板'; button.addEventListener('click', () => this.sdk.extensions.present(this.layerId).catch(() => {}));
      this.root.replaceChildren(button);
    }
  }
  async layer(id, label, iconName = 'extension', kind = 'floating') {
    this.layerId ??= id;
    await this.keep(`layer/${id}`, this.sdk.extensions.registerSessionLayer({id, label, iconName, kind, callback:() => this.document()}));
  }
  async settingsEntry(label) {
    await this.keep('settings', this.sdk.ui.register({id:'settings', slot:'pluginSettings', label, iconName:'settings'}));
  }
  async dispose() {
    if (!this.active) return; this.active = false;
    globalThis.removeEventListener?.('pagehide', this.dispose);
    await Promise.allSettled([...this.unsubscribers.splice(0).map(off => off()), ...[...this.handles.values()].map(handle => handle.dispose())]);
    this.handles.clear(); this.root?.replaceChildren?.();
  }
}
export function emptyPanel(title, error) { return `<h1>${esc(title)}</h1><p${error ? ' role="alert"' : ''}>${esc(error || '当前角色卡未配置此面板')}</p><button data-action="reload">重新读取</button>`; }
