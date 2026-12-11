// 将卡片源码折叠为阅读提示，并清理会话列表中的常见元标记；不改存储原文。
import 'package:nyx/core/platform/script_sandbox/sandbox_failure.dart';
import 'package:nyx/core/platform/script_sandbox/frontend_document_detector.dart';

import '../../domain/services/reply_variable_projection.dart';

const embeddedCardText = '内嵌卡片 · 可在消息菜单查看原文';

final _documentStart = RegExp(
  r'^\s*(?:<!doctype\s+html\b[^>]{0,512}>\s*)?<html(?:\s[^<>]{0,512})?>',
  caseSensitive: false,
);
final _documentEnd = RegExp(r'</html\s*>\s*$', caseSensitive: false);
final _fence = RegExp(
  r'^[ \t]{0,3}(`{3,}|~{3,})([^\r\n]*)\r?$',
  multiLine: true,
);

bool _isDocument(String source, int start, int end) {
  const edge = 1024;
  final firstEnd = start + edge < end ? start + edge : end;
  final lastStart = end - edge > start ? end - edge : start;
  return _documentStart.hasMatch(source.substring(start, firstEnd)) &&
      _documentEnd.hasMatch(source.substring(lastStart, end));
}

final _cardMarkup = RegExp(
  r'<(?:script|style|body)\b|<(?:div|section|article)\b[^>]*\sstyle\s*=',
  caseSensitive: false,
);

bool _isCardBlock(String source, int start, int end, bool explicitHtml) {
  if (_isDocument(source, start, end)) return true;
  // 纯 HTML 示例仍是可读代码；只有带脚本或明确布局的片段才折叠。
  if (end - start > compatibilityMaxMessageBytes) return false;
  final candidate = source.substring(start, end);
  if (!_cardMarkup.hasMatch(candidate)) return false;
  try {
    return detectFrontendDocument(
          explicitHtml ? '```html\n$candidate\n```' : candidate,
          extractFromMessage: true,
        ) !=
        null;
  } on SandboxException {
    return false;
  }
}

Iterable<({int start, int end})> _cardFences(
  String source, {
  bool truncated = false,
}) sync* {
  RegExpMatch? opening;
  for (final match in _fence.allMatches(source)) {
    final mark = match[1]!;
    final info = match[2]!.trim();
    if (opening == null) {
      if (mark[0] != '`' || !info.contains('`')) opening = match;
      continue;
    }
    final openingMark = opening[1]!;
    if (mark[0] != openingMark[0] ||
        mark.length < openingMark.length ||
        info.isNotEmpty) {
      continue;
    }
    final language = opening[2]!.trim().toLowerCase();
    if ((language.isEmpty || language == 'html') &&
        _isCardBlock(source, opening.end, match.start, language == 'html')) {
      yield (start: opening.start, end: match.end);
    }
    opening = null;
  }
  if (truncated && opening != null) {
    final language = opening[2]!.trim().toLowerCase();
    final prefix = source.substring(opening.end);
    if ((language.isEmpty || language == 'html') &&
        (_documentStart.hasMatch(prefix) ||
            (language == 'html' &&
                prefix.trimLeft().startsWith('<') &&
                _cardMarkup.hasMatch(prefix)))) {
      yield (start: opening.start, end: source.length);
    }
  }
}

/// 折叠完整 HTML 与明确的卡片片段，不改变围栏外正文及原始消息。
String readableInlineCardText(String source) {
  final stripped = _readableCharacterCardText(source, '');
  // 裸 HTML 片段（例如正则输出的 `<div style=...><details>...</details></div><style>...</style>`）
  // 整条消息已由前端沙箱 WebView 渲染时，不再在上方重复渲染一份 Flutter 文本。
  if (stripped == source &&
      source.contains('<') &&
      !source.contains('```') &&
      !source.contains('~~~')) {
    try {
      if (detectFrontendDocuments(source, extractFromMessage: true)
          .isNotEmpty) {
        return '';
      }
    } on SandboxException {
      // 超限消息保留原文。
    }
  }
  return stripped
      .replaceAll(_comment, '')
      .replaceAll(_control, '')
      .replaceAll(_markers, '')
      .trim();
}

final _duplicateEmbeddedCard = RegExp(
  '${RegExp.escape(embeddedCardText)}(?:\\s+${RegExp.escape(embeddedCardText)})+',
);

({String text, bool hasCard}) readableCharacterCardPreview(String source) {
  final collapsed = _readableCharacterCardText(source, embeddedCardText);
  return (
    text: collapsed
        .replaceAll(_comment, '')
        .replaceAll(_control, '')
        .replaceAll(_markers, '')
        .replaceAll(_duplicateEmbeddedCard, embeddedCardText)
        .trim(),
    hasCard: collapsed != source,
  );
}

String readableCharacterCardText(String source) =>
    readableCharacterCardPreview(source).text;

String _readableCharacterCardText(String source, String replacement) {
  if (!source.contains('<')) return source;
  if (_isDocument(source, 0, source.length)) return replacement;
  if (!source.contains('```') && !source.contains('~~~')) return source;
  var copied = 0;
  final output = StringBuffer();
  for (final block in _cardFences(source)) {
    output
      ..write(source.substring(copied, block.start))
      ..write(replacement);
    copied = block.end;
  }
  if (copied == 0) return source;
  output.write(source.substring(copied));
  final result = output.toString();
  // 某些角色用 Gui 标签包住整个开场卡片，不把这对包装标签投影进正文。
  final wrapped = RegExp(
    r'^\s*<Gui>\s*([\s\S]*?)\s*</Gui>\s*$',
    caseSensitive: false,
  ).firstMatch(result);
  return wrapped?[1] == replacement ? replacement : result;
}

final _control = RegExp(
  r'<character_init\b[^>]*>[\s\S]*?(?:</character_init\s*>|$)',
  caseSensitive: false,
);
final _markers = RegExp(
  r'</?(?:content|daqian_gateway|start|sum|StatusPlaceHolderImpl|Gui)\b[^>\r\n]{0,160}>',
  caseSensitive: false,
);
final _heading = RegExp(r'^[ \t]*#{1,6}[ \t]+', multiLine: true);
final _comment = RegExp(r'<!--[\s\S]*?(?:-->|$)');
final _emphasis = RegExp(r'(\*{1,3})([^*\r\n]+)\1');
final _space = RegExp(r'\s+');

/// 仅扫列表摘要的前缀；不会为整个长会话解析 Markdown 或构建 DOM。
String readableChatHistoryPreview(String source, {String? sessionId}) {
  if (source.isEmpty) return '';
  final truncated = source.length > 4096;
  final prefix = truncated ? source.substring(0, 4096) : source;
  final cleaned = ReplyVariableProjection.stripDirectives(
    prefix.replaceAll(_comment, ' ').replaceAll(_control, ' '),
    sessionId: sessionId,
  );
  if (_documentStart.hasMatch(cleaned)) return '内嵌卡片';
  final block = _cardFences(cleaned, truncated: truncated).firstOrNull;
  // 摘要在首个卡片处止步；卡片后的剧情仍保留在聊天正文里。
  final readable = block == null
      ? cleaned
      : '${cleaned.substring(0, block.start)} 内嵌卡片';
  return readable
      .replaceAll(_markers, ' ')
      .replaceAll(_heading, '')
      .replaceAllMapped(_emphasis, (match) => match[2]!)
      .replaceAll(_space, ' ')
      .trim();
}
