// 在同一兼容页面内共享作者事件监听器，保留参数引用、执行顺序和文档销毁生命周期。
abstract final class TavernSharedEventsScript {
  static const source = r'''
function createSharedTavernEvents(frame) {
  let host = frame;
  try { if (frame.parent && frame.parent !== frame && frame.parent.document) host = frame.parent; } catch (_) {}
  const key = '__nyxTavernHelperAuthorEvents';
  let registry;
  try {
    registry = host[key];
    if (!registry) {
      registry = new Map();
      Object.defineProperty(host, key, {value: registry, configurable: true});
    }
  } catch (_) { registry = new Map(); }
  const remove = (type, entry) => {
    const entries = registry.get(type);
    if (!entries) return;
    const index = entries.indexOf(entry);
    if (index >= 0) entries.splice(index, 1);
    if (!entries.length) registry.delete(type);
  };
  return {
    add(type, entry, first) {
      remove(type, entry);
      const entries = registry.get(type) ?? [];
      if (first) entries.unshift(entry); else entries.push(entry);
      registry.set(type, entries);
    },
    remove,
    async emit(type, args, wait) {
      // 不经 JSON：后一个监听器和发起者必须看到前一个监听器对同一对象的修改。
      for (const entry of [...(registry.get(type) ?? [])]) {
        if (!(registry.get(type) ?? []).includes(entry)) continue;
        if (!entry.isLive()) { remove(type, entry); continue; }
        if (entry.once) entry.remove();
        const result = entry.invoke(args);
        if (wait) await result;
      }
    },
  };
}
''';
}
