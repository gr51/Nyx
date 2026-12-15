// 定义 Nyx 原生插件的会话宿主端口、权限租约与槽位运行时注册表。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:nyx/features/stories/domain/models/variable_values.dart';
import 'package:nyx/features/tables/domain/models/table_row.dart';

import '../extensions/nyx_plugin_extensions.dart';
import '../models/plugin_abi_v2.dart';
import '../models/nyx_generation_options.dart';
export '../models/nyx_generation_options.dart';
import '../models/nyx_plugin_turn_context.dart';
export '../models/nyx_plugin_turn_context.dart';
import '../models/plugin_manifest.dart';
import '../models/plugin_package.dart';
import '../models/plugin_version.dart';
import '../repositories/plugin_session_state_repository.dart';

import 'nyx_event_bus.dart';
import 'plugin_prompt_injection_ledger.dart';
import 'plugin_domain_extension_bindings.dart';
import 'plugin_interaction_service.dart';
import 'nyx_tool_schema.dart';
export 'plugin_interaction_service.dart';
export '../extensions/nyx_script_sandbox.dart';

part 'nyx_plugin_interactions.dart';
part '../models/nyx_plugin_peer.dart';
part 'nyx_plugin_peers.dart';
part 'nyx_plugin_macros.dart';
part 'nyx_plugin_character_documents.dart';
part 'nyx_plugin_records.dart';
part 'nyx_plugin_resources.dart';
part 'nyx_plugin_resource_selection.dart';
part 'nyx_plugin_tools.dart';
part 'nyx_plugin_personas.dart';
part 'nyx_plugin_agent.dart';
part 'nyx_plugin_management.dart';
part 'nyx_plugin_conversation.dart';
part 'nyx_plugin_shared_documents.dart';
part 'nyx_plugin_imports.dart';
part 'nyx_plugin_display_operations.dart';
part 'nyx_plugin_ports.dart';
part 'nyx_plugin_events_variables.dart';
part 'nyx_plugin_generation.dart';
part 'nyx_plugin_surfaces.dart';
part 'nyx_plugin_runtime_registry.dart';

final Object _requestCurrentZoneKey = Object();

/// 提供 nyx.* API。宿主暂停、替换插件或关闭会话后，旧上下文不能继续使用。
final class NyxPluginHostContext {
  NyxPluginHostContext._({
    required this.release,
    required NyxPluginAccess access,
    required NyxPluginRuntimeRegistry runtime,
    required _RuntimePlugin entry,
  }) : _access = access,
       _ports = runtime._ports {
    final ports = _ports;
    final _GuardedHost call = _call;
    events = NyxPluginEvents._(this, runtime._eventBus);
    variables = NyxPluginVariables._(access, ports);
    chat = NyxPluginChat._(
      access,
      ports,
      (limit) => call(
        'chat.read',
        () async => List.unmodifiable([
          for (final message in await ports.readMessages(access, limit: limit))
            _copyMessage(message),
        ]),
      ),
      (text) => _write('chat.write', () => ports.setDraft(access, text)),
      () => call('chat.read', () async {
        if (ports is! NyxPluginTurnPorts) return null;
        return (ports as NyxPluginTurnPorts).readTurnContext(access);
      }),
    );
    tokens = NyxPluginTokens._(access, ports);
    prompt = NyxPluginPrompt._(
      access,
      ports,
      ports is NyxPluginPromptLedgerPorts
          ? (ports as NyxPluginPromptLedgerPorts).promptInjectionLedger
          : null,
      (key) => call('prompt.read', () => ports.readPrompt(access, key)),
      (key, text) =>
          _write('prompt.write', () => ports.setPrompt(access, key, text)),
    );
    tables = NyxPluginTables._(
      (table) => call(
        'tables.read',
        () async => _copyRows(await ports.readTable(access, table)),
      ),
      (table, rows) => _write(
        'tables.write',
        () => ports.replaceTable(access, table, _copyRows(rows)),
      ),
      (table) => call('tables.read', () {
        final reviewPorts = ports;
        if (reviewPorts is! NyxPluginTableReviewPorts) {
          throw UnsupportedError('宿主尚未提供表格审阅能力');
        }
        return (reviewPorts as NyxPluginTableReviewPorts).tableSnapshot(
          access,
          table,
        );
      }),
      () => call('tables.read', () {
        final reviewPorts = ports;
        if (reviewPorts is! NyxPluginTableReviewPorts) {
          throw UnsupportedError('宿主尚未提供表格管理入口');
        }
        return (reviewPorts as NyxPluginTableReviewPorts).openTables(access);
      }),
      (draft) => _write('tables.write', () {
        final reviewPorts = ports;
        if (reviewPorts is! NyxPluginTableReviewPorts ||
            draft.sessionId != sessionId) {
          throw StateError('表格审阅宿主或会话无效');
        }
        return (reviewPorts as NyxPluginTableReviewPorts).reviewTableDraft(
          access,
          draft,
        );
      }),
    );
    storage = NyxPluginStorage._(this, runtime._stateRepository);
    generation = NyxPluginGeneration._(
      this,
      access,
      ports,
      (text) => _write('chat.generate', () => ports.generate(access, text)),
    );
    resources = NyxPluginResources._(access, ports);
    personas = NyxPluginPersonas._(access, ports);
    characters = NyxPluginCharacters._(access, ports);
    models = NyxPluginModels._(access, ports);
    display = NyxPluginDisplay._(
      access,
      ports,
      release.manifest.contributions.permissions,
    );
    scripts = NyxPluginScripts._(access, ports);
    commands = NyxPluginCommands._(
      access,
      entry,
      () => runtime._starting.contains(entry),
    );
    packages = NyxPluginPackages._(access, ports);
    files = NyxPluginFiles._(
      access,
      ports,
      (path) => call(
        'files.read',
        () async => List.unmodifiable(await ports.readAsset(access, path)),
      ),
    );
    network = NyxPluginNetwork._(
      (request) => _write('network.request', () async {
        _httpsOrigin(request.uri);
        if (request.cancellationToken?.isCancelled ?? false) {
          throw const NyxPluginRpcException('cancelled');
        }
        final result = await ports.sendNetwork(access, request);
        if (request.cancellationToken?.isCancelled ?? false) {
          throw const NyxPluginRpcException('cancelled');
        }
        return result;
      }),
    );
    settings = NyxPluginSettings._(this, runtime._stateRepository);
    ui = NyxPluginUi._(this, runtime, entry);
    extensions = NyxPluginExtensionPoints._(this, runtime, entry);
    macros = NyxPluginMacros._(this);
    records = NyxPluginRecords._(this, runtime._stateRepository);
    plugins = NyxPluginPeers._(this, runtime, entry);
    tools = NyxPluginTools._(this);
  }

  static const abiVersion = PluginManifestV2.currentAbiVersion;

  /// 返回普通脚本 SDK 可探测的真实能力；可选宿主端口缺失时明确标记为 false。
  Map<String, bool> get capabilities {
    final characterOwner =
        _ports is NyxPluginCharacterPorts &&
        (_ports as NyxPluginCharacterPorts).characterOwnerAvailable;
    final personaOwner =
        _ports is NyxPluginPersonaPorts &&
        (_ports as NyxPluginPersonaPorts).personaOwnerAvailable;
    final documentOwner =
        _ports is NyxPluginCharacterDocumentPorts &&
        (_ports as NyxPluginCharacterDocumentPorts).characterDocumentsAvailable;
    final scriptOwner =
        _ports is NyxPluginScriptPorts &&
        (_ports as NyxPluginScriptPorts).scriptOwnerAvailable;
    final resourcesAvailable =
        _ports is! NyxPluginResourceAvailabilityPorts ||
        (_ports as NyxPluginResourceAvailabilityPorts).resourceOwnerAvailable;
    final resourceOwner =
        resourcesAvailable && _ports is NyxPluginResourceDocumentPorts;
    final resourceSelection =
        resourcesAvailable && _ports is NyxPluginResourceSelectionPorts;
    return {
      'conversation.snapshot': _ports is NyxPluginConversationPorts,
      'conversation.commit': _ports is NyxPluginConversationPorts,
      'conversation.history.read': _ports is NyxPluginConversationHistoryPorts,
      'files.read':
          _ports is NyxPluginUserFilePorts &&
          (_ports as NyxPluginUserFilePorts).userFilesAvailable,
      'files.write':
          _ports is NyxPluginUserFilePorts &&
          (_ports as NyxPluginUserFilePorts).userFilesAvailable,
      'files.delete':
          _ports is NyxPluginUserFilePorts &&
          (_ports as NyxPluginUserFilePorts).userFilesAvailable,
      'packages.manage':
          _ports is NyxPluginPackagePorts &&
          (_ports as NyxPluginPackagePorts).packageManagementAvailable,
      'models.providers': _ports is NyxPluginModelCatalogPorts,
      'scripts.setInfo': scriptOwner && _ports is NyxPluginScriptMetadataPorts,
      'resources.bindings':
          resourcesAvailable && _ports is NyxPluginResourceBindingPorts,
      'resources.catalog': resourceOwner,
      'resources.list': resourceOwner,
      'resources.get': resourceOwner,
      'resources.getMany': resourceOwner,
      'resources.create': resourceOwner,
      'resources.update': resourceOwner,
      'resources.replaceCollection':
          resourcesAvailable && _ports is NyxPluginResourceCollectionPorts,
      'sharedDocuments.list': _ports is NyxPluginSharedDocumentPorts,
      'sharedDocuments.replace': _ports is NyxPluginSharedDocumentPorts,
      'resources.delete': resourceOwner,
      'resources.currentPreset': resourceOwner,
      'resources.selection': resourceSelection,
      'resources.setSelection': resourceSelection,
      'resources.setDefaultPreset': resourceSelection,
      'characters.list': characterOwner,
      'characters.get': characterOwner,
      'characters.create': characterOwner,
      'characters.update': characterOwner,
      'characters.delete': characterOwner,
      'characters.import': characterOwner,
      'characters.documents.read': documentOwner,
      'characters.documents.readVersioned':
          _ports is NyxPluginCharacterDocumentRevisionPorts,
      'characters.documents.replace': documentOwner,
      'characters.documents.presentation':
          _ports is NyxPluginCharacterPresentationPorts &&
          (_ports as NyxPluginCharacterPresentationPorts)
              .characterPresentationAvailable,
      'personas.current': personaOwner,
      'personas.list': personaOwner,
      'personas.get': personaOwner,
      'personas.create': personaOwner,
      'personas.update': personaOwner,
      'personas.delete': personaOwner,
      'personas.default': personaOwner,
      'personas.default.set': personaOwner,
      'personas.catalog': personaOwner,
      'personas.setDefault': personaOwner,
      'personas.setSession': personaOwner,
      'personas.session': personaOwner,
      'personas.importAvatar': personaOwner,
      'models.list': _ports is NyxPluginModelPorts,
      'display.message': _ports is NyxPluginDisplayPorts,
      'display.format':
          _ports is NyxPluginDisplayOperationPorts &&
          release.manifest.contributions.permissions.containsAll(const {
            'chat.read',
            'variables.read',
          }) &&
          (_ports as NyxPluginDisplayOperationPorts).displayFormattingAvailable,
      'display.refresh':
          _ports is NyxPluginDisplayOperationPorts &&
          (_ports as NyxPluginDisplayOperationPorts).displayRefreshAvailable,
      'imports.raw':
          _ports is NyxPluginImportPorts &&
          NyxPluginImportKind.values.any(
            (_ports as NyxPluginImportPorts).canImportRaw,
          ),
      for (final kind in NyxPluginImportKind.values)
        'imports.raw.${kind.name}':
            _ports is NyxPluginImportPorts &&
            (_ports as NyxPluginImportPorts).canImportRaw(kind),
      'scripts.read': scriptOwner,
      'scripts.replace': scriptOwner,
      'macros.register': true,
      'macros.unregister': true,
      'macros.expand': true,
    };
  }

  final NyxPluginRelease release;
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;
  String get pluginId => _access.pluginId;
  String get sessionId => _access.sessionId;
  bool get isCurrent => _access.isCurrent;
  Future<void> get revoked => _access.revoked;

  late final NyxPluginEvents events;
  late final NyxPluginVariables variables;
  late final NyxPluginChat chat;
  late final NyxPluginPrompt prompt;
  late final NyxPluginTokens tokens;
  late final NyxPluginTables tables;
  late final NyxPluginStorage storage;
  late final NyxPluginGeneration generation;
  late final NyxPluginFiles files;
  late final NyxPluginPackages packages;
  late final NyxPluginNetwork network;
  late final NyxPluginSettings settings;
  late final NyxPluginUi ui;
  late final NyxPluginResources resources;
  late final NyxPluginPersonas personas;
  late final NyxPluginCharacters characters;
  late final NyxPluginModels models;
  late final NyxPluginDisplay display;
  late final NyxPluginScripts scripts;
  late final NyxPluginCommands commands;
  late final NyxPluginExtensionPoints extensions;
  late final NyxPluginPeers plugins;
  late final NyxPluginMacros macros;
  late final NyxPluginRecords records;
  late final NyxPluginTools tools;

  /// 权限全开后只校验会话租约，[permission] 保留为调用点标注。
  void _require(String permission) => _access._check();

  void _requireActive() {
    _access._check();
    if (!_access._active) throw StateError('插件尚未激活');
  }

  Future<T> _call<T>(String permission, Future<T> Function() operation) async {
    _require(permission);
    return _access._call(operation);
  }

  Future<T> _write<T>(String permission, Future<T> Function() operation) async {
    _requireActive();
    return _call(permission, operation);
  }

  /// 在一次插件请求期间绑定宿主取消条件；嵌套请求条件按 AND 组合。
  Future<T> runWithRequestCurrent<T>(
    bool Function() current,
    Future<T> Function() operation,
  ) {
    final parent = Zone.current[_requestCurrentZoneKey];
    bool guarded() {
      final parentOk = parent is! bool Function() || parent();
      final currentOk = current();
      if (!parentOk || !currentOk) {
        if (kDebugMode) {
          if (kDebugMode) {
            debugPrint(
              'NyxImportTrace guard false parent=$parentOk current=$currentOk '
              'stack=${StackTrace.current.toString().split('\n').take(6).join(' | ')}',
            );
          }
        }
      }
      return parentOk && currentOk;
    }

    return runZoned(
      () => operation(),
      zoneValues: {_requestCurrentZoneKey: guarded},
    );
  }
}

typedef _GuardedHost = Future<T> Function<T>(
  String permission,
  Future<T> Function() operation,
);

List<Map<String, Object?>> _copyRows(List<Map<String, Object?>> rows) =>
    List.unmodifiable(rows.map((row) => VariableValues(row).entries));

Object? _copyValue(Object? value) =>
    VariableValues({'value': value}).entries['value'];

final class NyxPluginTokens {
  const NyxPluginTokens._(this._access, this._ports);
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;

  Future<int> count(String text) => _access._call(() async {
    final ports = _ports;
    if (ports is! NyxPluginTokenPorts) {
      throw UnsupportedError('宿主尚未提供分词能力');
    }
    _access._check();
    return (ports as NyxPluginTokenPorts).countPluginTokens(_access, text);
  });
}

final class NyxPluginChat {
  NyxPluginChat._(
    this._access,
    this._ports,
    this._read,
    this.setDraft,
    this.turn,
  );
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;
  final Future<List<NyxPluginMessage>> Function(int limit) _read;
  final Future<void> Function(String text) setDraft;
  final Future<NyxPluginTurnContext?> Function() turn;
  NyxPluginExtendedChatPorts get _extended =>
      _ports is NyxPluginExtendedChatPorts
      ? _ports as NyxPluginExtendedChatPorts
      : throw UnsupportedError('宿主尚未提供消息编辑能力');
  Future<List<NyxPluginMessage>> readMessages({int limit = 100}) =>
      _read(RangeError.checkValueInInterval(limit, 1, 1024, 'limit'));

  Future<bool> sendMessage(String text) => _write(() {
    if (_ports is! NyxPluginChatSendPorts) {
      throw UnsupportedError('宿主尚未提供直接发送消息能力');
    }
    return (_ports as NyxPluginChatSendPorts).sendMessage(_access, text);
  });

  Future<NyxPluginMessage> insertMessage(
    NyxPluginMessage message, {
    int? beforeIndex,
  }) async {
    _require();
    _validateMessage(message);
    final snapshot = _copyMessage(message);
    if (beforeIndex != null) {
      RangeError.checkValueInInterval(beforeIndex, 0, 1024, 'beforeIndex');
    }
    return _write(
      () => _extended
          .insertMessage(_access, snapshot, beforeIndex: beforeIndex)
          .then(_copyMessage),
    );
  }

  Future<NyxPluginMessage> updateMessage(
    String messageId,
    NyxPluginMessage message,
  ) async {
    _require();
    _checkId(messageId);
    _validateMessage(message);
    if (message.id != messageId) {
      throw ArgumentError.value(message.id, 'message.id', '稳定 messageId 不可更改');
    }
    final snapshot = _copyMessage(message);
    return _write(
      () => _extended
          .updateMessage(_access, messageId, snapshot)
          .then(_copyMessage),
    );
  }

  Future<void> deleteMessage(String messageId) => _write(() {
    _checkId(messageId);
    return _extended.deleteMessage(_access, messageId);
  });
  Future<void> setMessageHidden(String messageId, bool hidden) => _write(() {
    _checkId(messageId);
    return _extended.setMessageHidden(_access, messageId, hidden);
  });
  Future<void> selectSwipe(String messageId, int swipeIndex) => _write(() {
    _checkId(messageId);
    RangeError.checkValueInInterval(swipeIndex, 0, 63, 'swipeIndex');
    return _extended.selectSwipe(_access, messageId, swipeIndex);
  });
  Future<void> addSwipe(String messageId, String text) => _write(() {
    _checkId(messageId);
    return _extended.addSwipe(_access, messageId, text);
  });

  Future<T> _write<T>(Future<T> Function() operation) async {
    _require();
    return (_chatQueues[_ports] ??= _SdkMutationQueue()).run(() async {
      _require();
      return _access._call(operation);
    });
  }

  void _require() {
    _access._check();
    _requireActiveAccess(_access);
  }

  static void _checkId(String id) {
    if (!RegExp(r'^[A-Za-z0-9_.:-]{1,128}$').hasMatch(id)) {
      throw ArgumentError.value(id, 'messageId');
    }
  }

  static void _validateMessage(NyxPluginMessage message) {
    _checkId(message.id);
    if (!const {'user', 'assistant', 'system'}.contains(message.role) ||
        message.swipeIndex < 0 ||
        (message.swipes.isEmpty && message.swipeIndex != 0) ||
        (message.swipes.isNotEmpty &&
            message.swipeIndex >= message.swipes.length)) {
      throw ArgumentError('message 参数无效');
    }
  }
}

final class NyxPluginPrompt {
  NyxPluginPrompt._(
    this._access,
    this._ports,
    this._ledger,
    this.read,
    this.set,
  );
  final NyxPluginAccess _access;
  final NyxPluginHostPorts _ports;
  final PluginPromptInjectionLedger? _ledger;
  final Future<String?> Function(String key) read;
  final Future<void> Function(String key, String? text) set;
  // 仅兼容未提供共享账本的旧宿主；原生会话不维护第二份注入状态。
  final Map<String, NyxPromptInjection> _fallbackInjections = {};
  final _queue = _SdkMutationQueue();

  /// 宿主共享账本在生成成功后消费一次性片段；旧宿主需由插件自行撤回。
  bool get hostConsumesEphemeral => _ledger != null;
  Future<void> inject(NyxPromptInjection injection) => _queue.run(() async {
    _require('prompt.write', write: true);
    await _access._call(() async {
      final ports = _ports;
      if (_ledger != null) {
        _ledger.inject(_access, injection);
      } else if (ports is NyxPluginPromptPorts) {
        await (ports as NyxPluginPromptPorts).injectPrompt(_access, injection);
      }
      _access._check();
      if (_ledger == null) _fallbackInjections[injection.key] = injection;
    });
  });

  Future<bool> uninject(String key) => _queue.run(() async {
    _require('prompt.write', write: true);
    NyxPluginChat._checkId(key);
    if (!_snapshot.any((item) => item.key == key)) return false;
    return _access._call(() async {
      final ports = _ports;
      if (_ledger != null) {
        _ledger.uninject(_access, key);
      } else if (ports is NyxPluginPromptPorts) {
        await (ports as NyxPluginPromptPorts).uninjectPrompt(_access, key);
      }
      _access._check();
      if (_ledger == null) return _fallbackInjections.remove(key) != null;
      return true;
    });
  });

  Future<List<NyxPromptInjection>> listInjections() => _queue.run(() async {
    _require('prompt.read');
    return _snapshot;
  });

  List<NyxPromptInjection> get _snapshot =>
      _ledger?.listInjections(_access) ??
      List.unmodifiable(
        _fallbackInjections.values.toList()..sort((a, b) {
          final order = a.order.compareTo(b.order);
          return order == 0 ? a.key.compareTo(b.key) : order;
        }),
      );

  void _require(String permission, {bool write = false}) {
    _access._check();
    if (write) _requireActiveAccess(_access);
  }

  void _revoke() {
    if (_ledger != null) {
      _ledger.revoke(_access);
      return;
    }
    final keys = _fallbackInjections.keys.toList(growable: false);
    _fallbackInjections.clear();
    final ports = _ports;
    if (ports is! NyxPluginPromptPorts) return;
    // 旧宿主自行保存注入；撤销租约时逐键清理，清理失败不阻断撤销。
    for (final key in keys) {
      try {
        unawaited(
          (ports as NyxPluginPromptPorts)
              .uninjectPrompt(_access, key)
              .catchError((Object _) {}),
        );
      } on Object {
        // 清理失败不影响撤销流程。
      }
    }
  }
}

final class NyxPluginTables {
  const NyxPluginTables._(
    this.read,
    this.replace,
    this.snapshot,
    this.openManager,
    this.review,
  );

  final Future<List<Map<String, Object?>>> Function(String table) read;
  final Future<void> Function(String table, List<Map<String, Object?>> rows)
  replace;

  final Future<TableDocument?> Function(String table) snapshot;

  /// 打开当前会话表格管理页，以便创建或选择明确的目标表。
  final Future<void> Function() openManager;

  /// 返回 null 表示未批准；只返回经过用户批准并成功持久化的表格。
  final Future<TableDocument?> Function(TableExtractionDraft draft) review;
}
