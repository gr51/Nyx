// 读取一次性原生启动配置，安装可信根文档握手及卸载撤销，不接入用户脚本。
import {bootOwnedKernel} from './kernel_bootstrap_host.mjs';

const bridge = globalThis.NyxKernelBridge;
let frameId = null;
try {
  if (globalThis.top !== globalThis || !bridge) { throw new Error('unavailable'); }
  const raw = bridge.configuration();
  if (typeof raw !== 'string' || raw.length > 1024) { throw new Error('invalid'); }
  const configuration = JSON.parse(raw);
  frameId = configuration.frameId;
  // JS cookie 读写不可用；请求层同时拒绝 Cookie 头，origin 每 run 随机生成。
  Object.defineProperty(document, 'cookie', {get() { return ''; }, set(_) {}, configurable: false});
  const owned = bootOwnedKernel({root: globalThis, bridge, configuration});
  globalThis.addEventListener('pagehide', owned.dispose, {once: true});
} catch (_) {
  try { bridge?.fail(frameId); } catch (_) { /* 原生激活 deadline 负责最终关闭。 */ }
}
