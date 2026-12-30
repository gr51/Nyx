// 把待朗读正文整理为系统 TTS 可读文本：展开宏并剔除代码块、标签与图片等不可读片段。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_expander.dart';

/// 超过此长度的正文不做宏展开，与显示路径一样原样保留。
const _maxExpandedLength = 200000;

final _fencedCode = RegExp(r'```[\s\S]*?(```|$)|~~~[\s\S]*?(~~~|$)');
final _htmlTags = RegExp(r'<[^>]*>');
final _markdownImage = RegExp(r'!\[[^\]]*]\([^)]*\)');
final _whitespace = RegExp(r'[ \t]+');
final _blankLines = RegExp(r'\n{3,}');

/// 朗读文本：先展开宏，再清掉代码块、HTML 标签、图片与多余的星号、空白。
///
/// [macros] 为空时只做清理，正文里的宏保持原样。
String narrationText(String raw, {MacroContext? macros}) {
  var text = raw;
  if (macros != null && text.length <= _maxExpandedLength) {
    text = expandMacros(text, macros);
  }
  text = text
      .replaceAll(_fencedCode, ' ')
      .replaceAll(_htmlTags, ' ')
      .replaceAll(_markdownImage, ' ')
      .replaceAll('*', '')
      .replaceAll('\r\n', '\n');
  text = text
      .split('\n')
      .map((line) => line.replaceAll(_whitespace, ' ').trim())
      .where((line) => line.isNotEmpty)
      .join('\n');
  return text.replaceAll(_blankLines, '\n\n').trim();
}

/// 依次朗读多段文本时，每段之间停顿的空白行。
String joinNarration(Iterable<String> parts) => parts
    .map((part) => part.trim())
    .where((part) => part.isNotEmpty)
    .join('\n\n');

/// 长的朗读文本按句末标点与换行切成不超过 [limit] 字符的片段。
///
/// 系统 TTS 对单次输入有长度上限，超出时会被引擎截断或直接报错。
List<String> splitNarration(String text, {int limit = 3000}) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return const [];
  if (limit <= 0 || trimmed.length <= limit) return [trimmed];
  final chunks = <String>[];
  final buffer = StringBuffer();
  for (final piece in _splitPieces(trimmed)) {
    if (piece.length > limit) {
      if (buffer.isNotEmpty) {
        chunks.add(buffer.toString());
        buffer.clear();
      }
      for (var start = 0; start < piece.length; start += limit) {
        chunks.add(
          piece.substring(
            start,
            start + limit > piece.length ? piece.length : start + limit,
          ),
        );
      }
      continue;
    }
    if (buffer.length + piece.length > limit) {
      chunks.add(buffer.toString());
      buffer.clear();
    }
    buffer.write(piece);
  }
  if (buffer.isNotEmpty) chunks.add(buffer.toString());
  return [
    for (final chunk in chunks)
      if (chunk.trim().isNotEmpty) chunk.trim(),
  ];
}

/// 以句末标点或换行为界切分；标点随前一句保留，朗读停顿时更自然。
Iterable<String> _splitPieces(String text) sync* {
  var start = 0;
  for (var index = 0; index < text.length; index++) {
    final unit = text.codeUnitAt(index);
    final endsSentence =
        unit == 0x3002 || // 。
        unit == 0xFF01 || // ！
        unit == 0xFF1F || // ？
        unit == 0x21 || // !
        unit == 0x3F || // ?
        unit == 0x2E || // .
        unit == 0x0A; // 换行
    if (endsSentence) {
      yield text.substring(start, index + 1);
      start = index + 1;
    }
  }
  if (start < text.length) yield text.substring(start);
}
