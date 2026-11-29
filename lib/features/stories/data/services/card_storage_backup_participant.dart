// 严格校验卡片键值文档并通过现有 SQLite 分区事务完成备份与回滚。
import 'package:nyx/core/storage/backup_section.dart';
import 'package:nyx/core/storage/sqlite_backup_participant.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';

import '../repositories/sqlite_card_storage_repository.dart';

final class CardStorageBackupParticipant extends SqliteBackupParticipant {
  CardStorageBackupParticipant(super.store);

  @override
  BackupSection get section => BackupSection.cardStorage;

  @override
  String get namespace => SqliteCardStorageRepository.namespace;

  @override
  void validateDocument(SqliteRecord record) {
    final key = record.key;
    final validKey = key.startsWith('session-hash:')
        ? RegExp(r'^session-hash:[0-9a-f]{64}$').hasMatch(key)
        : key.startsWith('session:') && key.length > 'session:'.length;
    final document = record.document;
    final entries = document['entries'];
    if (!validKey ||
        document.length != 2 ||
        document['version'] is! int ||
        document['version'] != 1 ||
        entries is! Map ||
        entries.length > SqliteCardStorageRepository.maxEntries) {
      throw const FormatException('Invalid card storage document');
    }
    final values = <String, String>{};
    for (final item in entries.entries) {
      if (item.key is! String || item.value is! String) {
        throw const FormatException('Invalid card storage entry');
      }
      values[item.key as String] = item.value as String;
    }
    try {
      SqliteCardStorageRepository.checkEntries(values);
    } on StateError {
      throw const FormatException('Card storage limits exceeded');
    }
  }
}
