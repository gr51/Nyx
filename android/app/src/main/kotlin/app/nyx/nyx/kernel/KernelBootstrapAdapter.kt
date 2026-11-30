// 为 APK 自有内核模块适配共享消息桥，保留原始 RPC 与独立内核能力边界。
package app.nyx.nyx.kernel

import org.json.JSONObject

internal fun kernelBootstrapAdapter(scope: KernelScope, generation: Long): ByteArray {
    val identity = JSONObject(mapOf("sessionId" to scope.sessionId, "epoch" to scope.epoch,
        "generation" to generation)).toString()
    return """
        import {bootOwnedKernel} from './kernel_bootstrap_host.mjs';
        const identity = $identity;
        const transport = globalThis.NyxKernelMessages;
        const pending = new Map();
        let serial = 0, closed = false, owned = null;
        function dispose() {
          if (closed) return;
          closed = true;
          owned?.dispose();
          for (const task of pending.values()) {
            clearTimeout(task.timer);
            task.reject(new Error('unavailable'));
          }
          pending.clear();
          if (transport) transport.onmessage = null;
        }
        function request(method, params) {
          if (closed || !transport || pending.size >= 32 || serial >= Number.MAX_SAFE_INTEGER) {
            return Promise.reject(new Error('unavailable'));
          }
          return new Promise((resolve, reject) => {
            const requestId = 'k:' + (++serial);
            const timer = setTimeout(() => {
              const task = pending.get(requestId);
              if (!task) return;
              pending.delete(requestId);
              task.reject(new Error('timeout'));
              dispose();
            }, 10000);
            pending.set(requestId, {resolve, reject, timer});
            try { transport.postMessage(JSON.stringify({...identity, requestId, method, params})); }
            catch (_) {
              clearTimeout(timer);
              pending.delete(requestId);
              reject(new Error('unavailable'));
              dispose();
            }
          });
        }
        function receive(event) {
          try {
            if (closed || typeof event.data !== 'string' || event.data.length > 262144) return;
            const value = JSON.parse(event.data);
            if (value.sessionId !== identity.sessionId || value.epoch !== identity.epoch ||
                value.generation !== identity.generation) return;
            const task = pending.get(value.requestId);
            if (!task) return;
            pending.delete(value.requestId);
            clearTimeout(task.timer);
            if (value.ok === true && value.result && typeof value.result === 'object') task.resolve(value.result);
            else { task.reject(new Error('unavailable')); dispose(); }
          } catch (_) { dispose(); }
        }
        async function start() {
          try {
            if (globalThis.top !== globalThis || !transport) throw new Error('unavailable');
            transport.onmessage = receive;
            const {raw} = await request('kernel.configuration', {});
            if (closed || typeof raw !== 'string' || raw.length > 1024) throw new Error('invalid');
            const configuration = JSON.parse(raw);
            Object.defineProperty(document, 'cookie', {get() { return ''; }, set(_) {}, configurable: false});
            const bridge = Object.freeze({
              post(raw) {
                request('kernel.post', {raw}).then(result => {
                  if (!closed && (typeof result.raw !== 'string' ||
                      typeof globalThis.__nyxKernelReceive !== 'function')) { dispose(); return; }
                  if (!closed) globalThis.__nyxKernelReceive(result.raw);
                }).catch(dispose);
              },
              ready(frameId) { request('kernel.ready', {frameId}).catch(dispose); },
              fail(frameId) { request('kernel.fail', {frameId}).catch(dispose); },
            });
            owned = bootOwnedKernel({root: globalThis, bridge, configuration});
            if (closed) owned.dispose();
          } catch (_) { dispose(); }
        }
        globalThis.addEventListener('pagehide', dispose, {once: true});
        void start();
    """.trimIndent().toByteArray(Charsets.UTF_8)
}
