// 有界合并 OpenAI 工具调用分片，并在完成时校验可供插件读取的函数调用结构。
import 'dart:convert';

import '../../domain/models/chat_failure.dart';

final class ChatToolCallAccumulator {
  ChatToolCallAccumulator({required this.maxBytes});
  final int maxBytes;
  final _calls = <int, Map<String, Object?>>{};
  int _bytes = 0;
  bool get isNotEmpty => _calls.isNotEmpty;

  void add(Object? value, {required bool streaming}) {
    if (value is! List) _invalid();
    for (var i = 0; i < value.length; i++) {
      final part = value[i];
      if (part is! Map<String, Object?>) _invalid();
      final data = part;
      final index = streaming ? data['index'] : i;
      if (index is! int || index < 0 || index >= 64) _invalid();
      final call = _calls.putIfAbsent(
        index,
        () => {
          'id': '',
          'type': 'function',
          'function': <String, Object?>{'name': '', 'arguments': ''},
        },
      );
      if (data['type'] != null && data['type'] != 'function') _invalid();
      _append(call, 'id', data['id']);
      final function = data['function'];
      if (function != null) {
        if (function is! Map<String, Object?>) _invalid();
        final target = call['function'] as Map<String, Object?>;
        _append(target, 'name', (function as Map)['name']);
        _append(target, 'arguments', function['arguments']);
      }
    }
  }

  void _append(Map<String, Object?> target, String key, Object? value) {
    if (value == null) return;
    if (value is! String) _invalid();
    final text = value;
    _bytes += utf8.encode(text).length;
    if (_bytes > maxBytes) {
      throw const ChatFailure(ChatFailureKind.responseTooLarge);
    }
    target[key] = (target[key] as String) + text;
  }

  List<Map<String, Object?>> finish() {
    final ids = <String>{};
    final indexes = _calls.keys.toList()..sort();
    return List.unmodifiable([
      for (final index in indexes) _finishCall(_calls[index]!, ids),
    ]);
  }

  Map<String, Object?> _finishCall(Map<String, Object?> call, Set<String> ids) {
    final id = call['id'] as String;
    final function = call['function'] as Map<String, Object?>;
    final name = function['name'] as String;
    if (id.isEmpty ||
        id.length > 256 ||
        !ids.add(id) ||
        !RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(name)) {
      _invalid();
    }
    return Map.unmodifiable({
      ...call,
      'function': Map<String, Object?>.unmodifiable(function),
    });
  }

  Never _invalid() => throw const ChatFailure(ChatFailureKind.invalidResponse);
}
