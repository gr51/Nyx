// 实现有界 TH 事件监听器队列，保留同步调用与异步逐个等待的区别。
import {copyJson, eventName, fail, KernelFailure, LIMITS} from './kernel_protocol.mjs';

export function createEventBus({timers, subscribe, unsubscribe}) {
  const listeners = new Map();
  const dispatches = new Set();
  let total = 0, nextId = 0, closed = false;
  const check = () => { if (closed) { fail('unavailable'); } };
  function remove(name, fn) {
    check();
    if (!eventName(name) || typeof fn !== 'function') { fail('invalid'); }
    const entries = listeners.get(name);
    const index = entries?.findIndex(entry => entry.fn === fn) ?? -1;
    if (index < 0) { return false; }
    entries[index].active = false;
    entries.splice(index, 1);
    total--;
    if (entries.length === 0) { listeners.delete(name); unsubscribe(name); }
    return true;
  }
  function on(name, fn, {once = false, position = 'last'} = {}) {
    check();
    if (!eventName(name) || typeof fn !== 'function') { fail('invalid'); }
    const existing = listeners.get(name) ?? [];
    const previous = existing.findIndex(entry => entry.fn === fn);
    if (previous >= 0) {
      const [entry] = existing.splice(previous, 1);
      if (position === 'first') { existing.unshift(entry); } else { existing.push(entry); }
      return () => remove(name, fn);
    }
    if (total >= 1024 || (!listeners.has(name) && listeners.size >= 128)) { fail('limit'); }
    if (existing.length === 0) { subscribe(name, `sub:${++nextId}`); }
    const entry = {fn, once, active: true};
    if (position === 'first') { existing.unshift(entry); } else { existing.push(entry); }
    listeners.set(name, existing);
    total++;
    return () => remove(name, fn);
  }
  function clear(name) {
    check();
    if (!eventName(name)) { fail('invalid'); }
    const entries = listeners.get(name);
    if (!entries) { return false; }
    for (const entry of entries) { entry.active = false; }
    total -= entries.length;
    listeners.delete(name);
    unsubscribe(name);
    return true;
  }
  function dispatch(name, args, wait) {
    check();
    if (!eventName(name) || !Array.isArray(args)) { fail('invalid'); }
    if (dispatches.size >= LIMITS.pending) { fail('limit'); }
    const safe = copyJson(args);
    const task = {active: true, reject: null};
    let timer;
    const cancelled = new Promise((_, reject) => {
      task.reject = () => { task.active = false; reject(new KernelFailure('unavailable')); };
      timer = timers.setTimeout(task.reject, LIMITS.timeout);
    });
    dispatches.add(task);
    const run = async () => {
      // 捕获本轮顺序；新加的监听器只参加下一轮，once 在调用前移除以防重入。
      for (const entry of [...(listeners.get(name) ?? [])]) {
        if (!task.active) { fail('unavailable'); }
        check();
        // 另一轮分发可能已消费 once，或暂停期间监听器被移除后重新注册。
        if (!entry.active) { continue; }
        if (entry.once) { remove(name, entry.fn); }
        try {
          const result = entry.fn(...copyJson(safe));
          if (wait) { await result; }
          else { Promise.resolve(result).catch(() => {}); }
        } catch (_) {
          // 单个监听器异常不停止其他监听器；不保留或输出异常正文。
        }
      }
    };
    return Promise.race([run(), cancelled]).finally(() => {
      task.active = false;
      dispatches.delete(task);
      timers.clearTimeout(timer);
    });
  }
  return Object.freeze({on, remove, clear, dispatch,
    dispose() {
      closed = true;
      listeners.clear();
      total = 0;
      for (const task of dispatches) { task.reject(); }
    },
  });
}
