// 启用酒馆助手公开运行时；初始化数据与桥接源码独立通过公开字节通道返回。
import {createPublicDispatcher} from './public-dispatch.js';
import {extensionDocumentFields} from './character-documents.js';
import {buildHelperBridge} from './runtime-bridge.js';
import {fail} from './protocol.js';
import {resolveStaticCardReply} from './static-card-reply.js';
import {renderStaticCardDocument} from './static-document.js';
import {backgroundScripts, scriptButtons} from './scripts.js';
import {createWorldbookPromptProcessor} from './worldbook-prompt.js';
import {createRegexRewriter} from './regex-rewrite.js';

console.log('[nyx-plugin] module loaded');
globalThis.addEventListener?.('error', event => console.error('[nyx-plugin] uncaught', event.message));
globalThis.addEventListener?.('unhandledrejection', event => console.error('[nyx-plugin] rejection', event.reason));

// nyxNative：原生卡只借用状态栏/前端片段渲染表面，世界书与正则仍由宿主核心处理。
const nativeProtocol = 'nyxNative';
const protocols = Object.freeze(['tavernCompatibility', 'externalCardCompatibility', nativeProtocol]);

export async function activate({sdk: nyx, root}) {
  const registrations = [];
  let closed = false, semanticsTakeover = false, attachedCardId = null;
  let cardRegistration = null, promptRegistration = null, unsubscribeSettings = null;
  let cachedBridgeBytes = null;
  const eventUnsubscribers = [];
  const buttonBindings = new Map();
  let settingsTail = Promise.resolve();
  const check = request => {
    if (closed) fail('stale_context');
    if (!protocols.includes(request.protocol)) fail('unsupported');
  };
  const syncButtons = async document => {
    if (closed || typeof nyx.buttons?.set !== 'function') return;
    const entries = scriptButtons(document);
    buttonBindings.clear();
    const hostButtons = [];
    for (const entry of entries) {
      const existing = buttonBindings.get(entry.name);
      if (existing) {
        if (!existing.includes(entry.event)) existing.push(entry.event);
      } else {
        buttonBindings.set(entry.name, [entry.event]);
        hostButtons.push({name: entry.name, visible: true});
      }
    }
    try { await nyx.buttons.set(hostButtons); } catch (_) {}
  };
  const dispatch = createPublicDispatcher(() => !closed, {
    onScriptsChanged: document => { void syncButtons(document); },
  });
  const worldbooks = createWorldbookPromptProcessor(nyx, () => !closed && semanticsTakeover, () => attachedCardId);
  const rewriteTexts = createRegexRewriter(nyx, () => !closed && semanticsTakeover);
  const dispose = async () => {
    if (closed) return;
    closed = true;
    buttonBindings.clear();
    try { await nyx.buttons?.set?.([]); } catch (_) {}
    dispatch.dispose();
    for (const unsub of eventUnsubscribers.splice(0)) {
      try { await unsub?.(); } catch (_) {}
    }
    try { await unsubscribeSettings?.(); } catch (_) {}
    await settingsTail.catch(() => {});
    try { await worldbooks.clear(); } catch (_) {}
    try { await promptRegistration?.dispose(); } catch (_) {}
    try { await cardRegistration?.dispose(); } catch (_) {}
    for (const registration of registrations.reverse()) {
      try { await registration.dispose(); } catch (_) {}
    }
  };
  try {
    registrations.push(await nyx.extensions.registerScriptSandbox({
      id: 'tavern-helper', protocols,
      onAttach(request) {
        check(request);
        if (typeof request.call !== 'function') fail('unsupported');
      },
      onMessage(request, signal) {
        check(request);
        return dispatch.handle(request, signal).catch(error => {
          console.error('[nyx-plugin] dispatch failed', request?.message?.params?.message?.method, error?.code, error?.message, error?.stack);
          throw error;
        });
      },
      onStaticClick({source, ...request}) {
        check(request);
        return resolveStaticCardReply(source);
      },
      onStaticDocument(request, signal) {
        check(request);
        return renderStaticCardDocument(request, signal, () => !closed);
      },
    }));
    const cardRuntime = {
      protocols,
      attach(request) { check(request); attachedCardId = request.protocol === nativeProtocol ? null : request.cardId; },
      rewrite: rewriteTexts,
      async buildSurface(request, guard, signal, scopedCall) {
        try {
          check(request);
          if (typeof scopedCall !== 'function' || typeof guard !== 'function') fail('stale_context');
          const current = () => { guard(); check(request); return !signal?.aborted; };
          const scopedSdk = {call: scopedCall};
          const seed = await dispatch.preload(scopedSdk, current);
          if (!current()) fail('stale_context');
          let document = null;
          try {
            document = await dispatch.readCharacterDocument(scopedSdk, current, request.cardId, extensionDocumentFields);
          } catch (error) {
            // 原生卡可能无酒馆格式角色文档；此时只借用状态栏渲染表面，跳过角色扩展脚本读取。
            if (request.protocol !== nativeProtocol) throw error;
          }
          if (!current()) fail('stale_context');
          const buttonsReady = syncButtons(document?.content ?? document);
          cachedBridgeBytes ??= new TextEncoder().encode(buildHelperBridge());
          const initialDataBytes = new TextEncoder().encode(JSON.stringify(seed));
          await buttonsReady;
          if (!current()) fail('stale_context');
          return {
            type: 'scriptSandbox', protocol: request.protocol, html: '',
            useConversationDocuments: true,
            staticFallback: true,
            bridgeScriptBytes: cachedBridgeBytes,
            initialDataBytes,
            externalResourcesEnabled: true,
            backgroundScripts: backgroundScripts(document?.content ?? document),
          };
        } catch (error) {
          console.error('[nyx-plugin] surface failed', error?.code, error?.message, error?.stack);
          throw error;
        }
      },
    };
    const applySettings = async () => {
      const enabled = (await nyx.settings.get('semanticsTakeover')) !== false;
      if (closed || cardRegistration && enabled === semanticsTakeover) return;
      const previous = semanticsTakeover, previousCard = attachedCardId;
      let nextPrompt = null, nextCard;
      try {
        if (enabled && !promptRegistration) nextPrompt = await nyx.extensions.registerPromptProcessor({
          id: 'tavern-worldbooks', priority: 0, callback: worldbooks.process,
        });
        if (closed) { await nextPrompt?.dispose(); return; }
        semanticsTakeover = enabled;
        attachedCardId = null;
        nextCard = await nyx.extensions.registerCardRuntime({...cardRuntime,
          ...(enabled ? {handlesWorldbooks: true, handlesRegex: true} : {}),
        });
      } catch (error) {
        semanticsTakeover = previous;
        attachedCardId = previousCard;
        try { await nextPrompt?.dispose(); } catch (_) {}
        throw error;
      }
      const oldCard = cardRegistration;
      cardRegistration = nextCard;
      if (nextPrompt) promptRegistration = nextPrompt;
      if (closed || !enabled) {
        const oldPrompt = promptRegistration;
        promptRegistration = null;
        await worldbooks.clear();
        try { await oldPrompt?.dispose(); } catch (_) {}
      }
      try { await oldCard?.dispose(); } catch (_) {}
    };
    try {
      const unsubButtons = nyx.buttons?.onPress?.(name => {
        const events = buttonBindings.get(name);
        if (events?.length) dispatch.recordButtonPress(events);
      });
      if (typeof unsubButtons === 'function') eventUnsubscribers.push(unsubButtons);
    } catch (_) {}
    const stateTopics = ['conversation.changed', 'variables.changed',
      'chat.swipe.changed', 'chat.message.accepted', 'chat.reply.completed',
      'chat.message.edited', 'chat.message.deleted', 'chat.reply.regenerated', 'chat.generation.cancelled'];
    const resourceTopics = ['resources.changed', 'chat.session.changed'];
    await Promise.all([
      Promise.resolve().then(() => nyx.ui.register({id: 'settings', slot: 'pluginSettings', label: '酒馆助手设置'}))
        .then(reg => {
          if (!reg) return;
          if (closed) { reg.dispose?.(); return; }
          registrations.push(reg);
        }).catch(() => {}),
      ...stateTopics.map(topic => Promise.resolve()
        .then(() => nyx.events?.subscribe?.(topic, {}, () => dispatch.invalidateState()))
        .then(unsub => {
          if (typeof unsub !== 'function') return;
          if (closed) { unsub(); return; }
          eventUnsubscribers.push(unsub);
        })
        .catch(() => {})),
      ...resourceTopics.map(topic => Promise.resolve()
        .then(() => nyx.events?.subscribe?.(topic, {}, () => dispatch.invalidate()))
        .then(unsub => {
          if (typeof unsub !== 'function') return;
          if (closed) { unsub(); return; }
          eventUnsubscribers.push(unsub);
        })
        .catch(() => {})),
      Promise.resolve().then(() => nyx.settings.subscribe(() => {
        const cleared = worldbooks.clear();
        settingsTail = settingsTail.then(() => cleared).then(applySettings).catch(() => {});
      })).then(unsub => {
        if (typeof unsub !== 'function') return;
        if (closed) { unsub(); return; }
        unsubscribeSettings = unsub;
      }).catch(() => {}),
    ]);
    settingsTail = settingsTail.then(applySettings);
    await settingsTail;
    return {dispose};
  } catch (error) {
    console.error('[nyx-tavern-helper] activate failed', error);
    await dispose();
    throw error;
  }
}
