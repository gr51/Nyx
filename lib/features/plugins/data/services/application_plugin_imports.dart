// 按已启用安装版本启动独立应用导入器，并在停用或备份冻结时撤销宿主。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:nyx/core/platform/local_plugin_execution_manager.dart';
import 'package:nyx/core/platform/local_plugin_runtime.dart';
import 'package:nyx/core/storage/backup_writer_lifecycle.dart';

import '../../domain/extensions/nyx_plugin_extensions.dart';
import '../../domain/models/plugin_abi_v2.dart';
import '../../domain/models/plugin_package.dart';
import '../../domain/repositories/plugin_package_repository.dart';
import '../../domain/repositories/plugin_session_state_repository.dart';
import '../../domain/services/nyx_event_bus.dart';
import '../../domain/services/nyx_plugin_sdk.dart';

import 'package:nyx/features/plugins/bridge/nyx_plugin_script_bridge.dart';

final class ApplicationPluginImports implements BackupWriterLifecycleOwner {
  ApplicationPluginImports(this._packages, this._states);

  final PluginInstallationRepository _packages;
  final PluginSessionStateRepository _states;
  final _execution = LocalPluginExecutionManager();
  final _events = NyxEventBus();
  final _entries = <String, _ApplicationImporter>{};
  late final Future<void> Function() _readiness = _waitUntilReady;
  Future<void> _pending = Future<void>.value();
  Future<void>? _loading;
  bool _loaded = false;
  bool _paused = false;
  bool _disposed = false;
  int _serial = 0;

  Future<void> load() {
    final pending = _loading;
    if (pending != null) return pending;
    if (!_paused) NyxImporterRegistry.instance.applicationReady = _readiness;
    return _loading = _pending = _load();
  }

  Future<void> _load() async {
    await _packages.load();
    if (_disposed) return;
    _loaded = true;
    _packages.addListener(_reconcile);
    _reconcile();
  }

  Future<void> _waitUntilReady() async {
    while (!_paused && !_disposed) {
      final pending = _pending;
      await pending;
      if (identical(pending, _pending)) return;
    }
  }

  void _reconcile() {
    if (!_loaded ||
        _paused ||
        _disposed ||
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    final runnable = runnableInDependencyOrder(
      _enabledInstallations(_packages).values,
      idOf: (installation) => installation.manifest.id,
      dependenciesOf: (installation) =>
          installationDependencyIds(installation.manifest.contributions),
      dependencyAllowed: (installation, dependency) =>
          installationDependencyAcceptsVersion(
            installation.manifest.contributions,
            dependency.manifest.id,
            dependency.manifest.version,
          ),
    );
    final dependencies = <String, Map<String, PluginInstallation>>{};
    for (final installation in runnable) {
      dependencies[installation.manifest.id] = {
        for (final id in installationDependencyIds(
          installation.manifest.contributions,
        ))
          ...dependencies[id]!,
        installation.manifest.id: installation,
      };
    }
    final desired = {
      for (final installation in runnable)
        if (installation.manifest.applicationImportEntry != null)
          installation.manifest.id: installation,
    };
    for (final id in _entries.keys.toList()) {
      final current = _entries[id]!;
      if (!current.matches(dependencies[id])) _entries.remove(id)!.dispose();
    }
    for (final installation in desired.values) {
      _entries.putIfAbsent(
        installation.manifest.id,
        () => _ApplicationImporter(
          installation,
          _execution,
          installations: dependencies[installation.manifest.id]!,
          packages: _packages,
          states: _states,
          events: _events,
          serial: ++_serial,
        ),
      );
    }
    _pending = Future.wait<void>([
      for (final entry in _entries.values) entry.ready,
    ]).then<void>((_) {});
  }

  @override
  void pauseForBackup() {
    _paused = true;
    for (final entry in _entries.values) {
      entry.dispose();
    }
    _entries.clear();
  }

  @override
  Future<void> drainForBackup() => _pending;

  @override
  Future<void> resumeAfterBackup() async {
    if (_disposed) return;
    _paused = false;
    NyxImporterRegistry.instance.applicationReady = _readiness;
    _reconcile();
  }

  @override
  void retireAfterRestore() => dispose();

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_loaded) _packages.removeListener(_reconcile);
    final registry = NyxImporterRegistry.instance;
    if (identical(registry.applicationReady, _readiness)) {
      registry.applicationReady = null;
    }
    pauseForBackup();
    _events.dispose();
    _execution.dispose();
  }
}

Map<String, PluginInstallation> _enabledInstallations(
  PluginInstallationRepository packages,
) {
  final installed = {
    for (final installation in packages.installedSnapshot)
      installation.manifest.id: installation,
  };
  return {
    for (final installation in packages.enabledInstallations)
      if (_sameInstallation(installation, installed[installation.manifest.id]))
        installation.manifest.id: installation,
  };
}

bool _sameInstallation(
  PluginInstallation expected,
  PluginInstallation? actual,
) =>
    actual != null &&
    expected.manifest.id == actual.manifest.id &&
    expected.digest == actual.digest &&
    expected.installedAt == actual.installedAt &&
    setEquals(expected.grantedCapabilities, actual.grantedCapabilities);

final class _ApplicationImporter {
  _ApplicationImporter(
    this._installation,
    this._execution, {
    required Map<String, PluginInstallation> installations,
    required PluginInstallationRepository packages,
    required PluginSessionStateRepository states,
    required NyxEventBus events,
    required int serial,
  }) : _installations = Map.unmodifiable(installations) {
    ready = _start(packages, states, events, serial);
  }

  static const _allowedOperations = {
    'callbacks.complete',
    'extensions.registerImporter',
    'extensions.unregister',
    'host.info',
  };
  final PluginInstallation _installation;
  final Map<String, PluginInstallation> _installations;
  final LocalPluginExecutionManager _execution;
  final _activation = Completer<void>();
  late final Future<void> ready;
  NyxPluginRuntimeRegistry? _registry;
  NyxPluginScriptBridge? _bridge;
  LocalPluginRuntime? _runtime;
  bool _revoked = false;

  bool matches(Map<String, PluginInstallation>? installations) =>
      !_revoked &&
      _runtime?.state.value != PluginRuntimeState.failed &&
      installations != null &&
      _installations.length == installations.length &&
      _installations.entries.every(
        (entry) => _sameInstallation(entry.value, installations[entry.key]),
      );

  Future<void> _start(
    PluginInstallationRepository packages,
    PluginSessionStateRepository states,
    NyxEventBus events,
    int serial,
  ) async {
    final manifest = _installation.manifest;
    final digest = _installation.digest;
    if (kDebugMode) debugPrint('NyxImportTrace start ${manifest.id} digest=$digest');
    const scope = 'application-plugin-import';
    bool current() {
      if (_revoked) return false;
      final enabled = _enabledInstallations(packages);
      return matches({
        for (final id in _installations.keys)
          if (enabled.containsKey(id)) id: enabled[id]!,
      });
    }

    try {
      final files = await packages.readRuntimeFiles(manifest.id, digest);
      if (!current()) return;
      final release = NyxPluginRelease(
        manifest: PluginManifestV2(
          id: manifest.id,
          name: manifest.name,
          version: manifest.version,
          minAppVersion: manifest.minAppVersion ?? '0.0.0',
        ),
        digest: digest,
      );
      final registry = _registry = NyxPluginRuntimeRegistry(
        sessionId: scope,
        eventBus: events,
        stateRepository: states,
        ports: const _ImportHostPorts(),
        applicationScoped: true,
        startPlugin: (_, host) async {
          final runtime = _runtime = LocalPluginRuntime(
            configuration: PluginRuntimeConfiguration(
              sessionId: scope,
              instanceId: '${manifest.id}:$serial',
              epoch: serial,
              entry: manifest.applicationImportEntry!,
              files: {
                for (final file in files.entries)
                  if (file.key != 'manifest.json')
                    file.key: Uint8List.fromList(file.value),
              },
              capabilities: const {'sdk.invoke'},
            ),
            isCurrent: current,
            onStorage: (_) async => throw PlatformException(code: 'denied'),
            onSdk: (request) {
              // SDK 把非会话直连调用包成 tasks.start，需放行被允许的目标操作。
              final operation = request.operation;
              final started = request.arguments['operation'];
              final allowed =
                  _allowedOperations.contains(operation) ||
                  operation.startsWith('bytes.') ||
                  operation == 'tasks.cancel' ||
                  operation == 'tasks.start' &&
                      started is String &&
                      _allowedOperations.contains(started);
              if (kDebugMode) {
                debugPrint(
                'NyxImportTrace sdk $operation target=$started allowed=$allowed',
              );
              }
              if (!allowed) {
                throw PlatformException(code: 'denied');
              }
              final bridge = _bridge ??= NyxPluginScriptBridge(
                host: host,
                isCurrent: () => current() && request.isDocumentCurrent(),
                publishEvent: _runtime!.publishSdk,
              );
              return bridge.invoke(request.operation, request.arguments);
            },
          );
          runtime.state.addListener(_runtimeChanged);
          unawaited(
            _execution.retain(runtime).catchError((Object _) {
              dispose();
            }),
          );
          await _activation.future.timeout(const Duration(seconds: 45));
          if (!current() || runtime.state.value != PluginRuntimeState.ready) {
            throw StateError('应用导入器启动失效');
          }
        },
      );
      await registry.reconcile([release]);
      if (kDebugMode) {
        debugPrint(
        'NyxImportTrace ready ${manifest.id} importers=${NyxImporterRegistry.instance.importers.map((item) => item.id).join(',')}',
      );
      }
    } on Object catch (error) {
      if (kDebugMode) {
        debugPrint(
        'NyxImportTrace start failed ${manifest.id} type=${error.runtimeType} code=${error is PlatformException ? error.code : '-'}',
      );
      }
      dispose();
    }
  }

  void _runtimeChanged() {
    final state = _runtime?.state.value;
    if (kDebugMode) {
      debugPrint(
      'NyxImportTrace state ${_installation.manifest.id} $state failure=${_runtime?.failure}',
    );
    }
    if (state == PluginRuntimeState.ready) {
      if (!_activation.isCompleted) _activation.complete();
    } else if (state == PluginRuntimeState.failed) {
      _revoke();
      scheduleMicrotask(dispose);
    }
  }

  void _revoke() {
    if (_revoked) return;
    _revoked = true;
    _registry?.dispose();
    _registry = null;
    _bridge?.dispose();
    _bridge = null;
    if (!_activation.isCompleted) _activation.complete();
  }

  void dispose() {
    _revoke();
    final runtime = _runtime;
    _runtime = null;
    if (runtime != null) {
      runtime.state.removeListener(_runtimeChanged);
      _execution.release(runtime);
    }
  }
}

// 应用导入器只使用扩展注册与受限回调传输。
final class _ImportHostPorts implements NyxPluginHostPorts {
  const _ImportHostPorts();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('应用导入器无权使用会话端口');
}
