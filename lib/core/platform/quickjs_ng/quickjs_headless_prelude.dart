// QuickJS-NG 无头插件运行时 Web API 垫片与通用 ESM 引导脚本。
// 仅依赖宿主通用传输 __nyx_host_invoke 与 __nyxReceive，不包含任何领域概念。

/// 虚拟 ESM 路径常量。
const String quickJsSdkVirtualPath = '/nyx/sdk.js';
const String quickJsBootstrapVirtualPath = '/nyx/bootstrap.mjs';
const String quickJsPluginVirtualPrefix = '/plugin/';

/// 纯 JS Web API 垫片与事件分发器，在配置注入与引导模块执行前作为经典脚本求值。
const String quickJsWebApiPrelude = r'''
(() => {
  'use strict';

  const invoke = globalThis.__nyx_host_invoke;

  // --- 1. Base64 (atob / btoa) ---
  const B64_CHARS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  const B64_LOOKUP = new Int16Array(128).fill(-1);
  for (let i = 0; i < B64_CHARS.length; i++) {
    B64_LOOKUP[B64_CHARS.charCodeAt(i)] = i;
  }

  function btoaShim(input) {
    const str = String(input);
    const len = str.length;
    const chunks = [];
    const block = 24576;
    for (let start = 0; start < len; start += block) {
      const stop = Math.min(start + block, len);
      const out = new Array(Math.ceil((stop - start) / 3) * 4);
      let k = 0;
      for (let i = start; i < stop; i += 3) {
        const c0 = str.charCodeAt(i);
        if (c0 > 255) throw new RangeError('InvalidCharacterError: btoa');
        const has1 = i + 1 < stop;
        const c1 = has1 ? str.charCodeAt(i + 1) : 0;
        if (c1 > 255) throw new RangeError('InvalidCharacterError: btoa');
        const has2 = i + 2 < stop;
        const c2 = has2 ? str.charCodeAt(i + 2) : 0;
        if (c2 > 255) throw new RangeError('InvalidCharacterError: btoa');
        const n = (c0 << 16) | (c1 << 8) | c2;
        out[k++] = B64_CHARS[(n >> 18) & 63];
        out[k++] = B64_CHARS[(n >> 12) & 63];
        out[k++] = has1 ? B64_CHARS[(n >> 6) & 63] : '=';
        out[k++] = has2 ? B64_CHARS[n & 63] : '=';
      }
      chunks.push(out.join(''));
    }
    return chunks.join('');
  }

  function base64ToUint8Array(input) {
    const raw = String(input).replace(/[\t\n\f\r ]+/g, '');
    if (raw.length === 0) return new Uint8Array(0);
    let str = raw;
    if (str.length % 4 === 0) {
      str = str.replace(/==?$/, '');
    }
    if (str.length % 4 === 1) {
      throw new RangeError('InvalidCharacterError: atob');
    }
    const byteLen = (str.length * 3) >> 2;
    const out = new Uint8Array(byteLen);
    let pos = 0;
    let buffer = 0;
    let bits = 0;
    for (let i = 0; i < str.length; i++) {
      const code = str.charCodeAt(i);
      const val = code < 128 ? B64_LOOKUP[code] : -1;
      if (val < 0) throw new RangeError('InvalidCharacterError: atob');
      buffer = (buffer << 6) | val;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        out[pos++] = (buffer >> bits) & 0xff;
      }
    }
    return out;
  }

  function atobShim(input) {
    const bytes = typeof globalThis.__nyx_native_b64_to_bytes === 'function'
      ? globalThis.__nyx_native_b64_to_bytes(String(input ?? ''))
      : base64ToUint8Array(input);
    const parts = [];
    for (let i = 0; i < bytes.length; i += 8192) {
      parts.push(String.fromCharCode.apply(null, bytes.subarray(i, Math.min(i + 8192, bytes.length))));
    }
    return parts.join('');
  }

  if (typeof globalThis.btoa !== 'function') globalThis.btoa = btoaShim;
  if (typeof globalThis.atob !== 'function') globalThis.atob = atobShim;
  globalThis.__nyxBase64ToBytes = typeof globalThis.__nyx_native_b64_to_bytes === 'function'
    ? input => globalThis.__nyx_native_b64_to_bytes(String(input ?? ''))
    : base64ToUint8Array;
  globalThis.__nyxBytesToBase64 = typeof globalThis.__nyx_native_bytes_to_b64 === 'function'
    ? bytes => globalThis.__nyx_native_bytes_to_b64(bytes)
    : bytesToBase64;

  function bytesToBase64(bytes) {
    if (typeof globalThis.__nyx_native_bytes_to_b64 === 'function' && bytes instanceof Uint8Array) {
      return globalThis.__nyx_native_bytes_to_b64(bytes);
    }
    const parts = [];
    for (let i = 0; i < bytes.length; i += 8192) {
      const end = Math.min(i + 8192, bytes.length);
      parts.push(String.fromCharCode.apply(null, bytes.subarray(i, end)));
    }
    return btoaShim(parts.join(''));
  }

  function base64ToBytes(b64) {
    if (typeof globalThis.__nyx_native_b64_to_bytes === 'function') {
      return globalThis.__nyx_native_b64_to_bytes(String(b64 ?? ''));
    }
    const binary = atobShim(b64);
    const out = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) {
      out[i] = binary.charCodeAt(i);
    }
    return out;
  }

  // --- 2. console ---
  function formatArg(arg) {
    if (typeof arg === 'string') return arg;
    if (arg instanceof Error) return arg.stack || `${arg.name}: ${arg.message}`;
    if (arg === undefined) return 'undefined';
    if (arg === null) return 'null';
    if (typeof arg === 'object') {
      try { return JSON.stringify(arg); } catch (_) { return String(arg); }
    }
    return String(arg);
  }

  function emitConsole(level, args) {
    try {
      const message = args.map(formatArg).join(' ');
      invoke('console', { level, message }).catch(() => {});
    } catch (_) {}
  }

  globalThis.console = Object.freeze({
    log: (...args) => emitConsole('log', args),
    info: (...args) => emitConsole('info', args),
    warn: (...args) => emitConsole('warn', args),
    error: (...args) => emitConsole('error', args),
    debug: (...args) => emitConsole('debug', args),
  });

  // --- 3. TextEncoder / TextDecoder (UTF-8) ---
  class TextEncoderShim {
    get encoding() { return 'utf-8'; }

    encode(input = '') {
      const str = String(input);
      if (typeof globalThis.__nyx_native_utf8_encode === 'function') {
        return globalThis.__nyx_native_utf8_encode(str);
      }
      const len = str.length;
      const bytes = [];
      for (let i = 0; i < len; i++) {
        let cp = str.charCodeAt(i);
        if (cp < 0x80) {
          bytes.push(cp);
        } else if (cp < 0x800) {
          bytes.push(0xc0 | (cp >> 6), 0x80 | (cp & 0x3f));
        } else if (cp >= 0xd800 && cp <= 0xdbff) {
          if (i + 1 < len) {
            const low = str.charCodeAt(i + 1);
            if (low >= 0xdc00 && low <= 0xdfff) {
              i++;
              cp = 0x10000 + ((cp - 0xd800) << 10) + (low - 0xdc00);
              bytes.push(
                0xf0 | (cp >> 18),
                0x80 | ((cp >> 12) & 0x3f),
                0x80 | ((cp >> 6) & 0x3f),
                0x80 | (cp & 0x3f)
              );
              continue;
            }
          }
          bytes.push(0xef, 0xbf, 0xbd);
        } else if (cp >= 0xdc00 && cp <= 0xdfff) {
          bytes.push(0xef, 0xbf, 0xbd);
        } else {
          bytes.push(
            0xe0 | (cp >> 12),
            0x80 | ((cp >> 6) & 0x3f),
            0x80 | (cp & 0x3f)
          );
        }
      }
      return new Uint8Array(bytes);
    }

    encodeInto(source, destination) {
      if (!(destination instanceof Uint8Array)) {
        throw new TypeError('destination must be a Uint8Array');
      }
      const str = String(source);
      let read = 0;
      let written = 0;
      const max = destination.length;
      for (let i = 0; i < str.length; i++) {
        let cp = str.charCodeAt(i);
        let units = 1;
        let needed = 1;
        if (cp < 0x80) {
          needed = 1;
        } else if (cp < 0x800) {
          needed = 2;
        } else if (cp >= 0xd800 && cp <= 0xdbff && i + 1 < str.length) {
          const low = str.charCodeAt(i + 1);
          if (low >= 0xdc00 && low <= 0xdfff) {
            cp = 0x10000 + ((cp - 0xd800) << 10) + (low - 0xdc00);
            units = 2;
            needed = 4;
          } else {
            cp = 0xfffd;
            needed = 3;
          }
        } else if (cp >= 0xd800 && cp <= 0xdfff) {
          cp = 0xfffd;
          needed = 3;
        } else {
          needed = 3;
        }
        if (written + needed > max) break;
        if (needed === 1) {
          destination[written++] = cp;
        } else if (needed === 2) {
          destination[written++] = 0xc0 | (cp >> 6);
          destination[written++] = 0x80 | (cp & 0x3f);
        } else if (needed === 3) {
          destination[written++] = 0xe0 | (cp >> 12);
          destination[written++] = 0x80 | ((cp >> 6) & 0x3f);
          destination[written++] = 0x80 | (cp & 0x3f);
        } else {
          destination[written++] = 0xf0 | (cp >> 18);
          destination[written++] = 0x80 | ((cp >> 12) & 0x3f);
          destination[written++] = 0x80 | ((cp >> 6) & 0x3f);
          destination[written++] = 0x80 | (cp & 0x3f);
        }
        read += units;
        if (units === 2) i++;
      }
      return { read, written };
    }
  }

  class TextDecoderShim {
    constructor(label = 'utf-8', options = {}) {
      const norm = String(label || 'utf-8').trim().toLowerCase();
      if (norm !== 'utf-8' && norm !== 'utf8' && norm !== 'unicode-1-1-utf-8') {
        throw new RangeError(`Unsupported encoding: ${label}`);
      }
      this.encoding = 'utf-8';
      this.fatal = Boolean(options && options.fatal);
      this.ignoreBOM = Boolean(options && options.ignoreBOM);
    }

    decode(input) {
      if (input == null) return '';
      let bytes;
      if (input instanceof Uint8Array) {
        bytes = input;
      } else if (ArrayBuffer.isView(input)) {
        bytes = new Uint8Array(input.buffer, input.byteOffset, input.byteLength);
      } else if (input instanceof ArrayBuffer) {
        bytes = new Uint8Array(input);
      } else {
        throw new TypeError('Invalid input for TextDecoder.decode');
      }

      if (typeof globalThis.__nyx_native_utf8_decode === 'function') {
        const view = (!this.ignoreBOM && bytes.length >= 3 && bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf)
          ? bytes.subarray(3)
          : bytes;
        return globalThis.__nyx_native_utf8_decode(view, this.fatal);
      }

      let i = 0;
      const len = bytes.length;
      if (!this.ignoreBOM && len >= 3 && bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf) {
        i = 3;
      }

      const chunks = [];
      let buf = '';
      const flush = () => {
        if (buf.length > 0) {
          chunks.push(buf);
          buf = '';
        }
      };
      const fail = () => {
        if (this.fatal) throw new TypeError('Invalid UTF-8 sequence');
        buf += '�';
      };

      while (i < len) {
        const b0 = bytes[i++];
        if (b0 < 0x80) {
          buf += String.fromCharCode(b0);
        } else if ((b0 & 0xe0) === 0xc0) {
          if (i >= len) { fail(); break; }
          const b1 = bytes[i];
          if ((b1 & 0xc0) !== 0x80) { fail(); continue; }
          const cp = ((b0 & 0x1f) << 6) | (b1 & 0x3f);
          if (cp < 0x80) { fail(); continue; }
          i++;
          buf += String.fromCharCode(cp);
        } else if ((b0 & 0xf0) === 0xe0) {
          if (i + 1 >= len) { fail(); break; }
          const b1 = bytes[i];
          const b2 = bytes[i + 1];
          if ((b1 & 0xc0) !== 0x80 || (b2 & 0xc0) !== 0x80) { fail(); continue; }
          const cp = ((b0 & 0x0f) << 12) | ((b1 & 0x3f) << 6) | (b2 & 0x3f);
          if (cp < 0x800 || (cp >= 0xd800 && cp <= 0xdfff)) { fail(); continue; }
          i += 2;
          buf += String.fromCharCode(cp);
        } else if ((b0 & 0xf8) === 0xf0) {
          if (i + 2 >= len) { fail(); break; }
          const b1 = bytes[i];
          const b2 = bytes[i + 1];
          const b3 = bytes[i + 2];
          if ((b1 & 0xc0) !== 0x80 || (b2 & 0xc0) !== 0x80 || (b3 & 0xc0) !== 0x80) {
            fail(); continue;
          }
          const cp = ((b0 & 0x07) << 18) | ((b1 & 0x3f) << 12) | ((b2 & 0x3f) << 6) | (b3 & 0x3f);
          if (cp < 0x10000 || cp > 0x10ffff) { fail(); continue; }
          i += 3;
          const v = cp - 0x10000;
          buf += String.fromCharCode(0xd800 + (v >> 10), 0xdc00 + (v & 0x3ff));
        } else {
          fail();
        }
        if (buf.length >= 4096) flush();
      }
      flush();
      return chunks.join('');
    }
  }

  if (typeof globalThis.TextEncoder !== 'function') globalThis.TextEncoder = TextEncoderShim;
  if (typeof globalThis.TextDecoder !== 'function') globalThis.TextDecoder = TextDecoderShim;

  // --- 4. Timers (setTimeout / clearTimeout / queueMicrotask) ---
  let nextTimerId = 0;
  const timers = new Map();

  globalThis.setTimeout = function setTimeoutShim(callback, delay = 0, ...args) {
    if (typeof callback !== 'function') {
      throw new TypeError('setTimeout requires a function callback');
    }
    const id = ++nextTimerId;
    timers.set(id, { callback, args });
    const ms = Number(delay);
    const delayMs = Number.isFinite(ms) && ms > 0 ? Math.floor(ms) : 0;
    invoke('timer.start', { id, delayMs }).catch(() => {});
    return id;
  };

  globalThis.clearTimeout = function clearTimeoutShim(id) {
    if (timers.delete(id)) {
      invoke('timer.cancel', { id }).catch(() => {});
    }
  };

  if (typeof globalThis.queueMicrotask !== 'function') {
    globalThis.queueMicrotask = fn => {
      Promise.resolve().then(fn);
    };
  }

  // --- 5. DOMException / AbortSignal / AbortController ---
  if (typeof globalThis.DOMException !== 'function') {
    globalThis.DOMException = class DOMException extends Error {
      constructor(message = '', name = 'Error') {
        super(message);
        this.name = name;
      }
    };
  }

  class AbortSignalShim {
    constructor() {
      this._aborted = false;
      this._reason = undefined;
      this._listeners = new Set();
      this.onabort = null;
    }
    get aborted() { return this._aborted; }
    get reason() { return this._reason; }
    addEventListener(type, listener, options) {
      if (type !== 'abort' || typeof listener !== 'function') return;
      const entry = { listener, once: Boolean(options && options.once) };
      this._listeners.add(entry);
    }
    removeEventListener(type, listener) {
      if (type !== 'abort') return;
      for (const entry of this._listeners) {
        if (entry.listener === listener) this._listeners.delete(entry);
      }
    }
    throwIfAborted() {
      if (this._aborted) throw this._reason;
    }
    _trigger(reason) {
      if (this._aborted) return;
      this._aborted = true;
      this._reason = reason !== undefined ? reason : new globalThis.DOMException('The operation was aborted.', 'AbortError');
      const evt = { type: 'abort', target: this };
      if (typeof this.onabort === 'function') {
        try { this.onabort(evt); } catch (_) {}
      }
      for (const entry of [...this._listeners]) {
        if (entry.once) this._listeners.delete(entry);
        try { entry.listener(evt); } catch (_) {}
      }
    }
    static abort(reason) {
      const signal = new AbortSignalShim();
      signal._trigger(reason);
      return signal;
    }
  }

  class AbortControllerShim {
    constructor() {
      this.signal = new AbortSignalShim();
    }
    abort(reason) {
      this.signal._trigger(reason);
    }
  }

  if (typeof globalThis.AbortSignal !== 'function') globalThis.AbortSignal = AbortSignalShim;
  if (typeof globalThis.AbortController !== 'function') globalThis.AbortController = AbortControllerShim;

  // --- 6. URL & location ---
  if (typeof globalThis.URL !== 'function') {
    const URL_RE = /^([a-zA-Z][a-zA-Z0-9+.-]*):\/\/([^/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/;
    globalThis.URL = class URLShim {
      constructor(input, base) {
        let raw = String(input);
        if (base !== undefined) {
          const b = base instanceof URLShim ? base : new URLShim(base);
          if (!URL_RE.test(raw)) {
            if (raw.startsWith('/')) {
              raw = `${b.origin}${raw}`;
            } else {
              const dir = b.pathname.replace(/[^/]*$/, '');
              raw = `${b.origin}${dir}${raw}`;
            }
          }
        }
        const m = URL_RE.exec(raw);
        if (!m) throw new TypeError(`Invalid URL: ${input}`);
        this.protocol = `${m[1].toLowerCase()}:`;
        this.host = m[2] || '';
        const colon = this.host.lastIndexOf(':');
        if (colon >= 0 && !this.host.endsWith(']')) {
          this.hostname = this.host.slice(0, colon);
          this.port = this.host.slice(colon + 1);
        } else {
          this.hostname = this.host;
          this.port = '';
        }
        this.origin = `${this.protocol}//${this.host}`;
        this.pathname = m[3] || '/';
        this.search = m[4] || '';
        this.hash = m[5] || '';
        this.href = `${this.origin}${this.pathname}${this.search}${this.hash}`;
      }
      toString() { return this.href; }
    };
  }

  if (!globalThis.location) {
    globalThis.location = Object.freeze({
      origin: 'nyx-plugin://headless',
      href: 'nyx-plugin://headless/',
      pathname: '/',
      protocol: 'nyx-plugin:',
      host: 'headless',
      hostname: 'headless',
    });
  }

  // --- 7. crypto (getRandomValues / randomUUID / subtle.digest) ---
  let randomPool = new Uint8Array(0);
  let randomCursor = 0;
  let refillingRandom = false;
  let prngState0 = 0x243f6a88;
  let prngState1 = 0x85a308d3;

  function seedRandomPoolFromBase64(b64) {
    const incoming = base64ToBytes(b64);
    const remaining = randomPool.length - randomCursor;
    const merged = new Uint8Array(remaining + incoming.length);
    if (remaining > 0) merged.set(randomPool.subarray(randomCursor), 0);
    merged.set(incoming, remaining);
    randomPool = merged;
    randomCursor = 0;
    if (incoming.length >= 8) {
      prngState0 = (incoming[0] | (incoming[1] << 8) | (incoming[2] << 16) | (incoming[3] << 24)) >>> 0 || 1;
      prngState1 = (incoming[4] | (incoming[5] << 8) | (incoming[6] << 16) | (incoming[7] << 24)) >>> 0 || 2;
    }
  }

  globalThis.__nyxSeedRandomPool = seedRandomPoolFromBase64;

  function maybeRefillRandomPool() {
    if (refillingRandom || (randomPool.length - randomCursor) >= 1024) return;
    refillingRandom = true;
    invoke('crypto.randomBytes', { length: 4096 }).then(b64 => {
      if (typeof b64 === 'string' && b64.length > 0) {
        seedRandomPoolFromBase64(b64);
      }
    }).catch(() => {}).finally(() => {
      refillingRandom = false;
    });
  }

  function nextFallbackByte() {
    let x = prngState0;
    const y = prngState1;
    prngState0 = y;
    x ^= (x << 13) >>> 0;
    x ^= (x >>> 17) >>> 0;
    x ^= (y ^ (y >>> 5)) >>> 0;
    prngState1 = x >>> 0;
    return ((prngState0 + prngState1) >>> 0) & 0xff;
  }

  const cryptoShim = Object.freeze({
    getRandomValues(typedArray) {
      if (!ArrayBuffer.isView(typedArray) ||
          typedArray instanceof DataView ||
          typedArray instanceof Float32Array ||
          typedArray instanceof Float64Array) {
        throw new TypeError('Expected an integer TypedArray');
      }
      if (typedArray.byteLength > 65536) {
        throw new RangeError('QuotaExceededError: max 65536 bytes');
      }
      const view = new Uint8Array(typedArray.buffer, typedArray.byteOffset, typedArray.byteLength);
      for (let i = 0; i < view.length; i++) {
        if (randomCursor < randomPool.length) {
          view[i] = randomPool[randomCursor++];
        } else {
          view[i] = nextFallbackByte();
        }
      }
      maybeRefillRandomPool();
      return typedArray;
    },
    randomUUID() {
      const b = new Uint8Array(16);
      cryptoShim.getRandomValues(b);
      b[6] = (b[6] & 0x0f) | 0x40;
      b[8] = (b[8] & 0x3f) | 0x80;
      const hex = [];
      for (let i = 0; i < 16; i++) {
        hex.push(b[i].toString(16).padStart(2, '0'));
      }
      return `${hex[0]}${hex[1]}${hex[2]}${hex[3]}-${hex[4]}${hex[5]}-${hex[6]}${hex[7]}-${hex[8]}${hex[9]}-${hex[10]}${hex[11]}${hex[12]}${hex[13]}${hex[14]}${hex[15]}`;
    },
    subtle: Object.freeze({
      async digest(algorithm, data) {
        const algoName = typeof algorithm === 'string'
          ? algorithm.toUpperCase()
          : (algorithm && typeof algorithm.name === 'string' ? algorithm.name.toUpperCase() : '');
        if (algoName !== 'SHA-256') {
          throw new RangeError(`Unsupported digest algorithm: ${algoName}`);
        }
        let bytes;
        if (data instanceof Uint8Array) {
          bytes = data;
        } else if (ArrayBuffer.isView(data)) {
          bytes = new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
        } else if (data instanceof ArrayBuffer) {
          bytes = new Uint8Array(data);
        } else {
          throw new TypeError('Invalid data for crypto.subtle.digest');
        }
        const b64 = await invoke('crypto.digest', {
          algorithm: 'SHA-256',
          dataBase64: bytesToBase64(bytes),
        });
        return base64ToBytes(b64).buffer;
      },
    }),
  });

  if (!globalThis.crypto) globalThis.crypto = cryptoShim;

  // --- 7.5 Blob / ReadableStream / DecompressionStream ---
  function concatUint8Arrays(chunks) {
    let total = 0;
    for (let i = 0; i < chunks.length; i++) total += chunks[i].length;
    const out = new Uint8Array(total);
    let offset = 0;
    for (let i = 0; i < chunks.length; i++) {
      out.set(chunks[i], offset);
      offset += chunks[i].length;
    }
    return out;
  }

  function normalizeBlobParts(parts) {
    if (!Array.isArray(parts)) return new Uint8Array(0);
    const encoder = new globalThis.TextEncoder();
    const chunks = [];
    for (let i = 0; i < parts.length; i++) {
      const part = parts[i];
      if (part instanceof Uint8Array) {
        chunks.push(part);
      } else if (ArrayBuffer.isView(part)) {
        chunks.push(new Uint8Array(part.buffer, part.byteOffset, part.byteLength));
      } else if (part instanceof ArrayBuffer) {
        chunks.push(new Uint8Array(part));
      } else if (part && part._nyxBlobBytes instanceof Uint8Array) {
        chunks.push(part._nyxBlobBytes);
      } else if (part !== null && part !== undefined) {
        chunks.push(encoder.encode(String(part)));
      }
    }
    return concatUint8Arrays(chunks);
  }

  class DecompressionStreamShim {
    constructor(format) {
      const norm = String(format || '').trim().toLowerCase();
      if (norm !== 'gzip' && norm !== 'deflate' && norm !== 'deflate-raw') {
        throw new TypeError(`Unsupported decompression format: ${format}`);
      }
      this._nyxDecompressionFormat = norm;
    }
  }

  class ReadableStreamShim {
    constructor(producer) {
      this._producer = producer;
      this._locked = false;
    }
    get locked() { return this._locked; }
    pipeThrough(transform) {
      if (!transform || typeof transform._nyxDecompressionFormat !== 'string') {
        throw new TypeError('Unsupported transform stream');
      }
      const format = transform._nyxDecompressionFormat;
      const source = this._producer;
      return new ReadableStreamShim(async () => {
        const input = await source();
        const inflatedB64 = await invoke('bytes.inflate', {
          format,
          dataBase64: bytesToBase64(input),
        });
        return base64ToBytes(inflatedB64);
      });
    }
    getReader() {
      if (this._locked) throw new TypeError('ReadableStream is locked');
      this._locked = true;
      const stream = this;
      let loaded = null;
      let offset = 0;
      let cancelled = false;
      const CHUNK_SIZE = 65536;
      return {
        async read() {
          if (cancelled) return { done: true, value: undefined };
          if (loaded === null) {
            loaded = await stream._producer();
          }
          if (cancelled || offset >= loaded.length) {
            return { done: true, value: undefined };
          }
          const end = Math.min(offset + CHUNK_SIZE, loaded.length);
          const value = loaded.subarray(offset, end);
          offset = end;
          return { done: false, value };
        },
        async cancel() {
          cancelled = true;
        },
        releaseLock() {
          stream._locked = false;
        },
      };
    }
  }

  class BlobShim {
    constructor(parts = [], options = {}) {
      this._nyxBlobBytes = normalizeBlobParts(parts);
      this.type = options && typeof options.type === 'string'
        ? options.type.toLowerCase()
        : '';
    }
    get size() { return this._nyxBlobBytes.length; }
    async arrayBuffer() {
      const copy = new Uint8Array(this._nyxBlobBytes.length);
      copy.set(this._nyxBlobBytes);
      return copy.buffer;
    }
    async bytes() {
      const copy = new Uint8Array(this._nyxBlobBytes.length);
      copy.set(this._nyxBlobBytes);
      return copy;
    }
    async text() {
      return new globalThis.TextDecoder().decode(this._nyxBlobBytes);
    }
    slice(start = 0, end = this._nyxBlobBytes.length, contentType = '') {
      const sliced = this._nyxBlobBytes.slice(start, end);
      return new BlobShim([sliced], { type: contentType });
    }
    stream() {
      const bytes = this._nyxBlobBytes;
      return new ReadableStreamShim(async () => bytes);
    }
  }

  if (typeof globalThis.DecompressionStream !== 'function') {
    globalThis.DecompressionStream = DecompressionStreamShim;
  }
  if (typeof globalThis.ReadableStream !== 'function') {
    globalThis.ReadableStream = ReadableStreamShim;
  }
  if (typeof globalThis.Blob !== 'function') {
    globalThis.Blob = BlobShim;
  }

  // --- 8. Global lifecycle event listeners (pagehide for nyx-sdk.js) ---
  const globalListeners = new Map();
  if (typeof globalThis.addEventListener !== 'function') {
    globalThis.addEventListener = (type, fn, options) => {
      if (typeof fn !== 'function') return;
      if (!globalListeners.has(type)) globalListeners.set(type, new Set());
      globalListeners.get(type).add({ fn, once: Boolean(options && options.once) });
    };
  }
  if (typeof globalThis.removeEventListener !== 'function') {
    globalThis.removeEventListener = (type, fn) => {
      const set = globalListeners.get(type);
      if (!set) return;
      for (const entry of set) {
        if (entry.fn === fn) set.delete(entry);
      }
    };
  }

  // --- 9. Nyx host event dispatcher & runtime hooks ---
  const runtimeState = {
    closed: false,
    sdkListeners: new Set(),
    chatListeners: new Map(),
    deltaListeners: new Set(),
    generationLabel: undefined,
    activeGenerationId: null,
  };
  globalThis.__nyxRuntimeState = runtimeState;

  globalThis.__nyxReceive = function __nyxReceive(msg) {
    if (runtimeState.closed || !msg || typeof msg !== 'object') return;
    if (msg.kind === 'timer') {
      const entry = timers.get(msg.id);
      if (!entry) return;
      timers.delete(msg.id);
      try {
        entry.callback(...entry.args);
      } catch (error) {
        console.error('[nyx-qjs] timer error', error);
      }
      return;
    }
    if (msg.kind === 'generationDelta') {
      if (runtimeState.activeGenerationId !== msg.id) return;
      const label = runtimeState.generationLabel;
      for (const fn of [...runtimeState.deltaListeners]) {
        Promise.resolve().then(() => {
          if (!runtimeState.closed) return fn(msg.text, label);
        }).catch(error => {
          console.error('[nyx-qjs] delta listener error', error);
          if (!runtimeState.closed) {
            invoke('runtime.failed', { message: String(error && error.message ? error.message : error) }).catch(() => {});
          }
        });
      }
      return;
    }
    if (msg.kind === 'event') {
      if (msg.capability === 'sdk.invoke') {
        if (msg.name !== 'sdk.event' || !msg.payload || typeof msg.payload !== 'object' || Array.isArray(msg.payload)) {
          return;
        }
        for (const fn of [...runtimeState.sdkListeners]) {
          Promise.resolve().then(() => {
            if (!runtimeState.closed && runtimeState.sdkListeners.has(fn)) {
              return fn(msg.payload);
            }
          }).catch(error => {
            console.error('[nyx-qjs] sdk listener error', error);
            if (!runtimeState.closed) {
              invoke('runtime.failed', { message: String(error && error.message ? error.message : error) }).catch(() => {});
            }
          });
        }
        return;
      }
      const handlers = runtimeState.chatListeners.get(msg.name);
      if (!handlers) return;
      for (const fn of [...handlers]) {
        Promise.resolve().then(() => {
          if (!runtimeState.closed) return fn(msg.payload);
        }).catch(error => {
          console.error('[nyx-qjs] event listener error', error);
          if (!runtimeState.closed) {
            invoke('runtime.failed', { message: String(error && error.message ? error.message : error) }).catch(() => {});
          }
        });
      }
    }
  };

  globalThis.__nyxDispose = function __nyxDispose() {
    if (runtimeState.closed) return;
    runtimeState.closed = true;
    timers.clear();
    const pagehide = globalListeners.get('pagehide');
    if (pagehide) {
      for (const entry of [...pagehide]) {
        if (entry.once) pagehide.delete(entry);
        try { entry.fn({ type: 'pagehide' }); } catch (_) {}
      }
    }
    runtimeState.sdkListeners.clear();
    runtimeState.chatListeners.clear();
    runtimeState.deltaListeners.clear();
  };
})();
''';

/// 通用无头插件 ESM 引导模块：加载 nyx-sdk.js、装配 ctx 并调用插件 activate({ sdk, root })。
const String quickJsBootstrapModule = r'''
const invoke = globalThis.__nyx_host_invoke;
const cfg = globalThis.__nyxConfig;
const state = globalThis.__nyxRuntimeState;

let generationSequence = 0;

const ctx = { root: null };

if (cfg.sdk) {
  const transport = Object.freeze({
    call(operation, args = {}) {
      if (state.closed) return Promise.reject(new Error('plugin_closed'));
      if (typeof operation !== 'string' || !args || typeof args !== 'object' || Array.isArray(args)) {
        return Promise.reject(new Error('invalid_parameters'));
      }
      return invoke('sdk', { operation, arguments: args }).then(res => (res === undefined ? null : res));
    },
    onEvent(fn) {
      if (state.closed) throw new Error('plugin_closed');
      if (typeof fn !== 'function') throw new Error('invalid_listener');
      state.sdkListeners.add(fn);
      return () => state.sdkListeners.delete(fn);
    },
  });
  ctx.sdk = transport;
}

if (cfg.chat) {
  ctx.context = cfg.context;
  ctx.events = Object.freeze({
    on(name, fn) {
      if (state.closed) throw new Error('plugin_closed');
      if (!['draft.changed', 'turn.saved', 'reply.completed'].includes(name) || typeof fn !== 'function') {
        throw new Error('unsupported event');
      }
      if (!state.chatListeners.has(name)) state.chatListeners.set(name, new Set());
      state.chatListeners.get(name).add(fn);
      return () => state.chatListeners.get(name)?.delete(fn);
    },
  });
}

if (cfg.storage) {
  ctx.storage = Object.freeze({
    initialState: Object.freeze(cfg.initialState || {}),
    get(key) {
      if (state.closed) return Promise.reject(new Error('plugin_closed'));
      if (typeof key !== 'string' || !/^[A-Za-z0-9_.-]{1,128}$/.test(key)) {
        return Promise.reject(new Error('invalid storage request'));
      }
      return invoke('storage', { method: 'get', key }).then(res => (res === undefined ? null : res));
    },
    set(key, value) {
      if (state.closed) return Promise.reject(new Error('plugin_closed'));
      if (typeof key !== 'string' || !/^[A-Za-z0-9_.-]{1,128}$/.test(key) ||
          typeof value !== 'string') {
        return Promise.reject(new Error('invalid storage request'));
      }
      return invoke('storage', { method: 'set', key, value }).then(() => undefined);
    },
  });
}

if (cfg.generation) {
  const runGeneration = (method, config = {}) => {
    if (state.closed) return Promise.reject(new Error('plugin_closed'));
    if (state.activeGenerationId !== null) return Promise.reject(new Error('generation_busy'));
    if (!config || typeof config !== 'object' || Array.isArray(config)) {
      return Promise.reject(new Error('invalid_parameters'));
    }
    const { generation_id: label, ...params } = config;
    if (label !== undefined && (typeof label !== 'string' || !label.length || label.length > 128)) {
      return Promise.reject(new Error('invalid_parameters'));
    }
    const id = ++generationSequence;
    state.activeGenerationId = id;
    state.generationLabel = label;
    return invoke('generation', { method, id, config: params }).finally(() => {
      if (state.activeGenerationId === id) {
        state.activeGenerationId = null;
        state.generationLabel = undefined;
      }
    });
  };
  const stopGeneration = (matchLabel, label) => {
    if (state.closed) throw new Error('plugin_closed');
    if (state.activeGenerationId === null || (matchLabel && state.generationLabel !== label)) {
      return false;
    }
    invoke('generation', { method: 'stopGeneration', id: state.activeGenerationId }).catch(() => {});
    return true;
  };
  ctx.generation = Object.freeze({
    generate: config => runGeneration('generate', config),
    generateRaw: config => runGeneration('generateRaw', config),
    stopGenerationById: async label => stopGeneration(true, label),
    stopAllGeneration: () => stopGeneration(false),
    onDelta(fn) {
      if (state.closed) throw new Error('plugin_closed');
      if (typeof fn !== 'function') throw new Error('invalid_listener');
      state.deltaListeners.add(fn);
      return () => state.deltaListeners.delete(fn);
    },
  });
}

(async () => {
  if (cfg.sdk) {
    const facade = await import(cfg.sdkEntry);
    if (state.closed) return;
    if (typeof facade.createNyxSdk !== 'function') {
      throw new Error('sdk_unavailable');
    }
    const publicSdk = facade.createNyxSdk(ctx.sdk, ctx.generation);
    if (!publicSdk || typeof publicSdk !== 'object' || Array.isArray(publicSdk)) {
      throw new Error('sdk_unavailable');
    }
    ctx.sdk = Object.freeze(publicSdk);
    globalThis.Nyx = ctx.sdk;
    await invoke('runtime.sdkReady', {});
    if (state.closed) return;
  }
  const mod = await import(cfg.entry);
  if (state.closed) return;
  if (typeof mod.activate !== 'function') {
    throw new Error('plugin_missing_activate');
  }
  await mod.activate(Object.freeze(ctx));
  if (!state.closed) {
    await invoke('runtime.ready', {});
  }
})().catch(error => {
  try {
    console.error('[nyx-qjs] load failed', error && error.message, error && error.stack);
  } catch (_) {}
  if (!state.closed) {
    invoke('runtime.failed', {
      message: String(error && error.message ? error.message : error),
      stack: String(error && error.stack ? error.stack : ''),
    }).catch(() => {});
  }
});
''';
