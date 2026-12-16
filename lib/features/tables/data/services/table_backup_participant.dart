// 核验会话表格的版本、结构和会话身份，并接入全量备份的原子分区恢复。
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/core/storage/sqlite_backup_participant.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';

import '../../domain/services/table_exchange_codec.dart';
import '../repositories/sqlite_table_repository.dart';

final class TableBackupParticipant extends SqliteBackupParticipant {
  TableBackupParticipant(super.store);

  @override
  BackupSection get section => BackupSection.tables;

  @override
  String get namespace => SqliteTableRepository.namespace;

  @override
  void validateDocument(SqliteRecord record) {
    const TableExchangeCodec().decodeDocument(record.document);
    final sessionId = record.document['sessionId'] as String;
    final key = 'session:${sha256.convert(utf8.encode(sessionId))}';
    if (record.key != key) {
      throw const FormatException('表格备份与会话身份不匹配');
    }
  }
}
