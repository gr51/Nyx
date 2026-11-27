// 管理原生插件的安装、升级、版本回退与会话运行模式下的启用意图。
import 'package:nyx/features/stories/domain/models/chat_runtime_mode.dart';

import '../models/plugin_abi_v2.dart';
import '../models/plugin_package.dart';
import 'nyx_plugin_sdk.dart';

final class PluginLifecycleInstallation {
  const PluginLifecycleInstallation({
    required this.current,
    this.previous,
    required this.enabled,
  });

  final NyxPluginRelease current;
  final NyxPluginRelease? previous;

  /// 用户启用意图；进入兼容模式时不修改此值。
  final bool enabled;
  bool get canRollback => previous != null;
}

/// 已提交的版本及会话意图。应用可保存此快照并在新会话宿主中恢复。
final class PluginLifecycleSnapshot {
  PluginLifecycleSnapshot({
    required this.sessionId,
    this.mode = ChatRuntimeMode.native,
    Map<String, PluginLifecycleInstallation> installations = const {},
  }) : installations = Map.unmodifiable(installations);

  final String sessionId;
  final ChatRuntimeMode mode;
  final Map<String, PluginLifecycleInstallation> installations;

  Set<String> get enabledPluginIds => Set.unmodifiable([
    for (final entry in installations.entries)
      if (entry.value.enabled) entry.key,
  ]);
}

enum PluginLifecycleStatus { notInstalled, disabled, active, pausedByMode }

/// 版本状态仅在运行时切换成功后提交；加载器负责保留 current/previous 对应的包。
final class PluginLifecycleManager {
  PluginLifecycleManager({
    required this.runtime,
    required String appVersion,
    ChatRuntimeMode initialMode = ChatRuntimeMode.native,
  }) : _appVersion = _Version.parseApp(appVersion),
       _snapshot = PluginLifecycleSnapshot(
         sessionId: runtime.sessionId,
         mode: initialMode,
       );

  final NyxPluginRuntimeRegistry runtime;
  final _Version _appVersion;
  PluginLifecycleSnapshot _snapshot;
  bool _changing = false;

  PluginLifecycleSnapshot get snapshot => _snapshot;

  PluginLifecycleStatus statusOf(String id) {
    final installation = _snapshot.installations[id];
    if (installation == null) return PluginLifecycleStatus.notInstalled;
    if (!installation.enabled) return PluginLifecycleStatus.disabled;
    if (_snapshot.mode == ChatRuntimeMode.compatibility) {
      return PluginLifecycleStatus.pausedByMode;
    }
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
    if (_Version.parse(release.manifest.version)
            .compareTo(_Version.parse(installed.current.manifest.version)) <=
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

  Future<void> switchMode(ChatRuntimeMode mode) async {
    final current = _snapshot;
    if (current.mode == mode) return;
    final enabled = mode == ChatRuntimeMode.native
        ? <NyxPluginRelease>[
            for (final entry in current.installations.entries)
              if (entry.value.enabled) entry.value.current,
          ]
        : const <NyxPluginRelease>[];
    await _withReleases(
      PluginLifecycleSnapshot(
        sessionId: current.sessionId,
        mode: mode,
        installations: current.installations,
      ),
      enabled,
    );
  }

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

  /// 使用显式运行列表更新快照，避免兼容模式暂停时重新激活原生插件。
  Future<void> _withReleases(
    PluginLifecycleSnapshot snapshot,
    List<NyxPluginRelease> releases,
  ) async {
    if (_changing) throw StateError('插件生命周期正在变更');
    _changing = true;
    try {
      _validate(snapshot);
      await runtime.reconcile(releases);
      _snapshot = snapshot;
    } finally {
      _changing = false;
    }
  }

  List<NyxPluginRelease> _validate(PluginLifecycleSnapshot snapshot) {
    if (snapshot.sessionId != runtime.sessionId) {
      throw const PluginPackageException('session', '插件快照不属于此会话');
    }
    final installed = snapshot.installations;
    final versions = <String, _Version>{};
    for (final entry in installed.entries) {
      final manifest = entry.value.current.manifest;
      manifest.validate();
      if (entry.key != manifest.id ||
          (entry.value.previous != null &&
              entry.value.previous!.manifest.id != entry.key)) {
        throw const PluginPackageException('manifest_v2', '插件快照的 ID 不一致');
      }
      if (_Version.parse(manifest.minAppVersion).compareTo(_appVersion) > 0) {
        throw PluginPackageException(
          'app_version',
          '插件 ${manifest.id} 需要 Nyx ${manifest.minAppVersion} 或更高版本',
        );
      }
      versions[entry.key] = _Version.parse(manifest.version);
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
        if (dependency == null ||
            !_matches(versions[entry.key]!, entry.value)) {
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
    mode: current.mode,
    installations: {...current.installations, id: installation},
  );
}

final class _Version implements Comparable<_Version> {
  const _Version(this.major, this.minor, this.patch, [this.pre = const []]);

  final int major;
  final int minor;
  final int patch;
  final List<String> pre;
  static final _numeric = RegExp(r'^[0-9]+$');

  static _Version parseApp(String raw) {
    final parts = raw.split('+');
    if (parts.length > 2 ||
        (parts.length == 2 &&
            !RegExp(r'^[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*$')
                .hasMatch(parts[1]))) {
      throw PluginPackageException('app_version', 'Nyx 版本号无效：$raw');
    }
    return _Version.parse(parts.first);
  }

  factory _Version.parse(String raw) {
    if (!PluginManifestV2.isValidVersion(raw)) {
      throw PluginPackageException('version', '插件版本号无效：$raw');
    }
    final hyphen = raw.indexOf('-');
    final core = (hyphen == -1 ? raw : raw.substring(0, hyphen))
        .split('.')
        .map(int.parse)
        .toList();
    final pre = hyphen == -1
        ? const <String>[]
        : raw.substring(hyphen + 1).split('.');
    if (pre.contains('')) {
      throw PluginPackageException('version', '插件预发布版本号无效：$raw');
    }
    return _Version(core[0], core[1], core[2], pre);
  }

  @override
  int compareTo(_Version other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    if (pre.isEmpty || other.pre.isEmpty) {
      return (other.pre.isEmpty ? 0 : 1) - (pre.isEmpty ? 0 : 1);
    }
    for (var i = 0; i < pre.length && i < other.pre.length; i++) {
      final a = pre[i];
      final b = other.pre[i];
      final aNumeric = _numeric.hasMatch(a);
      final bNumeric = _numeric.hasMatch(b);
      final comparison = aNumeric && bNumeric
          ? BigInt.parse(a).compareTo(BigInt.parse(b))
          : aNumeric != bNumeric
          ? (aNumeric ? -1 : 1)
          : a.compareTo(b);
      if (comparison != 0) return comparison;
    }
    return pre.length.compareTo(other.pre.length);
  }
}

final _versionTerm = RegExp(r'^(>=|<=|>|<|=|\^|~)?\s*(\d+\.\d+\.\d+\S*)');

// 支持精确版本、以空格分隔的比较项、^、~、any/* 和 ||。
bool _matches(_Version actual, String raw) {
  final malformed = PluginPackageException(
    'dependency_version',
    '无效的依赖版本范围：$raw',
  );
  var matches = false;
  for (final group in raw.split('||')) {
    var remaining = group.trim();
    if (remaining.isEmpty) throw malformed;
    if (remaining == '*' || remaining == 'any') {
      matches = true;
      continue;
    }
    var groupMatches = true;
    while (remaining.isNotEmpty) {
      final match = _versionTerm.firstMatch(remaining);
      if (match == null) throw malformed;
      final minimum = _Version.parse(match[2]!);
      final order = actual.compareTo(minimum);
      final termMatches = switch (match[1]) {
        '>=' => order >= 0,
        '<=' => order <= 0,
        '>' => order > 0,
        '<' => order < 0,
        '^' => order >= 0 && actual.compareTo(_caretUpperBound(minimum)) < 0,
        '~' =>
          order >= 0 &&
              actual.compareTo(_Version(minimum.major, minimum.minor + 1, 0)) <
                  0,
        _ => order == 0,
      };
      groupMatches = groupMatches && termMatches;
      remaining = remaining.substring(match.end).trimLeft();
    }
    matches = matches || groupMatches;
  }
  return matches;
}

_Version _caretUpperBound(_Version version) {
  if (version.major > 0) return _Version(version.major + 1, 0, 0);
  if (version.minor > 0) return _Version(0, version.minor + 1, 0);
  return _Version(0, 0, version.patch + 1);
}
