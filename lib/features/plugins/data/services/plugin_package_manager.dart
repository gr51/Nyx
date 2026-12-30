// 通过真实安装仓库管理通用插件包，将私有下载来源保存在固定全局状态域。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../domain/models/plugin_package.dart';
import '../../domain/repositories/plugin_package_repository.dart';
import '../../domain/repositories/plugin_session_state_repository.dart';
import 'plugin_manifest_codec.dart';
import 'plugin_package_downloader.dart';
import 'plugin_session_state_codec.dart';

/// 下载由宿主注入；公开结果只含安装身份和操作事实，不包含来源链接或本地路径。
final class PluginPackageManager {
  PluginPackageManager(this._packages, this._states, this._download);

  final PluginInstallationRepository _packages;
  final PluginSessionStateRepository _states;
  final DownloadPluginPackage _download;
  static final _queues = Map<Object, Future<void>>.identity();
  static final _sourceScope = PluginStateScope(
    sessionId: 'plugin-packages-global',
    pluginId: 'nyx_package_manager',
    digest: '0000000000000000000000000000000000000000000000000000000000000000',
  );

  /// 列出统一安装目录；此操作不发起下载。
  Future<List<Map<String, Object?>>> list() async {
    final entries = await _packages.listRegistryEntries();
    final sources = await _sourceValues();
    return List.unmodifiable([
      for (final entry in entries) _summary(entry, sources: sources),
    ]);
  }

  /// 只接受真实 .tpg 工件链接；expectedDigest 可用于固定下载内容的 SHA-256。
  Future<Map<String, Object?>> install(
    String url, {
    String? expectedId,
    String? expectedDigest,
    required bool Function() checkCurrent,
  }) => _serialized(() async {
    final current = _lease(checkCurrent);
    _check(current);
    if (expectedId != null) _checkId(expectedId);
    if (expectedDigest != null &&
        !PluginManifestCodec.validDigest(expectedDigest)) {
      throw const PluginPackageException('integrity', '插件包摘要无效');
    }
    final source = _artifactUrl(url);
    final preview = await _downloadPreview(
      source,
      expectedId: expectedId,
      expectedDigest: expectedDigest,
      current: current,
    );
    final entry = _find(
      await _packages.listRegistryEntries(),
      preview.manifest.id,
    );
    _check(current);
    final previous = entry?.installed == true
        ? entry!.installation?.digest
        : null;
    _checkPrevious(preview, previous);
    final encoded = await _prepareSource(preview, source);
    final installation = await _confirm(
      preview,
      previousDigest: previous,
      current: current,
    );
    await _saveSource(installation.manifest.id, encoded, current);
    return {
      ..._summary(_external(installation), hasSource: true),
      'updated': previous != null && previous != installation.digest,
      'reinstalled': false,
      'upToDate': true,
    };
  });

  /// 从安装时记录的工件来源检查并更新；维护者与预装来源不改变更新流程。
  Future<Map<String, Object?>> update(
    String id, {
    bool reinstall = false,
    required bool Function() checkCurrent,
  }) => _serialized(() async {
    final current = _lease(checkCurrent);
    _check(current);
    _checkId(id);
    final entry = _find(await _packages.listRegistryEntries(), id);
    _check(current);
    if (entry == null || !entry.installed) {
      throw const PluginPackageException('not_found', '插件未安装');
    }
    final sources = await _sourceValues();
    final source = _sourceFor(entry.record, sources);
    if (source == null) {
      throw UnsupportedError('此插件没有匹配当前摘要的工件来源，请通过 .tpg 链接安装');
    }
    _check(current);
    final preview = await _downloadPreview(
      source,
      expectedId: id,
      current: current,
    );
    final previous = entry.installation?.digest;
    _checkPrevious(preview, previous);
    final encoded = await _prepareSource(preview, source);
    final installation = await _confirm(
      preview,
      previousDigest: previous,
      reinstall: reinstall,
      current: current,
    );
    await _saveSource(id, encoded, current);
    return {
      ..._summary(_external(installation), hasSource: true),
      'updated': entry.record.digest != installation.digest,
      'reinstalled': reinstall && previous == installation.digest,
      'upToDate': true,
    };
  });

  /// 返回此次是否实际移除了安装，重复操作不产生第二次卸载。
  Future<bool> remove(
    String id, {
    required bool Function() checkCurrent,
  }) => _serialized(() async {
    final current = _lease(checkCurrent);
    _check(current);
    _checkId(id);
    final entry = _find(await _packages.listRegistryEntries(), id);
    _check(current);
    if (entry == null || !entry.installed) return false;
    await _packages.remove(
      id,
      expectedDigest: entry.record.digest,
      isCurrent: current,
    );
    // 卸载自身可合法撤销租约；残余来源按摘要匹配，不再为清理继续写入。
    if (!current()) return true;
    try {
      await _states.set(_sourceScope, _sourceKey(id), '', isCurrent: current);
    } catch (_) {
      throw const PluginPackageException('source_storage', '插件已移除，来源记录清理失败');
    }
    return true;
  });

  Future<T> _serialized<T>(Future<T> Function() operation) async {
    final identity = _packages.packageWriteIdentity;
    final previous = _queues[identity];
    final done = Completer<void>();
    _queues[identity] = done.future;
    if (previous != null) await previous;
    try {
      return await operation();
    } finally {
      done.complete();
      if (identical(_queues[identity], done.future)) _queues.remove(identity);
    }
  }

  Future<PluginInstallPreview> _downloadPreview(
    Uri source, {
    String? expectedId,
    String? expectedDigest,
    required bool Function() current,
  }) async {
    _check(current);
    late final List<int> bytes;
    try {
      bytes = List<int>.unmodifiable(await _download(source));
    } catch (_) {
      _check(current);
      throw const PluginPackageException('download_failed', '无法下载插件包');
    }
    _check(current);
    if (bytes.isEmpty || bytes.any((byte) => byte < 0 || byte > 255)) {
      throw const PluginPackageException('invalid_package', '下载的插件包无效');
    }
    final digest = sha256.convert(bytes).toString();
    if (expectedDigest != null && expectedDigest != digest) {
      throw const PluginPackageException('integrity', '下载的插件包摘要不匹配');
    }
    final preview = await _packages.preview(bytes);
    _check(current);
    _checkId(preview.manifest.id);
    if (preview.digest != digest ||
        (expectedId != null && preview.manifest.id != expectedId)) {
      throw const PluginPackageException('integrity', '插件包身份或摘要不匹配');
    }
    return preview;
  }

  Future<PluginInstallation> _confirm(
    PluginInstallPreview preview, {
    required String? previousDigest,
    bool reinstall = false,
    required bool Function() current,
  }) async {
    _check(current);
    final installation =
        previousDigest != null && previousDigest != preview.digest
        ? await _packages.confirmUpgrade(
            preview,
            grants: preview.manifest.capabilities,
            isCurrent: current,
          )
        : await _packages.confirm(
            preview,
            grants: preview.manifest.capabilities,
            expectedDigest: previousDigest,
            reinstall: reinstall,
            isCurrent: current,
          );
    if (installation.manifest.id != preview.manifest.id ||
        installation.digest != preview.digest) {
      throw const PluginPackageException('integrity', '安装结果与已确认插件包不一致');
    }
    return installation;
  }

  Future<Map<String, String>> _sourceValues() async {
    try {
      return await _states.read(_sourceScope);
    } catch (_) {
      throw const PluginPackageException('source_storage', '无法读取插件来源记录');
    }
  }

  Future<String> _prepareSource(
    PluginInstallPreview preview,
    Uri source,
  ) async {
    final encoded = jsonEncode({
      'url': source.toString(),
      'digest': preview.digest,
    });
    final values = await _sourceValues();
    try {
      // 在包发布前检查状态文档配额，避免可预见的来源写入失败。
      PluginSessionStateCodec.encode({
        ...values,
        _sourceKey(preview.manifest.id): encoded,
      }, _sourceScope);
    } catch (_) {
      throw const PluginPackageException('source_storage', '插件来源记录超过存储上限');
    }
    return encoded;
  }

  Future<void> _saveSource(
    String id,
    String value,
    bool Function() current,
  ) async {
    try {
      await _states.set(
        _sourceScope,
        _sourceKey(id),
        value,
        isCurrent: current,
      );
    } catch (_) {
      throw const PluginPackageException(
        'source_storage',
        '插件已安装，来源记录写入失败；请通过原链接重新安装以恢复更新',
      );
    }
  }

  Uri? _sourceFor(PluginInstallationRecord record, Map<String, String> values) {
    final encoded = values[_sourceKey(record.id)];
    if (encoded == null || encoded.isEmpty) return null;
    try {
      final value = jsonDecode(encoded);
      if (value is! Map ||
          value['digest'] != record.digest ||
          value['url'] is! String) {
        return null;
      }
      return _artifactUrl(value['url'] as String);
    } catch (_) {
      return null;
    }
  }

  Map<String, Object?> _summary(
    PluginRegistryEntry entry, {
    Map<String, String> sources = const {},
    bool hasSource = false,
  }) {
    final record = entry.record;
    return {
      'id': record.id,
      'name': record.name,
      'version': record.version,
      'digest': record.digest,
      'source': record.source.id,
      'bundled': entry.isAppProvided,
      'installed': entry.installed,
      'enabled': entry.enabled,
      'installedAt': record.installedAt?.toUtc().toIso8601String(),
      'capabilities': record.capabilityIds.toList()..sort(),
      'updatable':
          entry.installed && (hasSource || _sourceFor(record, sources) != null),
      'removable': entry.installed,
    };
  }

  static PluginRegistryEntry _external(PluginInstallation installation) =>
      PluginRegistryEntry(
        record: installation.record,
        installed: true,
        enabled: true,
        installation: installation,
      );

  static PluginRegistryEntry? _find(
    List<PluginRegistryEntry> entries,
    String id,
  ) {
    final matches = entries.where((entry) => entry.record.id == id);
    if (matches.length > 1) {
      throw const PluginPackageException('conflict', '插件安装身份重复');
    }
    return matches.isEmpty ? null : matches.single;
  }

  static void _checkPrevious(PluginInstallPreview preview, String? digest) {
    if (preview.previousDigest != digest ||
        (digest != null && !PluginManifestCodec.validDigest(digest))) {
      throw const PluginPackageException('conflict', '插件版本已变化，请重新操作');
    }
  }

  static Uri _artifactUrl(String raw) {
    final url = parsePluginPackageUrl(raw);
    if (!url.path.toLowerCase().endsWith('.tpg') || url.hasFragment) {
      throw const PluginPackageException('invalid_url', '请提供实际的 .tpg 插件包链接');
    }
    return url;
  }

  static String _sourceKey(String id) => 'source.$id';

  static void _checkId(String id) {
    if (!PluginManifestCodec.validId(id)) {
      throw const PluginPackageException('path', '插件身份无效');
    }
  }

  // 宿主回调可能通过抛错撤销租约；不让底层错误消息带出凭据或宿主内部对象。
  static bool Function() _lease(bool Function() checkCurrent) => () {
    try {
      return checkCurrent();
    } catch (_) {
      return false;
    }
  };

  static void _check(bool Function() current) {
    if (!current()) {
      throw const PluginPackageException('stale', '插件操作已失效，请重试');
    }
  }
}
