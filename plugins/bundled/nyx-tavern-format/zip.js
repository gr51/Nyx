// 仅读取 CHARX 的 ZIP 条目，并将转换结果写成 NyxCard 可读的无压缩 ZIP。
import {byteView, crc32, decompress} from './binary.js';

const localSignature = 0x04034b50;
const centralSignature = 0x02014b50;
const endSignature = 0x06054b50;
const descriptorSignature = 0x08074b50;
const invalidZip = () => new Error('invalid_character_archive');

export function isCharacterZip(bytes) {
  return bytes.length >= 4 && byteView(bytes).getUint32(0, true) === localSignature;
}

export function readCharacterZip(bytes) {
  const view = byteView(bytes);
  const u16 = at => view.getUint16(at, true);
  const u32 = at => view.getUint32(at, true);
  const decoder = new TextDecoder('utf-8', {fatal: true, ignoreBOM: true});
  const readName = (offset, length) => decoder.decode(bytes.subarray(offset, offset + length));

  let end = bytes.length - 22;
  const firstEnd = Math.max(0, end - 65535);
  while (end >= firstEnd && (u32(end) !== endSignature || end + 22 + u16(end + 20) !== bytes.length)) end--;
  if (end < firstEnd || u16(end + 4) || u16(end + 6) || u16(end + 8) !== u16(end + 10)) throw invalidZip();
  const count = u16(end + 10);
  const central = u32(end + 16);
  if (!count || count === 65535 || central + u32(end + 12) !== end) throw invalidZip();

  const entries = new Map();
  const names = new Map();
  const ranges = [];
  let cursor = central;
  for (let index = 0; index < count; index++) {
    if (cursor + 46 > end || u32(cursor) !== centralSignature) throw invalidZip();
    const flags = u16(cursor + 8);
    const method = u16(cursor + 10);
    const checksum = u32(cursor + 16);
    const compressed = u32(cursor + 20);
    const size = u32(cursor + 24);
    const nameLength = u16(cursor + 28);
    const extraLength = u16(cursor + 30);
    const commentLength = u16(cursor + 32);
    const attributes = u32(cursor + 38);
    const local = u32(cursor + 42);
    const next = cursor + 46 + nameLength + extraLength + commentLength;
    if ((flags & ~0x080e) || (method !== 0 && method !== 8) || u16(cursor + 34) ||
        compressed === 0xffffffff || size === 0xffffffff || (method === 0 && compressed !== size) ||
        next > end || local + 30 > central) throw invalidZip();

    const rawName = readName(cursor + 46, nameLength);
    const directory = rawName.endsWith('/');
    const name = directory ? rawName.slice(0, -1) : rawName;
    const folded = name.toLowerCase();
    const type = (attributes >>> 16) & 0xf000;
    if (names.has(folded) || /[\\:\x00-\x1f\x7f]/.test(name) ||
        name.split('/').some(part => !part || part.endsWith('.') || part.endsWith(' ')) ||
        (type !== 0 && type !== (directory ? 0x4000 : 0x8000)) ||
        (!directory && (attributes & 0x10)) || (directory && size !== 0)) throw invalidZip();
    names.set(folded, directory);
    cursor = next;

    const localNameLength = u16(local + 26);
    const payload = local + 30 + localNameLength + u16(local + 28);
    let entryEnd = payload + compressed;
    if (entryEnd > central || u32(local) !== localSignature || u16(local + 6) !== flags ||
        u16(local + 8) !== method || readName(local + 30, localNameLength) !== rawName) throw invalidZip();
    const checks = [[14, checksum], [18, compressed], [22, size]];
    if (flags & 8) {
      if (checks.some(([offset, value]) => u32(local + offset) !== 0 && u32(local + offset) !== value)) throw invalidZip();
      const matches = at => at + 12 <= central && u32(at) === checksum &&
        u32(at + 4) === compressed && u32(at + 8) === size;
      if (entryEnd + 4 <= central && u32(entryEnd) === descriptorSignature && matches(entryEnd + 4)) entryEnd += 4;
      if (!matches(entryEnd)) throw invalidZip();
      entryEnd += 12;
    } else if (checks.some(([offset, value]) => u32(local + offset) !== value)) {
      throw invalidZip();
    }
    ranges.push([local, entryEnd]);
    if (!directory) entries.set(name, {payload, compressed, size, checksum, method});
  }
  if (cursor !== end) throw invalidZip();
  let position = 0;
  for (const [start, stop] of ranges.sort((left, right) => left[0] - right[0])) {
    if (position !== start) throw invalidZip();
    position = stop;
  }
  if (position !== central) throw invalidZip();
  for (const name of names.keys()) {
    for (let slash = name.indexOf('/'); slash >= 0; slash = name.indexOf('/', slash + 1)) {
      if (names.get(name.slice(0, slash)) === false) throw invalidZip();
    }
  }

  return {
    sizeOf: name => entries.get(name)?.size,
    async readFile(name, maxBytes) {
      const entry = entries.get(name);
      if (!entry || entry.size > maxBytes) throw invalidZip();
      const payload = bytes.subarray(entry.payload, entry.payload + entry.compressed);
      const data = entry.method === 0 ? payload : await decompress(payload, 'deflate-raw', entry.size);
      if (data.length !== entry.size || crc32(data) !== entry.checksum) throw invalidZip();
      return data;
    },
  };
}

export function storedZipEntrySize(name, size) {
  // NyxCard 素材路径只接受 ASCII。
  return 76 + name.length * 2 + size;
}

export function writeStoredZip(files, maxBytes) {
  const encoder = new TextEncoder();
  const entries = Array.from(files, ([name, bytes]) => ({name: encoder.encode(name), bytes}));
  const total = entries.reduce((size, entry) => size + storedZipEntrySize(entry.name, entry.bytes.length), 22);
  if (total > maxBytes || entries.length >= 65535) throw new Error('character_archive_limit');
  const output = new Uint8Array(total);
  const view = byteView(output);
  const u16 = (at, value) => view.setUint16(at, value, true);
  const u32 = (at, value) => view.setUint32(at, value, true);
  const central = entries.reduce((size, {name, bytes}) => size + 30 + name.length + bytes.length, 0);
  let local = 0;
  let cursor = central;
  for (const {name, bytes} of entries) {
    const checksum = crc32(bytes);
    u32(local, localSignature);
    u16(local + 4, 20);
    u16(local + 12, 33); // DOS 日期 1980-01-01。
    u32(local + 14, checksum);
    u32(local + 18, bytes.length);
    u32(local + 22, bytes.length);
    u16(local + 26, name.length);
    output.set(name, local + 30);
    output.set(bytes, local + 30 + name.length);

    u32(cursor, centralSignature);
    u16(cursor + 4, 20);
    u16(cursor + 6, 20);
    u16(cursor + 14, 33);
    u32(cursor + 16, checksum);
    u32(cursor + 20, bytes.length);
    u32(cursor + 24, bytes.length);
    u16(cursor + 28, name.length);
    u32(cursor + 42, local);
    output.set(name, cursor + 46);
    local += 30 + name.length + bytes.length;
    cursor += 46 + name.length;
  }
  u32(cursor, endSignature);
  u16(cursor + 8, entries.length);
  u16(cursor + 10, entries.length);
  u32(cursor + 12, cursor - central);
  u32(cursor + 16, central);
  return output;
}
