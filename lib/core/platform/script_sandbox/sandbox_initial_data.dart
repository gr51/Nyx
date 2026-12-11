// 将初始化 JSON 字符串单次编码为 UTF-8 字节并按零拷贝视图分块，避免大载荷双遍扫描与重复拷贝。
import 'dart:convert';
import 'dart:typed_data';

const sandboxInitialDataChunkBytes = 512 * 1024;

Uint8List encodeSandboxInitialData(String source) => utf8.encode(source);

Iterable<Uint8List> sandboxInitialDataByteChunks(Uint8List bytes) sync* {
  if (bytes.isEmpty) return;
  for (
    var start = 0;
    start < bytes.length;
    start += sandboxInitialDataChunkBytes
  ) {
    final end = (start + sandboxInitialDataChunkBytes).clamp(0, bytes.length);
    yield Uint8List.sublistView(bytes, start, end);
  }
}

int sandboxInitialDataByteLength(String source) => utf8.encode(source).length;

Iterable<Uint8List> sandboxInitialDataChunks(String source) =>
    sandboxInitialDataByteChunks(utf8.encode(source));
