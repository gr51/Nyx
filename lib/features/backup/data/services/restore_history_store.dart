// 在应用私有 support 目录持久化最近一次恢复的时间、结果与分区，供恢复诊断页只读展示。
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:nyx/core/storage/strict_json.dart';

import '../../domain/backup_section.dart';
import '../../domain/restore_diagnosis.dart';

/// 单条覆盖写入：同目录暂存后 rename，读取严格校验字段。
final class RestoreHistoryStore {
  const RestoreHistoryStore();

  static const fileName = 'restore-history-v1.json';
  static const _format = 'nyx-restore-history';
  static const _version = 1;
  static const _maxBytes = 4 * 1024;

  Future<RestoreRecord?> read(Directory support) async {
    final file = File.fromUri(support.uri.resolve(fileName));
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file) {
      throw const FormatException('Invalid restore history entity');
    }
    final bytes = await file.readAsBytes();
    final object = strictObject(
      decodeStrictJson(bytes, maxBytes: _maxBytes, maxDepth: 3),
      const {'format', 'version', 'at', 'outcome', 'sections'},
    );
    final at = object['at'];
    final names = object['sections'];
    final outcome = RestoreOutcome.values
        .where((value) => value.name == object['outcome'])
        .firstOrNull;
    if (object['format'] != _format ||
        object['version'] != _version ||
        at is! String ||
        outcome == null ||
        names is! List ||
        names.length > BackupSection.values.length) {
      throw const FormatException('Invalid restore history');
    }
    final sections = <BackupSection>{};
    for (final name in names) {
      final section = BackupSection.values
          .where((value) => value.name == name)
          .firstOrNull;
      if (section == null || !sections.add(section)) {
        throw const FormatException('Invalid restore history section');
      }
    }
    final time = DateTime.parse(at);
    if (!time.isUtc) throw const FormatException('Restore history must be UTC');
    return RestoreRecord(
      at: time,
      outcome: outcome,
      sections: Set.unmodifiable(sections),
    );
  }

  Future<void> write(Directory support, RestoreRecord record) async {
    final target = File.fromUri(support.uri.resolve(fileName));
    final existing = await FileSystemEntity.type(target.path, followLinks: false);
    if (existing != FileSystemEntityType.notFound &&
        existing != FileSystemEntityType.file) {
      throw const FileSystemException('Invalid restore history entity');
    }
    final nonce = List.generate(
      8,
      (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final staged = File.fromUri(support.uri.resolve('.$fileName-$nonce.tmp'));
    try {
      await staged.writeAsString(
        jsonEncode({
          'format': _format,
          'version': _version,
          'at': record.at.toUtc().toIso8601String(),
          'outcome': record.outcome.name,
          'sections': [
            for (final section in BackupSection.values)
              if (record.sections.contains(section)) section.name,
          ],
        }),
        flush: true,
      );
      await staged.rename(target.path);
    } catch (_) {
      if (await staged.exists()) await staged.delete();
      rethrow;
    }
  }
}
