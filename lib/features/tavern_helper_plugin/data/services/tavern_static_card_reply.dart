// 只识别离线卡片约定的完整回复调用，由聊天宿主负责确认与发送。
const _windowPrefix = r'(?:(?:window\.)?parent\.|window\.)?';
const _literal = r'''(['"`])([^\\\r\n]*?)\1''';
final _slashCall = RegExp(
  '^${_windowPrefix}triggerSlash\\(\\s*$_literal\\s*\\)\\s*;?\$',
);
final _generateCall = RegExp(
  '^${_windowPrefix}TavernHelper\\.generate\\(\\s*\\{\\s*user_input\\s*:'
  '\\s*$_literal\\s*\\}\\s*\\)\\s*;?\$',
);
final _sendAndTrigger = RegExp(r'^/send[ \t]+([^|]+?)\s*\|\s*/trigger\s*$');
final _slashArgument = RegExp(r'^\w+=');

String? resolveTavernStaticCardReply(String source) {
  final handler = source.trim();
  final slash = _readLiteral(_slashCall.firstMatch(handler));
  if (slash != null) {
    final reply = _sendAndTrigger.firstMatch(slash.trim())?.group(1);
    return reply != null && !_slashArgument.hasMatch(reply) ? reply : null;
  }
  return _readLiteral(_generateCall.firstMatch(handler));
}

String? _readLiteral(RegExpMatch? match) {
  if (match == null) return null;
  final quote = match.group(1)!;
  final value = match.group(2)!;
  if (value.contains(quote) || (quote == '`' && value.contains(r'${'))) {
    return null;
  }
  return value;
}
