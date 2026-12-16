// 将当前请求冻结的会话变量和共享变量映射到有限 EJS 与只读宏。
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/domain/services/macro_variable_resolver.dart';

import 'variable_address.dart';
import '../services/variable_macro_resolver.dart';
import 'variable_snapshot.dart';
import 'variable_values.dart';

final class ChatPromptVariables {
  ChatPromptVariables({
    required VariableSnapshot snapshot,
    required String sessionId,
    required String characterId,
    required MacroContext context,
  }) : macros = VariableMacroResolver.readOnly(
         snapshot: snapshot,
         chatId: sessionId,
         characterId: characterId,
       ),
       template = _template(
         context,
         chat: snapshot.values[VariableAddress.chat(sessionId)]?.entries,
         global: snapshot.values[VariableAddress.global()]?.entries,
         character: snapshot.values[VariableAddress.character(characterId)]?.entries,
       );

  final MacroVariableResolver macros;
  final Map<String, Object?> template;

  static Map<String, Object?> _template(
    MacroContext context, {
    Map<String, Object?>? chat,
    Map<String, Object?>? global,
    Map<String, Object?>? character,
  }) {
    final result = <String, Object?>{
      'char': context.charName,
      'user': context.userName,
      'persona': context.values[MacroValue.persona] ?? '',
      'description': context.values[MacroValue.description] ?? '',
      'personality': context.values[MacroValue.personality] ?? '',
      'scenario': context.values[MacroValue.scenario] ?? '',
    };

    bool allowed(String key) =>
        key.isNotEmpty &&
        key.length <= VariableValues.maxKeyLength &&
        !key.startsWith(r'$') &&
        !_control.hasMatch(key) &&
        !const {'__proto__', 'constructor', 'prototype'}.contains(key);

    void add(String path, Object? value) {
      if (path.length > VariableValues.maxKeyLength) return;
      if (value is Map<String, Object?>) {
        // Literal dotted keys keep precedence over projected nested paths.
        for (final entry in value.entries) {
          if (allowed(entry.key) &&
              entry.value is! Map<String, Object?> &&
              entry.value is! List<Object?>) {
            add('$path.${entry.key}', entry.value);
          }
        }
        for (final entry in value.entries) {
          if (allowed(entry.key) &&
              (entry.value is Map<String, Object?> || entry.value is List<Object?>)) {
            add('$path.${entry.key}', entry.value);
          }
        }
      } else if (value is List<Object?>) {
        for (final (index, item) in value.indexed) {
          add('$path.$index', item);
        }
      } else {
        result.putIfAbsent(path, () => value);
      }
    }

    // Explicit scope keys cannot be shadowed by a chat variable named e.g.
    // `global.flag`. Plain scalar names are only built-ins or chat variables.
    if (chat != null) add('chat', chat);
    if (global != null) add('global', global);
    if (character != null) add('character', character);
    if (chat != null) {
      for (final entry in chat.entries) {
        if (allowed(entry.key) && !entry.key.contains('.') &&
            entry.value is! Map<String, Object?> && entry.value is! List<Object?>) {
          add(entry.key, entry.value);
        }
      }
    }
    return Map.unmodifiable(result);
  }

  static final _control = RegExp(r'[\x00-\x1f\x7f]');
}
