// 启用酒馆助手公开运行时；完整同步镜像在请求租约内预载，脚本通过字节通道返回。
import {createPublicDispatcher} from './public-dispatch.js';
import {buildHelperBridge} from './runtime-bridge.js';
import {fail} from './protocol.js';
import {resolveStaticCardReply} from './static-card-reply.js';
import {renderStaticCardDocument} from './static-document.js';
import {backgroundScripts} from './scripts.js';

const protocols = Object.freeze(['tavernCompatibility']);

export async function activate({sdk: nyx, root}) {
  const registrations = [];
  let closed = false;
  const check = request => {
    if (closed) fail('stale_context');
    if (!protocols.includes(request.protocol)) fail('unsupported');
  };
  const dispatch = createPublicDispatcher(() => !closed);
  const dispose = async () => {
    if (closed) return;
    closed = true;
    dispatch.dispose();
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
        return dispatch.handle(request, signal);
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
    registrations.push(await nyx.extensions.registerCardRuntime({
      protocols,
      attach(request) { check(request); },
      async buildSurface(request, guard, signal, scopedCall) {
        check(request);
        if (typeof scopedCall !== 'function' || typeof guard !== 'function') fail('stale_context');
        const current = () => { guard(); check(request); return !signal?.aborted; };
        const scopedSdk = {call: scopedCall};
        const seed = await dispatch.preload(scopedSdk, current);
        const documentBytes = await scopedCall('characters.documents.read', {idOrName: request.cardId});
        if (!current()) fail('stale_context');
        let document = documentBytes;
        if (documentBytes instanceof Uint8Array || Array.isArray(documentBytes)) {
          try { document = JSON.parse(new TextDecoder('utf-8', {fatal: true}).decode(new Uint8Array(documentBytes))); }
          catch (_) { fail('invalid_response'); }
        }
        const source = buildHelperBridge(seed);
        if (!current()) fail('stale_context');
        return {
          type: 'scriptSandbox', protocol: request.protocol, html: '',
          useConversationDocuments: true,
          staticFallback: true,
          bridgeScriptBytes: new TextEncoder().encode(source),
          externalResourcesEnabled: true,
          backgroundScripts: backgroundScripts(document?.content),
        };
      },
    }));
    return {dispose};
  } catch (error) {
    await dispose();
    throw error;
  }
}
