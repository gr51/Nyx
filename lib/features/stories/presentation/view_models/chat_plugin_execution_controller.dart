// 由会话所有者协调精确授权插件的执行、事件和租约；可见面板仅订阅并借用 surface。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nyx/core/diagnostics/nyx_perf_trace.dart';
import 'package:nyx/core/platform/takeover_debug.dart';
import 'package:flutter/widgets.dart' show TextEditingController;
import 'package:nyx/core/platform/local_plugin_execution_manager.dart';
import 'package:nyx/core/platform/local_plugin_runtime.dart';
import 'package:nyx/features/plugins/data/services/bundled_plugin_state_migration.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/domain/models/plugin_capability.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';

import '../../domain/models/chat_plugin_grant.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/services/chat_session_read_source.dart';

import 'package:nyx/features/stories/presentation/plugin_host/chat_native_plugin_host.dart';

import '../services/chat_plugin_script_lease.dart';
import '../services/chat_script_release.dart';
import 'chat_plugin_generation_controller.dart';
import 'chat_plugin_read_context.dart';
import 'chat_session_settings_token.dart';
import 'chat_view_model.dart';

final class ChatPluginExecutionEntry {
  const ChatPluginExecutionEntry(this.grant, this.name, this.runtime);

  final ChatPluginGrant grant;
  final String name;
  final LocalPluginRuntime? runtime;
}

final class _PluginExecutionSlot {
  _PluginExecutionSlot(this.grant, this.serial);

  final ChatPluginGrant grant;
  final int serial;
  late final Future<void> prepared;
  Completer<void> activation = Completer<void>();
  List<String> dependencies = const [];
  String? name;
  bool script = false;
  bool started = false;
  ChatPluginExecutionEntry? entry;
  LocalPluginRuntime? runtime;
}

final class ChatPluginExecutionController extends ChangeNotifier {
  ChatPluginExecutionController({
    required this.model,
    required this._packages,
    required this._states,
    required TextEditingController draft,
    this._nativeHost,
  }) : _draft = draft {
    generation = ChatPluginGenerationController(
      model: model,
      readSessionLease: () => _readLease,
    )..addListener(_notify);
    model.addListener(_onModel);
    draft.addListener(_onDraft);
    _installations?.addListener(_onInstallationsChanged);
    _acceptedSerial = model.acceptedTurnSerial;
    _completedSerial = model.completedReplySerial;
    _eventSessionId = model.sessionId;
    synchronize(notify: false);
  }

  static const _maxDraft = 100000;
  final ChatViewModel model;
  late final ChatPluginGenerationController generation;
  final _executions = LocalPluginExecutionManager();
  final _slots = <String, _PluginExecutionSlot>{};
  PluginPackageRepository _packages;
  PluginInstallationRepository? get _installations =>
      _packages is PluginInstallationRepository
      ? _packages as PluginInstallationRepository
      : null;
  PluginSessionStateRepository _states;
  TextEditingController _draft;
  ChatNativePluginHost? _nativeHost;
  ChatNativePluginHost? get nativeHost => _nativeHost;
  ChatSessionSettingsToken? _token;
  ChatSessionReadLease? _readLease;
  List<ChatPluginGrant> _grants = const [];
  static final _programs = Expando<PluginRuntimeProgram>();
  int _scopeGeneration = 0;
  int _startupGeneration = 0;
  int _slotSerial = 0;
  int _acceptedSerial = 0;
  int _completedSerial = 0;
  String? _eventSessionId;
  bool _dark = false;
  bool _disposed = false;

  List<ChatPluginExecutionEntry> get entries => List.unmodifiable([
    for (final grant in _grants) ?_slots[grant.id]?.entry,
  ]);

  /// 是否仍有已授权插件正在准备或启动首帧运行时。
  bool get awaitingStartup =>
      (_grants.isNotEmpty && _slots.isEmpty) ||
      _slots.values.any((slot) => !slot.activation.isCompleted);

  /// 角色卡预检等待已开始协调的插件声明运行时扩展。
  Future<void>? pendingActivation(String id) {
    final activation = _slots[id]?.activation;
    if (activation == null || activation.isCompleted) return null;
    return activation.future;
  }

  /// 主题只更新后续上下文快照，不重建脚本文档。
  void setDark(bool dark) => _dark = dark;

  void updateDependencies({
    required PluginPackageRepository packages,
    required PluginSessionStateRepository states,
    required TextEditingController draft,
    required ChatNativePluginHost? nativeHost,
  }) {
    if (_disposed) return;
    final changed =
        !identical(packages, _packages) ||
        !identical(states, _states) ||
        !identical(nativeHost, _nativeHost);
    final draftChanged = !identical(draft, _draft);
    if (draftChanged) {
      _draft.removeListener(_onDraft);
      _draft = draft;
      draft.addListener(_onDraft);
    }
    if (!identical(packages, _packages)) {
      _installations?.removeListener(_onInstallationsChanged);
      _packages = packages;
      _installations?.addListener(_onInstallationsChanged);
    }
    _states = states;
    _nativeHost = nativeHost;
    synchronize(force: changed, notify: false);
    if (draftChanged) _onDraft();
  }

  /// 只有会话租约或依赖替换才整组释放；单个授权变化只回收该插件。
  void synchronize({bool force = false, bool notify = true}) {
    if (_disposed) return;
    final token = model.captureSettings();
    final readLease = token == null ? null : model.captureReadSession();
    final saved = token == null
        ? const <ChatPluginGrant>[]
        : model.currentSession!.pluginGrants;
    final grants = [
      if (token != null)
        for (final grant in saved)
          if (!grant.isNativeCardGrant &&
              model.isPluginGrantActive(token, grant))
            grant,
    ];
    final scopeChanged =
        force ||
        token?.sessionId != _token?.sessionId ||
        token?.epoch != _token?.epoch ||
        !identical(readLease?.activation, _readLease?.activation);
    if (!scopeChanged && listEquals(grants, _grants)) return;
    if (scopeChanged) {
      _scopeGeneration++;
      generation.cancel();
      for (final id in _slots.keys.toList()) {
        _removeSlot(id);
      }
    }
    _token = token;
    _readLease = readLease;
    _grants = grants;
    if (kDebugMode) {
      unawaited(
        writeTakeoverDebug({
          'grants': [for (final grant in grants) grant.id],
          'saved': [for (final grant in saved) grant.id],
          'token': token?.sessionId,
        }, name: 'nyx-controller-debug.json'),
      );
    }
    final removed = {
      for (final slot in _slots.values)
        if (!grants.contains(slot.grant)) slot.grant.id,
    };
    final dependencies = _dependencies;
    for (final id in removed.toList()) {
      removed.addAll(dependentPlugins(id, dependencies));
    }
    for (final id in removed) {
      _removeSlot(id);
    }
    generation.checkCurrent();
    if (token != null && readLease != null) {
      final host = _nativeHost;
      if (host == null ||
          (host.isCurrent && host.sessionId == token.sessionId)) {
        _prepareSlots(token, readLease, _scopeGeneration);
      }
    }
    if (notify) _notify();
  }

  Map<String, List<String>> get _dependencies => {
    for (final slot in _slots.values) slot.grant.id: slot.dependencies,
  };

  void _prepareSlots(
    ChatSessionSettingsToken token,
    ChatSessionReadLease readLease,
    int scopeGeneration,
  ) {
    for (final grant in _grants) {
      if (_slots.containsKey(grant.id)) continue;
      final slot = _PluginExecutionSlot(grant, ++_slotSerial);
      _slots[grant.id] = slot;
      slot.prepared = _prepare(slot, token, readLease, scopeGeneration);
    }
    unawaited(_startPrepared(token, readLease, scopeGeneration));
  }

  bool _current(
    _PluginExecutionSlot slot,
    ChatSessionSettingsToken token,
    ChatSessionReadLease readLease,
    int scopeGeneration,
  ) =>
      !_disposed &&
      scopeGeneration == _scopeGeneration &&
      identical(_slots[slot.grant.id], slot) &&
      readLease.isCurrent &&
      model.isPluginGrantActive(token, slot.grant);

  Future<void> _prepare(
    _PluginExecutionSlot slot,
    ChatSessionSettingsToken token,
    ChatSessionReadLease readLease,
    int scopeGeneration,
  ) async {
    final grant = slot.grant;
    final packages = _packages;
    final states = _states;
    final host = _nativeHost;
    bool current() => _current(slot, token, readLease, scopeGeneration);
    void debug(String reason) {
      if (kDebugMode) {
        unawaited(
          writeTakeoverDebug({
            'plugin': grant.id,
            'reason': reason,
          }, name: 'nyx-plugin-debug.json'),
        );
      }
    }

    slot.name = grant.id;
    final prepareWatch = nyxPerfTraceEnabled ? (Stopwatch()..start()) : null;
    final prepareId = '${grant.id}:${slot.serial}';
    try {
      // 授权冻结摘要，工坊升级不会替换仍被本会话引用的版本。
      final phaseWatch = nyxPerfTraceEnabled ? (Stopwatch()..start()) : null;
      final installation = await packages.readInstalledVersion(
        grant.id,
        grant.digest,
      );
      if (phaseWatch != null) {
        nyxPerfTrace('plugin.$prepareId.readInstalledVersion', {
          'ms': phaseWatch.elapsedMilliseconds,
        });
      }
      phaseWatch?.reset();
      if (!current()) return debug('stale_before_install');
      if (installation.manifest.id != grant.id ||
          installation.digest != grant.digest) {
        return debug('digest_mismatch');
      }
      final manifest = installation.manifest;
      final approved = {
        for (final capability in installation.grantedCapabilities)
          if (manifest.capabilities.contains(capability)) capability.id,
      };
      if (!approved.containsAll(grant.capabilities)) {
        return debug('capability_not_approved');
      }
      slot.name = manifest.name;
      slot.dependencies = installationDependencyIds(manifest.contributions);
      final files = await packages.readRuntimeFiles(grant.id, grant.digest);
      if (phaseWatch != null) {
        nyxPerfTrace('plugin.$prepareId.readRuntimeFiles', {
          'ms': phaseWatch.elapsedMilliseconds,
        });
      }
      phaseWatch?.reset();
      if (!current()) return debug('stale_after_files');
      final scope = PluginStateScope(
        sessionId: token.sessionId,
        pluginId: grant.id,
        digest: grant.digest,
      );
      final bundled = packages is PluginInstallationRepository
          ? packages.bundledCatalog.byId(grant.id)
          : null;
      if (bundled != null) {
        phaseWatch?.reset();
        await migrateBundledPluginState(
          repository: states,
          entry: bundled,
          installation: installation,
          sessionId: token.sessionId,
          isCurrent: current,
        );
        if (phaseWatch != null) {
          nyxPerfTrace('plugin.$prepareId.migrateBundledState', {
            'ms': phaseWatch.elapsedMilliseconds,
          });
        }
        if (!current()) return;
      }
      phaseWatch?.reset();
      final state = grant.capabilities.contains('storage.local')
          ? await states.read(scope)
          : const <String, String>{};
      if (phaseWatch != null) {
        nyxPerfTrace('plugin.$prepareId.readState', {
          'ms': phaseWatch.elapsedMilliseconds,
        });
      }
      phaseWatch?.reset();
      if (!current()) return;
      final sdk = manifest.abiVersion == PluginApi.abiVersionV2;
      slot.script = sdk;
      if (sdk && (host == null || !host.isCurrent)) {
        return debug('host_missing');
      }
      late final LocalPluginRuntime created;
      final script = sdk
          ? ChatPluginScriptLease(
              host: host!,
              release: chatScriptRelease(
                manifest,
                grant.digest,
                permissions: grant.capabilities,
              ),
              explicitPermissions: grant.capabilities,
              isCurrent: () => current() && identical(_nativeHost, host),
              readAsset: (path) async {
                if (!current() || !files.containsKey(path)) {
                  throw StateError('插件资源不可用');
                }
                return files[path]!;
              },
              publishEvent: (event) => created.publishSdk(event),
            )
          : null;
      final cachedProgram = _programs[files];
      final program =
          cachedProgram ??
          PluginRuntimeProgram(manifest.entry, {
            for (final file in files.entries)
              if (file.key != 'manifest.json') file.key: file.value,
          }, shareReadOnlyFiles: true);
      if (cachedProgram == null) _programs[files] = program;
      if (prepareWatch != null) {
        nyxPerfTrace('plugin.$prepareId.program', {
          'ms': prepareWatch.elapsedMilliseconds,
          'cacheHit': cachedProgram != null,
          'files': files.length,
        });
      }
      prepareWatch?.reset();
      if (program.entry != manifest.entry) {
        throw StateError('插件版本入口与缓存程序不一致');
      }
      created = LocalPluginRuntime(
        configuration: PluginRuntimeConfiguration(
          sessionId: token.sessionId,
          instanceId: '${grant.id}:${slot.serial}',
          epoch: token.epoch,
          entry: manifest.entry,
          program: program,
          css: manifest.css,
          files: program.files,
          capabilities: {
            for (final capability in grant.capabilities)
              if (localPluginCapabilities.contains(capability) &&
                  (!sdk || capability != 'chat.generate'))
                capability,
            if (sdk) 'sdk.invoke',
          },
          initialState: state,
        ),
        isCurrent: current,
        onSdk: script?.invoke,
        onDocumentRevoked: script?.revoke,
        onStorage: (request) => _storage(states, scope, request),
        readState: () => states.read(scope),
        readContext: () {
          if (!current()) return const {};
          final session = readLease.readSession();
          return session == null
              ? const {}
              : buildPluginChatContext(session, dark: _dark);
        },
        onGeneration: sdk
            ? null
            : (request) => generation.generate(
                request,
                token: token,
                grant: grant,
                name: manifest.name,
              ),
      );
      created.state.addListener(() {
        if (!current()) return;
        if (kDebugMode) {
          unawaited(
            writeTakeoverDebug({
              'plugin': grant.id,
              'state': created.state.value.name,
              'error': created.failure,
            }, name: 'nyx-plugin-debug.json'),
          );
        }
        switch (created.state.value) {
          case PluginRuntimeState.loading:
            nyxPerfTrace('plugin.$prepareId.runtime.loading');
            if (slot.activation.isCompleted) {
              slot.activation = Completer<void>();
            }
            script?.prepare();
          case PluginRuntimeState.ready:
            nyxPerfTrace('plugin.$prepareId.runtime.ready');
            if (!slot.activation.isCompleted) slot.activation.complete();
            _notify();
            _send(created, 'draft.changed', {'text': _draft.text});
            unawaited(_startPrepared(token, readLease, scopeGeneration));
          case PluginRuntimeState.detached:
          case PluginRuntimeState.failed:
            if (!slot.activation.isCompleted) slot.activation.complete();
            _notify();
            // WebView 已同步撤销 SDK 文档。控制器在通知结束后回收下游执行。
            scheduleMicrotask(() {
              if (!current() ||
                  created.state.value == PluginRuntimeState.ready) {
                return;
              }
              _restartDependents(slot, token, readLease, scopeGeneration);
              unawaited(_startPrepared(token, readLease, scopeGeneration));
            });
          case PluginRuntimeState.disposed:
            break;
        }
      });
      slot.runtime = created;
      if (prepareWatch != null) {
        nyxPerfTrace('plugin.$prepareId.prepared', {
          'ms': prepareWatch.elapsedMilliseconds,
          'headlessEligible': program.headlessEligible,
        });
      }
    } on PluginPackageException catch (failure) {
      if (failure.code == 'conflict') slot.name = null;
    } on Object {
      // 界面显示无法启动的条目，其他插件继续装载。
    }
  }

  Future<void> _startPrepared(
    ChatSessionSettingsToken token,
    ChatSessionReadLease readLease,
    int scopeGeneration,
  ) async {
    final generation = ++_startupGeneration;
    final slots = _slots.values.toList();
    final waitWatch = nyxPerfTraceEnabled ? (Stopwatch()..start()) : null;
    await Future.wait(slots.map((slot) => slot.prepared));
    if (waitWatch != null) {
      nyxPerfTrace('plugin.startPrepared.waitPrepared', {
        'ms': waitWatch.elapsedMilliseconds,
        'slots': slots.length,
      });
    }
    if (generation != _startupGeneration) return;
    final runnable = _nativeHost?.runnablePluginIds;
    for (final slot in slots) {
      if (slot.started || !_current(slot, token, readLease, scopeGeneration)) {
        continue;
      }
      if (slot.runtime == null ||
          (slot.script && runnable?.contains(slot.grant.id) != true)) {
        if (!slot.activation.isCompleted) {
          slot.activation.complete();
          _notify();
        }
        if (slot.runtime != null) continue;
      }
      if (!slot.script ||
          slot.runtime == null ||
          slot.dependencies.every(_readyDependency)) {
        unawaited(_startSlot(slot, token, readLease, scopeGeneration));
      }
    }
  }

  bool _readyDependency(String id) {
    final slot = _slots[id];
    return slot == null ||
        _nativeHost?.plugins.any((p) => p.release.manifest.id == id) == true ||
        slot.runtime?.state.value == PluginRuntimeState.ready;
  }

  void _restartDependents(
    _PluginExecutionSlot source,
    ChatSessionSettingsToken token,
    ChatSessionReadLease readLease,
    int scopeGeneration,
  ) {
    final active = dependentPlugins(
      source.grant.id,
      _dependencies,
    ).where((id) => _slots[id]?.started == true).toList();
    if (active.isEmpty) return;
    for (final id in active) {
      _removeSlot(id);
    }
    _prepareSlots(token, readLease, scopeGeneration);
    _notify();
  }

  Future<void> _startSlot(
    _PluginExecutionSlot slot,
    ChatSessionSettingsToken token,
    ChatSessionReadLease readLease,
    int scopeGeneration,
  ) async {
    final startWatch = nyxPerfTraceEnabled ? (Stopwatch()..start()) : null;
    final startId = '${slot.grant.id}:${slot.serial}';
    slot.started = true;
    var runtime = slot.runtime;
    if (runtime != null) {
      try {
        await _executions.retain(runtime);
      } on Object {
        _executions.release(runtime);
        runtime = null;
        if (!slot.activation.isCompleted) {
          slot.activation.complete();
          _notify();
        }
      }
    }
    final name = slot.name;
    if (name != null && _current(slot, token, readLease, scopeGeneration)) {
      slot.entry = ChatPluginExecutionEntry(slot.grant, name, runtime);
      _notify();
    }
    if (startWatch != null) {
      nyxPerfTrace('plugin.$startId.startSlot.complete', {
        'ms': startWatch.elapsedMilliseconds,
        'state': runtime?.state.value.name,
      });
    }
  }

  void _removeSlot(String id) {
    final slot = _slots.remove(id);
    if (slot == null) return;
    if (!slot.activation.isCompleted) slot.activation.complete();
    final runtime = slot.runtime;
    if (runtime == null) return;
    if (slot.started) {
      _executions.release(runtime);
    } else {
      runtime.dispose();
    }
  }

  void _onInstallationsChanged() => synchronize();

  Future<String?> _storage(
    PluginSessionStateRepository states,
    PluginStateScope scope,
    PluginStorageRequest request,
  ) async {
    if (request.operation == 'get') return states.get(scope, request.key);
    await states.set(
      scope,
      request.key,
      request.value!,
      isCurrent: request.isCurrent,
    );
    return null;
  }

  void _send(
    LocalPluginRuntime runtime,
    String name,
    Map<String, Object?> payload,
  ) {
    if (name == 'draft.changed' &&
        (payload['text'] as String).length > _maxDraft) {
      return;
    }
    unawaited(runtime.publish(name, payload).catchError((Object _) => false));
  }

  void _publish(String name, Map<String, Object?> payload) {
    for (final slot in _slots.values) {
      final runtime = slot.runtime;
      if (runtime == null) continue;
      if (name == 'draft.changed' &&
          runtime.state.value != PluginRuntimeState.ready) {
        continue;
      }
      _send(runtime, name, payload);
    }
  }

  void _onDraft() => _publish('draft.changed', {'text': _draft.text});

  void _onModel() {
    synchronize();
    generation.checkCurrent();
    if (_eventSessionId != model.sessionId) {
      _eventSessionId = model.sessionId;
      _acceptedSerial = model.acceptedTurnSerial;
      _completedSerial = model.completedReplySerial;
      return;
    }
    final serial = model.acceptedTurnSerial;
    if (serial != _acceptedSerial) {
      _acceptedSerial = serial;
      final acceptedId = model.acceptedTurnId;
      for (final turn in model.turns) {
        if (turn.id == acceptedId && turn.userVisibility.includedInHistory) {
          _publish('turn.saved', {
            'turnId': turn.id,
            'userText': pluginUserText(turn),
          });
          break;
        }
      }
    }
    final completed = model.completedReplySerial;
    if (completed != _completedSerial) {
      _completedSerial = completed;
      for (final turn in model.turns) {
        if (turn.id == model.completedReplyTurnId &&
            turn.status == ChatTurnStatus.complete &&
            turn.assistantVisibility.includedInHistory) {
          _publish('reply.completed', {
            'turnId': turn.id,
            'text': pluginAssistantText(turn, sessionId: model.sessionId),
          });
          break;
        }
      }
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    model.removeListener(_onModel);
    _draft.removeListener(_onDraft);
    _installations?.removeListener(_onInstallationsChanged);
    generation.removeListener(_notify);
    generation.dispose();
    _scopeGeneration++;
    for (final id in _slots.keys.toList()) {
      _removeSlot(id);
    }
    _executions.dispose();
    super.dispose();
  }
}
