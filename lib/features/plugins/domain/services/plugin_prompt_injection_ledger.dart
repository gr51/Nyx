// 统一管理原生插件的会话提示片段、准入额度与一次性消费。
import 'dart:convert';

import '../repositories/plugin_session_state_repository.dart';
import 'nyx_plugin_sdk.dart';

/// SDK 与会话宿主读取同一份运行态提示词账本。
abstract interface class NyxPluginPromptLedgerPorts {
  PluginPromptInjectionLedger get promptInjectionLedger;
}

final class PluginPromptInjectionLedger {
  PluginPromptInjectionLedger({required this._sessionId});

  static const maxContributions = 128;
  static const maxBytes = 256 * 1024;

  final String _sessionId;
  // 两个命名空间独立排序，共享会话额度；同键的两种片段可以并存。
  final _structured =
      Map<
        NyxPluginAccess,
        Map<String, _PromptEntry<NyxPromptInjection>>
      >.identity();
  final _legacy =
      Map<NyxPluginAccess, Map<String, _PromptEntry<String>>>.identity();

  void inject(NyxPluginAccess access, NyxPromptInjection injection) {
    _requireCurrent(access);
    final key = injection.key;
    final bytes = _measure(key, injection.content);
    _checkBudget(bytes, replacing: _structured[access]?[key]?.bytes);
    // 每次注册创建新身份，旧生成快照不能消费同键的新注册。
    _structured.putIfAbsent(access, () => {})[key] = (
      value: NyxPromptInjection(
        key: key,
        content: injection.content,
        role: injection.role,
        position: injection.position,
        depth: injection.depth,
        order: injection.order,
        ephemeral: injection.ephemeral,
        sourcePluginId: access.pluginId,
      ),
      bytes: bytes,
    );
  }

  bool uninject(NyxPluginAccess access, String key) {
    _requireCurrent(access);
    return _remove(_structured, access, key);
  }

  List<NyxPromptInjection> listInjections(NyxPluginAccess access) {
    _requireCurrent(access);
    final registered = _structured[access]?.values;
    if (registered == null) return const [];
    final values = registered.map((entry) => entry.value).toList()
      ..sort((a, b) {
        final order = a.order.compareTo(b.order);
        return order == 0 ? a.key.compareTo(b.key) : order;
      });
    return List.unmodifiable(values);
  }

  List<NyxPromptInjection> activeInjections({bool includeEphemeral = true}) =>
      List.unmodifiable([
        for (final entry in _structured.entries)
          if (entry.key.isCurrent)
            for (final item in entry.value.values)
              if (includeEphemeral || !item.value.ephemeral) item.value,
      ]);

  /// 生成成功后移除实际使用的一次性注册，并同步归还其额度。
  bool consumeEphemeral(Iterable<NyxPromptInjection> used) {
    final accepted = Set<NyxPromptInjection>.identity()
      ..addAll(used.where((item) => item.ephemeral));
    if (accepted.isEmpty) return false;
    var changed = false;
    _structured.removeWhere((access, entries) {
      if (!access.isCurrent) return false;
      entries.removeWhere((_, item) {
        if (!accepted.contains(item.value)) return false;
        changed = true;
        return true;
      });
      return entries.isEmpty;
    });
    return changed;
  }

  String? readLegacy(NyxPluginAccess access, String key) {
    _requireCurrent(access);
    return _legacy[access]?[key]?.value;
  }

  bool setLegacy(NyxPluginAccess access, String key, String? text) {
    _requireCurrent(access);
    if (text == null) return _remove(_legacy, access, key);
    final previous = _legacy[access]?[key];
    if (previous?.value == text) return false;
    final bytes = _measure(key, text);
    _checkBudget(bytes, replacing: previous?.bytes);
    _legacy.putIfAbsent(access, () => {})[key] = (value: text, bytes: bytes);
    return true;
  }

  List<String> activeLegacy() => List.unmodifiable([
    for (final entry in _legacy.entries)
      if (entry.key.isCurrent)
        for (final item in entry.value.values) item.value,
  ]);

  bool revoke(NyxPluginAccess access) {
    final structured = _structured.remove(access);
    final legacy = _legacy.remove(access);
    return structured != null || legacy != null;
  }

  bool clear() {
    final changed = _structured.isNotEmpty || _legacy.isNotEmpty;
    _structured.clear();
    _legacy.clear();
    return changed;
  }

  bool _remove<T>(
    Map<NyxPluginAccess, Map<String, _PromptEntry<T>>> entries,
    NyxPluginAccess access,
    String key,
  ) {
    final prompts = entries[access];
    if (prompts == null || prompts.remove(key) == null) return false;
    if (prompts.isEmpty) entries.remove(access);
    return true;
  }

  void _requireCurrent(NyxPluginAccess access) {
    if (!access.isCurrent || access.sessionId != _sessionId) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
  }

  int _measure(String key, String text) {
    if (key.length + text.length > maxBytes) {
      throw const FormatException('插件提示片段超出预算');
    }
    return utf8.encode(key).length + utf8.encode(text).length;
  }

  void _checkBudget(int bytes, {required int? replacing}) {
    var count = replacing == null ? 1 : 0;
    var totalBytes = bytes - (replacing ?? 0);
    for (final entry in _structured.entries) {
      if (!entry.key.isCurrent) continue;
      count += entry.value.length;
      for (final item in entry.value.values) {
        totalBytes += item.bytes;
      }
    }
    for (final entry in _legacy.entries) {
      if (!entry.key.isCurrent) continue;
      count += entry.value.length;
      for (final item in entry.value.values) {
        totalBytes += item.bytes;
      }
    }
    if (count > maxContributions || totalBytes > maxBytes) {
      throw const FormatException('插件提示片段超出预算');
    }
  }
}

typedef _PromptEntry<T> = ({T value, int bytes});
