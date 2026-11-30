// 从静态卡片读取约定动作，仅把用户实际点选的回复或续写提案交回原生会话。
package app.nyx.nyx.compatibility

internal const val compatibilityCardActions = """
  let pendingAction = null;
  const literal = match => {
    if (!match) return null;
    const [, quote, value] = match;
    return value.includes(quote) || (quote === '`' && value.includes(String.fromCharCode(36) + '{'))
      ? null : value;
  };
  const legacyReply = handler => {
    if (!handler || handler.length > 2304) return null;
    // 只识别完整的字面量调用，不解释表达式、转义、模板插值或其它斜杠命令。
    const source = handler.trim();
    const slash = literal(/^(?:(?:window\.)?parent\.|window\.)?triggerSlash\(\s*(['"`])([^\\\r\n]*?)\1\s*\)\s*;?$/.exec(source));
    if (slash !== null) {
      const send = /^\/send[ \t]+([^|]+?)\s*\|\s*\/trigger\s*$/.exec(slash.trim());
      return send && !/^\w+=/.test(send[1]) ? send[1] : null;
    }
    return literal(/^(?:(?:window\.)?parent\.|window\.)?TavernHelper\.generate\(\s*\{\s*user_input\s*:\s*(['"`])([^\\\r\n]*?)\1\s*\}\s*\)\s*;?$/.exec(source));
  };
  const cardAction = element => {
    const authored = element.getAttribute('data-nyx-reply');
    if (authored === null && element.getAttribute('data-nyx-action') === 'continue') return {kind: 'continue'};
    const reply = authored === null ? legacyReply(element.getAttribute('onclick')) : authored;
    if (reply === null) return null;
    const text = reply.trim();
    return text && text.length <= 2048 && !/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(text)
      ? {kind: 'reply', text} : null;
  };
  const attachCardActions = (slot, doc, frame) => {
    const mount = slot.mount, actions = new Map(), keyboard = new Set();
    for (const element of doc.querySelectorAll('[data-nyx-reply],[data-nyx-action],[onclick]')) {
      const action = cardAction(element);
      if (!action) continue;
      actions.set(element, action);
      if (!element.matches('button,a[href],input[type="button"]')) {
        if (!element.hasAttribute('tabindex')) element.tabIndex = 0;
        element.setAttribute('role', 'button');
        keyboard.add(element);
      }
      element.style.cursor = 'pointer';
    }
    const propose = (event, element) => {
      if (!event.isTrusted || stopped || slot.frame !== frame || !frame.isConnected ||
          slot.mount !== mount || pendingAction ||
          element.matches(':disabled,[aria-disabled="true"]')) return;
      pendingAction = {slot, frame, mount, revision,
        value: {id: slot.id, url: slot.url, ...actions.get(element)}};
    };
    slot.onClick = event => {
      let element = event.target;
      if (element && element.closest && element.closest('a[href]')) event.preventDefault();
      for (; element && element !== doc; element = element.parentElement) {
        if (!actions.has(element)) continue;
        event.preventDefault();
        propose(event, element);
        break;
      }
    };
    slot.onKey = event => {
      if (event.repeat || (event.key !== 'Enter' && event.key !== ' ') ||
          !keyboard.has(event.target)) return;
      event.preventDefault();
      propose(event, event.target);
    };
    doc.addEventListener('click', slot.onClick, true);
    doc.addEventListener('keydown', slot.onKey, true);
  };
  const takeCardAction = () => {
    const action = pendingAction;
    pendingAction = null;
    const slot = action && slots.get(action.value.id);
    return !stopped && action && action.revision === revision && slot === action.slot &&
      slot.frame === action.frame && action.frame.isConnected && slot.mount === action.mount &&
      slot.url === action.value.url ? action.value : null;
  };
"""
