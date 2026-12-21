// 在单次提示词装配内求值变量赋值与累加宏，不修改会话、角色或共享变量存储。
import 'dart:convert';

import 'macro_variable_resolver.dart';

/// Each request assembly owns a fresh overlay. Rebuilding a budget candidate
/// therefore neither repeats persisted writes nor inherits a previous candidate.
final class PromptMacroVariableResolver implements MacroVariableResolver {
  PromptMacroVariableResolver(this._base);

  final MacroVariableResolver? _base;
  final _local = <String, String>{};
  final _global = <String, String>{};
  var _bytes = 0;

  static const _maxKeys = 256;
  static const _maxKeyLength = 256;
  static const _maxValueLength = 64 * 1024;
  static const _maxBytes = 256 * 1024;
  static final _control = RegExp(r'[\x00-\x1f\x7f]');

  @override
  String? resolve(String name, List<String> arguments) {
    if (arguments.length != variableMacroArgumentCounts[name]) return null;
    final key = arguments.first.trim();
    if (key.isEmpty ||
        key.length > _maxKeyLength ||
        _control.hasMatch(key) ||
        const {'__proto__', 'constructor', 'prototype'}.contains(key)) {
      return null;
    }
    final global = switch (name) {
      'getglobalvar' ||
      'setglobalvar' ||
      'addglobalvar' ||
      'incglobalvar' ||
      'decglobalvar' => true,
      _ => false,
    };
    final values = global ? _global : _local;
    String current() =>
        values[key] ??
        _base?.resolve(global ? 'getglobalvar' : 'getvar', [key]) ??
        '';
    switch (name) {
      case 'getvar':
      case 'getglobalvar':
        return current();
      case 'get_chat_variable':
      case 'get_global_variable':
        // The base still owns scope access, metadata filtering and path reads.
        // Only plain keys share the literal-key overlay; never alias paths.
        final persisted = _base?.resolve(name, arguments);
        if (persisted == null ||
            key.startsWith(r'$') ||
            key.contains(RegExp(r'[.\[\]\\]'))) {
          return persisted;
        }
        return (name == 'get_global_variable' ? _global : _local)[key] ??
            persisted;
      case 'setvar':
      case 'setglobalvar':
        return _set(values, key, arguments[1]) ? '' : null;
      case 'addvar':
      case 'addglobalvar':
        final result = _add(current(), arguments[1]);
        return result != null && _set(values, key, result) ? '' : null;
      case 'incvar':
      case 'incglobalvar':
      case 'decvar':
      case 'decglobalvar':
        final before = _number(current());
        if (before == null) return null;
        final result = before + (name.startsWith('inc') ? 1 : -1);
        if (!result.isFinite) return null;
        final text = _formatNumber(result);
        return _set(values, key, text) ? text : null;
      default:
        // Structured character/message reads retain the supplied read surface.
        return _base?.resolve(name, arguments);
    }
  }

  bool _set(Map<String, String> values, String key, String value) {
    if (value.length > _maxValueLength) return false;
    if (!values.containsKey(key) &&
        _local.length + _global.length >= _maxKeys) {
      return false;
    }
    final previous = values[key];
    final added =
        utf8.encode(value).length +
        (previous == null ? utf8.encode(key).length : 0);
    final removed = previous == null ? 0 : utf8.encode(previous).length;
    final nextBytes = _bytes + added - removed;
    if (nextBytes > _maxBytes) return false;
    values[key] = value;
    _bytes = nextBytes;
    return true;
  }

  static String? _add(String current, String increment) {
    // Tavern's add macro appends to JSON arrays, adds finite numbers, and
    // otherwise concatenates strings. It produces no prompt text itself.
    if (current.trimLeft().startsWith('[')) {
      try {
        final parsed = jsonDecode(current);
        if (parsed is List) return jsonEncode([...parsed, increment]);
      } on FormatException {
        // A non-JSON string beginning with '[' is ordinary text.
      }
    }
    final before = _number(current);
    final delta = _number(increment);
    if (before == null || delta == null) return '$current$increment';
    final result = before + delta;
    return result.isFinite ? _formatNumber(result) : null;
  }

  static double? _number(String text) {
    final clean = text.trim();
    if (clean.isEmpty) return 0;
    // Match the store's IEEE-754 arithmetic instead of overflowing native ints.
    final value = num.tryParse(clean)?.toDouble();
    return value != null && value.isFinite ? value : null;
  }

  // Convert only safe integral values; larger finite doubles keep their value.
  static String _formatNumber(double value) =>
      value.abs() <= 0x1fffffffffffff && value == value.truncateToDouble()
      ? value.toInt().toString()
      : value.toString();

  @override
  String toString() => 'PromptMacroVariableResolver(<redacted>)';
}
