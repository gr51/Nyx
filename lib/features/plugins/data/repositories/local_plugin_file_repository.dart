// 在应用支持目录按插件隔离保存有界二进制文件，串行执行原子发布和租约保护删除。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../core/storage/atomic_document_file.dart';
import '../../../../core/storage/strict_json.dart';
import '../../domain/repositories/plugin_file_repository.dart';

final class LocalPluginFileRepository implements PluginFileRepository {
  LocalPluginFileRepository({
    this.supportDirectory = getApplicationSupportDirectory,
  });

  /// 宿主默认共享此实例；自定义存储位置时可经构造器注入目录提供者。
  static final instance = LocalPluginFileRepository();
  static const directoryName = 'plugin-user-files-v1';
  static const _maxStoredBytes = 16 * 1024 * 1024 - 1;
  static const _maxHeaderBytes = 8192;
  static const _prefixBytes = 12;
  static const _magic = <int>[
    0x4e,
    0x59,
    0x58,
    0x50,
    0x46,
    0x49,
    0x4c,
    0x45,
  ];
  static const _headerKeys = {
    'schemaVersion',
    'pluginId',
    'path',
    'mimeType',
    'byteLength',
    'sha256',
  };
  static final _pluginId = RegExp(r'^[a-z][a-z0-9_-]{0,63}$');
  static final _reservedId = RegExp(
    r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])$',
  );
  static final _drivePrefix = RegExp(r'^[A-Za-z]:');
  static final _queues = <String, Future<void>>{};
  static final _pendingOperations = <Future<void>>{};

  /// 提供已经存在的应用私有支持目录；默认使用平台提供的应用支持目录。
  final Future<Directory> Function() supportDirectory;

  /// 停止新增操作后调用；覆盖目录解析、排队、发布、删除及暂存清理。
  static Future<void> drainWrites() async {
    while (_pendingOperations.isNotEmpty) {
      await Future.wait(_pendingOperations.toList());
    }
  }

  // 在目录解析前登记队列，同一 isolate 的所有实例共享顺序且失败不阻塞后续操作。
  static Future<T> _serialized<T>(
    String key,
    Future<T> Function() operation,
  ) async {
    final settled = Completer<void>();
    _pendingOperations.add(settled.future);
    final previous = _queues[key];
    _queues[key] = settled.future;
    try {
      if (previous != null) await previous;
      return await operation();
    } finally {
      if (identical(_queues[key], settled.future)) _queues.remove(key);
      _pendingOperations.remove(settled.future);
      settled.complete();
    }
  }

  @override
  Future<PluginFileMetadata> write({
    required String pluginId,
    required String path,
    required Uint8List bytes,
    String mimeType = 'application/octet-stream',
    required bool Function() isCurrent,
  }) async {
    _validatePluginId(pluginId);
    _validatePath(path);
    _validateMimeType(mimeType);
    if (bytes.length > PluginFileLimits.maxBytes) _fail(PluginFileIssue.limit);
    final copy = Uint8List.fromList(bytes);
    _checkCurrent(isCurrent);
    return _serialized(_queueKey(pluginId, path), () async {
      _checkCurrent(isCurrent);
      final directory = await _pluginDirectory(pluginId, create: true);
      if (directory == null) _fail(PluginFileIssue.unavailable);
      final document = _document(directory, path);
      try {
        return await document.exclusive(() async {
          _checkCurrent(isCurrent);
          final previous = await document.read();
          _checkCurrent(isCurrent);
          final next = _encode(
            pluginId: pluginId,
            path: path,
            mimeType: mimeType,
            bytes: copy,
          );
          await document.replace(
            expected: previous,
            next: next,
            isCurrent: isCurrent,
          );
          return PluginFileMetadata(
            path: path,
            mimeType: mimeType,
            byteLength: copy.length,
          );
        });
      } on DocumentTooLargeException {
        _fail(PluginFileIssue.limit);
      } on FileSystemException {
        _fail(PluginFileIssue.unavailable);
      }
    });
  }

  @override
  Future<PluginFileData?> read({
    required String pluginId,
    required String path,
  }) async {
    _validatePluginId(pluginId);
    _validatePath(path);
    return _serialized(_queueKey(pluginId, path), () async {
      final directory = await _pluginDirectory(pluginId, create: false);
      if (directory == null) return null;
      final document = _document(directory, path);
      try {
        final stored = await document.read();
        if (stored == null) return null;
        return _decode(
          stored,
          expectedPluginId: pluginId,
          expectedPath: path,
        );
      } on DocumentTooLargeException {
        _fail(PluginFileIssue.limit);
      } on FileSystemException {
        _fail(PluginFileIssue.unavailable);
      }
    });
  }

  @override
  Future<bool> delete({
    required String pluginId,
    required String path,
    required bool Function() isCurrent,
  }) async {
    _validatePluginId(pluginId);
    _validatePath(path);
    _checkCurrent(isCurrent);
    return _serialized(_queueKey(pluginId, path), () async {
      _checkCurrent(isCurrent);
      final directory = await _pluginDirectory(pluginId, create: false);
      if (directory == null) return false;
      final document = _document(directory, path);
      try {
        return await document.exclusive(() async {
          _checkCurrent(isCurrent);
          final stored = await document.read();
          if (stored == null) return false;
          _decode(
            stored,
            expectedPluginId: pluginId,
            expectedPath: path,
          );
          _checkCurrent(isCurrent);
          await document.delete();
          return true;
        });
      } on DocumentTooLargeException {
        _fail(PluginFileIssue.limit);
      } on FileSystemException {
        _fail(PluginFileIssue.unavailable);
      }
    });
  }

  AtomicDocumentFile _document(Directory directory, String path) {
    return AtomicDocumentFile(
      fileName: _storageName(path),
      maxBytes: _maxStoredBytes,
      documentsDirectory: () async => directory,
    );
  }

  String _queueKey(String pluginId, String path) => '$pluginId\n$path';

  String _storageName(String path) => '${sha256.convert(utf8.encode(path))}.bin';

  Future<Directory?> _pluginDirectory(
    String pluginId, {
    required bool create,
  }) async {
    final support = (await supportDirectory()).absolute;
    var supportType = await FileSystemEntity.type(
      support.path,
      followLinks: false,
    );
    if (supportType == FileSystemEntityType.notFound && create) {
      await support.create(recursive: true);
      supportType = await FileSystemEntity.type(
        support.path,
        followLinks: false,
      );
    }
    if (supportType == FileSystemEntityType.notFound && !create) return null;
    if (supportType != FileSystemEntityType.directory) {
      _fail(PluginFileIssue.unavailable);
    }
    final supportCanonical = Directory(await support.resolveSymbolicLinks());
    final root = Directory.fromUri(
      support.uri.resolve('$directoryName/'),
    );
    var rootType = await FileSystemEntity.type(root.path, followLinks: false);
    if (rootType == FileSystemEntityType.notFound && create) {
      await root.create(recursive: true);
      rootType = await FileSystemEntity.type(root.path, followLinks: false);
    }
    if (rootType == FileSystemEntityType.notFound && !create) return null;
    if (rootType != FileSystemEntityType.directory) {
      _fail(PluginFileIssue.unavailable);
    }
    await _assertWithin(root, supportCanonical);
    final directory = Directory.fromUri(root.uri.resolve('$pluginId/'));
    var directoryType = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (directoryType == FileSystemEntityType.notFound && create) {
      await directory.create(recursive: true);
      directoryType = await FileSystemEntity.type(
        directory.path,
        followLinks: false,
      );
    }
    if (directoryType == FileSystemEntityType.notFound && !create) return null;
    if (directoryType != FileSystemEntityType.directory) {
      _fail(PluginFileIssue.unavailable);
    }
    await _assertWithin(directory, supportCanonical);
    return directory;
  }

  Future<void> _assertWithin(
    Directory candidate,
    Directory canonicalSupport,
  ) async {
    final canonical = await candidate.resolveSymbolicLinks();
    final separator = Platform.pathSeparator;
    final boundary = canonicalSupport.path.endsWith(separator)
        ? canonicalSupport.path
        : '${canonicalSupport.path}$separator';
    final candidatePath = Platform.isWindows
        ? canonical.toLowerCase()
        : canonical;
    final boundaryPath = Platform.isWindows
        ? boundary.toLowerCase()
        : boundary;
    if (!candidatePath.startsWith(boundaryPath)) {
      _fail(PluginFileIssue.unavailable);
    }
  }

  Uint8List _encode({
    required String pluginId,
    required String path,
    required String mimeType,
    required Uint8List bytes,
  }) {
    final header = utf8.encode(
      jsonEncode({
        'schemaVersion': 1,
        'pluginId': pluginId,
        'path': path,
        'mimeType': mimeType,
        'byteLength': bytes.length,
        'sha256': sha256.convert(bytes).toString(),
      }),
    );
    if (header.isEmpty || header.length > _maxHeaderBytes) {
      _fail(PluginFileIssue.limit);
    }
    final total = _prefixBytes + header.length + bytes.length;
    if (total >= _maxStoredBytes) _fail(PluginFileIssue.limit);
    final result = Uint8List(total);
    result.setRange(0, _magic.length, _magic);
    result[8] = (header.length >> 24) & 0xff;
    result[9] = (header.length >> 16) & 0xff;
    result[10] = (header.length >> 8) & 0xff;
    result[11] = header.length & 0xff;
    result.setRange(_prefixBytes, _prefixBytes + header.length, header);
    result.setRange(_prefixBytes + header.length, total, bytes);
    return result;
  }

  PluginFileData _decode(
    Uint8List stored, {
    required String expectedPluginId,
    required String expectedPath,
  }) {
    if (stored.length < _prefixBytes ||
        !_sameBytes(stored, 0, _magic) ||
        stored.length >= _maxStoredBytes) {
      _fail(PluginFileIssue.corrupt);
    }
    final headerLength = (stored[8] << 24) |
        (stored[9] << 16) |
        (stored[10] << 8) |
        stored[11];
    if (headerLength <= 0 ||
        headerLength > _maxHeaderBytes ||
        _prefixBytes + headerLength > stored.length) {
      _fail(PluginFileIssue.corrupt);
    }
    final headerBytes = stored.sublist(_prefixBytes, _prefixBytes + headerLength);
    final value = _decodeHeader(headerBytes);
    final payloadStart = _prefixBytes + headerLength;
    final bytes = stored.sublist(payloadStart);
    final pluginId = value['pluginId'] as String;
    final path = value['path'] as String;
    final mimeType = value['mimeType'] as String;
    final byteLength = value['byteLength'] as int;
    final digest = value['sha256'] as String;
    if (pluginId != expectedPluginId || path != expectedPath ||
        byteLength != bytes.length || sha256.convert(bytes).toString() != digest) {
      _fail(PluginFileIssue.corrupt);
    }
    return PluginFileData(
      metadata: PluginFileMetadata(
        path: path,
        mimeType: mimeType,
        byteLength: byteLength,
      ),
      bytes: bytes,
    );
  }

  Map<String, dynamic> _decodeHeader(Uint8List bytes) {
    try {
      final decoded = decodeStrictJson(
        bytes,
        maxBytes: _maxHeaderBytes,
        maxDepth: 4,
      );
      final value = strictObject(decoded, _headerKeys);
      if (value['schemaVersion'] != 1 ||
          value['pluginId'] is! String ||
          value['path'] is! String ||
          value['mimeType'] is! String ||
          value['byteLength'] is! int ||
          value['sha256'] is! String) {
        _fail(PluginFileIssue.corrupt);
      }
      final pluginId = value['pluginId'] as String;
      final path = value['path'] as String;
      final mimeType = value['mimeType'] as String;
      final byteLength = value['byteLength'] as int;
      final digest = value['sha256'] as String;
      _validatePluginId(pluginId);
      _validatePath(path);
      _validateMimeType(mimeType);
      if (byteLength < 0 || byteLength > PluginFileLimits.maxBytes ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
        _fail(PluginFileIssue.corrupt);
      }
      return value;
    } on PluginFileException {
      rethrow;
    } on FormatException {
      _fail(PluginFileIssue.corrupt);
    } on TypeError {
      _fail(PluginFileIssue.corrupt);
    }
  }

  void _validatePluginId(String value) {
    if (!_pluginId.hasMatch(value) || _reservedId.hasMatch(value)) {
      _fail(PluginFileIssue.invalidPath);
    }
  }

  void _validatePath(String value) {
    if (value.isEmpty || value.length > PluginFileLimits.maxPathLength ||
        value.startsWith('/') || value.startsWith('\\') ||
        _drivePrefix.hasMatch(value) || value.contains('\\')) {
      _fail(PluginFileIssue.invalidPath);
    }
    final segments = value.split('/');
    if (segments.any((segment) => segment.isEmpty || segment == '.' || segment == '..')) {
      _fail(PluginFileIssue.invalidPath);
    }
    for (final codeUnit in value.codeUnits) {
      if (codeUnit == 0 || codeUnit < 0x20 || codeUnit == 0x7f) {
        _fail(PluginFileIssue.invalidPath);
      }
    }
  }

  void _validateMimeType(String value) {
    if (value.isEmpty || value.length > PluginFileLimits.maxMimeTypeLength) {
      _fail(PluginFileIssue.invalidMetadata);
    }
    for (final codeUnit in value.codeUnits) {
      if (codeUnit == 0 || codeUnit < 0x20 || codeUnit == 0x7f) {
        _fail(PluginFileIssue.invalidMetadata);
      }
    }
  }

  void _checkCurrent(bool Function() isCurrent) {
    if (!isCurrent()) _fail(PluginFileIssue.stale);
  }

  bool _sameBytes(Uint8List value, int offset, List<int> expected) {
    if (offset + expected.length > value.length) return false;
    for (var index = 0; index < expected.length; index++) {
      if (value[offset + index] != expected[index]) return false;
    }
    return true;
  }
}

Never _fail(PluginFileIssue issue) => throw PluginFileException(issue);
