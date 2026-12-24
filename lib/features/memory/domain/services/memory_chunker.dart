// 将会话消息与摘要按段落和句末切成有重叠的片段，并为每段生成内容摘要哈希。
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/memory_vector_chunk.dart';

final class MemoryChunker {
  const MemoryChunker({this.maxChars = 600, this.overlapChars = 80})
    : assert(maxChars > 0),
      assert(overlapChars >= 0 && overlapChars < maxChars);

  final int maxChars;
  final int overlapChars;

  static final _breaks = RegExp(r'[。！？!?；;…\n]');

  List<MemoryChunk> chunk(Iterable<MemorySource> sources) => [
    for (final source in sources) ..._chunkSource(source),
  ];

  static final _extraNewlines = RegExp(r'\n{3,}');

  static String normalizeText(String text) =>
      text.replaceAll(_extraNewlines, '\n\n').trim();

  List<MemoryChunk> _chunkSource(MemorySource source) {
    final text = normalizeText(source.text);
    if (text.isEmpty) return const [];
    final pieces = <String>[];
    var start = 0;
    while (start < text.length) {
      var end = start + maxChars;
      if (end >= text.length) {
        pieces.add(text.substring(start).trim());
        break;
      }
      end = _breakBefore(text, start, end);
      pieces.add(text.substring(start, end).trim());
      // 下一段回退 overlap 个字符，保证跨段语义仍能被检索到，同时避开 UTF-16 低代理码元。
      var next = end - overlapChars;
      if (next > start && next < text.length) {
        final unit = text.codeUnitAt(next);
        if (unit >= 0xdc00 && unit <= 0xdfff) {
          next++;
        }
      }
      start = next > start ? next : end;
    }
    return [
      for (final (index, piece) in pieces.where((p) => p.isNotEmpty).indexed)
        MemoryChunk(
          id: '${source.kind.name}:${source.id}#$index',
          source: source,
          text: piece,
          hash: sha1
              .convert(
                utf8.encode('${source.kind.name}\n${source.speaker}\n$piece'),
              )
              .toString(),
        ),
    ];
  }

  /// 在 [start, end) 后半段寻找最后一个句末或换行，找不到时硬切。
  int _breakBefore(String text, int start, int end) {
    final floor = start + maxChars ~/ 2;
    for (var i = end - 1; i >= floor; i--) {
      if (_breaks.hasMatch(text[i])) return i + 1;
    }
    // 不把代理对切成两半。
    final unit = text.codeUnitAt(end - 1);
    return unit >= 0xd800 && unit <= 0xdbff ? end - 1 : end;
  }
}
