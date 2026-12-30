// 在应用层拥有聊天 SQLite 仓库，协调备份冻结、整链排空与共享连接关闭。
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';
import 'package:nyx/core/storage/database_driver_port.dart';
import 'package:nyx/core/storage/drift_database_driver.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/core/storage/sqlite_driver_store.dart';
import 'package:nyx/features/rules/data/repositories/sqlite_rule_repository.dart';
import 'package:nyx/features/rules/domain/repositories/rule_repository.dart';
import 'package:nyx/features/stories/data/repositories/sqlite_card_storage_repository.dart';
import 'package:nyx/features/stories/domain/repositories/card_storage_repository.dart';
import 'package:nyx/features/tables/data/repositories/sqlite_table_repository.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';

/// 外部注入的仓库由注入者管理生命周期；传入的 store 则交由本 owner 关闭。
final class ChatPersistenceOwner implements BackupWriterLifecycleOwner {
  ChatPersistenceOwner({
    TableRepository? tables,
    RuleRepository? rules,
    CardStorageRepository? cardStorage,
    SqliteNamespaceStore? store,
    DatabaseDriverPort driver = const DriftDatabaseDriver(),
  }) : _store = store ?? driver.openDocumentStore() {
    _ownedTables = tables == null ? SqliteTableRepository(store: _store) : null;
    _ownedRules = rules == null ? SqliteRuleRepository(store: _store) : null;
    _ownedCardStorage = cardStorage == null
        ? SqliteCardStorageRepository(store: _store)
        : null;
    this.tables = tables ?? _ownedTables!;
    this.rules = rules ?? _ownedRules!;
    this.cardStorage = cardStorage ?? _ownedCardStorage!;
  }

  final SqliteNamespaceStore _store;
  late final SqliteTableRepository? _ownedTables;
  late final SqliteRuleRepository? _ownedRules;
  late final SqliteCardStorageRepository? _ownedCardStorage;
  late final TableRepository tables;
  late final RuleRepository rules;
  late final CardStorageRepository cardStorage;
  Future<void>? _closing;
  bool _closed = false;

  @override
  void pauseForBackup() {
    _ownedTables?.pauseForBackup();
    _ownedRules?.pauseForBackup();
    _ownedCardStorage?.pauseForBackup();
  }

  @override
  Future<void> drainForBackup() async {
    await Future.wait<void>([
      if (_ownedTables case final tables?) tables.drainForBackup(),
      if (_ownedRules case final rules?) rules.drainForBackup(),
      if (_ownedCardStorage case final cards?) cards.drainForBackup(),
    ]);
  }

  @override
  Future<void> resumeAfterBackup() async {
    await Future.wait<void>([
      if (_ownedTables case final tables?) tables.resumeAfterBackup(),
      if (_ownedRules case final rules?) rules.resumeAfterBackup(),
      if (_ownedCardStorage case final cards?) cards.resumeAfterBackup(),
    ]);
  }

  @override
  void retireAfterRestore() {
    _ownedTables?.retireAfterRestore();
    _ownedRules?.retireAfterRestore();
    _ownedCardStorage?.retireAfterRestore();
  }

  Future<void> close() {
    if (_closed) return Future<void>.value();
    return _closing ??= _close().then<void>(
      (_) {
        _closed = true;
      },
      onError: (Object error, StackTrace stackTrace) {
        _closing = null;
        Error.throwWithStackTrace(error, stackTrace);
      },
    );
  }

  Future<void> _close() async {
    retireAfterRestore();
    try {
      await Future.wait<void>([
        if (_ownedTables case final tables?) tables.dispose(),
        if (_ownedRules case final rules?) rules.dispose(),
        if (_ownedCardStorage case final cards?) cards.dispose(),
      ]);
    } finally {
      final store = _store;
      if (store is SqliteDriverStore) {
        await store.closeWithTimeout(const Duration(seconds: 5));
      } else {
        await store.close();
      }
    }
  }
}
