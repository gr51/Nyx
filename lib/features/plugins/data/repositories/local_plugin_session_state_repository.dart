// 串行保存插件会话状态，异步读写已打开的文件，发布前同步复核路径、内容和租约。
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
  static const _readLimit = PluginSessionStateCodec.maxBytes + 1;

  /// Call only after plugin state scheduling is stopped for restore.
  static Future<void> drainWrites() async {
    while (_queues.isNotEmpty) {
      await Future.wait(_queues.values.toList());
    }
  }

  Future<Directory?> _root({required bool create}) async {
    final documents = await _directoryProvider();
    await _directoryAsync(documents);
    final canonical = Directory(await documents.resolveSymbolicLinks());
    // 保留无尾斜线的实体路径；Windows 对“文件名/”会返回不存在，可能误判根目录空缺。
    final root = Directory.fromUri(canonical.uri.resolve(directoryName));
    final type = await FileSystemEntity.type(root.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      await _requireAbsent(canonical, root.path);
      if (!create) return null;
      await root.create();
    }
    await _directoryAsync(root);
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

  static RandomAccessFile? _openForReadSync(
    Directory root,
    String name, {
    required bool allowMissing,
  }) {
    _directory(root);
    final file = File.fromUri(root.uri.resolve(name));
    final type = FileSystemEntity.typeSync(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      if (Platform.isAndroid) {
        try {
          Link(file.path).targetSync();
        } on PathNotFoundException {
          if (allowMissing) return null;
          _unavailable();
        }
        _unavailable();
      }
      // 只在已有目录的常规文件 CAS 缺失时需要辨别目录项是否悬空链接。
      if (allowMissing) return null;
      if (root
          .listSync(followLinks: false)
          .any((entity) => entity.path == file.path)) {
        _unavailable();
      }
      return null;
    }
    if (type != FileSystemEntityType.file) _unavailable();
    return file.openSync();
  }

  static Uint8List _checkedBytes(Uint8List bytes) {
    if (bytes.length > PluginSessionStateCodec.maxBytes) {
      throw const PluginStateException(PluginStateIssue.limit);
    }
    return bytes;
  }

  static Future<Uint8List?> _bytes(Directory root, String name) async {
    final handle = await _openForRead(root, name);
    if (handle == null) return null;
    try {
      return _checkedBytes(await handle.read(_readLimit));
    } finally {
      await handle.close();
    }
  }

  static Uint8List? _bytesSync(
    Directory root,
    String name, {
    required bool allowMissing,
  }) {
    final handle = _openForReadSync(root, name, allowMissing: allowMissing);
    if (handle == null) return null;
    try {
      return _checkedBytes(handle.readSync(_readLimit));
    } finally {
      handle.closeSync();
    }
  }

  @override
  Future<Map<String, String>> read(PluginStateScope scope) =>
      _run(scope, false, (root, name) async {
        if (root == null) return const {};
        final bytes = await _bytes(root, name);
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
      final before = await _bytes(root!, name);
      if (!isCurrent()) {
        throw const PluginStateException(PluginStateIssue.stale);
      }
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
        // CAS 复读、最终租约检查和原子替换连续执行，不让出执行权。
        if (!_same(before, _bytesSync(root, name, allowMissing: true))) {
          _unavailable();
        }
        if (!_same(next, _bytesSync(root, pendingName, allowMissing: false))) {
          _unavailable();
        }
        if (!isCurrent()) {
          throw const PluginStateException(PluginStateIssue.stale);
        }
        pending.renameSync(target.path);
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
