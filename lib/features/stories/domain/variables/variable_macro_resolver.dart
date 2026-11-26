// 将常用变量宏绑定到固定聊天和消息 swipe，同步读取并显式控制宏写入权限。
import 'dart:convert';

import 'package:nyx/domain/services/macro_variable_resolver.dart';

import '../models/chat_session_failure.dart';
import 'variable_address.dart';
import 'variable_store.dart';
import 'variable_values.dart';

/// Bind one resolver per expansion target. Display/preview callers keep the
/// default read-only mode; only an intentional write pass enables allowWrites.
/// This never implicitly chooses the newest message or another swipe.
final class VariableMacroResolver implements MacroVariableResolver {
  VariableMacroResolver({
    required this.store,
    required String chatId,
    this.message,
    this.allowWrites = false,
  }) : chat = VariableAddress.chat(chatId) {
    final target = message;
    if (target != null &&
        (target.scope != VariableScope.message || target.ownerId != chatId)) {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }
  }

  final VariableStore store;
  final VariableAddress chat;
  final VariableAddress? message;
  final bool allowWrites;

  static const _argumentCounts = {
    'getvar': 1,
    'setvar': 2,
    'getglobalvar': 1,
    'setglobalvar': 2,
    'incvar': 1,
    'decvar': 1,
    'incglobalvar': 1,
    'decglobalvar': 1,
    'get_message_variable': 1,
  };

  @override
  String? resolve(String name, List<String> arguments) {
    if (arguments.length != _argumentCounts[name]) {
      return null;
    }
    final key = arguments.first.trim();
    if (key.isEmpty) {
      return null;
    }
    VariableValues.checkKey(key);
    switch (name) {
      case 'getvar':
        return _format(store.get(chat, key));
      case 'getglobalvar':
        return _format(store.get(VariableAddress.global(), key));
      case 'setvar':
      case 'setglobalvar':
        if (!allowWrites) {
          return null;
        }
        final address = name == 'setvar' ? chat : VariableAddress.global();
        return store.set(address, key, arguments[1]) ? '' : null;
      case 'incvar':
      case 'decvar':
      case 'incglobalvar':
      case 'decglobalvar':
        if (!allowWrites) {
          return null;
        }
        final address = name.endsWith('globalvar')
            ? VariableAddress.global()
            : chat;
        final delta = name.startsWith('inc') ? 1 : -1;
        return store.adjust(address, key, delta)
            ? _format(store.get(address, key))
            : null;
      case 'get_message_variable':
        final target = message;
        if (target == null) {
          return null;
        }
        final value = store.valueAt(target, key, hideMetadata: true);
        return _format(_withoutMetadata(value));
      default:
        return null;
    }
  }

  static Object? _withoutMetadata(Object? value) {
    if (value is Map<String, Object?>) {
      return {
        for (final MapEntry(key: key, value: child) in value.entries)
          if (!key.startsWith(r'$')) key: _withoutMetadata(child),
      };
    }
    if (value is List<Object?>) {
      return [for (final child in value) _withoutMetadata(child)];
    }
    return value;
  }

  static String _format(Object? value) => switch (value) {
    null => '',
    String text => text,
    _ => jsonEncode(value),
  };

  @override
  String toString() => 'VariableMacroResolver(<redacted>)';
}
