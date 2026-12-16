// 在可信预装工件首次进入会话前，原子收编旧发布的私有状态并保留当前覆盖。
import '../../domain/models/bundled_plugin_catalog.dart';
import '../../domain/models/plugin_package.dart';
import '../../domain/repositories/plugin_session_state_repository.dart';
import 'plugin_session_state_codec.dart';

final _migratedBundledStateScopes = Expando<Set<String>>('migratedBundledStateScopes');
int _bundledMigrationEpoch = 0;
final _migratedBundledStateEpoch = Expando<int>('migratedBundledStateEpoch');

void clearBundledPluginStateMigrationCache([
  PluginSessionStateRepository? repository,
]) {
  if (repository == null) {
    _bundledMigrationEpoch++;
    return;
  }
  _migratedBundledStateScopes[repository]?.clear();
}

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
  if (_migratedBundledStateEpoch[repository] != _bundledMigrationEpoch) {
    _migratedBundledStateEpoch[repository] = _bundledMigrationEpoch;
    _migratedBundledStateScopes[repository]?.clear();
  }
  final migrated = _migratedBundledStateScopes[repository] ??= <String>{};
  final cacheKey = '$sessionId|${entry.id}|${entry.digest}';
  if (migrated.contains(cacheKey)) {
    return;
  }
  void recordMigrated() {
    if (migrated.length >= 256) {
      migrated.remove(migrated.first);
    }
    migrated.add(cacheKey);
  }
  final target = PluginStateScope(
    sessionId: sessionId,
    pluginId: entry.id,
    digest: entry.digest,
  );
  _checkCurrent(isCurrent);
  if (await repository.get(target, PluginSessionStateCodec.migrationKey) ==
      '1') {
    _checkCurrent(isCurrent);
    recordMigrated();
    return;
  }
  final values = <String, String>{};
  final sourceScopes = [
    for (final digest in sources)
      PluginStateScope(
        sessionId: sessionId,
        pluginId: entry.id,
        digest: digest,
      ),
  ];
  if (repository is PluginSessionStateBatchRead) {
    _checkCurrent(isCurrent);
    final snapshots = await (repository as PluginSessionStateBatchRead)
        .readMany(sourceScopes);
    _checkCurrent(isCurrent);
    for (final old in snapshots) {
      for (final item in old.entries) {
        if (item.key == PluginSessionStateCodec.migrationKey) continue;
        values.putIfAbsent(item.key, () => item.value);
      }
    }
  } else {
    for (final scope in sourceScopes) {
      _checkCurrent(isCurrent);
      final old = await repository.read(scope);
      _checkCurrent(isCurrent);
      for (final item in old.entries) {
        if (item.key == PluginSessionStateCodec.migrationKey) continue;
        values.putIfAbsent(item.key, () => item.value);
      }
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
    if (before.values[PluginSessionStateCodec.migrationKey] == '1') {
      recordMigrated();
      return;
    }
    try {
      await atomic.mergeMissing(
        target,
        values,
        expectedGeneration: before.generation,
        isCurrent: isCurrent,
      );
      _checkCurrent(isCurrent);
      recordMigrated();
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
