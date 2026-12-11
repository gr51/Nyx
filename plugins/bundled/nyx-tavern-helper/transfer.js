// 在普通沙箱帧限额内分页传输完整插件文档，句柄绑定真实文档并在过期或撤销时释放。
import {bounded, fail, integer, keys, object, text} from './protocol.js';

export function createTransfers() {
  const reads = new Map(), writes = new Map();
  let sequence = 0, closed = false;
  // 响应经 _peerJson（response 限额 512K 码元 / 1 MiB UTF-8）与原生通道回传，单块取 180k 字符以兼顾中文转义与低分页往返。
  const chunkSize = 180000;
  const release = (map, handle) => { map.delete(handle); };
  const prune = () => {
    const now = Date.now();
    for (const map of [reads, writes]) for (const [handle, entry] of map) if (entry.expires <= now) release(map, handle);
  };
  const admit = total => {
    prune();
    if (closed || !Number.isSafeInteger(total) || total < 1 || reads.size + writes.size >= 512) fail('limit');
  };
  const owner = envelope => text(envelope.documentId, 256, false);
  const find = (map, handle, envelope) => {
    prune();
    const entry = map.get(text(handle, 128, false));
    if (!entry || entry.owner !== owner(envelope)) fail('stale_context');
    entry.expires = Date.now() + 60000; return entry;
  };
  const page = (handle, entry, offset) => ({transfer: {handle, total: entry.total, offset,
    chunk: entry.encoded.slice(offset, offset + chunkSize), done: offset + chunkSize >= entry.total}});
  const pack = (value, envelope) => {
    const encoded = JSON.stringify(value ?? null);
    if (typeof encoded !== 'string') fail('invalid');
    // 单个沙箱消息可承载到 16MB；本地数据直接回执，只有超过单块上限才分页。
    if (encoded.length <= chunkSize) return bounded(value ?? null);
    admit(encoded.length);
    const handle = `r-${Date.now().toString(36)}-${++sequence}`;
    const entry = {owner: owner(envelope), encoded, total: encoded.length, expires: Date.now() + 60000};
    reads.set(handle, entry); return page(handle, entry, 0);
  };
  return {pack,
    async dispatch(context, envelope, method, args, execute) {
      context.check();
      if (method === 'transfer.read') {
        keys(args, ['handle', 'offset']);
        const entry = find(reads, args.handle, envelope), offset = integer(args.offset, 0, entry.total);
        return page(args.handle, entry, offset);
      }
      if (method === 'transfer.release') {
        keys(args, ['handle']);
        const handle = text(args.handle, 128, false);
        for (const map of [reads, writes]) if (map.has(handle)) { find(map, handle, envelope); release(map, handle); }
        return null;
      }
      if (method === 'transfer.begin') {
        keys(args, ['method', 'total']);
        const target = text(args.method, 128, false);
        if (target.startsWith('transfer.')) fail('invalid');
        const total = integer(args.total, 1); admit(total);
        const handle = `w-${Date.now().toString(36)}-${++sequence}`;
        writes.set(handle, {owner: owner(envelope), target, total, offset: 0, chunks: [], expires: Date.now() + 60000});
        return {handle};
      }
      if (method === 'transfer.write') {
        keys(args, ['handle', 'offset', 'chunk']);
        const entry = find(writes, args.handle, envelope), chunk = text(args.chunk, chunkSize, false);
        if (args.offset !== entry.offset || entry.offset + chunk.length > entry.total) fail('invalid');
        entry.chunks.push(chunk); entry.offset += chunk.length;
        return {offset: entry.offset};
      }
      if (method === 'transfer.commit') {
        keys(args, ['handle']);
        const entry = find(writes, args.handle, envelope);
        if (entry.offset !== entry.total) fail('invalid');
        release(writes, args.handle);
        let params;
        try { params = object(JSON.parse(entry.chunks.join(''))); } catch (_) { fail('invalid'); }
        entry.chunks.length = 0; context.check();
        return pack(await execute(context, envelope, entry.target, params), envelope);
      }
      return pack(await execute(context, envelope, method, args), envelope);
    },
    dispose() {
      closed = true; reads.clear(); writes.clear();
    },
  };
}

export function createTransferClient(transport, check, fail) {
  // 请求从沙箱发往原生受 SandboxScriptDocument 256 KiB UTF-8 上限约束，单块控制在 48k 字符（含 JSON 转义与中文仍远低于 256 KiB）。
  const requestChunkSize = 48000;
  const responseChunkSize = 180000;
  const raw = async (method, params) => {
    check(); const value = await transport.request({method, params}); check(); return value;
  };
  const release = handle => raw('transfer.release', {handle}).catch(() => {});
  async function unpack(value) {
    if (!value?.transfer) return value;
    const first = value.transfer, handle = first.handle, chunks = [];
    let offset = 0, page = first;
    try {
      if (typeof handle !== 'string' || !Number.isSafeInteger(first.total) || first.total < 1) fail('invalid_response');
      for (;;) {
        if (page.handle !== handle || page.total !== first.total || page.offset !== offset ||
            typeof page.chunk !== 'string' || page.chunk.length > responseChunkSize || !page.chunk.length ||
            offset + page.chunk.length > first.total) fail('invalid_response');
        chunks.push(page.chunk); offset += page.chunk.length;
        if (page.done !== (offset === first.total)) fail('invalid_response');
        if (page.done) break;
        page = (await raw('transfer.read', {handle, offset}))?.transfer;
        if (!page) fail('invalid_response');
      }
      try { return JSON.parse(chunks.join('')); } catch (_) { fail('invalid_response'); }
    } finally { await release(handle); }
  }
  return async (method, params = {}) => {
    const encoded = JSON.stringify(params);
    if (typeof encoded !== 'string') fail('invalid');
    if (encoded.length <= requestChunkSize) return unpack(await raw(method, params));
    let handle;
    try {
      handle = (await raw('transfer.begin', {method, total: encoded.length}))?.handle;
      if (typeof handle !== 'string' || !handle) fail('invalid_response');
      for (let offset = 0; offset < encoded.length; offset += requestChunkSize) {
        const chunk = encoded.slice(offset, offset + requestChunkSize), receipt = await raw('transfer.write', {handle, offset, chunk});
        if (receipt?.offset !== offset + chunk.length) fail('invalid_response');
      }
      return unpack(await raw('transfer.commit', {handle}));
    } finally { if (handle) await release(handle); }
  };
}
