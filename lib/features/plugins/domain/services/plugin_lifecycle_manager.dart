// 管理 Nyx 原生插件的安装、升级、版本回退与启用状态。

import '../models/plugin_package.dart';
import '../models/plugin_version.dart';
import 'nyx_plugin_sdk.dart';

final class PluginLifecycleInstallation {
  const PluginLifecycleInstallation({
    required this.current,
    this.previous,
    required this.enabled,
  });

  final NyxPluginRelease current;
  final NyxPluginRelease? previous;

  /// 用户启用意图。
  final bool enabled;
  bool get canRollback => previous != null;
}

/// 已提交的版本及会话意图。应用可保存此快照并在新会话宿主中恢复。
final class PluginLifecycleSnapshot {
  PluginLifecycleSnapshot({
    required this.sessionId,
    Map<String, PluginLifecycleInstallation> installations = const {},
  }) : installations = Map.unmodifiable(installations);

  final String sessionId;
  final Map<String, PluginLifecycleInstallation> installations;

  Set<String> get enabledPluginIds => Set.unmodifiable([
    for (final entry in installations.entries)
      if (entry.value.enabled) entry.key,
  ]);
}

enum PluginLifecycleStatus { notInstalled, disabled, active }

/// 版本状态仅在插件运行时更新成功后提交；加载器负责保留 current/previous 对应的包。
final class PluginLifecycleManager {
  PluginLifecycleManager({required this.runtime, required String appVersion})
    : _appVersion = PluginVersion.parseApp(appVersion),
      _snapshot = PluginLifecycleSnapshot(sessionId: runtime.sessionId);

  final NyxPluginRuntimeRegistry runtime;
  final PluginVersion _appVersion;
  PluginLifecycleSnapshot _snapshot;
  bool _changing = false;

  PluginLifecycleSnapshot get snapshot => _snapshot;

  PluginLifecycleStatus statusOf(String id) {
    final installation = _snapshot.installations[id];
    if (installation == null) return PluginLifecycleStatus.notInstalled;
    if (!installation.enabled) return PluginLifecycleStatus.disabled;
    return PluginLifecycleStatus.active;
  }

  Future<void> install(NyxPluginRelease release, {bool enabled = true}) =>
      _update((current) {
        final id = release.manifest.id;
        if (current.installations.containsKey(id)) {
          throw PluginPackageException('already_installed', '插件 $id 已安装，请使用升级');
        }
        return _withInstallation(
          current,
          id,
          PluginLifecycleInstallation(current: release, enabled: enabled),
        );
      });

  Future<void> upgrade(NyxPluginRelease release) => _update((current) {
    final id = release.manifest.id;
    final installed = _requireInstalled(current, id);
    if (PluginVersion.parse(
          release.manifest.version,
        ).compareTo(PluginVersion.parse(installed.current.manifest.version)) <=
        0) {
      throw PluginPackageException('version', '插件 $id 的升级版本必须更高');
    }
    return _withInstallation(
      current,
      id,
      PluginLifecycleInstallation(
        current: release,
        previous: installed.current,
        enabled: installed.enabled,
      ),
    );
  });

  /// 回退只使用保留的上一版；成功后消耗该快照，失败时继续保留。
  Future<void> rollback(String id) => _update((current) {
    final installed = _requireInstalled(current, id);
    final previous = installed.previous;
    if (previous == null) {
      throw PluginPackageException('rollback', '插件 $id 没有可回退的版本');
    }
    return _withInstallation(
      current,
      id,
      PluginLifecycleInstallation(
        current: previous,
        enabled: installed.enabled,
      ),
    );
  });

  Future<void> setEnabled(String id, bool enabled) => _update((current) {
    final installed = _requireInstalled(current, id);
    if (installed.enabled == enabled) return current;
    return _withInstallation(
      current,
      id,
      PluginLifecycleInstallation(
        current: installed.current,
        previous: installed.previous,
        enabled: enabled,
      ),
    );
  });

  Future<void> restore(PluginLifecycleSnapshot snapshot) =>
      _update((_) => snapshot);

  Future<void> _update(
    PluginLifecycleSnapshot Function(PluginLifecycleSnapshot) change,
  ) async {
    if (_changing) throw StateError('插件生命周期正在变更');
    _changing = true;
    try {
      final next = change(_snapshot);
      if (identical(next, _snapshot)) return;
      final enabled = _validate(next);
      await runtime.reconcile(enabled);
      _snapshot = next;
    } finally {
      _changing = false;
    }
  }

  List<NyxPluginRelease> _validate(PluginLifecycleSnapshot snapshot) {
    if (snapshot.sessionId != runtime.sessionId) {
      throw const PluginPackageException('session', '插件快照不属于此会话');
    }
    final installed = snapshot.installations;
    final versions = <String, PluginVersion>{};
    for (final entry in installed.entries) {
      final manifest = entry.value.current.manifest;
      manifest.validate();
      if (entry.key != manifest.id ||
          (entry.value.previous != null &&
              entry.value.previous!.manifest.id != entry.key)) {
        throw const PluginPackageException('manifest_v2', '插件快照的 ID 不一致');
      }
      if (PluginVersion.parse(manifest.minAppVersion).compareTo(_appVersion) >
          0) {
        throw PluginPackageException(
          'app_version',
          '插件 ${manifest.id} 需要 Nyx ${manifest.minAppVersion} 或更高版本',
        );
      }
      versions[entry.key] = PluginVersion.parse(manifest.version);
    }

    final visited = <String>{};
    final visiting = <String>{};
    final enabled = <NyxPluginRelease>[];
    void visit(String id) {
      if (visited.contains(id)) return;
      if (!visiting.add(id)) {
        throw PluginPackageException('dependency_cycle', '插件依赖存在循环：$id');
      }
      final plugin = installed[id]!;
      for (final entry
          in plugin.current.manifest.contributions.dependencies.entries) {
        final dependency = installed[entry.key];
        if (dependency == null || !versions[entry.key]!.matches(entry.value)) {
          throw PluginPackageException(
            'dependency_version',
            '插件 $id 需要 ${entry.key} ${entry.value}',
          );
        }
        if (plugin.enabled && !dependency.enabled) {
          throw PluginPackageException(
            'dependency_disabled',
            '启用插件 $id 需要同时启用 ${entry.key}',
          );
        }
        visit(entry.key);
      }
      visiting.remove(id);
      visited.add(id);
      if (plugin.enabled) enabled.add(plugin.current);
    }

    for (final id in installed.keys) {
      visit(id);
    }
    return enabled;
  }

  static PluginLifecycleInstallation _requireInstalled(
    PluginLifecycleSnapshot current,
    String id,
  ) =>
      current.installations[id] ??
      (throw PluginPackageException('not_installed', '插件 $id 未安装'));

  static PluginLifecycleSnapshot _withInstallation(
    PluginLifecycleSnapshot current,
    String id,
    PluginLifecycleInstallation installation,
  ) => PluginLifecycleSnapshot(
    sessionId: current.sessionId,
    installations: {...current.installations, id: installation},
  );
}
