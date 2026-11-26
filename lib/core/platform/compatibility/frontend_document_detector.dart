// 从有界消息或 Markdown 代码围栏中识别完整 HTML 文档，不执行或净化内容。
import 'dart:convert';

import 'compatibility_failure.dart';

const compatibilityMaxMessageBytes = 256 * 1024;

/// 仅识别完整 html 根文档；片段、URL 和单独 script 均不作为前端。
/// 返回首个完整文档；未命中返回 null，超限抛 inputTooLarge。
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
  var start = 0;
  var eligible = false;
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index].trim();
    if (fence == null) {
      final opening = RegExp(r'^(`{3,}|~{3,})([A-Za-z0-9_-]*)$')
          .firstMatch(line);
      if (opening != null) {
        fence = opening[1]!;
        final language = opening[2]!.toLowerCase();
        eligible = language.isEmpty || language == 'html';
        start = index + 1;
      }
    } else if (line.length >= fence.length &&
        line.split('').every((character) => character == fence![0])) {
      if (eligible) {
        final candidate = lines.sublist(start, index).join('\n');
        if (_complete(candidate)) {
          return candidate.trim();
        }
      }
      fence = null;
    }
  }
  return null;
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
