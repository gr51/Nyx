// 逐包核验安装收据、声明文件与哈希，并校验插件会话状态的隔离身份。
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:nyx/core/storage/file_backup_participant.dart';
import 'package:nyx/core/storage/strict_json.dart';
import 'package:nyx/features/backup/domain/backup_section.dart';
import 'package:nyx/features/backup/domain/backup_failure.dart';
import '../../domain/repositories/plugin_session_state_repository.dart';
import '../repositories/local_plugin_session_state_repository.dart';
import 'plugin_archive_validator.dart';
import 'plugin_installation_receipt.dart';
import 'plugin_manifest_codec.dart';
import 'plugin_package_storage.dart';
import 'plugin_session_state_codec.dart';
import 'plugin_version_index.dart';

final class PluginBackupParticipant extends FileBackupParticipant {
  PluginBackupParticipant(this.documents, this.support);
  final Directory documents, support;
  static const _packages = PluginPackageStorage.directoryName;
  static const _sessionState = LocalPluginSessionStateRepository.directoryName;
  static final _state = RegExp('^$_sessionState/' r'[0-9a-f]{64}\.json$');
  @override
  BackupSection get section => BackupSection.plugins;
  @override
  List<BackupStorageArea> get areas => areasFor(documents, support);

  static List<BackupStorageArea> areasFor(Directory? documents, Directory? support) => [
    if (support != null)
      BackupStorageArea(archivePath: _packages, target: Directory('${support.path}/$_packages'), isDirectory: true),
    if (documents != null)
      BackupStorageArea(archivePath: _sessionState, target: Directory('${documents.path}/$_sessionState'), isDirectory: true),
  ];
  @override
  bool accepts(String path) {
    if (_state.hasMatch(path)) {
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
  String recordKey(String path) => path.startsWith('$_packages/') ? path.split('/').take(2).join('/') : path;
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
    if (_state.hasMatch(files.keys.first)) {
      final bytes = await readBackupFile(files.values.single, PluginSessionStateCodec.maxBytes);
      final raw = decodeStrictJson(bytes, maxBytes: PluginSessionStateCodec.maxBytes);
      if (raw is! Map || raw['sessionId'] is! String || raw['pluginId'] is! String || raw['digest'] is! String) {
        throw const FormatException('Invalid plugin state identity');
      }
      final scope = PluginStateScope(sessionId: raw['sessionId'] as String,
        pluginId: raw['pluginId'] as String, digest: raw['digest'] as String);
      PluginSessionStateCodec.decode(bytes, scope);
      final hash = sha256.convert(utf8.encode('${scope.sessionId}\n${scope.pluginId}\n${scope.digest}'));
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
      if (versions.length != 1) throw const FormatException('Missing plugin version index');
    } else {
      final index = PluginVersionIndex.decode(
        await readBackupFile(indexFile, PluginVersionIndex.maxBytes),
      );
      if (versions.length != index.retained.length ||
          !versions.keys.toSet().containsAll(
            index.retained.map((digest) => '$idPrefix/$digest'),
          )) {
        throw const FormatException('Plugin version index mismatch');
      }
    }
    for (final entry in versions.entries) {
      await _validateVersion(entry.key, entry.value);
    }
  }

  Future<void> _validateVersion(String prefix, Map<String, File> files) async {
    final parts = prefix.split('/');
    final receiptFile = files['$prefix/.installation.json'];
    if (receiptFile == null) {
      throw const FormatException('Missing plugin receipt');
    }
    final bytes = await readBackupFile(receiptFile, PluginInstallationReceiptCodec.maxBytes);
    final raw = decodeStrictJson(bytes, maxBytes: PluginInstallationReceiptCodec.maxBytes);
    if (raw is Map && raw['files'] is Map &&
        (raw['files'] as Map).length > const PluginPackageLimits().fileCount) {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
    }
    final receipt = PluginInstallationReceiptCodec.decode(bytes);
    if (receipt.installation.manifest.id != parts[1] || receipt.installation.digest != parts[2] ||
        files.length != receipt.hashes.length + 1) {
      throw const FormatException('Plugin receipt identity mismatch');
    }
    const limits = PluginPackageLimits();
    var total = 0;
    var js = 0;
    var css = 0;
    for (final entry in receipt.hashes.entries) {
      final file = files['$prefix/${entry.key}'];
      if (file == null) {
        throw const FormatException('Missing plugin indexed file');
      }
      final content = await readBackupFile(file, entry.key == 'manifest.json' ? 64 * 1024 : limits.fileBytes);
      if (sha256.convert(content).toString() != entry.value) {
        throw const FormatException('Plugin indexed file digest mismatch');
      }
      total += content.length;
      final lower = entry.key.toLowerCase();
      if (lower.endsWith('.js') || lower.endsWith('.mjs')) {
        js += content.length;
      }
      if (lower.endsWith('.css')) {
        css += content.length;
      }
      if (entry.key == 'manifest.json') {
        final manifest = PluginManifestCodec.decode(content);
        if (jsonEncode(PluginManifestCodec.encode(manifest)) !=
            jsonEncode(PluginManifestCodec.encode(receipt.installation.manifest))) {
          throw const FormatException('Plugin manifest receipt mismatch');
        }
      }
    }
    if (total > limits.totalBytes || js > limits.jsBytes || css > limits.cssBytes) {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
    }
  }
  @override
  Future<void> validateReferences(Map<String, File> files) async {
    final installed = <String>{};
    var total = 0;
    for (final entry in files.entries) {
      if (entry.key.startsWith('$_packages/')) {
        installed.add(entry.key.split('/')[1]);
        total += await entry.value.length();
      }
    }
    if (installed.length > 64 || total > 128 * 1024 * 1024) {
      throw const BackupFailure(BackupFailureKind.limitExceeded);
    }
  }
}
