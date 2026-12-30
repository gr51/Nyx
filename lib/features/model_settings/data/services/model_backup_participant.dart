// 生成无凭据模型备份，并协调加密配置的发布、持久回滚和终态清理。
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:nyx/core/storage/backup_section_participant.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/core/storage/backup_failure.dart';
import 'package:nyx/core/storage/backup_section.dart';
import 'package:nyx/core/storage/backup_usage.dart';
import '../../domain/models/model_configuration.dart';
import '../../domain/models/model_configuration_failure.dart';
import '../../domain/models/model_connection_validation.dart';
import '../../domain/models/model_provider.dart';
import 'model_configuration_exchange.dart';
import 'model_configuration_mapper.dart';
import 'model_configuration_revision.dart';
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
    purposeTargets: backup.purposeTargets,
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
      defaultUserAgent: backup.defaultUserAgent,
      streaming: backup.streaming,
      modelStreaming: backup.modelStreaming,
      modelContextTokens: backup.modelContextTokens,
      requestTimeoutSeconds: backup.requestTimeoutSeconds,
    );
  }

  static String? _normalizedEndpoint(String value) {
    try {
      return ModelConnectionValidation.normalizeBaseUrl(value);
    } catch (_) {
      return null;
    }
  }

  /// 调用方先持久记录发布意图，再暂存并发布模型配置。
  Future<void> publishRecoverable(
    ModelConfiguration backup,
    String transactionId,
  ) => store.publishRecovery(
    transactionId,
    (previous) => retainCredentials(backup, previous),
  );

  Future<void> recoverRollback(String transactionId) =>
      store.rollbackRecovery(transactionId);

  /// 提交或回滚决议持久化后，释放安全存储中的快照。
  Future<void> finalizeRecovery(String transactionId) =>
      store.clearRecovery(transactionId);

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
    final expected = ModelConfigurationRevision.next(desired, previous);
    try {
      final published = await store.commit(
        desired,
        expectedRevision: previous.revision,
      );
      return _ModelCommit(store, previous, published);
    } catch (error, stackTrace) {
      if (error is! ModelConfigurationFailure ||
          error.kind != ModelConfigurationFailureKind.save) {
        Error.throwWithStackTrace(error, stackTrace);
      }
      // 写入确认失败时只回滚本次预期版本，不能覆盖排队期间产生的新配置。
      final commit = _ModelCommit(store, previous, expected);
      try {
        await commit.rollback();
      } catch (_) {
        throw BackupCommitFailure(commit);
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }
  @override
  Future<BackupSectionUsage> measure() async => BackupSectionUsage(section: section, entryCount: 1, byteCount: (await snapshot()).length);
}

Future<List<int>> _encodeSnapshot(ModelConfiguration configuration) =>
    Isolate.run(() => utf8.encode(ModelConfigurationExchange.encodeBackup(configuration)));

final class _ModelCommit implements BackupCommit {
  _ModelCommit(
    this.store,
    ModelConfiguration previous,
    ModelConfiguration published,
  ) : _snapshots = (previous: previous, published: published);

  final ModelConfigurationStore store;
  ({ModelConfiguration previous, ModelConfiguration published})? _snapshots;
  Future<void>? _rollbackAttempt;
  bool _rollbackDecided = false;
  bool _rollingBack = false;

  @override
  Future<void> rollback() {
    final snapshots = _snapshots;
    if (snapshots == null) return Future<void>.value();
    if (_rollingBack) return _rollbackAttempt!;
    // 在首次异步读取前锁定回滚方向；失败后允许重试，但不能改作提交。
    _rollbackDecided = true;
    _rollingBack = true;
    return _rollbackAttempt = _rollback(
      snapshots.previous,
      snapshots.published,
    ).whenComplete(() {
      _rollingBack = false;
    });
  }

  Future<void> _rollback(
    ModelConfiguration previous,
    ModelConfiguration published,
  ) async {
    final current = await store.load();
    final record = ModelConfigurationMapper.encode(current);
    if (record == ModelConfigurationMapper.encode(previous) ||
        record == ModelConfigurationMapper.encode(
          ModelConfigurationRevision.next(previous, published),
        )) {
      // 发布尚未落盘，或上次回滚已落盘但确认失败，均不重复写入。
      _snapshots = null;
      return;
    }
    if (record != ModelConfigurationMapper.encode(published)) {
      throw const ModelConfigurationFailure(
        ModelConfigurationFailureKind.conflict,
      );
    }
    await store.commit(previous, expectedRevision: published.revision);
    _snapshots = null;
  }

  @override
  Future<void> finalizeCommit() {
    if (_rollbackDecided) return _rollbackAttempt!;
    // 提交决议同步生效并释放含凭据的内存快照，后续回滚成为空操作。
    _snapshots = null;
    return Future<void>.value();
  }
}
