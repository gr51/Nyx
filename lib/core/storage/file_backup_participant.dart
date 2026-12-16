// 复用有界枚举、记录校验、快照复制、占用统计与可回滚的分区替换。
import 'dart:io';
import 'dart:typed_data';

import 'backup_failure.dart';
import 'backup_publication.dart';
import 'backup_section_participant.dart';
import 'backup_usage.dart';
import 'safe_zip_index.dart';
import 'strict_json.dart';

final class BackupStorageArea {
  const BackupStorageArea({
    required this.archivePath,
    required this.target,
    required this.isDirectory,
  });
  final String archivePath;
  final FileSystemEntity target;
  final bool isDirectory;
}

abstract class FileBackupParticipant implements BackupSectionParticipant {
  List<BackupStorageArea> get areas;
  int get maxFiles => 30000;
  int? get maxFileBytes => 16 * 1024 * 1024;
  int get maxTotalBytes => 1024 * 1024 * 1024;

  bool accepts(String path);
  String recordKey(String path) => path;
  Future<bool> shouldCollect(Map<String, File> files) async => true;
  Future<void> validateRecord(Map<String, File> files);
  Future<void> validateReferences(Map<String, File> files) async {}

  @override
  Future<BackupCollection> collect(Directory sectionRoot) async {
    _validateAreas();
    final groups = <String, Map<String, File>>{};
    final archivePaths = <String, String>{};
    final invalidPaths = <String>{};
    final invalidRecords = <String>{};
    final budget = _TraversalBudget(maxFiles * 4);
    var candidates = 0;
    for (final area in areas) {
      await for (final entry in _areaFiles(
        area,
        budget,
        onInvalid: invalidPaths.add,
      )) {
        if (!accepts(entry.$1)) {
          continue;
        }
        if (++candidates > maxFiles) {
          throw const BackupFailure(BackupFailureKind.limitExceeded);
        }
        final previous = archivePaths[entry.$1.toLowerCase()];
        if (previous != null) {
          invalidRecords.add(recordKey(previous));
          invalidRecords.add(recordKey(entry.$1));
        }
        archivePaths[entry.$1.toLowerCase()] = entry.$1;
        groups.putIfAbsent(recordKey(entry.$1), () => {})[entry.$1] = entry.$2;
      }
    }
    for (final path in invalidPaths) {
      if (accepts(path)) {
        invalidRecords.add(recordKey(path));
      }
      for (final group in groups.entries) {
        if (group.value.keys.any((key) => key.startsWith('$path/'))) {
          invalidRecords.add(group.key);
        }
      }
    }
    // An invalid subtree without readable members still represents one skipped
    // record. Links are never followed while collecting a live directory.
    var skipped = invalidPaths.where((path) => !accepts(path)).length;
    var total = 0;
    final result = <BackupStagedFile>[];
    for (final record in groups.entries) {
      if (invalidRecords.contains(record.key)) {
        skipped += 1;
        continue;
      }
      final group = record.value;
      final copied = <String, File>{};
      try {
        if (!await shouldCollect(group)) {
          continue;
        }
        for (final entry in group.entries) {
          final output = File('${sectionRoot.path}/${entry.key}');
          await output.parent.create(recursive: true);
          // Track before copying so failed partial copies are removed too.
          copied[entry.key] = output;
          await copyBackupFile(entry.value, output, maxFileBytes);
        }
        await validateRecord(copied);
      } on FileSystemException {
        rethrow;
      } on BackupFailure {
        skipped += 1;
        await _deleteCopiedFiles(copied.values);
        continue;
      } catch (_) {
        skipped += 1;
        await _deleteCopiedFiles(copied.values);
        continue;
      }
      for (final entry in copied.entries) {
        final size = await entry.value.length();
        total += size;
        if (total > maxTotalBytes) {
          throw const BackupFailure(BackupFailureKind.limitExceeded);
        }
        result.add(BackupStagedFile(relativePath: entry.key, byteCount: size));
      }
    }
    skipped += invalidRecords.where((key) => !groups.containsKey(key)).length;
    return BackupCollection(files: result, skippedEntries: skipped);
  }

  @override
  Future<void> validate(Directory sectionRoot) async {
    _validateAreas();
    final files = await stagedFiles(sectionRoot);
    if (files.length > maxFiles) {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
    }
    final groups = <String, Map<String, File>>{};
    for (final entry in files.entries) {
      groups.putIfAbsent(recordKey(entry.key), () => {})[entry.key] = entry.value;
    }
    for (final group in groups.values) {
      await validateRecord(group);
    }
    await validateReferences(files);
  }

  Future<Map<String, File>> stagedFiles(Directory sectionRoot) async {
    _validateAreas();
    final result = <String, File>{};
    final paths = <String>{};
    final budget = _TraversalBudget(maxFiles * 4);
    var total = 0;
    await for (final entry in _walk(sectionRoot, '', budget)) {
      final path = entry.$1;
      checkSafeArchivePath(path);
      if (!paths.add(path.toLowerCase()) || !accepts(path) || !areas.any((area) => area.isDirectory
          ? path.startsWith('${area.archivePath}/') : path == area.archivePath)) {
        throw const BackupFailure(BackupFailureKind.corrupted);
      }
      final size = await entry.$2.length();
      total += size;
      if (result.length >= maxFiles ||
          (maxFileBytes != null && size > maxFileBytes!) ||
          total > maxTotalBytes) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      result[path] = entry.$2;
    }
    return result;
  }

  @override
  Future<BackupCommit> publish(Directory sectionRoot, Directory rollbackRoot) async {
    await validate(sectionRoot);
    _validateAreas();
    final replacements = <BackupReplacement>[];
    for (final area in areas) {
      final stagedUri = sectionRoot.uri.resolve(area.archivePath);
      if (area.isDirectory) {
        final directory = Directory.fromUri(stagedUri);
        await directory.create(recursive: true);
        replacements.add(
          BackupReplacement(
            staged: directory,
            destination: area.target,
            kind: BackupReplacementKind.directory,
          ),
        );
      } else {
        replacements.add(
          BackupReplacement(
            staged: File.fromUri(stagedUri),
            destination: area.target,
            kind: BackupReplacementKind.file,
          ),
        );
      }
    }
    return BackupPublication(
      stageRoot: sectionRoot,
      rollbackRoot: rollbackRoot,
      replacements: replacements,
    ).publish();
  }

  /// 全量恢复使用已注册的 areas 建立完整计划，再替换 live 分区。
  Future<BackupCommit> publishRecoverable(
    Directory sectionRoot,
    Directory rollbackRoot,
  ) => BackupPublication.publishRecoverable(
    stageRoot: sectionRoot,
    rollbackRoot: rollbackRoot,
    replacements: _recoveryReplacements(sectionRoot),
    validateStage: () => validate(sectionRoot),
  );

  /// 重放按当前参与者的注册信息推导目标，不重新校验已被移动的归档内容。
  Future<void> recoverRollback(Directory sectionRoot, Directory rollbackRoot) =>
      BackupPublication.recoverRollback(
        stageRoot: sectionRoot,
        rollbackRoot: rollbackRoot,
        replacements: _recoveryReplacements(sectionRoot),
      );

  /// 供动态分区按其文件名契约重建 areas；缺少完成计划时返回 null。
  static Future<List<String>?> recoveryAreaNames(Directory rollbackRoot) =>
      BackupPublication.recoveryAreaNames(rollbackRoot);

  List<BackupReplacement> _recoveryReplacements(Directory sectionRoot) => [
    for (final area in areas)
      BackupReplacement(
        archivePath: area.archivePath,
        staged: area.isDirectory
            ? Directory('${sectionRoot.path}/${area.archivePath}')
            : File('${sectionRoot.path}/${area.archivePath}'),
        destination: area.target,
        kind: area.isDirectory
            ? BackupReplacementKind.directory
            : BackupReplacementKind.file,
      ),
  ];

  @override
  Future<BackupSectionUsage> measure() async {
    _validateAreas();
    final budget = _TraversalBudget(maxFiles * 4);
    var count = 0;
    var size = 0;
    for (final area in areas) {
      await for (final entry in _areaFiles(area, budget, onInvalid: (_) {})) {
        if (!accepts(entry.$1)) {
          continue;
        }
        if (++count > maxFiles) {
          throw const BackupFailure(BackupFailureKind.limitExceeded);
        }
        size += await entry.$2.length();
        if (size > maxTotalBytes) {
          throw const BackupFailure(BackupFailureKind.limitExceeded);
        }
      }
    }
    return BackupSectionUsage(section: section, entryCount: count, byteCount: size);
  }

  Stream<(String, File)> _areaFiles(
    BackupStorageArea area,
    _TraversalBudget budget, {
    void Function(String)? onInvalid,
  }) async* {
    final type = await FileSystemEntity.type(area.target.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      return;
    }
    if (area.isDirectory && type == FileSystemEntityType.directory) {
      await for (final entry in _walk(
        Directory(area.target.path),
        '',
        budget,
        onInvalid: onInvalid == null
            ? null
            : (path) => onInvalid('${area.archivePath}/$path'),
      )) {
        yield ('${area.archivePath}/${entry.$1}', entry.$2);
      }
    } else if (!area.isDirectory && type == FileSystemEntityType.file) {
      yield (area.archivePath, File(area.target.path));
    } else {
      if (onInvalid == null) {
        throw const BackupFailure(BackupFailureKind.corrupted);
      }
      onInvalid(area.archivePath);
    }
  }

  Stream<(String, File)> _walk(
    Directory root,
    String prefix,
    _TraversalBudget budget, {
    void Function(String)? onInvalid,
  }) async* {
    await for (final entity in root.list(followLinks: false)) {
      budget.visit();
      final leaf = entity.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
      final path = prefix.isEmpty ? leaf : '$prefix/$leaf';
      try {
        checkSafeArchivePath(path);
      } on UnsafeZipException {
        if (onInvalid == null) {
          rethrow;
        }
        onInvalid(path);
        continue;
      }
      final type = await FileSystemEntity.type(entity.path, followLinks: false);
      if (type == FileSystemEntityType.directory) {
        if (path.split('/').length > 32) {
          if (onInvalid == null) {
            throw const BackupFailure(BackupFailureKind.limitExceeded);
          }
          onInvalid(path);
          continue;
        }
        yield* _walk(Directory(entity.path), path, budget, onInvalid: onInvalid);
      } else if (type == FileSystemEntityType.file) {
        yield (path, File(entity.path));
      } else if (type == FileSystemEntityType.notFound) {
        continue;
      } else {
        if (onInvalid == null) {
          throw const BackupFailure(BackupFailureKind.corrupted);
        }
        onInvalid(path);
      }
    }
  }

  void _validateAreas() {
    final paths = <String>{};
    for (final area in areas) {
      checkSafeArchivePath(area.archivePath);
      final key = area.archivePath.toLowerCase();
      if (paths.any((path) => path == key ||
          path.startsWith('$key/') || key.startsWith('$path/'))) {
        throw const BackupFailure(BackupFailureKind.corrupted);
      }
      paths.add(key);
      final segments = key.split('/');
      for (var index = 1; index < segments.length; index++) {
        if (paths.contains(segments.take(index).join('/'))) {
          throw const BackupFailure(BackupFailureKind.corrupted);
        }
      }
    }
  }
}

Future<Uint8List> readBackupFile(File file, int? maxBytes) async {
  if (await FileSystemEntity.type(file.path, followLinks: false) != FileSystemEntityType.file) {
    throw const BackupFailure(BackupFailureKind.corrupted);
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.openRead(0, maxBytes == null ? null : maxBytes + 1)) {
    if (maxBytes != null && chunk.length > maxBytes - bytes.length) {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
    }
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}

/// Keeps the feature mapper as the format authority while rejecting duplicate
/// object keys and excessive nesting before JSON decoders can discard them.
Future<Uint8List> readBackupJsonFile(File file, int? maxBytes) async {
  final bytes = await readBackupFile(file, maxBytes);
  decodeStrictJson(bytes, maxBytes: maxBytes, maxDepth: 128);
  return bytes;
}

Future<void> copyBackupFile(File source, File output, int? maxBytes) async {
  if (await FileSystemEntity.type(source.path, followLinks: false)
      != FileSystemEntityType.file) {
    throw const BackupFailure(BackupFailureKind.corrupted);
  }
  var size = 0;
  await writeBackupStream(output, source.openRead().map((chunk) {
    size += chunk.length;
    if (maxBytes != null && size > maxBytes) {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
    }
    return chunk;
  }));
}

/// Writes [chunks] to [output] and reports the stream's own failure.
///
/// A failed stream already closes the file, and closing it a second time
/// reports "File closed" in place of the cause.
Future<void> writeBackupStream(File output, Stream<List<int>> chunks) async {
  final sink = output.openWrite();
  try {
    await sink.addStream(chunks);
    await sink.flush();
  } catch (_) {
    try {
      await sink.close();
    } on FileSystemException {
      // Closed by the failed stream.
    }
    rethrow;
  }
  await sink.close();
}

Future<void> _deleteCopiedFiles(Iterable<File> files) async {
  for (final file in files) {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException {
      // A leftover private snapshot file is harmless and will be removed with
      // the workspace after the operation.
    }
  }
}

final class _TraversalBudget {
  _TraversalBudget(this._remaining);

  int _remaining;

  void visit() {
    if (_remaining <= 0) {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
    }
    _remaining -= 1;
  }
}
