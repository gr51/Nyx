// 在固定私有目录串行发布插件会话状态，实际重命名前复核租约，拒绝迟到写入。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/repositories/plugin_session_state_repository.dart';
import '../services/plugin_session_state_codec.dart';

final class LocalPluginSessionStateRepository
    implements PluginSessionStateRepository {
  LocalPluginSessionStateRepository({
    Future<Directory> Function()? directoryProvider,
    this._beforePublish,
  }) : _directoryProvider =
           directoryProvider ?? getApplicationDocumentsDirectory;
  final Future<Directory> Function() _directoryProvider;
  final Future<void> Function()? _beforePublish;
  static final _queues = <String, Future<void>>{};
  static int _sequence = 0;
  static const directoryName = 'plugin-session-state-v1';

  /// Call only after plugin state scheduling is stopped for restore.
  static Future<void> drainWrites() async {
    while (_queues.isNotEmpty) {
      await Future.wait(_queues.values.toList());
    }
  }

  Future<Directory?> _root({required bool create}) async {
    final documents = await _directoryProvider();
    _directory(documents);
    final canonical = Directory(await documents.resolveSymbolicLinks());
    // 保留无尾斜线的实体路径；Windows 对“文件名/”会返回不存在，可能误判根目录空缺。
    final root = Directory.fromUri(canonical.uri.resolve(directoryName));
    final type = FileSystemEntity.typeSync(root.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      if (canonical
          .listSync(followLinks: false)
          .any((e) => e.path == root.path)) {
        _unavailable();
      }
      if (!create) return null;
      await root.create();
    }
    _directory(root);
    return root;
  }

  String _name(PluginStateScope scope) =>
      '${sha256.convert(utf8.encode('${scope.sessionId}\n${scope.pluginId}\n${scope.digest}'))}.json';

  Future<T> _run<T>(
    PluginStateScope scope,
    bool create,
    Future<T> Function(Directory?, String) operation,
  ) async {
    try {
      final root = await _root(create: create);
      final name = _name(scope);
      if (root == null) return await operation(null, name);
      final path = File.fromUri(root.uri.resolve(name)).path;
      final key = Platform.isWindows ? path.toLowerCase() : path;
      final previous = _queues[key];
      final release = Completer<void>();
      _queues[key] = release.future;
      if (previous != null) await previous;
      try {
        return await operation(root, name);
      } finally {
        release.complete();
        if (identical(_queues[key], release.future)) _queues.remove(key);
      }
    } on PluginStateException {
      rethrow;
    } catch (_) {
      _unavailable();
    }
  }

  Uint8List? _bytes(Directory root, String name) {
    _directory(root);
    final file = File.fromUri(root.uri.resolve(name));
    final type = FileSystemEntity.typeSync(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      if (root.listSync(followLinks: false).any((e) => e.path == file.path)) {
        _unavailable();
      }
      return null;
    }
    if (type != FileSystemEntityType.file) _unavailable();
    final handle = file.openSync();
    try {
      final bytes = handle.readSync(PluginSessionStateCodec.maxBytes + 1);
      if (bytes.length > PluginSessionStateCodec.maxBytes) {
        throw const PluginStateException(PluginStateIssue.limit);
      }
      return bytes;
    } finally {
      handle.closeSync();
    }
  }

  @override
  Future<Map<String, String>> read(PluginStateScope scope) =>
      _run(scope, false, (root, name) async {
        if (root == null) return const {};
        final bytes = _bytes(root, name);
        return bytes == null
            ? const {}
            : PluginSessionStateCodec.decode(bytes, scope);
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
    PluginSessionStateCodec.validateEntry(key, value);
    if (!isCurrent()) throw const PluginStateException(PluginStateIssue.stale);
    await _run<void>(scope, true, (root, name) async {
      if (!isCurrent()) {
        throw const PluginStateException(PluginStateIssue.stale);
      }
      final before = _bytes(root!, name);
      final values = before == null
          ? <String, String>{}
          : Map<String, String>.of(
              PluginSessionStateCodec.decode(before, scope),
            );
      if (values[key] == value) return;
      values[key] = value;
      final next = PluginSessionStateCodec.encode(values, scope);
      final pendingName = '.pending-$name-${_sequence++}';
      final pending = File.fromUri(root.uri.resolve(pendingName));
      // 文档最大 64 KiB，同步完成暂存文件创建和写入，目录检查后不留下异步换路窗口。
      _directory(root);
      pending.createSync(exclusive: true);
      try {
        pending.writeAsBytesSync(next, flush: true);
        await _beforePublish?.call();
        // 最终租约校验与原子发布之间不再让出执行权，避免仅在响应时检查导致迟到写盘。
        final current = _bytes(root, name);
        if (!_same(before, current)) _unavailable();
        if (!_same(next, _bytes(root, pendingName))) _unavailable();
        if (!isCurrent()) {
          throw const PluginStateException(PluginStateIssue.stale);
        }
        pending.renameSync(File.fromUri(root.uri.resolve(name)).path);
      } finally {
        _directory(root);
        if (FileSystemEntity.typeSync(pending.path, followLinks: false) ==
            FileSystemEntityType.file) {
          pending.deleteSync();
        }
      }
    });
  }

  static void _directory(Directory value) {
    if (FileSystemEntity.typeSync(value.path, followLinks: false) !=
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
