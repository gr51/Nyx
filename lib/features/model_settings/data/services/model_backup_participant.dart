// 生成无凭据模型快照，并通过现有串行提交路径恢复及回滚加密配置。
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:nyx/core/storage/backup_section_participant.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/backup/domain/backup_usage.dart';
import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_connection_validation.dart';
import '../../domain/models/model_provider.dart';
import 'model_configuration_exchange.dart';
import 'model_configuration_store.dart';

final class ModelBackupParticipant implements BackupSectionParticipant {
  const ModelBackupParticipant(this.store);
  final ModelConfigurationStore store;
  static const fileName = 'configuration.json';
  @override
  BackupSection get section => BackupSection.models;
  Future<List<int>> snapshot() async {
    final configuration = await store.load();
    try {
      return await _encodeSnapshot(configuration);
    } on ModelConfigurationExchangeLimit {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
    }
  }
  @override
  Future<BackupCollection> collect(Directory sectionRoot) async {
    final bytes = await snapshot();
    await sectionRoot.create(recursive: true);
    await File('${sectionRoot.path}/$fileName').writeAsBytes(bytes, flush: true);
    return BackupCollection(files: [BackupStagedFile(relativePath: fileName, byteCount: bytes.length)]);
  }
  static Future<ModelConfiguration> readStage(Directory root) async {
    final entries = await root.list(followLinks: false).take(2).toList();
    if (entries.length != 1 || entries.single.uri.pathSegments.last != fileName) {
      throw const FormatException('Invalid model backup files');
    }
    try {
      return ModelConfigurationExchange.parseBackup(await readBackupFile(File('${root.path}/$fileName'), ModelConfigurationExchange.maxBytes));
    } on ModelConfigurationExchangeLimit {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
    }
  }
  @override
  Future<void> validate(Directory sectionRoot) async {
    await readStage(sectionRoot);
  }
  static ModelConfiguration retainCredentials(
    ModelConfiguration backup,
    ModelConfiguration local,
  ) => ModelConfiguration(
    providers: [
      for (final provider in backup.providers)
        _retainProviderCredentials(provider, local.provider(provider.id)),
    ],
    groups: backup.groups,
    currentTarget: backup.currentTarget,
    contextTokens: backup.contextTokens,
  );

  static ModelProvider _retainProviderCredentials(
    ModelProvider backup,
    ModelProvider? local,
  ) {
    final backupEndpoint = _normalizedEndpoint(backup.baseUrl);
    final localEndpoint = local == null
        ? null
        : _normalizedEndpoint(local.baseUrl);
    final localHeaders = <String, String>{};
    var localApiKey = '';
    if (local != null &&
        backupEndpoint != null &&
        localEndpoint == backupEndpoint) {
      localApiKey = local.apiKey;
      for (final entry in local.headers.entries) {
        localHeaders[entry.key.toLowerCase()] = entry.value;
      }
    }
    return ModelProvider(
      id: backup.id,
      name: backup.name,
      baseUrl: backup.baseUrl,
      apiKey: localApiKey,
      modelIds: backup.modelIds,
      headers: {
        for (final name in backup.headers.keys)
          name: localHeaders[name.toLowerCase()] ?? '',
      },
      extraBody: backup.extraBody,
      protocol: backup.protocol,
      reasoningEffort: backup.reasoningEffort,
      thinkingMode: backup.thinkingMode,
    );
  }

  static String? _normalizedEndpoint(String value) {
    try {
      return ModelConnectionValidation.normalizeBaseUrl(value);
    } catch (_) {
      return null;
    }
  }

  /// Applies already decoded credential-free backup bytes through the normal
  /// serial store and returns a revision-checked rollback handle.
  Future<BackupCommit> replaceConfiguration(ModelConfiguration backup) async {
    return _commitConfiguration(backup);
  }
  @override
  Future<BackupCommit> publish(Directory sectionRoot, Directory rollbackRoot) async {
    final backup = await readStage(sectionRoot);
    return _commitConfiguration(backup);
  }

  Future<BackupCommit> _commitConfiguration(
    ModelConfiguration backup,
  ) async {
    final previous = await store.load();
    final desired = retainCredentials(backup, previous);
    final commit = _ModelCommit(store, previous);
    try {
      await store.commit(desired, expectedRevision: previous.revision);
    } catch (error, stackTrace) {
      try {
        // A failed acknowledgement may still have reached encrypted storage.
        await commit.rollback();
      } catch (_) {
        throw BackupCommitFailure(commit);
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
    return commit;
  }
  @override
  Future<BackupSectionUsage> measure() async => BackupSectionUsage(section: section, entryCount: 1, byteCount: (await snapshot()).length);
}

Future<List<int>> _encodeSnapshot(ModelConfiguration configuration) =>
    Isolate.run(() => utf8.encode(ModelConfigurationExchange.encodeBackup(configuration)));

final class _ModelCommit implements BackupCommit {
  const _ModelCommit(this.store, this.previous);
  final ModelConfigurationStore store;
  final ModelConfiguration previous;
  @override
  Future<void> rollback() async {
    final current = await store.load();
    await store.commit(previous, expectedRevision: current.revision);
  }
  @override
  Future<void> finalizeCommit() async {}
}
