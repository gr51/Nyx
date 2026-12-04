// 将酒馆脚本的输入框回填适配到真实会话草稿；不创建第二份草稿，也不代替用户发送。
abstract final class TavernComposerScript {
  static const source = r'''
function createTavernComposerAdapter(frame, request, isLive, enabled) {
  const noop = () => {};
  if (!enabled) return noop;
  let host = frame;
  try { if (frame.parent && frame.parent !== frame && frame.parent.document) host = frame.parent; } catch (_) {}
  const doc = host.document;
  if (!doc?.body || typeof doc.createElement !== 'function') return noop;
  const key = '__nyxTavernHelperComposer';
  let shared = host[key];
  if (!shared) {
    // 真正的酒馆输入框由上游负责，不能覆盖或接管它。
    if (doc.getElementById('send_textarea')) return noop;
    const node = doc.createElement('textarea');
    node.id = 'send_textarea'; node.hidden = true;
    node.setAttribute('aria-hidden', 'true');
    node.setAttribute('data-nyx-composer-adapter', '');
    (doc.getElementById('nyx-root') || doc.body).appendChild(node);
    shared = {node, owners: new Map(), draft: null, tail: Promise.resolve(), timer: null, version: 0, refreshQueued: false};
    Object.defineProperty(host, key, {value: shared, configurable: true});
    shared.owner = () => [...shared.owners.values()].reverse().find(owner => owner.isLive());
    shared.applySnapshot = (value, refresh = false) => {
      if (typeof value?.text !== 'string' || !Number.isSafeInteger(value?.draftRevision) || value.draftRevision < 0) return false;
      if (shared.draft && (value.draftRevision < shared.draft.draftRevision ||
          (!refresh && value.draftRevision === shared.draft.draftRevision))) return false;
      shared.draft = {text: value.text, draftRevision: value.draftRevision};
      shared.node.value = value.text;
      return true;
    };
    shared.refresh = async () => {
      const owner = shared.owner(), version = shared.version;
      if (!owner) return;
      const value = await owner.request('chat.draft.get');
      if (version !== shared.version || !owner.isLive()) return;
      if (typeof value?.text !== 'string' || !Number.isSafeInteger(value?.draftRevision)) throw Error('invalid_draft');
      shared.applySnapshot(value, true);
    };
    shared.input = () => {
      const owner = shared.owner(), text = shared.node.value;
      if (!owner) return;
      ++shared.version;
      shared.tail = shared.tail.then(async () => {
        if (!owner.isLive()) return;
        const before = shared.draft || await owner.request('chat.draft.get');
        if (typeof before?.text !== 'string' || !Number.isSafeInteger(before?.draftRevision)) throw Error('invalid_draft');
        if (!owner.isLive()) return;
        const value = await owner.request('chat.draft.set', {text, expectedDraftRevision: before.draftRevision});
        if (!owner.isLive()) return;
        if (typeof value?.text !== 'string' || !Number.isSafeInteger(value?.draftRevision)) throw Error('invalid_draft');
        if (!shared.draft || value.draftRevision >= shared.draft.draftRevision) shared.draft = value;
      }).catch(async error => {
        console.error('[Nyx composer fill failed]', error?.code || error?.message || 'unavailable');
        try { await shared.refresh(); } catch (_) {}
      });
    };
    shared.node.addEventListener('input', shared.input);
    shared.node.addEventListener('change', shared.input);
    // Flutter 用户输入不会产生 DOM 事件；读取权威草稿，只更新镜像，不写回也不触发生成。
    shared.timer = host.setInterval(() => {
      if (doc.visibilityState === 'hidden' || shared.refreshQueued) return;
      shared.refreshQueued = true;
      shared.tail = shared.tail.then(shared.refresh).catch(() => {}).finally(() => { shared.refreshQueued = false; });
    }, 1500);
  }
  const token = {};
  shared.owners.set(token, {request, isLive});
  shared.tail = shared.tail.then(shared.refresh).catch(() => {});
  const release = () => {
    shared.owners.delete(token);
    if (shared.owners.size) return;
    host.clearInterval(shared.timer);
    shared.node.removeEventListener('input', shared.input);
    shared.node.removeEventListener('change', shared.input);
    shared.node.remove();
    if (host[key] === shared) delete host[key];
  };
  release.applySnapshot = value => isLive() && shared.applySnapshot(value);
  return release;
}
''';
}
