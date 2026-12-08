// 为本地插件提供有界通用 SDK 传输与事件订阅，不实现任何领域业务 API。
package app.nyx.nyx.plugins

internal fun pluginSdkBootstrap() = """
  const sdkListeners = new Set();
  const sdk = Object.freeze({
    call(operation, args = {}) {
      return new Promise((resolve, reject) => {
        if (closed) { reject(new Error('plugin_closed')); return; }
        if (typeof operation !== 'string' || !args || typeof args !== 'object' || Array.isArray(args)) {
          reject(new Error('invalid_parameters')); return;
        }
        if (pending.size >= 16 || !Number.isSafeInteger(sequence + 1) || sequence >= 2147483647) {
          reject(new Error('request_busy')); return;
        }
        const id = ++sequence;
        pending.set(id, {resolve, reject, failure: 'sdk_unavailable', operation,
          target: operation === 'tasks.start' && args && typeof args.operation === 'string' ? args.operation : operation});
        try { send('sdk', 'sdk.invoke', {id, operation, arguments: args}); }
        catch (error) { pending.delete(id); reject(error); }
      });
    },
    onEvent(fn) {
      if (closed) throw new Error('plugin_closed');
      if (typeof fn !== 'function') throw new Error('invalid_listener');
      sdkListeners.add(fn);
      return () => sdkListeners.delete(fn);
    }
  });
""".trimIndent()
