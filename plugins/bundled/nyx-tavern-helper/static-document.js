// 在插件文档中按当前快照处理静态卡片的变量宏和视口别名，返回有界文档字节。
import {createDocumentRuntime} from './document-runtime.js';
import {fail, integer, requestContext} from './protocol.js';

export async function renderStaticCardDocument(request, signal, isLive) {
  const context = requestContext(request, signal, isLive);
  context.check();
  const bytes = request.htmlBytes;
  if (!(bytes instanceof Uint8Array || Array.isArray(bytes)) || bytes.length > 1024 * 1024 ||
      bytes.some(byte => !Number.isInteger(byte) || byte < 0 || byte > 255)) fail('invalid');
  let html;
  try { html = new TextDecoder('utf-8', {fatal: true}).decode(new Uint8Array(bytes)); }
  catch (_) { fail('invalid'); }
  const snapshot = await context.document('conversation.snapshot');
  context.check();
  if (snapshot?.context?.sessionId !== request.sessionId || !Array.isArray(snapshot.messages)) fail('stale_context');
  const index = integer(request.messageIndex, 0, snapshot.messages.length - 1);
  const selection = integer(request.selection, 0, 1023);
  const message = snapshot.messages[index];
  if (message?.id !== request.messageId || message.swipeIndex !== selection) fail('stale_context');
  const targetDocument = new DOMParser().parseFromString(html, 'text/html');
  const runtime = createDocumentRuntime({
    readSnapshot: () => snapshot,
    targetDocument,
    readMessageIndex: () => index,
    installParentViewportAlias: false,
    waitForDocument: false,
  });
  try {
    context.check();
    const rendered = new TextEncoder().encode(`<!doctype html>${targetDocument.documentElement.outerHTML}`);
    if (rendered.length > 1024 * 1024) fail('limit');
    return {htmlBytes: rendered};
  } finally { runtime.dispose(); }
}
