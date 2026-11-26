// 使用真实 owned bootstrap 与内核协议覆盖 ready/fail 时序、关闭、能力限制和安全资产契约。
import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {bootOwnedKernel} from '../../../../../android/app/src/main/assets/tavern_kernel/kernel_bootstrap_host.mjs';
import {checksum} from '../../../../../android/app/src/main/assets/tavern_kernel/kernel_protocol.mjs';

const frameId = `f:${'a'.repeat(48)}`;
const deferred = () => {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return {promise, resolve};
};

function fixture({failSnapshot = false, holdSnapshot = false, features = ['state.v1']} = {}) {
  const root = {}, signals = [], requests = [];
  const snapshotEntered = deferred();
  let held;
  const state = {revision: 4, messages: [], variables: {}};
  const bridge = {
    ready(frame) { signals.push(['ready', frame]); },
    fail(frame) { signals.push(['fail', frame]); },
    post(raw) {
      const request = JSON.parse(raw);
      requests.push(request);
      queueMicrotask(() => {
        if (request.method === 'kernel.negotiate') {
          reply(request, {abi: 1, frameId, features: request.params.features});
        } else if (request.method === 'session.state') {
          snapshotEntered.resolve();
          if (holdSnapshot) { held = request; }
          else {
            reply(
              request,
              {sessionId: 's1', revision: state.revision, updatedAt: '2026-11-26T00:00:00.000Z'},
              failSnapshot ? 'unavailable' : null,
            );
          }
        } else if (request.method === 'state.snapshot') {
          reply(request, {...state, checksum: checksum(state)}, failSnapshot ? 'unavailable' : null);
        }
      });
    },
  };
  function reply(request, result, error = null) {
    return root.__nyxKernelReceive(JSON.stringify({abi: 1, kind: 'response', frameId, id: request.id,
      revision: state.revision, ok: error === null, result: error ? {} : result, error}));
  }
  const boot = bootOwnedKernel({root, bridge, configuration: {frameId, features}});
  return {root, boot, signals, requests, snapshotEntered,
    release() {
      return reply(held, {
        sessionId: 's1',
        revision: state.revision,
        updatedAt: '2026-11-26T00:00:00.000Z',
      });
    }};
}

test('owned ready waits for negotiation and first snapshot, no early TH', async () => {
  const f = fixture({holdSnapshot: true});
  await f.snapshotEntered.promise;
  assert.deepEqual(f.signals, []);
  assert.equal(f.root.TH, undefined);
  f.release();
  assert.equal(await f.boot.done, true);
  assert.deepEqual(f.requests.map(request => request.method), ['kernel.negotiate', 'session.state']);
  assert.deepEqual(f.signals, [['ready', frameId]]);
  assert.equal(f.root.TH.getRevision(), 4);
  f.boot.dispose();
});

test('initial snapshot failure signals fail once and never exposes TH', async () => {
  const f = fixture({failSnapshot: true});
  assert.equal(await f.boot.done, false);
  assert.deepEqual(f.signals, [['fail', frameId]]);
  assert.equal(f.root.TH, undefined);
  assert.equal(f.root.__nyxKernelReceive('{}'), false);
  f.boot.dispose();
  assert.equal(f.signals.length, 1);
});

test('dispose while startup awaits rejects pending and ignores late packet', async () => {
  const f = fixture({holdSnapshot: true});
  await f.snapshotEntered.promise;
  f.root.__nyxKernelDispose();
  f.root.__nyxKernelDispose();
  assert.equal(await f.boot.done, false);
  assert.equal(f.release(), false);
  assert.deepEqual(f.signals, []);
  assert.equal(f.root.TH, undefined);
});

test('dispose after ready withdraws all owned API references', async () => {
  const f = fixture();
  assert.equal(await f.boot.done, true);
  assert.ok(f.root.TH);
  f.boot.dispose();
  assert.equal(f.root.TH, undefined);
  assert.equal(f.root.TavernHelper, undefined);
  assert.equal(f.root.tavern_events, undefined);
  assert.equal(f.root.__nyxKernelReceive('{}'), false);
});

test('default state capability cannot write variables or subscribe events', async () => {
  const f = fixture();
  assert.equal(await f.boot.done, true);
  assert.deepEqual(f.root.TH.getFeatures(), ['state.v1']);
  assert.throws(() => f.root.TH.replaceVariables({secret: 1}), error => error.code === 'denied');
  assert.throws(() => f.root.TH.eventOn('th:event', () => {}), error => error.code === 'denied');
  assert.equal(f.requests.length, 2);
  f.boot.dispose();
});

test('invalid config fails closed, not ready', async () => {
  const signals = [];
  const root = {};
  const boot = bootOwnedKernel({root, bridge: {post() {}, ready() { signals.push('ready'); },
    fail() { signals.push('fail'); }}, configuration: {frameId, features: ['vars.v1']}});
  assert.equal(await boot.done, false);
  assert.deepEqual(signals, ['fail']);
  assert.equal(root.TH, undefined);
});

test('bootstrap root has external owned script and restrictive CSP', async () => {
  const html = await readFile(new URL('../../../../../android/app/src/main/assets/tavern_kernel/bootstrap.html', import.meta.url), 'utf8');
  const entry = await readFile(new URL('../../../../../android/app/src/main/assets/tavern_kernel/kernel_bootstrap.mjs', import.meta.url), 'utf8');
  assert.match(html, /script type="module" src="\.\/kernel_bootstrap\.mjs"/);
  for (const directive of ["default-src 'none'", "script-src 'self'", "frame-src 'none'",
    "connect-src 'none'", "worker-src 'none'", "object-src 'none'", "base-uri 'none'"]) {
    assert.ok(html.includes(directive));
  }
  assert.doesNotMatch(html, /unsafe-inline|unsafe-eval|<iframe/);
  const scripts = [...html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/g)];
  assert.equal(scripts.length, 1);
  assert.equal(scripts[0][1].trim(), '');
  assert.match(entry, /globalThis\.top !== globalThis/);
  assert.match(entry, /Object\.defineProperty\(document, 'cookie'/);
  assert.doesNotMatch(entry, /console\.|eval\(|new Function/);
});

test('Android host keeps bridge and WebView policy limited to the owned root', async () => {
  const host = await readFile(new URL('../../../../../android/app/src/main/kotlin/app/nyx/nyx/kernel/KernelHostView.kt', import.meta.url), 'utf8');
  const security = await readFile(new URL('../../../../../android/app/src/main/kotlin/app/nyx/nyx/kernel/KernelWebViewSecurity.kt', import.meta.url), 'utf8');
  const policy = await readFile(new URL('../../../../../android/app/src/main/kotlin/app/nyx/nyx/kernel/KernelHostPolicy.kt', import.meta.url), 'utf8');
  const combined = `${host}\n${security}`;
  assert.match(combined, /addJavascriptInterface\([^,]+,\s*"NyxKernelBridge"\)/);
  assert.match(combined, /removeJavascriptInterface\("NyxKernelBridge"\)/);
  assert.match(combined, /allowFileAccess = false/);
  assert.match(combined, /allowContentAccess = false/);
  assert.match(combined, /onConsoleMessage\(message: ConsoleMessage\) = true/);
  assert.match(combined, /onPermissionRequest\(request: PermissionRequest\) = request\.deny\(\)/);
  assert.doesNotMatch(combined, /CookieManager\.getInstance\(\)\.setAcceptCookie/);
  assert.match(policy, /uri\.rawAuthority != host/);
  assert.match(policy, /uri\.rawQuery != null/);
  assert.match(policy, /"\/kernel_events\.mjs"/);
  assert.doesNotMatch(policy, /startsWith\(/);
});
