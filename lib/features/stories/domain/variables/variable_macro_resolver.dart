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
    required VariableStore store,
    required String chatId,
    VariableAddress? message,
    bool allowWrites = false,
  }) : _store = store,
       _snapshot = null,
       chat = VariableAddress.chat(chatId),
       message = _checkedMessage(chatId, message),
       allowWrites = allowWrites;

  /// Prompt and trusted read surfaces have no writer or optimistic state.
  VariableMacroResolver.readOnly({
    required VariableSnapshot snapshot,
    required String chatId,
    VariableAddress? message,
  }) : _store = null,
       _snapshot = snapshot,
       chat = VariableAddress.chat(chatId),
       message = _checkedMessage(chatId, message),
       allowWrites = false;

  final VariableStore? _store;
  final VariableSnapshot? _snapshot;
  final VariableAddress chat;
  final VariableAddress? message;
  final bool allowWrites;

  static VariableAddress? _checkedMessage(String chatId, VariableAddress? target) {
    if (target != null &&
        (target.scope != VariableScope.message || target.ownerId != chatId)) {
      throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
    }
    return target;
  }

  Map<String, Object?> _values(VariableAddress address) =>
      _store?.values(address) ?? _snapshot?.values[address]?.entries ?? const {};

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
    try {
      VariableValues.checkKey(key);
    } on ChatSessionFailure {
      if (_snapshot != null) return null;
      rethrow;
    }
    switch (name) {
      case 'getvar':
        return _readScalar(chat, key);
      case 'getglobalvar':
        return _readScalar(VariableAddress.global(), key);
      case 'setvar':
      case 'setglobalvar':
        if (!allowWrites) return null;
        final address = name == 'setvar' ? chat : VariableAddress.global();
        return _store!.set(address, key, arguments[1]) ? '' : null;
      case 'incvar':
      case 'decvar':
      case 'incglobalvar':
      case 'decglobalvar':
        if (!allowWrites) return null;
        final address = name.endsWith('globalvar')
            ? VariableAddress.global()
            : chat;
        final delta = name.startsWith('inc') ? 1 : -1;
        return _store!.adjust(address, key, delta)
            ? _format(_values(address)[key])
            : null;
      case 'get_message_variable':
        final target = message;
        if (target == null) return null;
        final value = VariableStore.valueAtPath(
          _values(target), key, hideMetadata: true,
        );
        return _format(_withoutMetadata(value));
      default:
        return null;
    }
  }

  String? _readScalar(VariableAddress address, String key) {
    final snapshot = _snapshot;
    if (snapshot != null && !snapshot.values.containsKey(address)) return null;
    return _format(_values(address)[key]);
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
