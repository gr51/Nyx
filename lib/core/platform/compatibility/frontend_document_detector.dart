// 从有界消息中识别完整 HTML 或显式围栏片段，交给既有离线渲染器。
import 'dart:convert';

import 'compatibility_failure.dart';

const compatibilityMaxMessageBytes = 256 * 1024;

/// 保留首个完整文档；没有整页时，也接受标为 html 的已闭合可见片段。
/// 裸内联 HTML、未闭合围栏、URL 和单独脚本继续作为普通正文。
String? detectFrontendDocument(String message) {
  if (message.length > compatibilityMaxMessageBytes ||
      utf8.encode(message).length > compatibilityMaxMessageBytes) {
    throw const CompatibilityException(CompatibilityIssue.inputTooLarge);
  }
  final source = message.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (_complete(source)) {
    return source.trim();
  }
  // 只扫描行边界围栏，不把正文中的内联 HTML 或嵌套标记当作文档。
  final lines = const LineSplitter().convert(source);
  String? fence;
  String? fragment;
  var start = 0;
  var eligible = false;
  var explicitHtml = false;
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index].trim();
    if (fence == null) {
      final opening = RegExp(r'^(`{3,}|~{3,})([A-Za-z0-9_-]*)$')
          .firstMatch(line);
      if (opening != null) {
        fence = opening[1]!;
        final language = opening[2]!.toLowerCase();
        explicitHtml = language == 'html';
        eligible = language.isEmpty || explicitHtml;
        start = index + 1;
      }
    } else if (line.length >= fence.length &&
        line.split('').every((character) => character == fence![0])) {
      if (eligible) {
        final candidate = lines.sublist(start, index).join('\n');
        if (_complete(candidate)) {
          return candidate.trim();
        }
        if (explicitHtml) fragment ??= _wrapFragment(candidate);
      }
      fence = null;
    }
  }
  return fragment;
}

final _visibleFragmentTag = RegExp(
  r'<(?:a|article|aside|blockquote|button|canvas|details|div|figure|footer|'
  r'form|h[1-6]|header|hr|img|input|label|li|main|nav|ol|p|picture|pre|'
  r'section|select|span|summary|svg|table|textarea|ul|video)(?=[\s/>])',
  caseSensitive: false,
);

String? _wrapFragment(String candidate) {
  final source = candidate.trim();
  if (!source.startsWith('<') || !_visibleFragmentTag.hasMatch(source)) {
    return null;
  }
  // 这里只补文档壳；脚本、导航和资源策略仍由同一个 Android 沙箱执行。
  final document = '<!doctype html><html><head><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width, initial-scale=1">'
      '</head><body>$source</body></html>';
  return utf8.encode(document).length <= compatibilityMaxMessageBytes
      ? document
      : null;
}

bool _complete(String candidate) {
  final source = candidate.trim();
  return RegExp(
        r'^(?:<!doctype\s+html\s*>\s*)?<html(?:\s[^<>]*)?>',
        caseSensitive: false,
      ).hasMatch(source) &&
      RegExp(r'</html\s*>$', caseSensitive: false).hasMatch(source) &&
      RegExp(r'<(?:head|body)(?:\s[^<>]*)?>', caseSensitive: false)
          .hasMatch(source);
}
