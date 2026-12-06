// 持久化并管理随应用提供的原生插件安装与启用状态。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:nyx/core/storage/app_state_layout.dart';
import 'package:path_provider/path_provider.dart';

/// 仅保存用户显式覆盖的插件开关，未覆盖项跟随目录的 defaultEnabled。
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

  File _installedFile(Directory root) =>
      File.fromUri(root.uri.resolve('builtin-plugin-installed.json'));

  Future<Set<String>?> loadInstalled() => _serialized(() async {
    final file = _installedFile(await _root());
    if (!await file.exists()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return const {};
      return {
        for (final value in decoded)
          if (value is String) value,
      };
    } catch (_) {
      return const {};
    }
  });

  Future<void> saveInstalled(Set<String> ids) => _serialized(() async {
    final root = await _root();
    await root.create(recursive: true);
    final target = _installedFile(root);
    final staging = await root.createTemp('.builtin-installed-');
    try {
      final pending = _installedFile(staging);
      await pending.writeAsString(
        jsonEncode(ids.toList()..sort()),
        flush: true,
      );
      await pending.rename(target.path);
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  });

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
