// 验证卡片脚本宿主的身份隔离、撤销、默认关闭及离线安全策略；不依赖模拟器。
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const {TextEncoder} = require('node:util');
const {bootstrap: buildBootstrap, prelude: buildPrelude, scope, origin} = require('./compatibility_runtime_test_support.cjs');
const sourceDir = path.resolve(__dirname, '../../../../../../main/kotlin/app/nyx/nyx/compatibility');
const read = name => fs.readFileSync(path.join(sourceDir, name + '.kt'), 'utf8');
const raw = value => value.split('"""')[1];
const hostSource = raw(read('CompatibilityScriptHost'));
const bootstrap = buildBootstrap({frames: [], assets: [], revision: 1});
new vm.Script(bootstrap); // 检查实际拼接宿主语法，而不只测试单一 helper。
const projectionSync = bootstrap.slice(bootstrap.indexOf('const sync ='), bootstrap.indexOf('const resize ='));
assert.doesNotMatch(projectionSync, /appendChild|insertBefore/, 'projection sync must not reattach one-use frames');
assert.match(projectionSync, /previous\.compareDocumentPosition\(slot\.anchor\)/);
assert.match(projectionSync, /create\(entry, successors\[order\]\)/);
assert.match(bootstrap, /following = false/, 'opening must start at top, not follow bottom');
const visualFirst = {isConnected: true, getBoundingClientRect: () => ({top: -20, bottom: 100})};
const insertedFirst = {isConnected: true, getBoundingClientRect: () => ({top: 150, bottom: 250})};
const scrollContext = vm.createContext({window: {scrollY: 20}, following: false,
  slots: new Map([['later', {anchor: insertedFirst}], ['earlier', {anchor: visualFirst}]])});
vm.runInContext(bootstrap.slice(bootstrap.indexOf('const scrollState ='), bootstrap.indexOf('const restoreScroll =')) +
  '\nglobalThis.saved = scrollState();', scrollContext);
assert.equal(scrollContext.saved.anchor, visualFirst, 'scroll anchor follows rendered visual order, not map insertion order');

let timerId = 0, restored = 0;
const timers = new Map(), events = {}, prompts = [], postsA = [], postsB = [];
const frame = posts => ({isConnected: true, contentWindow: {postMessage: value => posts.push(value)}, style: {}});
const a = {id: 'a', url: `${origin}/ticket-a`, mount: 1, frame: frame(postsA), issues: new Set(), height: 1};
const b = {id: 'b', url: `${origin}/ticket-b`, mount: 2, frame: frame(postsB), issues: new Set(), height: 1};
const context = vm.createContext({TextEncoder, Date, Map, Set, Number, Object, JSON, Array,
  initial: {...scope, nativeTransport: 'prompt', scriptsEnabled: true, promptPrefix: 'nonce:'},
  slots: new Map([['a', a], ['b', b]]), backgroundSlots: new Map(), surfaceOrigin: origin, nativeForget() {},
  revision: 1, viewport: 600, dirty: false, stopped: false,
  scrollState: () => ({}), restoreScroll: () => { restored++; }, issue: (slot, code) => slot.issues.add(code),
  setTimeout: fn => { timers.set(++timerId, fn); return timerId; }, clearTimeout: id => timers.delete(id),
  window: {addEventListener: (type, fn) => events[type] = fn,
    prompt: value => {prompts.push(JSON.parse(value.slice('nonce:'.length))); return 'accepted';}},
});
vm.runInContext(hostSource + '\nglobalThis.api = {scriptMessage, scriptResult, scriptReject, scriptPending, syncScriptState};', context);
const send = (slot, data, source = slot.frame.contentWindow) => context.api.scriptMessage({source, origin,
  data: {marker: 'nyx-card-v1', ...scope, mount: slot.mount, kind: 'request', requestId: 1, method: 'state.flush', params: {}, ...data}});
send(a, {}, {}); assert.equal(prompts.length, 0, 'unregistered sender is rejected');
send(a, {mount: b.mount, id: 'b'}); assert.equal(prompts.length, 0, 'spoofed mount is rejected');
send(a, {id: 'b'}); assert.equal(prompts.length, 1); assert.equal(prompts[0].id, 'a', 'native id comes from real WindowProxy');
const request = prompts[0];
assert.equal(context.api.scriptResult({...request, id: 'b', ok: true}), false);
assert.equal(context.api.scriptResult({...request, ok: true, value: {persisted: true}}), true);
assert.deepEqual(postsA.at(-1).value, {persisted: true}); assert.equal(postsB.length, 0);
send(a, {requestId: 2, method: 'chat.delete'}); assert.equal(prompts.length, 1);
assert.equal(postsA.at(-1).error, 'unavailable', 'unsupported API never reports success');
send(a, {requestId: 3}); const stale = prompts.at(-1);
context.revision = 2;
assert.equal(context.api.scriptResult({...stale, ok: true}), false, 'projection change drops callback');
assert.equal(context.api.scriptPending.size, 0);
send(a, {requestId: 4}); const oldFrame = a.frame, replaced = prompts.at(-1);
a.frame = frame(postsA);
assert.equal(context.api.scriptResult({...replaced, ok: true}), false, 'replacement drops old callback');
send(a, {requestId: 5}, oldFrame.contentWindow); assert.equal(prompts.length, 3, 'old sender is revoked');
send(a, {requestId: 6}); context.api.scriptReject(a, 'unavailable');
assert.equal(postsA.at(-1).error, 'unavailable'); assert.equal(context.api.scriptPending.size, 0);

a.loaded = true;
a.transportReady = true;
b.loaded = false;
const projectionRevisionBeforeSnapshot = context.revision;
const initialStatePostsA = postsA.length, initialStatePostsB = postsB.length;
assert.equal(context.api.syncScriptState({state: {revision: 4, messages: [], variables: {}, context: {message_id: 99}}}), true);
assert.equal(postsA.length, initialStatePostsA + 1);
assert.equal(postsA.at(-1).kind, 'state'); assert.equal(postsA.at(-1).mount, a.mount);
assert.equal(postsB.length, initialStatePostsB, 'state only goes to frames that completed ready handshake');
assert.equal(context.revision, projectionRevisionBeforeSnapshot, 'snapshot sync does not change projection revision');
assert.equal(context.api.syncScriptState({state: {revision: 3}}), false, 'backwards snapshot revision rejected');
assert.equal(postsA.length, initialStatePostsA + 1, 'stale state was not posted');
send(b, {kind: 'ready'});
assert.equal(postsB.map(item => item.kind).join(','), 'viewport,state', 'ready frame receives cached latest state after viewport');
assert.equal(postsB.at(-1).state.revision, 4);
assert.equal(context.api.syncScriptState({state: {revision: -1}}), false);
assert.equal(context.api.syncScriptState({state: []}), false);

send(a, {kind: 'height', height: 32769}); assert.equal(a.height, 1);
send(a, {kind: 'height', height: NaN}); assert.equal(a.height, 1);
send(a, {kind: 'height', height: 32768}); assert.equal(a.height, 32768);
assert.equal(restored, 1);
send(a, {kind: 'height', height: 32767.5});
assert.equal(restored, 1, 'equal rounded height cannot restore scroll again');
send(a, {kind: 'height', height: 400});
assert.equal(a.height, 400, 'collapsed content may shrink'); assert.equal(restored, 2);
send(a, {kind: 'diagnostic', code: 'secret author exception'});
assert.deepEqual([...a.issues], ['script_failed']);
for (let i = 0; i < 17; i++) send(a, {requestId: 100 + i});
assert.equal(context.api.scriptPending.size, 16, 'global pending bound');
assert.equal(postsA.at(-1).error, 'busy');
context.api.scriptReject(null, 'unavailable');
context.stopped = true; send(a, {requestId: 200}); assert.equal(context.api.scriptPending.size, 0);

// Two frames can use the same private child id. Only the actual sender can cancel it.
context.stopped = false;
vm.runInContext('scriptWindow = 0; scriptCount = 0;', context);
const beforePair = prompts.length;
send(a, {requestId: 500}); send(b, {requestId: 500});
const pairA = prompts[beforePair], pairB = prompts[beforePair + 1];
assert.notEqual(pairA.requestId, pairB.requestId);
assert.equal(context.api.scriptPending.size, 2);
const beforeWrongCancel = prompts.length;
send(b, {kind: 'cancel', requestId: 500, mount: a.mount, reason: 'cancelled'});
assert.equal(prompts.length, beforeWrongCancel);
send(a, {kind: 'cancel', requestId: 500, reason: 'cancelled'});
assert.equal(context.api.scriptPending.size, 1);
assert.deepEqual(prompts.at(-1), {kind: 'cancel', ...scope, id: 'a', documentUrl: pairA.documentUrl,
  revision: pairA.revision, mount: pairA.mount, requestId: pairA.requestId, reason: 'cancelled'});
const cancelledPosts = postsA.length, cancelledControls = prompts.length;
send(a, {kind: 'cancel', requestId: 500, reason: 'cancelled'});
assert.equal(prompts.length, cancelledControls, 'duplicate cancellation is a no-op');
assert.equal(context.api.scriptResult({...pairA, ok: true, value: 'late'}), false);
assert.equal(postsA.length, cancelledPosts, 'late success cannot resolve cancelled work');
assert.equal(context.api.scriptResult({...pairB, ok: true, value: 'b-only'}), true);
assert.equal(postsB.at(-1).value, 'b-only');

send(a, {requestId: 501}); const expiring = prompts.at(-1);
const expiry = context.api.scriptPending.get(expiring.requestId);
timers.get(expiry.timer)();
assert.equal(prompts.at(-1).kind, 'cancel'); assert.equal(prompts.at(-1).reason, 'timeout');
assert.equal(context.api.scriptPending.size, 0);
assert.equal(postsA.at(-1).ok, false); assert.equal(postsA.at(-1).error, 'timeout');

send(a, {requestId: 502}); const retiring = prompts.at(-1), retiringFrame = a.frame;
a.frame = frame(postsA); a.url = 'replacement-ticket';
const beforeRetirePosts = postsA.length;
context.api.scriptReject(a, 'stale');
assert.equal(prompts.at(-1).documentUrl, retiring.documentUrl, 'native revoke uses captured old identity');
assert.equal(postsA.length, beforeRetirePosts, 'old rejection cannot be delivered to replacement');
send(a, {requestId: 502}); const replacement = prompts.at(-1);
send(a, {kind: 'cancel', requestId: 502, ticket: retiring.documentUrl, reason: 'cancelled'}, retiringFrame.contentWindow);
assert.equal(context.api.scriptPending.size, 1, 'old WindowProxy cannot revoke new same-id request');
assert.equal(context.api.scriptResult({...replacement, ok: true}), true);

// An exhausted business pool cannot prevent cleanup, and oversized control bodies are not forwarded.
vm.runInContext('scriptWindow = 0; scriptCount = 0;', context);
for (let i = 0; i < 16; i++) send(a, {requestId: 600 + i});
assert.equal(context.api.scriptPending.size, 16);
send(a, {kind: 'cancel', requestId: 600, reason: 'cancelled'});
assert.equal(context.api.scriptPending.size, 15);
const beforeInvalidReason = prompts.length;
send(a, {kind: 'cancel', requestId: 601, reason: 'secret'.repeat(1000)});
assert.equal(prompts.length, beforeInvalidReason);
context.api.scriptReject(null, 'closed');
assert.equal(context.api.scriptPending.size, 0);
vm.runInContext('scriptWindow = 0; scriptCount = 0;', context);
send(a, {requestId: 900, method: 'worldbook.get', params: {name: 'Selected'}});
const worldbookRequest = prompts.at(-1);
assert.equal(worldbookRequest.method, 'worldbook.get');
assert.deepEqual(worldbookRequest.params, {name: 'Selected'});
assert.equal(context.api.scriptResult({...worldbookRequest, ok: true, value: [{uid: 1}]}), true);
send(a, {requestId: 901, method: 'worldbook.replace', params: {name: 'Selected', entries: []}});
const worldbookWriteRequest = prompts.at(-1);
assert.equal(worldbookWriteRequest.method, 'worldbook.replace');
assert.equal(context.api.scriptResult({...worldbookWriteRequest, ok: true, value: {updated: true}}), true);


const documentSource = read('CompatibilityScriptDocument');
assert.match(documentSource, /source\.replace\(Regex\("<\/script", RegexOption\.IGNORE_CASE\)\) \{/, 'script escaping must use a literal lambda, not regex replacement expansion');
const prelude = buildPrelude({url: `${origin}/ticket-a`, messageIndex: 7});
new vm.Script(prelude);
const childEvents = {}, childPosts = [], childTimers = new Map(), childRaf = new Map();
let childTimer = 0, rafId = 0, bodyHeight = 1000, styleWrites = 0;
const parentWindow = {postMessage: value => childPosts.push(value)};
const childWindow = {parent: parentWindow, scrollY: 0,
  getComputedStyle: element => ({marginBottom: element === childBody ? '8px' : '0px',
    display: 'block', visibility: 'visible', position: 'static'}),
  addEventListener: (type, listener) => childEvents[type] = listener};
const childContent = {tagName: 'DIV', children: [], get offsetHeight() {return bodyHeight;},
  getBoundingClientRect: () => ({top: 8, bottom: 8 + bodyHeight, height: bodyHeight})};
const childBody = {style: {setProperty() {}}, children: [childContent],
  get scrollHeight() {return bodyHeight;}, get offsetHeight() {return bodyHeight;},
  getBoundingClientRect: () => ({top: 8, height: bodyHeight})};
const child = vm.createContext({window: childWindow,
  document: {addEventListener: () => {}, querySelectorAll: () => [], body: childBody,
    documentElement: {scrollHeight: 20000, style: {setProperty: () => {styleWrites++;}}}},
  TextEncoder, URL, Promise, Error, Object, Number, JSON, Map, Math, parseFloat,
  setTimeout: fn => {childTimers.set(++childTimer, fn); return childTimer;}, clearTimeout: id => childTimers.delete(id),
  requestAnimationFrame: fn => {childRaf.set(++rafId, fn); return rafId;}, cancelAnimationFrame: id => childRaf.delete(id)});
vm.runInContext(prelude, child);
const childMount = 3;
const parentMessage = data => ({source: parentWindow, origin,
  data: {marker: 'nyx-card-v1', ...scope, mount: childMount, ...data}});
childEvents.message(parentMessage({kind: 'mount'}));
const childSnapshots = [];
childWindow.__nyxCompatBridge.syncSnapshot = state => { childSnapshots.push(state); return Promise.resolve(); };
const stateMessage = (revision, mount = childMount) => parentMessage({mount,
  kind: 'state', state: {revision, messages: [], variables: {}, context: {message_id: 999}}});
childEvents.message({...stateMessage(4), source: {}});
assert.equal(childSnapshots.length, 0, 'only true parent can deliver snapshots');
childEvents.message(stateMessage(4, childMount + 1));
assert.equal(childSnapshots.length, 0, 'revoked mount cannot deliver snapshots');
childEvents.message(stateMessage(4));
assert.equal(childSnapshots.length, 1); assert.equal(childSnapshots[0].context.message_id, 7);
childEvents.message(stateMessage(3)); assert.equal(childSnapshots.length, 1, 'older snapshot is dropped');
const flushChildLayout = () => { const work = [...childRaf.values()]; childRaf.clear(); work.forEach(fn => fn()); };
childEvents.resize(); flushChildLayout();
assert.equal(childPosts.at(-1).height, 1016, 'height uses actual body plus outside margin, not iframe-root floor');
const heightReports = childPosts.length;
childEvents.resize(); flushChildLayout(); assert.equal(childPosts.length, heightReports, 'unchanged child height is deduplicated');
bodyHeight = 400; childEvents.resize(); flushChildLayout();
assert.equal(childPosts.at(-1).height, 416, 'expanded then collapsed panel can shrink despite root.scrollHeight=20000');
const viewportMessage = parentMessage({kind: 'viewport', height: 600});
childEvents.message(viewportMessage); flushChildLayout();
assert.equal(styleWrites, 2);
childEvents.message(viewportMessage); assert.equal(childRaf.size, 0); assert.equal(styleWrites, 2, 'duplicate viewport does not relayout');
assert.equal(childWindow.__nyxCardMessageIndex, 7);
assert.equal(childWindow.open, undefined); assert.equal(childWindow.WebSocket, undefined);
const result = childWindow.__nyxCompatBridge.request('state.flush', {});
const sent = childPosts.at(-1);
childEvents.message({source: {}, data: {...sent, kind: 'result', ok: true, value: 'spoof'}});
assert.equal(childTimers.size, 1, 'child only accepts true parent replies');
childEvents.message({source: parentWindow, origin, data: {...sent, kind: 'result', ok: true, value: null}});
assert.equal(childTimers.size, 0);
const cancelled = childWindow.__nyxCompatBridge.request('state.flush', {});
const cancelResult = cancelled.catch(error => error.code);
const cancelledId = childPosts.at(-1).requestId;
assert.equal(cancelled.cancel(), true);
assert.deepEqual(JSON.parse(JSON.stringify(childPosts.at(-1))), {marker: 'nyx-card-v1', ...scope, mount: childMount,
  kind: 'cancel', requestId: cancelledId, reason: 'cancelled'});
assert.equal(cancelled.cancel(), false);
const timedOut = childWindow.__nyxCompatBridge.request('state.flush', {}).catch(error => error.code);
const timeoutRequest = childPosts.at(-1);
[...childTimers.values()][0]();
assert.equal(childPosts.at(-1).requestId, timeoutRequest.requestId);
assert.equal(childPosts.at(-1).reason, 'timeout');
const storageAndClose = async () => {
  const api = childWindow.__nyxCardStorage, local = childWindow.localStorage;
  const tick = () => new Promise(resolve => setImmediate(resolve));
  const hydrate = (entries, epoch, revision) =>
    childWindow.__nyxHydrateStorage(entries, {epoch, revision, ready: true, needsReset: false});
  const reply = (request, result) => childEvents.message({source: parentWindow, origin,
    data: {...request, kind: 'result', ...result}});
  hydrate([['keep', 'saved'], ['__proto__', 'literal']], 1, 0);
  assert.equal(local.getItem('__proto__'), 'literal');
  local.setItem('first', 'new');
  local.removeItem('keep');
  assert.equal(local.getItem('first'), 'new', 'reads see the synchronous optimistic table');
  assert.equal(local.getItem('keep'), null);
  await tick();
  const first = childPosts.at(-1);
  assert.equal(first.method, 'storage.set');
  assert.equal(first.params.expectedEpoch, 1);
  assert.equal(first.params.expectedRevision, 0);
  assert.equal(api.status.pending, 2);
  const failedFlush = assert.rejects(api.flush(), {code: 'unavailable'});
  reply(first, {ok: false, error: 'unavailable'});
  await failedFlush;
  assert.equal(local.getItem('keep'), 'saved');
  assert.equal(local.getItem('first'), null);
  assert.equal(childPosts.at(-1), first, 'queued mutation never reaches transport after failure');
  assert.throws(() => local.clear(), {code: 'storage_needs_reset'});
  const reset = api.reset();
  await tick();
  const resetRequest = childPosts.at(-1);
  assert.equal(resetRequest.method, 'storage.reset');
  assert.equal(resetRequest.params.expectedEpoch, 1);
  reply(resetRequest, {ok: true, value: {
    entries: {}, revision: 2, ready: true, needsReset: false}});
  assert.equal((await reset).revision, 2);
  assert.equal(local.getItem('keep'), null, 'empty authoritative snapshot deletes old keys');
  local.setItem('committed', 'restored');
  const cleanReset = api.reset();
  assert.throws(() => local.clear(), {code: 'storage_needs_reset'});
  await tick();
  const write = childPosts.at(-1);
  assert.equal(write.method, 'storage.set', 'reset drains writes already queued');
  assert.equal(write.params.expectedRevision, 2);
  reply(write, {ok: true, value: {ok: true, revision: 3}});
  await tick();
  const followingReset = childPosts.at(-1);
  assert.equal(followingReset.method, 'storage.reset');
  reply(followingReset, {ok: true, value: {
    entries: {committed: 'restored'}, revision: 4, ready: true, needsReset: false}});
  await cleanReset;
  assert.equal((await api.flush()).revision, 4);
  local.setItem('old-epoch', 'pending');
  await tick();
  const oldWrite = childPosts.at(-1);
  const staleFlush = assert.rejects(api.flush(), {code: 'stale'});
  hydrate({current: 'new host'}, 2, 0);
  reply(oldWrite, {ok: true, value: {ok: true, revision: 5}});
  await staleFlush;
  hydrate({old: 'stale host'}, 1, 6);
  assert.equal(local.getItem('old-epoch'), null);
  assert.equal(local.getItem('old'), null);
  assert.equal(local.getItem('current'), 'new host');
  assert.equal(api.status.epoch, 2);
  assert.equal(api.status.needsReset, false);

  const revoked = childWindow.__nyxCompatBridge.request('state.flush', {}).catch(error => error.code);
  childEvents.pagehide({isTrusted: true});
  assert.equal(childPosts.at(-1).kind, 'cancel'); assert.equal(childPosts.at(-1).reason, 'closed');
  const closedPosts = childPosts.length;
  childEvents.pagehide({isTrusted: true});
  assert.equal(childPosts.length, closedPosts, 'duplicate pagehide cannot emit a second revocation');
  reply(timeoutRequest, {ok: true, value: 'late'});
  assert.equal(childTimers.size, 0, 'late reply cannot resurrect timed-out child work');
  return revoked;
};

// 原生资源与 WebView 仍保留独立安全边界；这里是源码契约检查，不冒充设备 CSP 测试。
const resources = read('CompatibilityResources'), native = read('CompatibilitySurfaceFactory'), relay = read('CompatibilityScriptRelay');
assert.match(resources, /scriptsEnabled = input\["scriptsEnabled"\] == true/);
assert.match(resources, /if \(scriptsEnabled\) "allow-scripts allow-same-origin allow-modals" else "allow-same-origin"/);
assert.doesNotMatch(resources, /allow-top-navigation|allow-popups|allow-forms/);
assert.match(resources, /connect-src 'none'/); assert.match(resources, /frame-src 'none'; child-src 'none'/);
assert.match(resources, /if \(scriptsEnabled\) "'unsafe-inline'" else "'none'"/);
const webViewCore = fs.readFileSync(path.join(sourceDir, '../webview/NyxWebViewCore.kt'), 'utf8');
assert.match(webViewCore, /allowFileAccess = false/);
assert.match(webViewCore, /allowContentAccess = false/);
assert.match(webViewCore, /blockNetworkLoads = true/);
assert.match(native, /blockNetworkLoads = !current\.externalResourcesEnabled/);
assert.match(native, /allowContentAccess = current\.scriptsEnabled/);
assert.match(resources, /if \(request\.method != "GET"\) return denied\(\)/);
assert.match(resources, /if \(request\.isForMainFrame\)/);
assert.match(relay, /url != current\.page/);
assert.match(relay, /view\.url == current\.page/);
assert.match(relay, /message\.startsWith\(current\.promptPrefix\)/);
assert.match(relay, /current\.scriptToken\(id, url, revision\)/);
assert.match(relay, /current\.scriptDocumentCurrent\(request\.id, request\.url, request\.revision, request\.token\)/);
assert.match(relay, /"requestId" to lease\.requestId/);
assert.match(relay, /"requestLeaseId" to lease\.requestLeaseId/);
assert.match(relay, /"documentLeaseId" to lease\.documentLeaseId/);
assert.match(relay, /val request = pending\.remove\(requestId\) \?: return/);
assert.match(relay, /publishEvent\(CompatibilityScriptProtocol\.REVOKED_EVENT, payload\)/);
const inactiveRequest = relay.indexOf('if (!active) {');
assert.ok(inactiveRequest >= 0 && relay.indexOf('CompatibilityScriptProtocol.REVOKED_EVENT, payload') < inactiveRequest,
  'native revocation reaches Dart before an inactive request returns');
assert.doesNotMatch(relay, /lastRequestId/);
const protocol = read('CompatibilityScriptProtocol'), leases = read('CompatibilityScriptRequestLeases');
assert.match(protocol, /REVOKED_EVENT = "scriptRequestRevoked"/);
assert.match(protocol, /revocationReasons = setOf\("cancelled", "timeout", "stale", "unavailable", "closed"\)/);
assert.match(protocol, /val methods: Set<String> = CompatibilityMethodCatalog\.methods/);
const nativeMethods = read('CompatibilityMethodCatalog');
for (const method of ['worldbook.get', 'storage.reset', 'generate.start', 'generate.raw', 'generate.cancel']) {
  assert.ok(nativeMethods.includes(JSON.stringify(method)), `native catalog must include ${method}`);
}
assert.doesNotMatch(nativeMethods, /worldbook\.(update|delete|create)/);
assert.match(protocol, /methods\.intersect\(trusted\)/);
assert.match(relay, /method in enabledMethods/);
assert.match(relay, /"remainingTimeoutMs" to remaining/);
assert.match(hostSource, /'worldbook\.get'/);
assert.match(leases, /SecureRandom\(\)/);
assert.match(leases, /ByteArray\(24\)/);
assert.match(leases, /highWater\[token\]/);
assert.match(leases, /it\.token === token/);
assert.match(native, /container\.visibleForRendering/);
assert.match(native, /"syncScriptState" ->/);
const stateHandler = native.slice(native.indexOf('"syncScriptState" ->'), native.indexOf('"destroyFrame", "rebuildFrame"'));
assert.match(stateHandler, /input\.keys == keys && current\.scriptsEnabled && ready/);
assert.match(stateHandler, /compatibilityInteger\(rawState\["revision"\], 0\)/);
assert.doesNotMatch(stateHandler, /current\.replace|scriptRelay\?\.revoke/, 'state sync must preserve projection frame tickets and pending callbacks');
assert.match(stateHandler, /current\.updateBridgeScript\(bridgeScript\)/);
assert.doesNotMatch(projectionSync, /syncScriptState/, 'snapshot sync remains separate from projection revision updates');
assert.match(bootstrap, /if \(scriptsEnabled\)/);
Promise.all([result, storageAndClose(), cancelResult, timedOut]).then(([value, error, cancellation, timeout]) => {
  assert.equal(value, null); assert.equal(error, 'unavailable');
  assert.equal(cancellation, 'cancelled'); assert.equal(timeout, 'timeout');
  console.log('CompatibilityScriptRuntimeTest: source contracts and host/child isolation checks passed');
}).catch(error => {console.error(error); process.exitCode = 1;});
