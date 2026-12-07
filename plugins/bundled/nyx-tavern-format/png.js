// 读取 PNG 角色卡元数据，并从原图保留静态头像渲染需要的块。
import {byteView, crc32, decodeBase64, decompress} from './binary.js';

const signature = [137, 80, 78, 71, 13, 10, 26, 10];
const header = 0x49484452; // IHDR
const imageData = 0x49444154; // IDAT
const end = 0x49454e44; // IEND
const text = 0x74455874; // tEXt
const internationalText = 0x69545874; // iTXt
const compressedText = 0x7a545874; // zTXt
const imageChunks = new Set([
  header, imageData, end,
  0x504c5445, // PLTE
  0x74524e53, // tRNS
  0x67414d41, // gAMA
  0x6348524d, // cHRM
  0x73524742, // sRGB
  0x73424954, // sBIT
]);
const decoder = new TextDecoder('utf-8', {fatal: true, ignoreBOM: true});
const invalidPng = () => new Error('invalid_character_png');

export const isPng = bytes => signature.every((byte, index) => bytes[index] === byte);

function inspectPng(bytes, readMetadata) {
  if (!isPng(bytes)) throw invalidPng();
  const view = byteView(bytes);
  const portrait = new Uint8Array(bytes.length);
  portrait.set(signature);
  let written = signature.length;
  let hasImage = false;
  let v3;
  let legacy;
  for (let offset = signature.length; offset + 12 <= bytes.length;) {
    const size = view.getUint32(offset);
    const type = view.getUint32(offset + 4);
    const start = offset + 8;
    const stop = start + size;
    if (stop + 4 > bytes.length || crc32(bytes.subarray(offset + 4, stop)) !== view.getUint32(stop)) throw invalidPng();
    if (offset === signature.length) {
      if (type !== header || size !== 13 || !view.getUint32(start) || !view.getUint32(start + 4)) throw invalidPng();
    } else if (type === header) {
      throw invalidPng();
    }

    if (imageChunks.has(type)) {
      portrait.set(bytes.subarray(offset, stop + 4), written);
      written += stop + 4 - offset;
    } else if (!(type & 0x20000000)) {
      throw invalidPng();
    }
    offset = stop + 4;
    if (type === imageData && size > 0) hasImage = true;
    if (type === end) {
      if (size || !hasImage || offset !== bytes.length) throw invalidPng();
      return {portrait: portrait.subarray(0, written), metadata: v3 ?? legacy};
    }
    if (!readMetadata || (type !== text && type !== internationalText && type !== compressedText)) continue;
    const keywordBytes = bytes.subarray(start, Math.min(stop, start + 80));
    const separator = keywordBytes.indexOf(0);
    if (separator < 0) continue;
    const keyword = String.fromCharCode(...keywordBytes.subarray(0, separator)).toLowerCase();
    const body = bytes.subarray(start + separator + 1, stop);
    if (keyword === 'ccv3') v3 ??= {type, body};
    if (keyword === 'chara') legacy ??= {type, body};
  }
  throw invalidPng();
}

export function cleanPortrait(bytes) {
  return inspectPng(bytes, false).portrait;
}

export async function readCharacterPng(bytes, maxMetadataBytes) {
  const {portrait, metadata} = inspectPng(bytes, true);
  if (!metadata) return null;
  const {type, body} = metadata;
  let data = body;
  let compressed = false;
  if (type === internationalText) {
    if (body.length < 4 || body[0] > 1 || body[1] !== 0) throw invalidPng();
    const languageEnd = body.indexOf(0, 2);
    const translatedKeywordEnd = languageEnd < 0 ? -1 : body.indexOf(0, languageEnd + 1);
    if (translatedKeywordEnd < 0) throw invalidPng();
    compressed = body[0] === 1;
    data = body.subarray(translatedKeywordEnd + 1);
  } else if (type === compressedText) {
    if (body[0] !== 0) throw invalidPng();
    compressed = true;
    data = body.subarray(1);
  }
  if (compressed) data = await decompress(data, 'deflate', maxMetadataBytes);
  if (data.length > maxMetadataBytes) throw invalidPng();
  const source = decoder.decode(data).replace(/^\uFEFF/, '').trim();
  return {
    document: source.startsWith('{') ? data : decodeBase64(source),
    portrait,
  };
}
