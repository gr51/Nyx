// 持久化并管理内置原生插件的默认启用与用户覆盖开关。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:nyx/core/storage/app_state_layout.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/services/builtin_native_plugin_catalog.dart';

/// 仅保存用户显式覆盖的内置插件开关，未覆盖项跟随目录的 defaultEnabled。
final class LocalBuiltinPluginPreferencesRepository {
  const LocalBuiltinPluginPreferencesRepository({
    this._documentsDirectory = getApplicationDocumentsDirectory,
  });

  final Future<Directory> Function() _documentsDirectory;
  static Future<void> _tail = Future<void>.value();

  Future<T> _serialized<T>(Future<T> Function() operation) {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    return () async {
      try {
        await previous;
        return await operation();
      } finally {
        done.complete();
      }
    }();
  }

  Future<Directory> _root() async {
    final documents = await _documentsDirectory();
    return Directory.fromUri(documents.uri.resolve('$appStateDirectoryName/'));
  }

  File _file(Directory root) =>
      File.fromUri(root.uri.resolve('builtin-plugin-overrides.json'));

  Future<Map<String, bool>> loadOverrides() => _serialized(() async {
    final file = _file(await _root());
    if (!await file.exists()) return const {};
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return const {};
      return {
        for (final entry in decoded.entries)
          if (entry.key is String && entry.value is bool)
            entry.key as String: entry.value as bool,
      };
    } catch (_) {
      return const {};
    }
  });

  Future<void> saveOverrides(Map<String, bool> overrides) =>
      _serialized(() async {
        final root = await _root();
        await root.create(recursive: true);
        final target = _file(root);
        final staging = await root.createTemp('.builtin-plugins-');
        try {
          final pending = _file(staging);
          await pending.writeAsString(jsonEncode(overrides), flush: true);
          await pending.rename(target.path);
        } finally {
          if (await staging.exists()) await staging.delete(recursive: true);
        }
      });
}

/// 持有内置原生插件的启用集合，并在开关变化时通知工坊与聊天宿主。
final class BuiltinPluginPreferencesController extends ChangeNotifier {
  BuiltinPluginPreferencesController({
    LocalBuiltinPluginPreferencesRepository? repository,
    BuiltinNativePluginCatalog? catalog,
  }) : _repository =
           repository ?? const LocalBuiltinPluginPreferencesRepository(),
       _catalog = catalog ?? BuiltinNativePluginCatalog() {
    _enabledIds = _catalog.defaultEnabledIds();
  }

  final LocalBuiltinPluginPreferencesRepository _repository;
  final BuiltinNativePluginCatalog _catalog;
  Map<String, bool> _overrides = const {};
  late Set<String> _enabledIds;
  bool _disposed = false;

  BuiltinNativePluginCatalog get catalog => _catalog;

  Set<String> get enabledIds => Set.unmodifiable(_enabledIds);

  bool isEnabled(String pluginId) => _enabledIds.contains(pluginId);

  Future<void> load() async {
    final loaded = await _repository.loadOverrides();
    if (_disposed) return;
    _overrides = Map.unmodifiable(loaded);
    _recompute();
    notifyListeners();
  }

  Future<void> setEnabled(String pluginId, bool enabled) async {
    final entry = _catalog.byId(pluginId);
    if (entry == null || _disposed) return;
    final next = Map<String, bool>.of(_overrides);
    if (enabled == entry.defaultEnabled) {
      next.remove(pluginId);
    } else {
      next[pluginId] = enabled;
    }
    _overrides = Map.unmodifiable(next);
    _recompute();
    notifyListeners();
    await _repository.saveOverrides(_overrides);
  }

  void _recompute() {
    _enabledIds = {
      for (final entry in _catalog.entries)
        if (_overrides[entry.id] ?? entry.defaultEnabled) entry.id,
    };
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
