// 逐包核验版本索引、安装收据、声明文件与哈希，并校验插件会话状态的隔离身份。
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:nyx/core/storage/backup_section_participant.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/core/storage/strict_json.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';

import '../../domain/repositories/plugin_session_state_repository.dart';
import '../repositories/local_plugin_session_state_repository.dart';
import '../repositories/local_plugin_shared_document_repository.dart';
import 'plugin_installation_receipt.dart';
import 'plugin_installation_state_codec.dart';
import 'plugin_manifest_codec.dart';
import 'plugin_package_storage.dart';
import 'plugin_session_state_codec.dart';
import 'plugin_version_index.dart';

final class PluginBackupParticipant extends FileBackupParticipant {
  PluginBackupParticipant(this.documents, this.support);
  final Directory documents, support;
  static const _packages = PluginPackageStorage.directoryName;
  static const _installationState = PluginInstallationStateCodec.directoryName;
  static const _sessionState = LocalPluginSessionStateRepository.directoryName;
  static final _sessionStateFile = RegExp(
    '^$_sessionState/'
    r'[0-9a-f]{64}\.json$',
  );
  static final _installationStateFiles = <String>{
    '$_installationState/${PluginInstallationStateCodec.seedFilename}',
    '$_installationState/${PluginInstallationStateCodec.overridesFilename}',
  };
  @override
  BackupSection get section => BackupSection.plugins;
  @override
  int? get maxFileBytes => null;
  @override
  List<BackupStorageArea> get areas => areasFor(documents, support);

  static List<BackupStorageArea> areasFor(
    Directory? documents,
    Directory? support,
  ) => [
    if (support != null)
      BackupStorageArea(
        archivePath: _packages,
        target: Directory('${support.path}/$_packages'),
        isDirectory: true,
      ),
    if (support != null)
      BackupStorageArea(
        archivePath: _installationState,
        target: Directory('${support.path}/$_installationState'),
        isDirectory: true,
      ),
    if (documents != null)
      BackupStorageArea(
        archivePath: LocalPluginSharedDocumentRepository.fileName,
        target: File('${documents.path}/${LocalPluginSharedDocumentRepository.fileName}'),
        isDirectory: false,
      ),
    if (documents != null)
      BackupStorageArea(
        archivePath: _sessionState,
        target: Directory('${documents.path}/$_sessionState'),
        isDirectory: true,
      ),
  ];
  @override
  bool accepts(String path) {
    if (path == LocalPluginSharedDocumentRepository.fileName ||
        _sessionStateFile.hasMatch(path) ||
        _installationStateFiles.contains(path)) {
      return true;
    }
    final parts = path.split('/');
    return parts.length >= 3 &&
        parts[0] == _packages &&
        PluginManifestCodec.validId(parts[1]) &&
        (parts.length == 3
            ? parts[2] == PluginVersionIndex.filename
            : PluginManifestCodec.validDigest(parts[2]));
  }

  @override
  String recordKey(String path) {
    if (path.startsWith('$_packages/')) {
      return path.split('/').take(2).join('/');
    }
    return path.startsWith('$_installationState/') ? _installationState : path;
  }

  @override
  Future<BackupCommit> publish(
    Directory sectionRoot,
    Directory rollbackRoot,
  ) async {
    await _prepareRestoreStage(sectionRoot);
    return super.publish(sectionRoot, rollbackRoot);
  }

  @override
  Future<BackupCommit> publishRecoverable(
    Directory sectionRoot,
    Directory rollbackRoot,
  ) async {
    await _prepareRestoreStage(sectionRoot);
    return super.publishRecoverable(sectionRoot, rollbackRoot);
  }

  Future<void> _prepareRestoreStage(Directory sectionRoot) async {
    // 校验保持只读；只有明确发布恢复时才补齐旧备份缺失的状态。
    await validate(sectionRoot);
    final files = await stagedFiles(sectionRoot);
    final recoveredDigests = <String, String>{};
    for (final path in files.keys) {
      final parts = path.split('/');
      if (parts.length > 3 && parts[0] == _packages) {
        recoveredDigests[parts[1]] = parts[2];
      }
    }
    final missing = <String, List<int>>{
      for (final entry in recoveredDigests.entries)
        if (!files.containsKey(
          '$_packages/${entry.key}/${PluginVersionIndex.filename}',
        ))
          '$_packages/${entry.key}/${PluginVersionIndex.filename}':
              PluginVersionIndex(entry.value).encode(),
      if (!files.containsKey(
        '$_installationState/${PluginInstallationStateCodec.seedFilename}',
      ))
        '$_installationState/${PluginInstallationStateCodec.seedFilename}':
            PluginInstallationStateCodec.encodeSeed({
              ...PluginInstallationStateCodec.legacyBundledIds,
              ...recoveredDigests.keys,
            }),
      if (!files.containsKey(
        '$_installationState/${PluginInstallationStateCodec.overridesFilename}',
      ))
        '$_installationState/${PluginInstallationStateCodec.overridesFilename}':
            PluginInstallationStateCodec.encodeOverrides(const {}),
    };
    if (missing.isEmpty) return;
    // 暂存目录位于分区之外，中断遗留不会变成待恢复的未知插件文件。
    final staging = await sectionRoot.parent.createTemp('.plugin-restore-');
    try {
      for (final entry in missing.entries) {
        final pending = File('${staging.path}/${entry.key}');
        await pending.parent.create(recursive: true);
        await pending.writeAsBytes(entry.value, flush: true);
        final target = File('${sectionRoot.path}/${entry.key}');
        final parentType = await FileSystemEntity.type(
          target.parent.path,
          followLinks: false,
        );
        if (parentType != FileSystemEntityType.notFound &&
            parentType != FileSystemEntityType.directory) {
          throw const BackupFailure(BackupFailureKind.corrupted);
        }
        await target.parent.create(recursive: true);
        final type = await FileSystemEntity.type(
          target.path,
          followLinks: false,
        );
        if (type == FileSystemEntityType.file) continue;
        if (type != FileSystemEntityType.notFound) {
          throw const BackupFailure(BackupFailureKind.corrupted);
        }
        await pending.rename(target.path);
      }
    } finally {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException {
        // 已发布状态仍有效；恢复工作区统一回收未发布的临时文件。
      }
    }
  }

  @override
  Future<void> validateRecord(Map<String, File> files) async {
    try {
      await _validateRecord(files);
    } on PluginStateException catch (error) {
      if (error.issue == PluginStateIssue.limit) {
        throw const BackupFailure(BackupFailureKind.limitExceeded);
      }
      rethrow;
    }
  }

  Future<void> _validateRecord(Map<String, File> files) async {
    final path = files.keys.first;
    if (path == LocalPluginSharedDocumentRepository.fileName) {
      if (files.length != 1) throw const FormatException('Invalid shared documents backup');
      LocalPluginSharedDocumentRepository.decode(await readBackupFile(
        files.values.single, LocalPluginSharedDocumentRepository.maxBytes));
      return;
    }
    if (path.startsWith('$_installationState/')) {
      for (final entry in files.entries) {
        if (!_installationStateFiles.contains(entry.key)) {
          throw const FormatException('Invalid plugin installation state path');
        }
        final bytes = await readBackupFile(
          entry.value,
          PluginInstallationStateCodec.maxBytes,
        );
        if (entry.key ==
            '$_installationState/${PluginInstallationStateCodec.seedFilename}') {
          PluginInstallationStateCodec.decodeSeed(bytes);
        } else {
          PluginInstallationStateCodec.decodeOverrides(bytes);
        }
      }
      return;
    }
    if (_sessionStateFile.hasMatch(path)) {
      final bytes = await readBackupFile(
        files.values.single,
        PluginSessionStateCodec.maxBytes,
      );
      final raw = decodeStrictJson(
        bytes,
        maxBytes: PluginSessionStateCodec.maxBytes,
      );
      if (raw is! Map ||
          raw['sessionId'] is! String ||
          raw['pluginId'] is! String ||
          raw['digest'] is! String) {
        throw const FormatException('Invalid plugin state identity');
      }
      final scope = PluginStateScope(
        sessionId: raw['sessionId'] as String,
        pluginId: raw['pluginId'] as String,
        digest: raw['digest'] as String,
      );
      PluginSessionStateCodec.decode(bytes, scope);
      final hash = sha256.convert(
        utf8.encode('${scope.sessionId}\n${scope.pluginId}\n${scope.digest}'),
      );
      if (files.keys.single != '$_sessionState/$hash.json') {
        throw const FormatException('Plugin state filename mismatch');
      }
      return;
    }
    final idPrefix = recordKey(files.keys.first);
    final indexPath = '$idPrefix/${PluginVersionIndex.filename}';
    final indexFile = files[indexPath];
    final versions = <String, Map<String, File>>{};
    for (final entry in files.entries) {
      if (entry.key == indexPath) continue;
      if (!entry.key.startsWith('$idPrefix/') || !accepts(entry.key)) {
        throw const FormatException('Invalid plugin version path');
      }
      final prefix = entry.key.split('/').take(3).join('/');
      (versions[prefix] ??= {})[entry.key] = entry.value;
    }
    if (indexFile == null) {
      if (versions.length != 1) {
        throw const FormatException('Missing plugin version index');
      }
      final version = versions.entries.single;
      final receipt = await _validateVersion(version.key, version.value);
      if (receipt.requiresVersionIndex) {
        throw const FormatException('Missing plugin version index');
      }
      return;
    }
    final index = PluginVersionIndex.decode(
      await readBackupFile(indexFile, PluginVersionIndex.maxBytes),
    );
    final retainedPaths = index.retained.map((digest) => '$idPrefix/$digest');
    if (versions.length != index.retained.length ||
        !versions.keys.toSet().containsAll(retainedPaths)) {
      throw const FormatException('Plugin version index mismatch');
    }
    for (final entry in versions.entries) {
      await _validateVersion(entry.key, entry.value);
    }
  }

  Future<PluginInstallationReceipt> _validateVersion(
    String prefix,
    Map<String, File> files,
  ) async {
    final parts = prefix.split('/');
    final receiptFile = files['$prefix/.installation.json'];
    if (receiptFile == null) {
      throw const FormatException('Missing plugin receipt');
    }
    final bytes = await readBackupFile(
      receiptFile,
      PluginInstallationReceiptCodec.maxBytes,
    );
    decodeStrictJson(bytes, maxBytes: PluginInstallationReceiptCodec.maxBytes);
    final receipt = PluginInstallationReceiptCodec.decode(bytes);
    if (receipt.installation.manifest.id != parts[1] ||
        receipt.installation.digest != parts[2] ||
        files.length != receipt.hashes.length + 1) {
      throw const FormatException('Plugin receipt identity mismatch');
    }
    for (final entry in receipt.hashes.entries) {
      final file = files['$prefix/${entry.key}'];
      if (file == null) {
        throw const FormatException('Missing plugin indexed file');
      }
      final content = await readBackupFile(file, null);
      if (sha256.convert(content).toString() != entry.value) {
        throw const FormatException('Plugin indexed file digest mismatch');
      }
      if (entry.key == 'manifest.json') {
        final manifest = PluginManifestCodec.decode(content);
        if (jsonEncode(PluginManifestCodec.encode(manifest)) !=
            jsonEncode(
              PluginManifestCodec.encode(receipt.installation.manifest),
            )) {
          throw const FormatException('Plugin manifest receipt mismatch');
        }
      }
    }
    return receipt;
  }
}
