// 解析角色回复中的显式表情标记，并在显示前从正文中剥离。
import '../models/character_expression.dart';

const _markerNames = '(?:expression|emotion|表情)';
const _markerWords = ['expression', 'emotion', '表情'];

/// `[expression:joy]`、`[emotion: sad]`、`<expression>joy</expression>`。
final _marker = RegExp(
  '\\[\\s*$_markerNames\\s*[:：=]\\s*([^\\]\\r\\n]{1,40}?)\\s*\\]'
  '|<\\s*($_markerNames)\\s*>\\s*([^<\\r\\n]{1,40}?)\\s*<\\s*/\\s*\\2\\s*>',
  caseSensitive: false,
);

/// 标记独占一行时连同换行一起移除，避免留下空行。
final _markerLine = RegExp(
  '^[ \\t]*(?:${_marker.pattern})[ \\t]*(?:\\r?\\n|\$)',
  caseSensitive: false,
  multiLine: true,
);

/// 已写出开标签、尚未闭合的结尾，例如 `<expression>jo</expr`。
final _openAngleTail = RegExp(
  '<\\s*$_markerNames\\s*>[^<\\r\\n]{0,40}(?:<[^>\\r\\n]{0,16})?\$',
  caseSensitive: false,
);

final _spaceBeforeBreak = RegExp(r'[ \t]+(?=\r?\n)');
final _blankLines = RegExp(r'(\r?\n){3,}');

/// 回复中最后一个可识别的显式表情；没有时返回 null。
String? parseCharacterExpressionMarker(String text) {
  String? found;
  for (final match in _marker.allMatches(text)) {
    final raw = match[1] ?? match[3];
    if (raw == null) continue;
    final label = normalizeCharacterExpression(raw);
    if (label != null) found = label;
  }
  return found;
}

/// 去掉全部表情标记；[streaming] 时同时隐藏尚未写完的结尾标记。
String stripCharacterExpressionMarkers(String text, {bool streaming = false}) {
  var result = text;
  if (_marker.hasMatch(result)) {
    result = result
        .replaceAll(_markerLine, '')
        .replaceAll(_marker, '')
        .replaceAll(_spaceBeforeBreak, '')
        .replaceAll(_blankLines, '\n\n')
        .trim();
  }
  if (streaming) result = _withoutPartialMarker(result);
  return result;
}

/// 结尾处可能仍在生成的标记前缀，例如 `[expre`、`<expression>jo`。
String _withoutPartialMarker(String text) {
  final openTag = _openAngleTail.firstMatch(text);
  if (openTag != null) return text.substring(0, openTag.start).trimRight();
  final bracket = text.lastIndexOf('[');
  final angle = text.lastIndexOf('<');
  final open = bracket > angle ? bracket : angle;
  if (open < 0 || open < text.length - 64) return text;
  final tail = text.substring(open).toLowerCase().replaceAll(' ', '');
  if (tail.contains('\n')) return text;
  final partial = tail.startsWith('[')
      ? !tail.contains(']') && _isPartialBracket(tail.substring(1))
      : _isPartialAngle(tail.substring(1));
  return partial ? text.substring(0, open).trimRight() : text;
}

bool _isPartialBracket(String body) {
  for (final word in _markerWords) {
    if (word.startsWith(body)) return true;
    if (body.startsWith(word)) {
      final rest = body.substring(word.length);
      return rest.isEmpty ||
          rest.startsWith(':') ||
          rest.startsWith('：') ||
          rest.startsWith('=');
    }
  }
  return false;
}

bool _isPartialAngle(String body) =>
    body.isNotEmpty && _markerWords.any((word) => word.startsWith(body));