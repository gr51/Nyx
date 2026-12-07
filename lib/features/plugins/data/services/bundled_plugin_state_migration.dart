// 在可信预装工件首次进入会话前，原子收编旧发布的私有状态并保留当前覆盖。
import '../../domain/models/bundled_plugin_catalog.dart';
import '../../domain/models/plugin_package.dart';
import '../../domain/repositories/plugin_session_state_repository.dart';
import 'plugin_session_state_codec.dart';

Future<void> migrateBundledPluginState({
  required PluginSessionStateRepository repository,
  required BundledPluginEntry entry,
  required PluginInstallation installation,
  required String sessionId,
  required bool Function() isCurrent,
}) async {
  if (installation.source != PluginSource.appProvided ||
      installation.manifest.id != entry.id ||
      installation.digest != entry.digest) {
    return;
  }
  final sources = {...entry.previousDigests, ...entry.legacyStateDigests}
    ..remove(entry.digest);
  if (sources.isEmpty) return;
  final target = PluginStateScope(
    sessionId: sessionId,
    pluginId: entry.id,
    digest: entry.digest,
  );
  _checkCurrent(isCurrent);
  if (await repository.get(target, PluginSessionStateCodec.migrationKey) ==
      '1') {
    _checkCurrent(isCurrent);
    return;
  }
  final values = <String, String>{};
  for (final digest in sources) {
    _checkCurrent(isCurrent);
    final old = await repository.read(
      PluginStateScope(
        sessionId: sessionId,
        pluginId: entry.id,
        digest: digest,
      ),
    );
    _checkCurrent(isCurrent);
    for (final entry in old.entries) {
      if (entry.key == PluginSessionStateCodec.migrationKey) continue;
      values.putIfAbsent(entry.key, () => entry.value);
    }
  }
  values[PluginSessionStateCodec.migrationKey] = '1';
  if (repository is! PluginSessionStateMergeMissing) {
    throw const PluginStateException(PluginStateIssue.unavailable);
  }
  final atomic = repository as PluginSessionStateMergeMissing;
  for (var attempt = 0; attempt < 4; attempt++) {
    _checkCurrent(isCurrent);
    final before = await atomic.readSnapshot(target);
    _checkCurrent(isCurrent);
    if (before.values[PluginSessionStateCodec.migrationKey] == '1') return;
    try {
      await atomic.mergeMissing(
        target,
        values,
        expectedGeneration: before.generation,
        isCurrent: isCurrent,
      );
      _checkCurrent(isCurrent);
      return;
    } on PluginStateException catch (error) {
      if (error.issue != PluginStateIssue.stale ||
          attempt == 3 ||
          !isCurrent()) {
        rethrow;
      }
    }
  }
}

void _checkCurrent(bool Function() isCurrent) {
  if (!isCurrent()) {
    throw const PluginStateException(PluginStateIssue.stale);
  }
}
