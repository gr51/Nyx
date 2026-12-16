// 提供 PNG 与 ZIP 共用的 CRC 校验、字节拼接和限量解压。
const crcTable = Uint32Array.from({length: 256}, (_, index) => {
  let value = index;
  for (let bit = 0; bit < 8; bit++) {
    value = (value >>> 1) ^ ((value & 1) ? 0xedb88320 : 0);
  }
  return value;
});

export function crc32(bytes) {
  if (typeof globalThis.__nyx_native_crc32 === 'function' && bytes instanceof Uint8Array) {
    return globalThis.__nyx_native_crc32(bytes);
  }
  let crc = 0xffffffff;
  for (let i = 0; i < bytes.length; i++) crc = (crc >>> 8) ^ crcTable[(crc ^ bytes[i]) & 255];
  return (crc ^ 0xffffffff) >>> 0;
}

export function byteView(bytes) {
  return new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
}

export function joinBytes(chunks) {
  const output = new Uint8Array(chunks.reduce((size, chunk) => size + chunk.length, 0));
  let offset = 0;
  for (const chunk of chunks) {
    output.set(chunk, offset);
    offset += chunk.length;
  }
  return output;
}

export async function decompress(bytes, format, limit) {
  const reader = new Blob([bytes]).stream()
    .pipeThrough(new DecompressionStream(format)).getReader();
  const chunks = [];
  let length = 0;
  try {
    for (;;) {
      const {done, value} = await reader.read();
      if (done) return joinBytes(chunks);
      length += value.length;
      if (length > limit) throw new Error('decompression_limit');
      chunks.push(value);
    }
  } finally {
    await reader.cancel().catch(() => {});
    reader.releaseLock();
  }
}

export function decodeBase64(value) {
  const normalized = value.trim().replaceAll('-', '+').replaceAll('_', '/');
  if (typeof globalThis.__nyxBase64ToBytes === 'function') {
    return globalThis.__nyxBase64ToBytes(normalized);
  }
  const binary = globalThis.atob(normalized);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}
