// 启动 APK 自有根文档内核，握手成功后才公布只读入口，关闭始终撤销控制器。
import {createKernel} from './kernel_v1.mjs';
import {installKernelResourceApi} from './kernel_resource_api.mjs';

export function bootOwnedKernel({root, bridge, configuration, factory = createKernel}) {
  let controller = null, closed = false, failed = false;
  let uninstall = null;
  const withdraw = () => {
    uninstall?.();
    uninstall = null;
  };
  const frameId = configuration?.frameId;
  const fail = () => {
    if (failed || closed) { return; }
    failed = true;
    closed = true;
    controller?.dispose();
    withdraw();
    try { bridge.fail(frameId); } catch (_) { /* 不输出传输异常。 */ }
  };
  const dispose = () => {
    if (closed) { return; }
    closed = true;
    controller?.dispose();
    withdraw();
  };
  try {
    if (!configuration || Object.keys(configuration).sort().join(',') !== 'features,frameId' ||
        typeof frameId !== 'string' || !/^f:[a-f0-9]{48}$/.test(frameId) ||
        !bridge || typeof bridge.post !== 'function' || typeof bridge.ready !== 'function' ||
        typeof bridge.fail !== 'function') { throw new Error('invalid'); }
    controller = factory({frameId, features: configuration.features,
      transport: {post(raw) { if (closed) { throw new Error('unavailable'); } bridge.post(raw); }}});
    Object.defineProperties(root, {
      __nyxKernelReceive: {value(raw) {
        if (closed) { return false; }
        try { return controller.receive(raw); } catch (_) { fail(); return false; }
      }},
      __nyxKernelDispose: {value: dispose},
    });
  } catch (_) {
    fail();
    return Object.freeze({done: Promise.resolve(false), dispose});
  }
  const done = (async () => {
    try {
      const api = await controller.start();
      if (closed) { return false; }
      uninstall = installKernelResourceApi(root, {
        ...api,
        tavern_events: controller.tavern_events,
        ...(controller.iframe_events ? {iframe_events: controller.iframe_events} : {}),
      });
      bridge.ready(frameId);
      return true;
    } catch (_) {
      fail();
      return false;
    }
  })();
  return Object.freeze({done, dispose});
}
