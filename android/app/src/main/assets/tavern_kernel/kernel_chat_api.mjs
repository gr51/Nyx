// 提供 TH 消息 facade，读取确认镜像并通过带租约的宿主请求完成原子消息编辑。
import {copyJson, fail, KernelFailure, LIMITS, revision, token} from './kernel_protocol.mjs';

const roles = new Set(['all', 'system', 'narrator', 'user', 'assistant']);
const hides = new Set(['all', 'hidden', 'unhidden']);
function object(value) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) { fail('invalid'); }
  return value;
}
function allowed(value, names) {
  object(value);
  if (Object.keys(value).some(key => !names.includes(key))) { fail('invalid'); }
}
function integer(value) {
  if (!Number.isSafeInteger(value)) { fail('invalid'); }
  return value;
}
function resolve(index, length) { return index < 0 ? length + index : index; }
const lastMacro = '{{lastMessageId}}';
const interval = /^(-?\d+|\{\{lastMessageId\}\})?-(-?\d+|\{\{lastMessageId\}\})?$/;
function rangeIndices(value, length) {
  let first, last, single = false;
  const endpoint = part => part === lastMacro ? length - 1 : resolve(integer(Number(part)), length);
  if (typeof value === 'number') { first = last = resolve(integer(value), length); single = true; }
  else if (typeof value === 'string' && value.length <= 64) {
    if (value === lastMacro || /^-?\d+$/.exec(value)?.[0] === value) {
      first = last = endpoint(value); single = true;
    }
    else {
      const parts = interval.exec(value);
      if (!parts || parts[0] !== value) { fail('invalid'); }
      first = parts[1] === undefined ? 0 : endpoint(parts[1]);
      last = parts[2] === undefined ? length - 1 : endpoint(parts[2]);
    }
  } else { fail('invalid'); }
  if (length === 0) { return []; }
  if (single) { return first >= 0 && first < length ? [first] : []; }
  const indices = [];
  for (let index = Math.max(0, first); index <= Math.min(length - 1, last); index++) {
    indices.push(index);
  }
  return indices;
}
function writeOptions(value, insertion = false) {
  const options = copyJson(value);
  allowed(options, insertion ? ['refresh', 'insert_before', 'insert_at'] : ['refresh']);
  if (Object.hasOwn(options, 'refresh') && !['none', 'affected', 'all'].includes(options.refresh)) {
    fail('invalid');
  }
  for (const key of ['insert_before', 'insert_at']) {
    if (Object.hasOwn(options, key) && options[key] !== 'end') { integer(options[key]); }
  }
  if (Object.hasOwn(options, 'insert_at')) {
    if (Object.hasOwn(options, 'insert_before') && options.insert_before !== options.insert_at) {
      fail('invalid');
    }
    options.insert_before = options.insert_at;
    delete options.insert_at;
  }
  return options;
}
const patchKeys = ['message_id', 'role', 'name', 'is_hidden', 'hidden', 'message', 'mes',
  'send_date', 'swipes', 'swipe_id', 'variables', 'data', 'swipes_data', 'swipes_info', 'swipe_info', 'extra'];
function batch(value) {
  const copied = copyJson(value);
  if (!Array.isArray(copied)) { fail('invalid'); }
  if (copied.length > 256) { fail('limit'); }
  for (const item of copied) { allowed(item, patchKeys); }
  return copied;
}

/** Trusted host port (never expose host/controller to scripts):
 * snapshot(): {sessionId, epoch, revision, capabilities: string[], messages}
 *   synchronous immutable CONFIRMED mirror; messages are MessageApiMapper.mirror
 *   from the full public source, never raw records or a UI swipe window. The
 *   projected role already reflects selected extra.type. Throw unavailable
 *   when the document owner cannot provide this source.
 * nextOpId(): token, durable/non-repeating per frame+epoch across facade rebuilds.
 * request(method, params, {sessionId, epoch, expectedRevision, opId, lease}): Promise<ack>
 *   wire only indices/params/revision/opId, derive authority from trusted wiring;
 *   bridge lease.check to the Dart host lease and cancel it when lease is revoked.
 *   publish the confirmed mirror before resolving {revision, opId, changed}.
 * The host owns native cancellation, v17 storage, persistent receipts and CAS.
 * Merely racing a native write against a JS timer does not implement this port.
 */
export function createMessageApi({host, timers = globalThis}) {
  if (!host || typeof host.snapshot !== 'function' || typeof host.request !== 'function' ||
      typeof host.nextOpId !== 'function') { fail('invalid'); }
  const tasks = new Set();
  const usedOpIds = new Set();
  let disposed = false;

  function snapshot(write = false) {
    if (disposed) { fail('unavailable'); }
    const state = object(host.snapshot());
    if (!token(state.sessionId) || !revision(state.epoch) || !revision(state.revision) ||
        !Array.isArray(state.capabilities) || !Array.isArray(state.messages)) { fail('invalid'); }
    if (state.messages.length > 2049 || state.capabilities.length > 64) { fail('limit'); }
    if (!state.capabilities.includes('chat.read.v1') ||
        (write && !state.capabilities.includes('chat.write.v1'))) { fail('denied'); }
    return state;
  }

  function getChatMessages(range = '0--1', options = {}) {
    const query = copyJson({range, options});
    allowed(query.options, ['role', 'hide_state', 'include_swipes']);
    const {role = 'all', hide_state: hide = 'all', include_swipes: swipes = false} = query.options;
    if (!roles.has(role) || !hides.has(hide) || typeof swipes !== 'boolean') { fail('invalid'); }
    const state = snapshot();
    const result = [];
    for (const index of rangeIndices(query.range, state.messages.length)) {
      const record = object(state.messages[index]);
      if ((role !== 'all' && record.role !== (role === 'narrator' ? 'system' : role)) ||
          (hide === 'hidden' && !record.is_hidden) || (hide === 'unhidden' && record.is_hidden)) {
        continue;
      }
      const view = {message_id: index, role: record.role, name: record.name, is_hidden: record.is_hidden};
      if (swipes) {
        view.swipe_id = record.swipe_id;
        view.swipes = record.swipes;
        view.swipes_data = record.swipes_data;
        view.swipes_info = record.swipes_info;
      } else {
        view.message = record.message;
        view.data = record.data;
        view.extra = record.extra;
      }
      result.push(view);
    }
    return copyJson(result);
  }

  function getLastMessageId() { return snapshot().messages.length - 1; }

  function mutate(method, params) {
    try {
      const state = snapshot(true);
      const frozen = copyJson(params);
      if (tasks.size >= LIMITS.pending || usedOpIds.size >= LIMITS.operations) { fail('limit'); }
      const opId = host.nextOpId();
      if (!token(opId) || usedOpIds.has(opId)) { fail('invalid'); }
      usedOpIds.add(opId);
      // Capture primitives now. Never rebind negative indices to a later mirror.
      const scope = {sessionId: state.sessionId, epoch: state.epoch,
        expectedRevision: state.revision, opId};
      let active = true, rejectResponse;
      const lease = Object.freeze({
        check() {
          if (!active) { fail('unavailable'); }
          const current = snapshot(true);
          if (current.sessionId !== scope.sessionId || current.epoch !== scope.epoch) { fail('stale'); }
        },
      });
      const task = {cancel() {
        active = false;
        rejectResponse(new KernelFailure('unavailable'));
      }};
      tasks.add(task);
      const response = new Promise((resolveResponse, reject) => {
        rejectResponse = reject;
        const timer = timers.setTimeout(task.cancel, LIMITS.timeout);
        // Retain the slot after timeout until the native request settles.
        Promise.resolve().then(() => {
          lease.check();
          return host.request(method, frozen, {...scope, lease});
        }).then(raw => {
          lease.check();
          const ack = object(copyJson(raw));
          allowed(ack, ['revision', 'opId', 'changed']);
          if (ack.opId !== opId || typeof ack.changed !== 'boolean' ||
              !revision(ack.revision) || ack.revision !== scope.expectedRevision + (ack.changed ? 1 : 0)) {
            fail('invalid');
          }
          const confirmed = snapshot(true);
          if (confirmed.revision !== ack.revision) { fail('stale'); }
          resolveResponse();
        }).catch(caught => reject(caught instanceof KernelFailure ? caught : new KernelFailure('unavailable')))
          .finally(() => {
            active = false;
            timers.clearTimeout(timer);
            tasks.delete(task);
          });
      });
      return response;
    } catch (caught) {
      return Promise.reject(caught instanceof KernelFailure ? caught : new KernelFailure('unavailable'));
    }
  }

  const api = Object.freeze({
    getChatMessages, getLastMessageId,
    setChatMessages(patches, options = {}) {
      return prepare(() => mutate('chat.messages.set', {patches: batch(patches), options: writeOptions(options)}));
    },
    createChatMessages(messages, options = {}) {
      return prepare(() => mutate('chat.messages.create', {drafts: batch(messages), options: writeOptions(options, true)}));
    },
    deleteChatMessages(messageIds, options = {}) {
      return prepare(() => {
        const ids = copyJson(messageIds);
        if (!(typeof ids === 'number' || typeof ids === 'string' || Array.isArray(ids))) { fail('invalid'); }
        if (Array.isArray(ids) && ids.some(value => !Number.isSafeInteger(value))) { fail('invalid'); }
        return mutate('chat.messages.delete', {message_ids: ids, options: writeOptions(options)});
      });
    },
    // Half-open std::rotate: [begin,middle) moves behind [middle,end).
    rotateChatMessages(begin, middle, end, options = {}) {
      return prepare(() => mutate('chat.messages.rotate', {
        begin: integer(begin), middle: integer(middle), end: integer(end), options: writeOptions(options),
      }));
    },
  });
  return Object.freeze({api, dispose() {
    disposed = true;
    for (const task of tasks) { task.cancel(); }
  }});
}

function prepare(action) {
  try { return action(); }
  catch (caught) { return Promise.reject(caught instanceof KernelFailure ? caught : new KernelFailure('unavailable')); }
}
