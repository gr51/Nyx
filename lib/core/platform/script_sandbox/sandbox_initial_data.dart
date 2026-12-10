// 将初始化 JSON 字符串增量编码为平台数据块，校验 Unicode 并避免聚合完整 UTF-8 副本。
import 'dart:convert';
import 'dart:typed_data';

const sandboxInitialDataChunkBytes = 64 * 1024;

int sandboxInitialDataByteLength(String source) {
  var length = 0;
  for (var index = 0; index < source.length; index++) {
    final unit = source.codeUnitAt(index);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      if (index + 1 >= source.length ||
          source.codeUnitAt(index + 1) < 0xdc00 ||
          source.codeUnitAt(index + 1) > 0xdfff) {
        throw const FormatException('Invalid initial data Unicode');
      }
      index++;
      length += 4;
    } else if (unit >= 0xdc00 && unit <= 0xdfff) {
      throw const FormatException('Invalid initial data Unicode');
    } else {
      length += unit <= 0x7f
          ? 1
          : unit <= 0x7ff
          ? 2
          : 3;
    }
  }
  return length;
}

Iterable<Uint8List> sandboxInitialDataChunks(String source) sync* {
  final output = _InitialDataChunkSink();
  final encoder = utf8.encoder.startChunkedConversion(output);
  const charactersPerChunk = sandboxInitialDataChunkBytes ~/ 4;
  if (source.isEmpty) encoder.close();
  var start = 0;
  while (start < source.length) {
    var end = (start + charactersPerChunk).clamp(0, source.length);
    if (end < source.length) {
      final last = source.codeUnitAt(end - 1);
      if (last >= 0xd800 && last <= 0xdbff) end--;
    }
    encoder.addSlice(source, start, end, end == source.length);
    yield* output.pending;
    output.pending.clear();
    start = end;
  }
}

final class _InitialDataChunkSink implements Sink<List<int>> {
  final pending = <Uint8List>[];

  @override
  void add(List<int> bytes) {
    for (
      var start = 0;
      start < bytes.length;
      start += sandboxInitialDataChunkBytes
    ) {
      final end = (start + sandboxInitialDataChunkBytes).clamp(0, bytes.length);
      // 编码器可能复用缓冲区；只保留当前批次的块，等待平台逐块回执后释放。
      pending.add(Uint8List.fromList(bytes.sublist(start, end)));
    }
  }

  @override
  void close() {}
}
