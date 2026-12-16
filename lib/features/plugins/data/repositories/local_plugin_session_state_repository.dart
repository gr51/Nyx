// 按目标文件串行异步读写插件会话状态，在提交原子替换前复核内容和租约。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/repositories/plugin_session_state_repository.dart';
import '../services/bundled_plugin_state_migration.dart';
import '../services/plugin_session_state_codec.dart';

final class LocalPluginSessionStateRepository
    implements
        PluginSessionStateRepository,
        PluginSessionStateMergeMissing,
        PluginSessionStateBatchRead {
  LocalPluginSessionStateRepository({
    Future<Directory> Function()? directoryProvider,
    this._beforePublish,
  }) : _directoryProvider =
           directoryProvider ?? getApplicationDocumentsDirectory;
  final Future<Directory> Function() _directoryProvider;
  final Future<void> Function()? _beforePublish;
  static final _queues = <String, Future<void>>{};
  static final _pendingOperations = <Future<void>>{};
  static final _generations = <String, _PluginStateGeneration>{};
  static const _maxGenerations = 256;
  static int _sequence = 0;
  static const directoryName = 'plugin-session-state-v1';

  /// 停止新增操作后调用；目录解析、排队、发布及失败清理都纳入排空。
  static Future<void> drainWrites() async {
    while (_pendingOperations.isNotEmpty) {
      await Future.wait(_pendingOperations.toList());
    }
    // 恢复可能换入同字节快照，排空后也不允许沿用恢复前的代际。
    _generations.clear();
    clearBundledPluginStateMigrationCache();
  }

  Future<Directory> _root({required bool create}) async {
    final documents = await _directoryProvider();
    await _directoryAsync(documents);
    final canonical = Directory(await documents.resolveSymbolicLinks());
    // 保留无尾斜线的实体路径；Windows 对“文件名/”会返回不存在，可能误判根目录空缺。
    final root = Directory.fromUri(canonical.uri.resolve(directoryName));
    final type = await FileSystemEntity.type(root.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      await _requireAbsent(canonical, root.path);
      if (!create) return root;
      await root.create(recursive: true);
    }
    await _directoryAsync(root);
    return root;
  }

  String _name(PluginStateScope scope) =>
      '${sha256.convert(utf8.encode('${scope.sessionId}\n${scope.pluginId}\n${scope.digest}'))}.json';

  Future<T> _run<T>(
    PluginStateScope scope,
    bool create,
    Future<T> Function(Directory?, String, String) operation,
  ) async {
    // 先登记再等待目录提供者；排空必须覆盖尚未获得路径的操作。
    final settled = Completer<void>();
    _pendingOperations.add(settled.future);
    try {
      final root = await _root(create: create);
      final name = _name(scope);
      final path = File.fromUri(root.uri.resolve(name)).path;
      final key = Platform.isWindows ? path.toLowerCase() : path;
      final previous = _queues[key];
      final release = Completer<void>();
      _queues[key] = release.future;
      if (previous != null) await previous;
      try {
        final type = await FileSystemEntity.type(root.path, followLinks: false);
        if (type == FileSystemEntityType.notFound && !create) {
          await _requireAbsent(root.parent, root.path);
          return await operation(null, name, key);
        }
        await _directoryAsync(root);
        return await operation(root, name, key);
      } finally {
        release.complete();
        if (identical(_queues[key], release.future)) _queues.remove(key);
      }
    } on PluginStateException {
      rethrow;
    } catch (_) {
      _unavailable();
    } finally {
      _pendingOperations.remove(settled.future);
      settled.complete();
    }
  }

  static _PluginStateGeneration _generation(String path, Uint8List? bytes) {
    final fingerprint = bytes == null ? null : sha256.convert(bytes).toString();
    final previous = _generations[path];
    if (previous != null && previous.fingerprint == fingerprint) {
      return previous;
    }
    return _advanceGeneration(path, fingerprint);
  }

  static _PluginStateGeneration _advanceGeneration(
    String path,
    String? fingerprint,
  ) {
    final next = _PluginStateGeneration(path, fingerprint);
    _generations.remove(path);
    _generations[path] = next;
    while (_generations.length > _maxGenerations) {
      _generations.remove(_generations.keys.first);
    }
    return next;
  }

  static void _checkCurrent(bool Function() isCurrent) {
    if (!isCurrent()) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
  }

  static void _checkGeneration(String path, _PluginStateGeneration expected) {
    if (expected.path != path || !identical(_generations[path], expected)) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
  }

  static Future<void> _requireAbsent(Directory parent, String path) async {
    if (Platform.isAndroid) {
      // readlink 不跟随末级链接；只接受 ENOENT，避免扫描目录并拒绝悬空链接。
      try {
        await Link(path).target();
      } on PathNotFoundException {
        return;
      }
      _unavailable();
    }
    if ((await parent.list(followLinks: false).toList()).any(
      (entity) => entity.path == path,
    )) {
      _unavailable();
    }
  }

  static Future<RandomAccessFile?> _openForRead(
    Directory root,
    String name,
  ) async {
    await _directoryAsync(root);
    final file = File.fromUri(root.uri.resolve(name));
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      await _requireAbsent(root, file.path);
      return null;
    }
    if (type != FileSystemEntityType.file) _unavailable();
    return file.open();
  }

  static Future<Uint8List?> _bytes(Directory root, String name) async {
    final handle = await _openForRead(root, name);
    if (handle == null) return null;
    try {
      final length = await handle.length();
      return await handle.read(length);
    } finally {
      await handle.close();
    }
  }

  @override
  Future<Map<String, String>> read(PluginStateScope scope) async =>
      (await readSnapshot(scope)).values;

  @override
  Future<List<Map<String, String>>> readMany(
    List<PluginStateScope> scopes,
  ) async {
    if (scopes.isEmpty) return const <Map<String, String>>[];
    final settled = Completer<void>();
    _pendingOperations.add(settled.future);
    try {
      final root = await _root(create: false);
      final type = await FileSystemEntity.type(root.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        await _requireAbsent(root.parent, root.path);
        return List<Map<String, String>>.filled(
          scopes.length,
          const <String, String>{},
        );
      }
      await _directoryAsync(root);
      final existingNames = <String>{};
      await for (final entity in root.list(followLinks: false)) {
        final name = entity.uri.pathSegments.lastWhere(
          (segment) => segment.isNotEmpty,
          orElse: () => '',
        );
        if (name.isNotEmpty) {
          existingNames.add(Platform.isWindows ? name.toLowerCase() : name);
        }
      }
      final results = List<Map<String, String>>.filled(
        scopes.length,
        const <String, String>{},
      );
      for (var i = 0; i < scopes.length; i++) {
        final name = _name(scopes[i]);
        final lookup = Platform.isWindows ? name.toLowerCase() : name;
        final path = File.fromUri(root.uri.resolve(name)).path;
        final queueKey = Platform.isWindows ? path.toLowerCase() : path;
        if (!existingNames.contains(lookup) && !_queues.containsKey(queueKey)) {
          continue;
        }
        results[i] = await read(scopes[i]);
      }
      return results;
    } on PluginStateException {
      rethrow;
    } catch (_) {
      _unavailable();
    } finally {
      _pendingOperations.remove(settled.future);
      settled.complete();
    }
  }

  @override
  Future<PluginStateSnapshot> readSnapshot(PluginStateScope scope) =>
      _run(scope, false, (root, name, path) async {
        final bytes = root == null ? null : await _bytes(root, name);
        final values = bytes == null
            ? const <String, String>{}
            : PluginSessionStateCodec.decode(bytes, scope);
        return PluginStateSnapshot(
          generation: _generation(path, bytes),
          values: values,
        );
      });

  @override
  Future<String?> get(PluginStateScope scope, String key) async {
    PluginSessionStateCodec.validateEntry(key, '');
    return (await read(scope))[key];
  }

  @override
  Future<void> set(
    PluginStateScope scope,
    String key,
    String value, {
    required bool Function() isCurrent,
  }) async {
    await _write(scope, {key: value}, isCurrent: isCurrent);
  }

  @override
  Future<void> delete(
    PluginStateScope scope,
    String key, {
    required bool Function() isCurrent,
  }) async {
    await _write(scope, const {}, deletes: {key}, isCurrent: isCurrent);
  }

  Future<void> deleteForSessions(Set<String> sessionIds) async {
    if (sessionIds.isEmpty) return;
    final targets = Set<String>.of(sessionIds);
    final pendingOperations = _pendingOperations.toList();
    final settled = Completer<void>();
    _pendingOperations.add(settled.future);
    try {
      await Future.wait(pendingOperations);
      final root = await _root(create: false);
      if (await FileSystemEntity.type(root.path, followLinks: false) ==
          FileSystemEntityType.notFound) {
        return;
      }
      final scopes = <PluginStateScope>[];
      Object? firstError;
      StackTrace? firstStackTrace;
      await for (final entry in root.list(followLinks: false)) {
        if (entry is! File) continue;
        final name = entry.uri.pathSegments.last;
        if (!name.endsWith('.json')) continue;
        try {
          final bytes = await _bytes(root, name);
          if (bytes == null) continue;
          final document = jsonDecode(utf8.decode(bytes));
          if (document is! Map || !targets.contains(document['sessionId'])) {
            continue;
          }
          final scope = PluginStateScope(
            sessionId: document['sessionId'] as String,
            pluginId: document['pluginId'] as String,
            digest: document['digest'] as String,
          );
          if (_name(scope) != name) {
            throw const PluginStateException(PluginStateIssue.corrupt);
          }
          scopes.add(scope);
        } catch (error, stackTrace) {
          firstError ??= error;
          firstStackTrace ??= stackTrace;
        }
      }
      await Future.wait<void>([
        for (final scope in scopes)
          _run(scope, false, (root, name, path) async {
            if (root == null) return;
            final bytes = await _bytes(root, name);
            if (bytes != null) {
              PluginSessionStateCodec.decode(bytes, scope);
              await _directoryAsync(root);
              await File.fromUri(root.uri.resolve(name)).delete();
            }
            _advanceGeneration(path, null);
          }),
      ]);
      if (firstError != null) {
        Error.throwWithStackTrace(firstError, firstStackTrace!);
      }
    } on PluginStateException {
      rethrow;
    } catch (_) {
      _unavailable();
    } finally {
      clearBundledPluginStateMigrationCache(this);
      _pendingOperations.remove(settled.future);
      settled.complete();
    }
  }

  @override
  Future<PluginStateSnapshot> compareAndSet(
    PluginStateScope scope,
    String key,
    String value, {
    required PluginStateGeneration expectedGeneration,
    required bool Function() isCurrent,
  }) => _write(
    scope,
    {key: value},
    expectedGeneration: expectedGeneration,
    isCurrent: isCurrent,
  );

  @override
  Future<PluginStateSnapshot> mergeMissing(
    PluginStateScope scope,
    Map<String, String> values, {
    required PluginStateGeneration expectedGeneration,
    required bool Function() isCurrent,
  }) => _write(
    scope,
    values,
    expectedGeneration: expectedGeneration,
    isCurrent: isCurrent,
    onlyMissing: true,
  );

  Future<PluginStateSnapshot> _write(
    PluginStateScope scope,
    Map<String, String> updates, {
    PluginStateGeneration? expectedGeneration,
    required bool Function() isCurrent,
    bool onlyMissing = false,
    Set<String> deletes = const {},
  }) async {
    final entries = Map<String, String>.of(updates);
    for (final entry in entries.entries) {
      PluginSessionStateCodec.validateEntry(entry.key, entry.value);
    }
    _checkCurrent(isCurrent);
    return _run(scope, true, (root, name, path) async {
      _checkCurrent(isCurrent);
      final before = await _bytes(root!, name);
      _checkCurrent(isCurrent);
      final generation = _generation(path, before);
      if (expectedGeneration != null &&
          !identical(generation, expectedGeneration)) {
        throw const PluginStateException(PluginStateIssue.stale);
      }
      final values = before == null
          ? <String, String>{}
          : Map<String, String>.of(
              PluginSessionStateCodec.decode(before, scope),
            );
      var changed = false;
      for (final key in deletes) {
        if (values.remove(key) != null) changed = true;
      }
      for (final entry in entries.entries) {
        if (onlyMissing && values.containsKey(entry.key)) continue;
        if (values[entry.key] == entry.value) continue;
        values[entry.key] = entry.value;
        changed = true;
      }
      if (!changed) {
        _checkGeneration(path, generation);
        _checkCurrent(isCurrent);
        return PluginStateSnapshot(generation: generation, values: values);
      }
      final next = PluginSessionStateCodec.encode(values, scope);
      final pendingName = '.pending-$name-${_sequence++}';
      final pending = File.fromUri(root.uri.resolve(pendingName));
      final target = File.fromUri(root.uri.resolve(name));
      // 暂存创建、独占打开、写入和 flush 均异步；句柄固定目标，避免路径换路。
      await _directoryAsync(root);
      await pending.create(exclusive: true);
      try {
        final handle = await pending.open(mode: FileMode.write);
        try {
          await handle.writeFrom(next);
          await handle.flush();
        } finally {
          await handle.close();
        }
        await _beforePublish?.call();
        // 在同一写入队列内先复核暂存，再核对目标原始字节，不覆盖已变化的内容。
        if (!_same(next, await _bytes(root, pendingName)) ||
            !_same(before, await _bytes(root, name))) {
          _unavailable();
        }
        _checkGeneration(path, generation);
        // 代际、租约复核与发出重命名之间没有异步间隙，落盘完成后才确认新代际。
        _checkCurrent(isCurrent);
        await pending.rename(target.path);
        return PluginStateSnapshot(
          generation: _advanceGeneration(path, sha256.convert(next).toString()),
          values: values,
        );
      } catch (_) {
        // 成功替换已移走暂存文件；异步清理失败暂存并在释放队列前等待。
        await _deletePending(root, pendingName);
        rethrow;
      }
    });
  }

  static Future<void> _deletePending(Directory root, String pendingName) async {
    await _directoryAsync(root);
    final pending = File.fromUri(root.uri.resolve(pendingName));
    final type = await FileSystemEntity.type(pending.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      await _requireAbsent(root, pending.path);
      return;
    }
    if (type != FileSystemEntityType.file) _unavailable();
    await pending.delete();
  }

  static Future<void> _directoryAsync(Directory value) async {
    if (await FileSystemEntity.type(value.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      _unavailable();
    }
  }

  static bool _same(List<int>? a, List<int>? b) {
    if (a == null || b == null) return a == null && b == null;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static Never _unavailable() =>
      throw const PluginStateException(PluginStateIssue.unavailable);
}

// 对象身份而非内容摘要承担代际比较，避免同内容回写让旧令牌重新有效。
final class _PluginStateGeneration implements PluginStateGeneration {
  _PluginStateGeneration(this.path, this.fingerprint);

  final String path;
  final String? fingerprint;
}
