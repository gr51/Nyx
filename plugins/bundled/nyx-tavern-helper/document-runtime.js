// @nyx-sandbox-bridge-module
// 在助手文档内解释酒馆变量宏，并按文档租约安装与释放 TH 视口别名。
export function createDocumentRuntime({readSnapshot, targetDocument = document,
  readMessageIndex = () => window.__nyxCardMessageIndex,
  installParentViewportAlias = true, waitForDocument = true}) {
  let closed = false;
  const releases = [];
  const installViewportAlias = target => {
    const key = Symbol.for('nyx.helper.viewport.alias.v1');
    let shared = target[key];
    if (!shared) {
      const style = target.createElement('style');
      style.textContent = ':root,[style*="--nyx-viewport-unit"]{--TH-viewport-height:var(--nyx-viewport-unit,1vh)}';
      (target.head || target.documentElement).appendChild(style);
      shared = {style, owners: 0};
      Object.defineProperty(target, key, {value: shared, configurable: true});
    }
    shared.owners++;
    releases.push(() => {
      if (--shared.owners) return;
      shared.style.remove();
      delete target[key];
    });
  };
  installViewportAlias(targetDocument);
  try {
    if (installParentViewportAlias && targetDocument === document && window.parent !== window) {
      installViewportAlias(window.parent.document);
    }
  } catch (_) { /* 独立来源的文档只安装自身别名。 */ }

  const own = (value, key) => value != null && Object.prototype.hasOwnProperty.call(value, key);
  const pathParts = raw => {
    const path = raw.trim();
    const name = /(?:\\[\s\S]|[^.\\\[\]])+/y, index = /\[(\d+)\]/y;
    const parts = [];
    let offset = 0;
    while (offset < path.length) {
      name.lastIndex = offset;
      const segment = name.exec(path);
      if (!segment) return null;
      parts.push(segment[0].replace(/\\([\s\S])/g, '$1'));
      offset = name.lastIndex;
      while (path[offset] === '[') {
        index.lastIndex = offset;
        const step = index.exec(path);
        if (!step) return null;
        parts.push(step[1]);
        offset = index.lastIndex;
      }
      if (offset === path.length) return parts;
      if (path[offset++] !== '.') return null;
    }
    return null;
  };
  const lookup = (table, path) => {
    const parts = pathParts(path);
    if (!parts) return undefined;
    let value = table;
    for (const part of parts) {
      if (part.startsWith('$') || value == null || typeof value !== 'object') return undefined;
      const key = Array.isArray(value) ? (/^\d+$/.test(part) ? Number(part) : -1) : part;
      if (!own(value, key)) return undefined;
      value = value[key];
    }
    return value;
  };
  const text = value => value == null ? '' : typeof value === 'string' ? value
    : JSON.stringify(value, (key, child) => key.startsWith('$') ? undefined : child);
  const scopes = {
    getvar: 'chat', getglobalvar: 'global', get_chat_variable: 'chat',
    get_global_variable: 'global', get_character_variable: 'character', get_message_variable: 'message',
  };
  const render = () => {
    if (closed) return;
    const snapshot = readSnapshot();
    const message = snapshot.messages[readMessageIndex() ?? snapshot.messages.length - 1];
    const tables = {...snapshot.variables};
    if (message?.variables?.[message.swipeIndex]) tables.message = message.variables[message.swipeIndex];
    const walker = targetDocument.createTreeWalker(targetDocument.body || targetDocument.documentElement, NodeFilter.SHOW_TEXT);
    let node, visited = 0;
    while ((node = walker.nextNode()) && ++visited <= 12000) {
      if (!node.parentElement || node.parentElement.closest('script,style,textarea')) continue;
      node.nodeValue = node.nodeValue.replace(
        /\{\{\s*(getvar|getglobalvar|get_(?:chat|global|character|message)_variable)::([^{}]+)\}\}/gi,
        (original, macro, path) => {
          const scope = scopes[macro.toLowerCase()];
          return own(tables, scope) ? text(lookup(tables[scope], path)) : original;
        });
    }
  };
  if (waitForDocument && targetDocument.readyState === 'loading') targetDocument.addEventListener('DOMContentLoaded', render, {once: true});
  else render();
  return {
    dispose() {
      if (closed) return;
      closed = true;
      targetDocument.removeEventListener('DOMContentLoaded', render);
      for (const release of releases) release();
    },
  };
}
