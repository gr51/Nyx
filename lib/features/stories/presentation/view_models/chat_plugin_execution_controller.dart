// 由会话所有者协调精确授权插件的执行、事件和租约；可见面板仅订阅并借用 surface。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show TextEditingController;
import 'package:nyx/core/platform/local_plugin_execution_manager.dart';
import 'package:nyx/core/platform/local_plugin_runtime.dart';
import 'package:nyx/features/plugins/domain/models/plugin_capability.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';

import '../../domain/models/chat_plugin_grant.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/services/chat_session_read_source.dart';
import '../services/chat_native_plugin_host.dart';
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
  PluginSessionStateRepository _states;
  TextEditingController _draft;
  ChatNativePluginHost? _nativeHost;
  ChatNativePluginHost? get nativeHost => _nativeHost;
  ChatSessionSettingsToken? _token;
  ChatSessionReadLease? _readLease;
  List<ChatPluginGrant> _grants = const [];
  int _scopeGeneration = 0;
  int _slotSerial = 0;
  int _acceptedSerial = 0;
  int _completedSerial = 0;
  String? _eventSessionId;
  bool _dark = false;
  bool _disposed = false;

  List<ChatPluginExecutionEntry> get entries => List.unmodifiable([
    for (final grant in _grants) ?_slots[grant.id]?.entry,
  ]);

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
    _packages = packages;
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
    final grants = token == null
        ? const <ChatPluginGrant>[]
        : [
            for (final grant in model.currentSession!.pluginGrants)
              if (_authorized(token, grant)) grant,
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
      _slots.clear();
      _executions.clear();
    }
    _token = token;
    _readLease = readLease;
    _grants = grants;
    final removed = [
      for (final slot in _slots.values)
        if (!grants.contains(slot.grant)) slot,
    ];
    for (final slot in removed) {
      _slots.remove(slot.grant.id);
      final runtime = slot.runtime;
      if (runtime != null) _executions.release(runtime);
    }
    generation.checkCurrent();
    if (token != null && readLease != null) {
      for (final grant in grants) {
        if (_slots.containsKey(grant.id)) continue;
        final slot = _PluginExecutionSlot(grant, ++_slotSerial);
        _slots[grant.id] = slot;
        unawaited(_load(slot, token, readLease, _scopeGeneration));
      }
    }
    if (notify) _notify();
  }

  // 批准新授权的保存屏障不会停掉同会话中授权内容未变的已运行插件。
  bool _authorized(ChatSessionSettingsToken token, ChatPluginGrant grant) =>
      model.isPluginGrantActive(token, grant) ||
      (_token?.sessionId == token.sessionId &&
          _token?.epoch == token.epoch &&
          _grants.contains(grant) &&
          model.isSettingsCurrent(token) &&
          model.currentSession!.pluginGrants.contains(grant));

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
      _authorized(token, slot.grant);

  Future<void> _load(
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
    var name = grant.id;
    LocalPluginRuntime? runtime;
    if (packages is! PluginPackageVersionReader) {
      if (current()) {
        slot.entry = ChatPluginExecutionEntry(grant, name, null);
        _notify();
      }
      return;
    }
    try {
      // 授权冻结摘要，工坊升级不会替换仍被本会话引用的版本。
      final installation = await (packages as PluginPackageVersionReader)
          .readInstalledVersion(grant.id, grant.digest);
      if (!current()) return;
      if (installation.manifest.id != grant.id ||
          installation.digest != grant.digest) {
        return;
      }
      final manifest = installation.manifest;
      final approved = {
        for (final capability in installation.grantedCapabilities)
          if (manifest.capabilities.contains(capability)) capability.id,
      };
      if (!approved.containsAll(grant.capabilities)) return;
      name = manifest.name;
      final files = await packages.readRuntimeFiles(grant.id, grant.digest);
      if (!current()) return;
      final scope = PluginStateScope(
        sessionId: token.sessionId,
        pluginId: grant.id,
        digest: grant.digest,
      );
      final state = grant.capabilities.contains('storage.local')
          ? await states.read(scope)
          : const <String, String>{};
      if (!current()) return;
      final sdk = manifest.abiVersion == PluginApi.abiVersionV2;
      if (sdk && (host == null || !host.isCurrent)) return;
      late final LocalPluginRuntime created;
      final script = sdk
          ? ChatPluginScriptLease(
              host: host!,
              release: chatScriptRelease(manifest, grant.digest),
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
      created = LocalPluginRuntime(
        configuration: PluginRuntimeConfiguration(
          sessionId: token.sessionId,
          instanceId: '${grant.id}:${slot.serial}',
          epoch: token.epoch,
          entry: manifest.entry,
          css: manifest.css,
          files: {
            for (final file in files.entries)
              if (file.key != 'manifest.json')
                file.key: Uint8List.fromList(file.value),
          },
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
        if (current() && created.state.value == PluginRuntimeState.ready) {
          _send(created, 'draft.changed', {'text': _draft.text});
        }
      });
      slot.runtime = runtime = created;
      await _executions.retain(created);
    } on PluginPackageException catch (failure) {
      if (failure.code == 'conflict') return;
    } on Object {
      if (runtime != null) {
        _executions.release(runtime);
        runtime = null;
      }
    }
    if (!current()) {
      if (runtime != null) _executions.release(runtime);
      return;
    }
    slot.entry = ChatPluginExecutionEntry(grant, name, runtime);
    _notify();
  }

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
    generation.removeListener(_notify);
    generation.dispose();
    _scopeGeneration++;
    _slots.clear();
    _executions.dispose();
    super.dispose();
  }
}
