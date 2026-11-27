// 校验原生规则包及变量模式，并以独立 SQLite 分区参与全量备份和回滚。
import 'package:nyx/core/storage/sqlite_backup_participant.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';

import '../mappers/rule_pack_codec.dart';
import '../repositories/sqlite_rule_repository.dart';

final class RuleBackupParticipant extends SqliteBackupParticipant {
  RuleBackupParticipant(super.store);

  @override
  BackupSection get section => BackupSection.rules;

  @override
  String get namespace => SqliteRuleRepository.namespace;

  @override
  void validateDocument(SqliteRecord record) {
    if (!record.key.startsWith('session_') ||
        record.key.substring('session_'.length).trim().isEmpty) {
      throw const FormatException('规则备份会话身份无效');
    }
    final pack = RulePackCodec.fromJson(record.document);
    pack.validate();
    // 与编解码器识别的字段逐层对照，拒绝会在恢复时被静默丢弃的字段。
    _checkFields(record.document, RulePackCodec.toJson(pack));
  }

  void _checkFields(Object? value, Object? canonical) {
    if (value is Map && canonical is Map) {
      for (final key in value.keys) {
        if (!canonical.containsKey(key)) {
          throw const FormatException('规则备份包含未知字段');
        }
        _checkFields(value[key], canonical[key]);
      }
    } else if (value is List && canonical is List) {
      if (value.length != canonical.length) {
        throw const FormatException('规则备份列表结构无效');
      }
      for (var index = 0; index < value.length; index++) {
        _checkFields(value[index], canonical[index]);
      }
    }
  }
}
