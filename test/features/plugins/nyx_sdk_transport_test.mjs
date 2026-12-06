// 运行方式：node --test test/features/plugins/nyx_sdk_transport_test.mjs
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import test from 'node:test';

const source = await readFile(new URL('../../../assets/plugins/nyx-sdk.js', import.meta.url), 'utf8');
const {createNyxSdk} = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`);
const turn = () => new Promise(resolve => setImmediate(resolve));
async function until(predicate) {
  for (let i = 0; i < 100; i++) { if (predicate()) return; await turn(); }
  assert.fail('condition did not settle');
}
function host() {
  let receive, sequence = 0;
  const calls = [], registrations = new Map(), blobs = new Map();
  const api = {
    calls, registrations, blobs, onTask: null,
    emit(event) { receive(event); },
    complete(id, value) { receive({type: 'task.complete', id, ok: true, value}); },
    reference(bytes) {
      const id = `bytes-${++sequence}`;
      blobs.set(id, {bytes: Buffer.from(bytes), offset: bytes.length});
      return {$nyxBytes: id, length: bytes.length};
    },
    transport: {
      onEvent(listener) { receive = listener; return () => {}; },
      async call(operation, args) {
        assert.ok(Buffer.byteLength(JSON.stringify({operation, args})) < 240 * 1024);
        calls.push({operation, args});
        if (operation === 'bytes.open') {
          const id = `bytes-${++sequence}`;
          blobs.set(id, {bytes: Buffer.alloc(args.length), offset: 0});
          return {$nyxBytes: id, length: args.length};
        }
        if (operation === 'bytes.read') {
          const bytes = blobs.get(args.id).bytes;
          const offset = Math.min(args.offset + 48 * 1024, bytes.length);
          return {data: bytes.subarray(args.offset, offset).toString('base64'), offset, done: offset === bytes.length};
        }
        if (operation === 'bytes.write') {
          const blob = blobs.get(args.id), chunk = Buffer.from(args.data, 'base64');
          assert.equal(args.offset, blob.offset);
          chunk.copy(blob.bytes, args.offset); blob.offset += chunk.length;
          return {offset: blob.offset};
        }
        if (operation === 'bytes.close') return blobs.delete(args.id);
        if (operation !== 'tasks.start') return null;
        if (api.onTask?.(args)) return {id: args.id};
        const value = args.arguments, kind = args.operation === 'commands.register' ? 'command'
          : args.operation.slice('extensions.register'.length).replace(/^./, letter => letter.toLowerCase());
        if (args.operation.endsWith('.register') || args.operation.startsWith('extensions.register')) {
          const id = value.name || value.id, registrationId = ++sequence;
          registrations.set(`${kind}/${id}`, {...value, registrationId});
          api.complete(args.id, {id, registrationId});
        } else if (args.operation.endsWith('unregister')) {
          const key = `${value.kind || 'command'}/${value.name || value.id}`;
          const current = registrations.get(key);
          const removed = !!current && current.registrationId === value.registrationId;
          if (removed) registrations.delete(key);
          api.complete(args.id, removed);
        } else api.complete(args.id, null);
        return {id: args.id};
      },
    },
  };
  return api;
}

test('cancelled async variable callback never sends a late successful result', async () => {
  const h = host(), sdk = createNyxSdk(h.transport);
  let release, entered = false, taskArgs;
  h.onTask = args => { taskArgs = args; return true; };
  const pending = sdk.variables.updateVariablesWith('chat', async () => {
    entered = true;
    return new Promise(resolve => { release = resolve; });
  });
  await until(() => taskArgs);
  h.emit({type: 'callback', id: 'native-callback', callbackId: taskArgs.arguments.callbackId, arguments: {current: {old: true}}});
  await until(() => entered);
  h.emit({type: 'callback.cancel', id: 'native-callback'});
  h.emit({type: 'task.complete', id: pending.id, ok: false, error: {code: 'cancelled'}});
  await assert.rejects(pending, {code: 'cancelled'});
  release({late: true});
  await turn(); await turn();
  assert.equal(h.calls.filter(call => call.operation === 'callbacks.complete').length, 0);
  sdk.dispose();
});

test('old registration disposers cannot remove re-registered callbacks', async () => {
  const h = host(), sdk = createNyxSdk(h.transport);
  for (const kind of ['command', 'exporter']) {
    const register = callback => kind === 'command'
      ? sdk.commands.register({name: 'same', description: 'Same', action: callback})
      : sdk.extensions.register('exporter', {id: 'same', label: 'Same', fileName: 'same.bin', mimeType: 'application/octet-stream', callback});
    const first = await register(() => null);
    assert.equal(await first.dispose(), true);
    let invoked = false;
    const second = await register(() => { invoked = true; return null; });
    const before = h.calls.length;
    assert.equal(await first.dispose(), false);
    assert.equal(h.calls.length, before);
    const item = h.registrations.get(`${kind}/same`);
    h.emit({type: 'callback', id: `native-${kind}`, callbackId: item.callbackId, arguments: {}});
    await until(() => invoked);
    assert.equal(await second.dispose(), true);
  }
  sdk.dispose();
});

test('1 MiB assets download and exporter callbacks upload in bounded chunks', async () => {
  const h = host(), sdk = createNyxSdk(h.transport);
  const bytes = Uint8Array.from({length: 1024 * 1024}, (_, i) => i % 251);
  h.onTask = args => {
    if (args.operation !== 'files.readAsset') return false;
    h.complete(args.id, h.reference(bytes)); return true;
  };
  assert.deepEqual(await sdk.files.readAsset('large.bin'), Array.from(bytes));
  assert.equal(h.blobs.size, 0);
  const registration = await sdk.extensions.register('exporter', {
    id: 'large', label: 'Large', fileName: 'large.bin', mimeType: 'application/octet-stream', callback: () => bytes,
  });
  h.emit({type: 'callback', id: 'native-export', callbackId: h.registrations.get('exporter/large').callbackId, arguments: {}});
  await until(() => h.calls.some(call => call.operation === 'callbacks.complete'));
  const uploaded = h.calls.filter(call => call.operation === 'bytes.write');
  assert.ok(uploaded.length > 1);
  assert.deepEqual(Buffer.concat(uploaded.map(call => Buffer.from(call.args.data, 'base64'))), Buffer.from(bytes));
  await until(() => h.blobs.size === 0);
  await registration.dispose();
  sdk.dispose();
});

test('1 MiB importer callback arguments decode before invoking script', async () => {
  const h = host(), sdk = createNyxSdk(h.transport);
  const bytes = Uint8Array.from({length: 1024 * 1024}, (_, i) => i % 251);
  let received;
  const callbackId = sdk.callbacks.register(args => { received = args.bytes; return null; });
  h.emit({type: 'callback', id: 'native-import', callbackId, arguments: {fileName: 'large.bin', bytes: h.reference(bytes)}});
  await until(() => h.calls.some(call => call.operation === 'callbacks.complete'));
  assert.deepEqual(received, Array.from(bytes));
  assert.equal(h.blobs.size, 0);
  assert.equal(h.calls.find(call => call.operation === 'callbacks.complete').args.ok, true);
  sdk.dispose();
});

test('card runtime attaches and builds its optional surface through one leased callback', async () => {
  const h = host(), sdk = createNyxSdk(h.transport), attached = [];
  const registration = await sdk.extensions.register('cardRuntime', {
    id: 'external-card', protocols: ['external-card-protocol'],
    attach: request => { attached.push(request.cardId); },
    buildSurface: request => ({type: 'html', html: `<strong>${request.cardId}</strong>`}),
  });
  const wire = h.calls.find(call => call.operation === 'tasks.start' &&
    call.args.operation === 'extensions.registerCardRuntime').args.arguments;
  assert.equal(wire.renderSurface, true);
  assert.equal('attach' in wire, false);
  assert.equal('buildSurface' in wire, false);
  h.emit({type: 'callback', id: 'card-attach', callbackId: wire.callbackId,
    arguments: {cardId: 'new-card', protocol: 'external-card-protocol'}});
  await until(() => h.calls.some(call => call.operation === 'callbacks.complete' && call.args.id === 'card-attach'));
  assert.deepEqual(attached, ['new-card']);
  h.emit({type: 'callback', id: 'card-surface', callbackId: wire.callbackId,
    arguments: {phase: 'surface', cardId: 'new-card', protocol: 'external-card-protocol'}});
  await until(() => h.calls.some(call => call.operation === 'callbacks.complete' && call.args.id === 'card-surface'));
  assert.deepEqual(h.calls.find(call => call.operation === 'callbacks.complete' &&
    call.args.id === 'card-surface').args.value, {type: 'html', html: '<strong>new-card</strong>'});
  assert.deepEqual(attached, ['new-card']);
  await registration.dispose();
  h.emit({type: 'callback', id: 'stale-card', callbackId: wire.callbackId,
    arguments: {phase: 'surface', cardId: 'stale'}});
  await until(() => h.calls.some(call => call.operation === 'callbacks.complete' && call.args.id === 'stale-card'));
  assert.equal(h.calls.find(call => call.operation === 'callbacks.complete' &&
    call.args.id === 'stale-card').args.ok, false);
  sdk.dispose();
});

test('synchronous domain extension descriptors cross the public SDK without callback shims', async () => {
  const h = host(), sdk = createNyxSdk(h.transport);
  for (const [kind, value] of [
    ['ReplyVariableProjection', {id: 'external-projection', directivePattern: {prefix: '<state>', suffix: '</state>'}}],
    ['RuleImportInterpreter', {id: 'external-import', blockPattern: {prefix: '<facts>', suffix: '</facts>'}}],
    ['StatusHudSource', {id: 'external-hud', sourcePattern: {prefix: '<hud>', suffix: '</hud>'}}],
  ]) {
    const register = sdk.extensions[`register${kind}`];
    assert.equal(typeof register, 'function');
    const first = await register(value);
    const second = await register(value);
    const wire = h.calls.find(call => call.operation === 'tasks.start' &&
      call.args.operation === `extensions.register${kind}`).args.arguments;
    assert.deepEqual(wire, value);
    assert.equal('callbackId' in wire, false);
    const callsBefore = h.calls.length;
    assert.equal(await first.dispose(), false);
    assert.equal(h.calls.length, callsBefore);
    assert.equal(await second.dispose(), true);
  }
  assert.equal(h.registrations.size, 0);
  sdk.dispose();
});

test('control cancellation is delivered while ten ordinary requests are blocked', async () => {
  const h = host();
  const original = h.transport.call;
  const release = [];
  h.transport.call = async (operation, args) => {
    if (operation === 'tasks.start') await new Promise(resolve => release.push(resolve));
    return original(operation, args);
  };
  const sdk = createNyxSdk(h.transport);
  const pending = Array.from({length: 10}, (_, i) => sdk.variables.read(`key-${i}`));
  await until(() => release.length === 10);
  await sdk.cancel('never-started');
  assert.equal(h.calls.at(-1).operation, 'tasks.cancel');
  for (const resolve of release) resolve();
  await Promise.all(pending);
  sdk.dispose();
});
