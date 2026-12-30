// 通过公共安全 ZIP 索引读取 CHARX，并保留角色导入专用失败分类。
import 'dart:typed_data';

import 'package:nyx/core/storage/safe_zip_index.dart';

import '../../domain/models/character_import_draft.dart';

void checkCharacterArchivePath(String path) {
  try {
    checkSafeArchivePath(path);
  } on UnsafeZipException {
    _invalid();
  }
}

// 兜底防 ZIP 炸弹 OOM（保留大卡包离线立绘/音频空间，同时守住移动端内存峰值）。
const _archiveSafetyLimits = SafeZipLimits(
  fileBytes: 64 * 1024 * 1024,
  totalBytes: 256 * 1024 * 1024,
  entries: 4096,
  compressionRatio: 100,
);

final class CharacterArchiveReader {
  CharacterArchiveReader(Uint8List bytes) {
    try {
      _index = SafeZipIndex(
        MemoryZipSource(bytes),
        limits: _archiveSafetyLimits,
        checkPath: checkCharacterArchivePath,
      );
    } on UnsafeZipException catch (error) {
      if (error.limitExceeded) {
        _tooLarge();
      }
      _invalid();
    }
  }

  late final SafeZipIndex _index;

  /// 包括目录的中央目录条目数，供不同导入类型在解压前应用自己的预算。
  int get entryCount => _index.entries.length;

  /// 只检查预检后的中央目录，不解压条目内容。
  bool containsFile(String path) => fileSize(path) != null;

  /// 提供预检后的解压大小，使可选图片能在读取前应用更小的预算。
  int? fileSize(String path) {
    final entry = _index.entries[path];
    return entry == null || entry.directory ? null : entry.size;
  }

  List<String> get filePaths => List.unmodifiable([
    for (final entry in _index.entries.values)
      if (!entry.directory) entry.name,
  ]);

  int get uncompressedBytes => _index.entries.values
      .where((entry) => !entry.directory)
      .fold(0, (total, entry) => total + entry.size);

  int get largestFileBytes => _index.entries.values
      .where((entry) => !entry.directory)
      .fold(0, (largest, entry) => entry.size > largest ? entry.size : largest);

  Uint8List? readFile(String path) {
    checkCharacterArchivePath(path);
    try {
      return _index.readFile(path);
    } on UnsafeZipException catch (error) {
      if (error.limitExceeded) {
        _tooLarge();
      }
      _invalid();
    }
  }
}

Never _tooLarge() =>
    throw const CharacterImportException(CharacterImportIssue.fileTooLarge);

Never _invalid() =>
    throw const CharacterImportException(CharacterImportIssue.invalidCard);
