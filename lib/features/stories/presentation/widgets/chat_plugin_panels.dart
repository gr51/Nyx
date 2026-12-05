// 按本会话已持久化的精确摘要授权加载插件，只向其投递有界聊天事件。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:nyx/core/platform/local_plugin_runtime.dart';
import 'package:nyx/core/platform/plugin_generation_request.dart';
import 'package:nyx/features/plugins/domain/models/plugin_capability.dart';
import 'package:nyx/features/plugins/domain/models/plugin_package.dart';
import 'package:nyx/features/plugins/domain/services/plugin_session_policy_evaluator.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_package_repository.dart';
import 'package:nyx/features/plugins/domain/repositories/plugin_session_state_repository.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_runtime_panel.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_session_routes.dart';

import '../../domain/use_cases/chat_plugin_generation_operation.dart';
import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_plugin_grant.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/services/chat_session_read_source.dart';
import '../services/chat_native_plugin_host.dart';
import '../services/chat_plugin_script_lease.dart';
import '../services/chat_script_release.dart';
import '../view_models/chat_plugin_read_context.dart';
import '../view_models/chat_session_settings_token.dart';
import '../view_models/chat_view_model.dart';
import 'chat_plugin_generation_confirmation.dart';

class ChatPluginPanels extends StatefulWidget {
  const ChatPluginPanels({
    super.key,
    required this.model,
    required this.packages,
    required this.states,
    this.nativeHost,
    required this.draft,
    required this.onOpenSettings,
  });

  final ChatViewModel model;
  final PluginPackageRepository packages;
  final PluginSessionStateRepository states;
  final ChatNativePluginHost? nativeHost;
  final TextEditingController draft;
  final VoidCallback onOpenSettings;

  @override
  State<ChatPluginPanels> createState() => _ChatPluginPanelsState();
}

class _PluginEntry {
  const _PluginEntry(this.grant, this.name, this.runtime);
  final ChatPluginGrant grant;
  final String name;
  final LocalPluginRuntime? runtime;
}

final class _PluginGenerationConsent {
  _PluginGenerationConsent(this.name, this.request, this.isCurrent);

  final String name;
  final PluginGenerationRequest request;
  final bool Function() isCurrent;
  final decision = Completer<bool>();
  bool cancelled = false;

  void resolve(bool approve) {
    if (!decision.isCompleted) decision.complete(approve);
  }

  void cancel() {
    cancelled = true;
    resolve(false);
  }
}

class _ChatPluginPanelsState extends State<ChatPluginPanels>
    with WidgetsBindingObserver {
  static const _maxDraft = 100000;

  ChatSessionSettingsToken? _token;
  ChatSessionReadLease? _readLease;
  List<ChatPluginGrant> _grants = const [];
  List<_PluginEntry> _entries = const [];
  _PluginGenerationConsent? _consent;
  bool Function()? _activeGenerationCurrent;
  VoidCallback? _cancelActiveGeneration;
  ModalRoute<dynamic>? _route;
  PluginSessionRoutes? _sessionRoutes;
  int _generation = 0;
  int _selected = 0;
  int _acceptedSerial = 0;
  int _completedSerial = 0;
  String? _eventSessionId;
  bool _foreground = true;
  bool _routeCurrent = true;
  bool _dark = false;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    _foreground =
        binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed;
    widget.model.addListener(_onModel);
    widget.draft.addListener(_onDraft);
    _acceptedSerial = widget.model.acceptedTurnSerial;
    _completedSerial = widget.model.completedReplySerial;
    _eventSessionId = widget.model.sessionId;
  }

  @override
  void didUpdateWidget(ChatPluginPanels oldWidget) {
    super.didUpdateWidget(oldWidget);
    final modelChanged = !identical(oldWidget.model, widget.model);
    if (modelChanged) {
      oldWidget.model.removeListener(_onModel);
      widget.model.addListener(_onModel);
      _acceptedSerial = widget.model.acceptedTurnSerial;
      _completedSerial = widget.model.completedReplySerial;
      _eventSessionId = widget.model.sessionId;
    }
    final draftChanged = !identical(oldWidget.draft, widget.draft);
    if (draftChanged) {
      oldWidget.draft.removeListener(_onDraft);
      widget.draft.addListener(_onDraft);
    }
    if (!identical(oldWidget.nativeHost, widget.nativeHost)) _bindRoutes();
    if (modelChanged ||
        !identical(oldWidget.packages, widget.packages) ||
        !identical(oldWidget.states, widget.states) ||
        !identical(oldWidget.nativeHost, widget.nativeHost)) {
      _sync(force: true, notify: false);
    } else if (draftChanged) {
      _onDraft();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextRoute = ModalRoute.of(context);
    if (_route != nextRoute) {
      _route?.animation?.removeStatusListener(_onRouteAnimation);
      _route = nextRoute;
      _route?.animation?.addStatusListener(_onRouteAnimation);
    }
    _bindRoutes();
    _routeCurrent = _routeAllowed;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final themeChanged = dark != _dark;
    _dark = dark;
    _sync(force: themeChanged, notify: false);
  }

  bool get _routeAllowed =>
      _sessionRoutes?.isCurrent(_route) ?? (_route?.isCurrent ?? true);

  void _bindRoutes() {
    final host = widget.nativeHost;
    final routes = host == null
        ? null
        : PluginSessionRoutes.forRegistry(host.registry);
    if (identical(routes, _sessionRoutes)) return;
    _sessionRoutes?.removeListener(_routeStateChanged);
    _sessionRoutes = routes;
    routes?.addListener(_routeStateChanged);
    _routeCurrent = _routeAllowed;
  }

  void _onRouteAnimation(AnimationStatus _) => _routeStateChanged();

  void _routeStateChanged() {
    if (!mounted) return;
    final current = _routeAllowed;
    if (_routeCurrent == current) return;
    _routeCurrent = current;
    if (!current) {
      _consent?.cancel();
      _cancelActiveGeneration?.call();
    }
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) {
      _consent?.cancel();
      _cancelActiveGeneration?.call();
    }
    _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _route?.animation?.removeStatusListener(_onRouteAnimation);
    _sessionRoutes?.removeListener(_routeStateChanged);
    widget.model.removeListener(_onModel);
    widget.draft.removeListener(_onDraft);
    _consent?.cancel();
    _cancelActiveGeneration?.call();
    _cancelActiveGeneration = null;
    _activeGenerationCurrent = null;
    _generation++;
    _release(_entries);
    super.dispose();
  }

  bool _valid(int generation) =>
      mounted && generation == _generation && _foreground && _routeAllowed;

  void _release(Iterable<_PluginEntry> entries) {
    for (final entry in entries) {
      entry.runtime?.dispose();
    }
  }

  /// 只运行本会话已保存且摘要精确匹配的授权，切会话时立即撤销旧实例。
  void _sync({bool force = false, bool notify = true}) {
    final model = widget.model;
    final token = _foreground && _routeCurrent ? model.captureSettings() : null;
    final readLease = token == null ? null : model.captureReadSession();
    final grants = token == null
        ? const <ChatPluginGrant>[]
        : [
            for (final grant in model.currentSession!.pluginGrants)
              if (grant.capabilities.contains('ui.render') &&
                  model.isPluginGrantActive(token, grant))
                grant,
          ];
    if (!force &&
        token?.sessionId == _token?.sessionId &&
        token?.epoch == _token?.epoch &&
        identical(readLease?.activation, _readLease?.activation) &&
        listEquals(grants, _grants)) {
      return;
    }
    _consent?.cancel();
    _cancelActiveGeneration?.call();
    _cancelActiveGeneration = null;
    _activeGenerationCurrent = null;
    _release(_entries);
    _token = token;
    _readLease = readLease;
    _grants = grants;
    _entries = const [];
    _selected = 0;
    final generation = ++_generation;
    if (grants.isNotEmpty && readLease != null) {
      unawaited(_load(generation, token!, readLease, grants));
    }
    if (notify && mounted) setState(() {});
  }

  Future<void> _load(
    int generation,
    ChatSessionSettingsToken token,
    ChatSessionReadLease readLease,
    List<ChatPluginGrant> grants,
  ) async {
    final entries = <_PluginEntry>[];
    final packages = widget.packages;
    final states = widget.states;
    if (packages is! PluginPackageVersionReader) {
      if (!_valid(generation) || !readLease.isCurrent) return;
      setState(() {
        _entries = [
          for (final grant in grants) _PluginEntry(grant, grant.id, null),
        ];
      });
      return;
    }
    for (final grant in grants) {
      if (!_valid(generation) || !readLease.isCurrent) break;
      var name = grant.id;
      LocalPluginRuntime? runtime;
      try {
        // 会话授权冻结包摘要，升级工坊当前版不能替换或遮蔽保留旧版。
        final installation = await (packages as PluginPackageVersionReader)
            .readInstalledVersion(grant.id, grant.digest);
        if (!_valid(generation) || !readLease.isCurrent) break;
        if (installation.manifest.id != grant.id ||
            installation.digest != grant.digest) {
          continue;
        }
        final manifest = installation.manifest;
        final approved = {
          for (final capability in installation.grantedCapabilities)
            if (manifest.capabilities.contains(capability)) capability.id,
        };
        if (!approved.containsAll(grant.capabilities)) continue;
        name = manifest.name;
        final files = await packages.readRuntimeFiles(grant.id, grant.digest);
        if (!_valid(generation) || !readLease.isCurrent) break;
        final scope = PluginStateScope(
          sessionId: token.sessionId,
          pluginId: grant.id,
          digest: grant.digest,
        );
        final state = grant.capabilities.contains('storage.local')
            ? await states.read(scope)
            : const <String, String>{};
        if (!_valid(generation) || !readLease.isCurrent) break;
        final sdk = manifest.abiVersion == PluginApi.abiVersionV2;
        final host = widget.nativeHost;
        if (sdk && (host == null || !host.isCurrent)) continue;
        bool current() =>
            _valid(generation) &&
            readLease.isCurrent &&
            widget.model.isPluginGrantActive(token, grant);
        late final LocalPluginRuntime created;
        final script = sdk
            ? ChatPluginScriptLease(
                host: host!,
                release: chatScriptRelease(manifest, grant.digest),
                isCurrent: () =>
                    current() && identical(widget.nativeHost, host),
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
            instanceId: '${grant.id}:$generation',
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
          onStorage: (request) => _storage(scope, request),
          readState: () => states.read(scope),
          readContext: () {
            if (!_valid(generation)) return const {};
            final session = readLease.readSession();
            if (session == null) return const {};
            return buildPluginChatContext(session, dark: _dark);
          },
          onGeneration: sdk
              ? null
              : (request) => _generate(
                  request,
                  generation: generation,
                  token: token,
                  grant: grant,
                  name: manifest.name,
                ),
        );
        created.state.addListener(() {
          if (created.state.value == PluginRuntimeState.ready) {
            _send(created, 'draft.changed', {'text': widget.draft.text});
          }
        });
        runtime = created;
      } on PluginPackageException catch (failure) {
        if (failure.code == 'conflict') continue;
        runtime = null;
      } catch (_) {
        runtime = null;
      }
      entries.add(_PluginEntry(grant, name, runtime));
    }
    if (!_valid(generation) || !readLease.isCurrent) {
      _release(entries);
      return;
    }
    setState(() => _entries = entries);
  }

  Future<String> _generate(
    PluginGenerationRequest request, {
    required int generation,
    required ChatSessionSettingsToken token,
    required ChatPluginGrant grant,
    required String name,
  }) async {
    final model = widget.model;
    final revision = model.currentSession?.revision;
    final readLease = _readLease;
    final policy = model.pluginGenerationPolicy;
    final route = _route;
    var finished = false;
    bool readLeaseCurrent() {
      try {
        return readLease != null &&
            identical(_readLease, readLease) &&
            readLease.isCurrent;
      } catch (_) {
        return false;
      }
    }

    bool current() =>
        !finished &&
        policy != null &&
        model.pluginGenerationPolicy?.sameSnapshot(policy) == true &&
        _valid(generation) &&
        readLeaseCurrent() &&
        _foreground &&
        _routeCurrent &&
        identical(_route, route) &&
        (route?.isCurrent ?? true) &&
        request.isCurrent() &&
        _selected < _entries.length &&
        _entries[_selected].grant == grant &&
        model.currentSession?.revision == revision &&
        model.isPluginGrantActive(token, grant);
    if (revision == null ||
        !current() ||
        _consent != null ||
        _activeGenerationCurrent?.call() == true ||
        !model.canStartPluginGeneration(token, grant)) {
      throw PlatformException(code: 'generation_unavailable');
    }
    final consent = _PluginGenerationConsent(name, request, current);
    _activeGenerationCurrent = current;
    final messenger = ScaffoldMessenger.maybeOf(context);
    ChatPluginGenerationOperation? operation;
    PluginGenerationAuthorization? authorization;
    _cancelActiveGeneration = () {
      consent.cancel();
      authorization?.close();
      operation?.cancel();
    };
    unawaited(
      request.cancelled.then((_) {
        if (finished) return;
        finished = true;
        consent.cancel();
        if (mounted && identical(_consent, consent)) {
          setState(() => _consent = null);
        }
        authorization?.close();
        operation?.cancel();
      }),
    );
    try {
      try {
        authorization = await const PluginSessionPolicyEvaluator()
            .authorizeGeneration(
              scope: PluginStateScope(
                sessionId: token.sessionId,
                pluginId: grant.id,
                digest: grant.digest,
              ),
              readPolicy: () => model.pluginGenerationPolicy,
              isCurrent: current,
              confirm: () {
                setState(() => _consent = consent);
                return consent.decision.future;
              },
            );
      } on PluginGenerationPolicyException catch (failure) {
        final code =
            consent.cancelled ||
                failure.issue == PluginGenerationPolicyIssue.stale
            ? 'generation_cancelled'
            : switch (failure.issue) {
                PluginGenerationPolicyIssue.declined ||
                PluginGenerationPolicyIssue.disabled => 'generation_denied',
                PluginGenerationPolicyIssue.unavailable =>
                  'generation_unavailable',
                PluginGenerationPolicyIssue.stale => 'generation_cancelled',
              };
        throw PlatformException(code: code);
      } finally {
        if (mounted && identical(_consent, consent)) {
          setState(() => _consent = null);
        }
      }

      if (!current()) throw PlatformException(code: 'generation_cancelled');
      final raw = request.spec.rawPrompts;
      operation = model.startPluginGeneration(
        authorization: authorization,
        token: token,
        grant: grant,
        expectedRevision: revision,
        input: request.spec.userInput,
        rawMessages: raw
            ?.map(
              (prompt) => ChatMessage(
                role: ChatMessageRole.values.byName(prompt.role),
                content: prompt.content,
              ),
            )
            .toList(growable: false),
        isRendererCurrent: current,
        onDelta: request.spec.stream ? request.publishDelta : null,
      );
      final running = operation;
      if (running == null) {
        throw PlatformException(code: 'generation_unavailable');
      }
      final text = await running.result;
      if (!current()) throw PlatformException(code: 'generation_cancelled');
      return text;
    } on ChatFailure catch (failure) {
      if (failure.kind == ChatFailureKind.interrupted || !current()) {
        throw PlatformException(code: 'generation_cancelled');
      }
      final text = switch (failure.kind) {
        ChatFailureKind.notConfigured => '请先为当前会话选择模型。',
        ChatFailureKind.requestTooLarge => '提示词超过模型上下文限制，请缩短后重试。',
        ChatFailureKind.resourcesUnavailable ||
        ChatFailureKind.resourcesChanged ||
        ChatFailureKind.resourceProcessing => '无法使用会话资源，请检查右栏设置后重试。',
        _ => '插件生成失败，请检查模型连接后重试。',
      };
      messenger?.showSnackBar(SnackBar(content: Text(text)));
      throw PlatformException(code: failure.kind.name);
    } finally {
      finished = true;
      operation = null;
      authorization?.close();
      if (identical(_activeGenerationCurrent, current)) {
        _activeGenerationCurrent = null;
        _cancelActiveGeneration = null;
      }
    }
  }

  Future<String?> _storage(
    PluginStateScope scope,
    PluginStorageRequest request,
  ) async {
    if (request.operation == 'get') {
      return widget.states.get(scope, request.key);
    }
    await widget.states.set(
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
    for (final entry in _entries) {
      final runtime = entry.runtime;
      if (runtime == null) continue;
      // 草稿是快照；就绪时补发最新值，启动期间只积压消息事件。
      if (name == 'draft.changed' &&
          runtime.state.value != PluginRuntimeState.ready) {
        continue;
      }
      _send(runtime, name, payload);
    }
  }

  void _onDraft() => _publish('draft.changed', {'text': widget.draft.text});

  void _onModel() {
    _sync();
    final model = widget.model;
    final consent = _consent;
    if (consent != null && (!consent.isCurrent() || model.busy)) {
      consent.cancel();
      if (mounted && identical(_consent, consent)) {
        setState(() => _consent = null);
      }
    }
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

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    if (entries.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final index = _selected.clamp(0, entries.length - 1).toInt();
    final consent = _consent;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(top: BorderSide(color: theme.dividerColor)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (entries.length > 1)
            SizedBox(
              height: 48,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: entries.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, i) => Center(
                  child: ChoiceChip(
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 160),
                      child: Text(
                        entries[i].name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    selected: i == index,
                    onSelected: (_) {
                      if (i == index) return;
                      _consent?.cancel();
                      _cancelActiveGeneration?.call();
                      setState(() => _selected = i);
                    },
                  ),
                ),
              ),
            ),
          if (consent != null && consent.isCurrent())
            ChatPluginGenerationConfirmation(
              name: consent.name,
              spec: consent.request.spec,
              onApprove: () => consent.resolve(true),
              onDecline: () => consent.resolve(false),
            ),
          // 已启用的文档属于会话而非可见 tab；切换只改变展示，不撤销其 SDK 贡献。
          IndexedStack(
            index: index,
            children: [
              for (final entry in entries)
                if (entry.runtime case final runtime?)
                  PluginRuntimePanel(
                    key: ValueKey(entry.grant.id),
                    runtime: runtime,
                    height: 96,
                  )
                else
                  SizedBox(
                    height: 48,
                    child: Center(
                      child: TextButton(
                        onPressed: widget.onOpenSettings,
                        child: Text(
                          '${entry.name}未能载入，检查授权',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
            ],
          ),
        ],
      ),
    );
  }
}
