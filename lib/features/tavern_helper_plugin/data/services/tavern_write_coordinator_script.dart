// 协调同一兼容页面内的同步镜像、跨帧写入顺序与保存屏障，实际持久化仍由各文档的宿主租约完成。
abstract final class TavernWriteCoordinatorScript {
  static const source = r'''
function createTavernWriteCoordinator(frame, initial, hooks) {
  let host = frame;
  try { if (frame.parent && frame.parent !== frame && frame.parent.document) host = frame.parent; } catch (_) {}
  const key = '__nyxTavernHelperWrites';
  const copy = value => JSON.parse(JSON.stringify(value));
  const canonical = value => {
    const next = copy(value);
    // 来源楼层和脚本 id 属于文档，不能跟随另一个写入者的镜像广播。
    delete next.context.message_id; delete next.context.script_id;
    return next;
  };
  const error = code => Object.assign(Error(code), {code});
  let shared = host[key];
  const seed = canonical(initial);
  // 独立 owner 的只读投影可能在会话 revision 不变时推进；任何消息/变量写入仍保持原 CAS。
  const ownerContextKeys = ['worldbooks', 'pluginCatalog', 'modelProviders'];
  const dynamicContextKeys = ['saving', 'generation', 'chatMessageIndices', ...ownerContextKeys];
  const dynamicContext = value => {
    const context = {};
    for (const name of dynamicContextKeys) {
      if (Object.prototype.hasOwnProperty.call(value.context, name)) context[name] = copy(value.context[name]);
    }
    return context;
  };
  const withDynamicContext = (value, context) => {
    const next = copy(value);
    for (const name of dynamicContextKeys) {
      if (Object.prototype.hasOwnProperty.call(context, name)) next.context[name] = copy(context[name]);
      else delete next.context[name];
    }
    return next;
  };
  const sameDocument = (a, b) => hooks.same(withDynamicContext(a, {}), withDynamicContext(b, {}));
  if (!shared) {
    shared = {state: seed, committed: copy(seed), owners: new Set(), writes: [], barriers: [],
      active: null, scheduled: null, snapshot: null, fault: null, pendingError: null,
      announcements: [], announcing: false};
    Object.defineProperty(host, key, {value: shared, configurable: true});
  } else if (shared.committed.context.chatId !== seed.context.chatId) {
    throw error('stale');
  }
  const owner = {isLive: hooks.isLive, receive: hooks.receive, announce: hooks.announce, schedule: null};
  const publish = (announce, source = null) => {
    const next = copy(shared.state), saved = copy(shared.committed), deliveries = [];
    // 先推进所有帧的同步镜像，再通知作者；同步 setter 的重入广播不能吞掉后续帧的完成事件。
    for (const member of [...shared.owners]) {
      if (!member.isLive()) continue;
      // receive 会同步通知 ESM；重入 sync 后，后续帧仍须拿到最新动态状态。
      const context = dynamicContext(shared.committed);
      const previous = member.receive(withDynamicContext(next, context), withDynamicContext(saved, context));
      if (announce && member !== source) deliveries.push({member, previous});
    }
    if (deliveries.length) shared.announcements.push({saved, deliveries});
    if (shared.announcing) return;
    shared.announcing = true;
    try {
      while (shared.announcements.length) {
        const entry = shared.announcements.shift();
        for (const {member, previous} of entry.deliveries) {
          if (shared.owners.has(member) && member.isLive())
            member.announce(copy(previous), copy(entry.saved));
        }
      }
    } finally { shared.announcing = false; }
  };
  const updateDynamicContext = value => {
    const context = dynamicContext(value);
    const changed = !hooks.same(context, dynamicContext(shared.committed));
    shared.committed = withDynamicContext(shared.committed, context);
    shared.state = withDynamicContext(shared.state, context);
    if (shared.snapshot?.revision === value.revision)
      shared.snapshot = withDynamicContext(shared.snapshot, context);
    if (changed) publish(false);
  };
  const check = () => {
    if (!owner.isLive()) throw error('unavailable');
    if (shared.fault) throw shared.fault;
  };
  const applySnapshot = () => {
    if (shared.active || shared.writes.length || !shared.snapshot) return;
    const next = shared.snapshot; shared.snapshot = null;
    if (next.revision <= shared.committed.revision) return;
    shared.state = next; shared.committed = copy(next);
    if (shared.fault?.code === 'stale') shared.fault = null;
    publish(true);
  };
  const wake = () => {
    if (shared.active || shared.scheduled) return;
    const next = shared.writes[0]?.owner ?? shared.barriers[0]?.owner;
    const member = next?.isLive() ? next : [...shared.owners].find(item => item.isLive());
    member?.schedule();
  };
  const rejectBarriers = failure => {
    for (const item of shared.barriers.splice(0)) item.reject(failure);
  };
  const rejectWrites = failure => {
    shared.fault = shared.fault ?? failure;
    shared.pendingError = shared.pendingError ?? failure;
    shared.state = copy(shared.committed);
    for (const item of shared.writes.splice(0)) item.reject(failure);
    publish(false);
  };
  const finish = (item, ack, failure) => {
    if (shared.active !== item) return;
    shared.active = null;
    if (!failure && (!item.owner.isLive() || !ack || !Number.isSafeInteger(ack.revision) ||
        (item.kind === 'write' && !item.sharedScope ? ack.revision <= item.baseline : ack.revision !== item.baseline))) {
      failure = error('stale');
    }
    if (item.kind === 'write') {
      if (failure) {
        shared.fault = shared.fault ?? failure;
        shared.pendingError = shared.pendingError ?? failure;
        shared.state = copy(shared.committed);
        publish(false, item.owner);
        item.reject(failure);
        for (const waiting of shared.writes.splice(0)) waiting.reject(failure);
        for (const waiting of shared.barriers.splice(0)) waiting.reject(failure);
      } else {
        const authoritative = shared.snapshot;
        const context = authoritative?.revision === ack.revision ?
          dynamicContext(authoritative) : dynamicContext(shared.committed);
        shared.committed = {...withDynamicContext(item.after, context), revision: ack.revision};
        if (shared.fault) shared.state = copy(shared.committed);
        else { shared.state.revision = ack.revision; shared.state = withDynamicContext(shared.state, context); }
        publish(!shared.fault, item.owner); item.resolve(ack);
      }
    } else if (failure) {
      item.reject(failure);
    } else if (shared.writes.length) {
      // 屏障等待期间新增的写入也必须落盘后再确认保存。
      shared.barriers.unshift(item);
    } else {
      item.resolve(ack);
    }
    applySnapshot(); wake();
  };
  const pump = () => {
    // 每个任务的 Promise 回调只能留在它自己的活文档中。
    if (shared.scheduled !== owner) return;
    shared.scheduled = null;
    if (!owner.isLive() || !shared.owners.has(owner)) { wake(); return; }
    if (shared.active) return;
    applySnapshot();
    if (shared.fault) {
      rejectWrites(shared.fault); rejectBarriers(shared.fault); return;
    }
    const next = shared.writes[0] ?? shared.barriers[0];
    if (next && next.owner !== owner && next.owner.isLive() && shared.owners.has(next.owner)) {
      next.owner.schedule(); return;
    }
    let item = shared.writes.shift();
    if (!item) {
      if (!shared.barriers.length) return;
      if (shared.pendingError) {
        const failure = shared.pendingError; shared.pendingError = null;
        rejectBarriers(failure); return;
      }
      item = shared.barriers.shift();
    }
    shared.active = item; item.baseline = shared.committed.revision;
    try {
      if (!item.owner.isLive()) throw error('stale');
      if (item.signal?.aborted) throw error('cancelled');
      Promise.resolve(item.send(item.baseline)).then(
        ack => finish(item, ack, null),
        failure => finish(item, null, hooks.error(failure)),
      );
    } catch (failure) { finish(item, null, hooks.error(failure)); }
  };
  owner.schedule = () => {
    if (!owner.isLive() || !shared.owners.has(owner) || shared.scheduled) return;
    shared.scheduled = owner;
    // 队列保存任务而非跨文档 Promise 链；文档退休时可直接撤销，不等待已销毁 realm 的回调。
    Promise.resolve().then(pump);
  };
  const promiseFor = item => {
    const pending = new Promise((resolve, reject) => { item.resolve = resolve; item.reject = reject; });
    // TH 同步 setter 没有返回 Promise；保存失败仍由统一屏障和后续调用报告。
    pending.catch(() => {});
    return pending;
  };
  const sync = value => {
    const next = canonical(value);
    if (next.revision < shared.committed.revision ||
        (shared.snapshot && next.revision < shared.snapshot.revision)) return false;
    const baseline = next.revision === shared.committed.revision ? shared.committed :
      shared.snapshot && next.revision === shared.snapshot.revision ? shared.snapshot : null;
    // 同修订仍核对完整持久文档；只允许宿主独立推进忙碌状态和真实聊天索引。
    if (baseline) {
      if (!sameDocument(next, baseline)) return false;
      updateDynamicContext(next); return true;
    }
    shared.snapshot = next; applySnapshot(); return true;
  };
  shared.owners.add(owner);
  hooks.receive(copy(shared.state), copy(shared.committed));
  sync(seed);
  return {
    check,
    get fault() { return shared.fault; },
    write(after, send, sharedScope) {
      check();
      if (shared.writes.length + (shared.active?.kind === 'write' ? 1 : 0) >= 128) throw error('limit');
      // 乐观草稿只决定持久字段，不能携带排队前的 saving/generation 回写宿主状态。
      const item = {owner, kind: 'write',
        after: withDynamicContext(canonical(after), dynamicContext(shared.committed)), send, sharedScope};
      const pending = promiseFor(item);
      shared.writes.push(item); shared.state = copy(item.after); publish(false); wake();
      return pending;
    },
    flush(send, signal) {
      if (!owner.isLive()) return Promise.reject(error('unavailable'));
      if (shared.barriers.length >= 128) return Promise.reject(error('limit'));
      const item = {owner, kind: 'flush', send, signal};
      const pending = promiseFor(item);
      shared.barriers.push(item); wake(); return pending;
    },
    sync,
    receiveOwnerContext(patch) {
      check();
      if (!patch || typeof patch !== 'object' || Array.isArray(patch) ||
          Object.keys(patch).some(name => !ownerContextKeys.includes(name))) throw error('invalid');
      const context = {...dynamicContext(shared.committed), ...copy(patch)};
      updateDynamicContext({revision: shared.committed.revision, context});
    },
    reset(value) {
      if (!owner.isLive() || shared.active || shared.writes.length) throw error('busy');
      const next = canonical(value);
      if (next.revision < shared.committed.revision ||
          (next.revision === shared.committed.revision && !hooks.same(next, shared.committed))) throw error('stale');
      shared.snapshot = null; shared.state = next; shared.committed = copy(next); shared.fault = null;
      publish(false);
    },
    close() {
      shared.owners.delete(owner);
      for (const waiting of shared.barriers.filter(item => item.owner === owner)) waiting.reject(error('unavailable'));
      shared.barriers = shared.barriers.filter(item => item.owner !== owner);
      const active = shared.active;
      if (active?.owner === owner && active.kind === 'flush') {
        shared.active = null; active.reject(error('unavailable'));
      }
      if (shared.writes.some(item => item.owner === owner) ||
          (active?.owner === owner && active.kind === 'write')) {
        const failure = error('stale');
        if (active?.owner === owner) {
          shared.active = null; active.reject(failure);
        }
        rejectWrites(failure); rejectBarriers(failure);
      }
      if (shared.scheduled === owner) shared.scheduled = null;
      if (!shared.owners.size) {
        if (host[key] === shared) delete host[key];
      } else { applySnapshot(); wake(); }
    },
  };
}
''';
}
