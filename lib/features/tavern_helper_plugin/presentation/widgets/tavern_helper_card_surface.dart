// 连接当前会话的最新卡片楼层，并将确认后的回复操作交还聊天宿主。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/compatibility/android_compatibility_view.dart';
import 'package:nyx/core/platform/compatibility/compatibility_action.dart';
import 'package:nyx/core/platform/compatibility/compatibility_assets.dart';
import 'package:nyx/core/platform/compatibility/compatibility_dependency_inventory.dart';
import 'package:nyx/core/platform/compatibility/compatibility_failure.dart';
import 'package:nyx/core/platform/compatibility/compatibility_projection.dart';
import 'package:nyx/core/platform/compatibility/compatibility_script_assets.dart';
import 'package:nyx/core/platform/compatibility/compatibility_surface.dart';
import 'package:nyx/core/platform/compatibility/frontend_document_detector.dart';
import 'package:nyx/core/platform/web_host_port.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/library/domain/services/character_script_inventory.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_compatibility_bridge.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_module_assets.dart';
import 'package:nyx/features/tavern_helper_plugin/data/services/tavern_static_card_reply.dart';
import 'package:nyx/features/plugins/domain/services/nyx_plugin_sdk.dart';
import 'package:nyx/features/stories/presentation/services/chat_native_plugin_host.dart';
import 'package:nyx/features/plugins/presentation/services/flutter_plugin_interaction_service.dart';

import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/data/services/card_view_authorization_store.dart';
import 'package:nyx/features/stories/data/services/chat_card_event_adapter.dart';

import '../services/chat_card_script_host.dart';
import '../services/chat_card_worldbook_patch.dart';
import 'card_interaction_gesture_recognizer.dart';

import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/repositories/card_storage_repository.dart';
import 'package:nyx/features/stories/domain/models/variable_address.dart';
import 'package:nyx/features/stories/domain/models/variable_snapshot.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_card_assets.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_display_text.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_variable_view.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_session_host.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_card_action_dialog.dart';
import 'package:nyx/features/stories/presentation/services/chat_card_surface_runtime.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_inline_card_scope.dart';
import 'package:nyx/features/tavern_helper_plugin/domain/tavern_helper_plugin_ids.dart';

typedef _InlineCardProjection = ({
  String key,
  CompatibilityProjection? projection,
  CompatibilityIssue? issue,
});

const _tavernHelperScriptMethods = {
  'state.flush',
  'chat.get',
  'chat.messages.get',
  'chat.set',
  'chat.messages.set',
  'vars.get',
  'vars.set',
  'worldbook.entries',
  'worldbook.get',
  'worldbook.replace',
  'worldbook.settings',
  'worldbook.character',
  'worldbook.globalNames',
  'character.get',
  'persona.get',
  'preset.get',
  'session.resources',
  'commands.execute',
  'storage.set',
  'storage.remove',
  'storage.clear',
  'storage.reset',
};

/// 保留最近 3 个会话的卡片平台视图；静态面切回可直接复用。
/// 脚本面切离时撤销宿主，切回后重建文档组，防止父页残留已退休后台文档的监听器。
class TavernHelperSurfacePool extends StatefulWidget {
  const TavernHelperSurfacePool({
    super.key,
    required this.chat,
    required this.builder,
    this.nativeHost,
    this.characters,
    this.active = true,
    this.inlineLayout,
    this.inlineMessageFilter,
    this.display,
    this.readVariables,
    this.storageRepository,
    this.modelConnectionRepository,
    this.maxRetainedSessions = 3,
    this.onHandle,
  });

  final ChatCardSessionHost chat;
  final Widget Function(BuildContext context, ChatInlineCardBinding binding)
  builder;
  final ChatNativePluginHost? nativeHost;
  final CharacterRepository? characters;
  final bool active;
  final Object? inlineLayout;
  final bool Function(String messageKey)? inlineMessageFilter;
  final ChatDisplayText? display;
  final ChatCompatibilityVariables? Function(ChatSession, Set<String>)?
  readVariables;
  final CardStorageRepository? storageRepository;
  final ModelConnectionRepository? modelConnectionRepository;
  final int maxRetainedSessions;

  /// 核心经此取得撤销全部租约的句柄。
  final void Function(ChatCardSurfaceSessionHandle handle)? onHandle;

  @override
  TavernHelperSurfacePoolState createState() => TavernHelperSurfacePoolState();
}

class TavernHelperSurfacePoolState extends State<TavernHelperSurfacePool>
    implements ChatCardSurfaceSessionHandle, ChatCardSessionPort {
  final List<String> _lruSessionIds = <String>[];
  final Map<String, ({String? messageKey, Widget? card})> _bindings = {};
  final Map<String, GlobalKey<_TavernHelperSurfaceState>> _hosts = {};
  final Map<String, (String, Object)> _inlineSlots = {};
  bool _released = false;

  /// 页面关闭时先撤销全部 lease，再关闭模型和 SQLite。
  @override
  void releaseAll() {
    if (_released) return;
    _released = true;
    for (final key in _hosts.values) {
      key.currentState?._dropSurface();
    }
    _bindings.clear();
    _inlineSlots.clear();
  }

  @override
  void initState() {
    super.initState();
    widget.chat.addListener(_syncRetainedSessions);
    widget.onHandle?.call(this);
    _syncRetainedSessions(notify: false);
  }

  /// 只投影当前会话的宿主；会话切换、插件撤销或禁用后不再提供按钮与注入。
  _TavernHelperSurfaceState? get _currentHost {
    final id = widget.chat.sessionId;
    if (id == null || _released) return null;
    return _hosts[id]?.currentState;
  }

  @override
  List<({String id, String label})> scriptButtons() =>
      _currentHost?.scriptButtons() ?? const [];

  @override
  void triggerScriptButton(String id) =>
      unawaited(_currentHost?.triggerScriptButton(id) ?? Future<void>.value());

  @override
  List<NyxPromptInjection> promptInjections() =>
      _currentHost?.promptInjections() ?? const [];

  @override
  void consumePromptInjections(List<NyxPromptInjection> used) =>
      _currentHost?.consumePromptInjections(used);

  @override
  void didUpdateWidget(TavernHelperSurfacePool oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onHandle != widget.onHandle) {
      widget.onHandle?.call(this);
    }
    if (!identical(oldWidget.chat, widget.chat)) {
      oldWidget.chat.removeListener(_syncRetainedSessions);
      widget.chat.addListener(_syncRetainedSessions);
      for (final key in _hosts.values) {
        key.currentState?._dropSurface();
      }
      _hosts.clear();
      _inlineSlots.clear();
      _lruSessionIds.clear();
      _bindings.clear();
    }
    if (oldWidget.inlineLayout != widget.inlineLayout ||
        (oldWidget.active && !widget.active)) {
      _inlineSlots.clear();
    }
    _syncRetainedSessions(notify: false);
  }

  @override
  void dispose() {
    widget.chat.removeListener(_syncRetainedSessions);
    releaseAll();
    super.dispose();
  }

  void _syncRetainedSessions({bool notify = true}) {
    if (_released) return;
    final existingIds = {
      for (final session in widget.chat.sessions) session.id,
    };
    var changed = false;
    final beforeLen = _lruSessionIds.length;
    _lruSessionIds.removeWhere((id) => !existingIds.contains(id));
    if (_lruSessionIds.length != beforeLen) changed = true;
    _bindings.removeWhere((id, _) => !existingIds.contains(id));

    final current = widget.chat.currentSession;
    if (current != null) {
      final id = current.id;
      if (_lruSessionIds.isEmpty || _lruSessionIds.last != id) {
        _lruSessionIds.remove(id);
        _lruSessionIds.add(id);
        changed = true;
      }
      final cap = widget.maxRetainedSessions.clamp(1, 3);
      while (_lruSessionIds.length > cap) {
        final evicted = _lruSessionIds.removeAt(0);
        _bindings.remove(evicted);
        changed = true;
      }
    }
    // 同步撤销被删除/淘汰的宿主，不等下一帧移除子树才释放 lease。
    for (final id in _hosts.keys.toList()) {
      if (_lruSessionIds.contains(id)) continue;
      _hosts.remove(id)?.currentState?._dropSurface();
    }
    _inlineSlots.removeWhere((id, _) => !_lruSessionIds.contains(id));
    if (changed && notify && mounted) setState(() {});
  }

  void _updateBinding(String sessionId, String? messageKey, Widget? card) {
    if (!mounted || _released || !_lruSessionIds.contains(sessionId)) return;
    final prev = _bindings[sessionId];
    if (prev != null &&
        prev.messageKey == messageKey &&
        identical(prev.card, card)) {
      return;
    }
    setState(() {
      if (messageKey == null || card == null) {
        _bindings.remove(sessionId);
      } else {
        _bindings[sessionId] = (messageKey: messageKey, card: card);
      }
    });
  }

  void _slotChanged(String sessionId, String key, Object owner, bool attached) {
    if (!mounted || _released) return;
    if (attached) {
      if (sessionId != widget.chat.sessionId ||
          identical(_inlineSlots[sessionId]?.$2, owner)) {
        return;
      }
      setState(() => _inlineSlots[sessionId] = (key, owner));
    } else if (identical(_inlineSlots[sessionId]?.$2, owner)) {
      setState(() => _inlineSlots.remove(sessionId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentId = widget.chat.sessionId;
    final currentBinding = currentId == null ? null : _bindings[currentId];
    final hasCurrentCard =
        widget.active &&
        currentBinding != null &&
        currentBinding.messageKey != null &&
        currentBinding.card != null &&
        (widget.inlineMessageFilter?.call(currentBinding.messageKey!) ?? true);
    final showCurrentInline =
        hasCurrentCard &&
        _inlineSlots[currentId]?.$1 == currentBinding.messageKey;
    final currentHost = _hosts[currentId]?.currentState;
    final hiddenFailure =
        widget.active &&
            !hasCurrentCard &&
            (currentHost?._projectionIssue ?? currentHost?._failure) != null
        ? currentBinding?.card
        : null;
    final binding = (
      sessionId: currentId,
      messageKey: hasCurrentCard ? currentBinding.messageKey : null,
      card: hasCurrentCard
          ? _InlineCardSlot(
              key: ValueKey((currentId, currentBinding.messageKey)),
              onMount: (owner, attached) => _slotChanged(
                currentId!,
                currentBinding.messageKey!,
                owner,
                attached,
              ),
              child: showCurrentInline
                  ? currentBinding.card!
                  : const SizedBox(height: 1),
            )
          : null,
    );
    final hosts = <Widget>[
      for (final sessionId in _lruSessionIds)
        TavernHelperSurfaceView(
          key: _hosts.putIfAbsent(
            sessionId,
            GlobalKey<_TavernHelperSurfaceState>.new,
          ),
          chat: widget.chat,
          nativeHost: widget.nativeHost,
          characters: widget.characters,
          display: widget.display,
          storageRepository: widget.storageRepository,
          modelConnectionRepository: widget.modelConnectionRepository,
          readVariables: widget.readVariables,
          // 可见性只决定挂载位置，不撤销当前会话的写入权限。
          active: widget.active,
          targetSessionId: sessionId,
          inlineMounted: showCurrentInline && sessionId == currentId,
          onInlineCardChanged: (messageKey, card) =>
              _updateBinding(sessionId, messageKey, card),
          fallback: const SizedBox.shrink(),
        ),
    ];
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.builder(context, binding),
        ...hosts,
        // 当前排版不显示旧楼层时，失败仍应留在可见位置，不能藏进离屏平台视图。
        if (hiddenFailure != null)
          Positioned(
            top: kToolbarHeight,
            left: 12,
            right: 12,
            child: SafeArea(
              bottom: false,
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: hiddenFailure,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// variables 和 messageVariables 必须由真实宿主传入；本组件不构造变量 owner。
class TavernHelperSurfaceView extends StatefulWidget {
  const TavernHelperSurfaceView({
    super.key,
    required this.chat,
    required this.fallback,
    this.nativeHost,
    this.characters,
    this.active = true,
    this.targetSessionId,
    this.inlineMounted = false,
    this.onInlineCardChanged,
    this.display,
    this.readVariables,
    this.variables,
    this.messageVariables = const {},
    this.storageRepository,
    this.modelConnectionRepository,
  });

  final ChatCardSessionHost chat;
  final Widget fallback;
  final ChatNativePluginHost? nativeHost;
  final CharacterRepository? characters;
  final bool active;

  /// 非空时该面只绑定指定会话；切离时保留视图，已退休的脚本文档在切回后重建。
  final String? targetSessionId;

  /// 由外层多会话池传入：表示当前帧外层是否正在将本会话卡片挂入对话流，避免同一 GlobalKey 同帧双挂载。
  final bool inlineMounted;

  /// 配合 [targetSessionId] 使用：通知外层多会话池当前楼层 key 与卡片视图引用。
  final void Function(String? messageKey, Widget? card)? onInlineCardChanged;
  final ChatDisplayText? display;
  final ChatCompatibilityVariables? Function(ChatSession, Set<String>)?
  readVariables;
  final VariableSnapshot? variables;
  final CardStorageRepository? storageRepository;
  final ModelConnectionRepository? modelConnectionRepository;

  /// key 为 ChatDisplayText 的稳定消息 key；地址须与真实当前 swipe 对应。
  final Map<String, VariableAddress> messageVariables;

  @override
  State<TavernHelperSurfaceView> createState() => _TavernHelperSurfaceState();
}

class _TavernHelperSurfaceState extends State<TavernHelperSurfaceView>
    with WidgetsBindingObserver {
  CompatibilitySurface? _surface;
  ChatCardScriptHost? _scriptHost;
  ChatSession? _scriptHostSession;
  WebHostPort? _viewHost;
  int? _attachingActivation;
  int _scriptRebindEpoch = 0;
  CompatibilityProjection? _projection;
  String? _inlineMessageKey;
  CompatibilityIssue? _projectionIssue;
  CompatibilityIssue? _failure;
  String? _sessionId;
  CharacterCardRuntimeProtocol? _runtimeProtocol;
  Timer? _refreshTimer;
  String? _promptedSessionId;
  int _activation = 0;
  bool _cards = false;
  bool _scripts = false;
  bool _preparingScriptHost = false;
  bool _authorizingScripts = false;
  bool _foreground = true;
  bool _appVisible = true;
  bool _nativeSystemUi = false;
  bool _documentSystemUi = false;
  Timer? _backgroundRetirement;
  bool get _systemUiPending => _nativeSystemUi || _documentSystemUi;
  bool get _runtimeAvailable =>
      _appVisible || _systemUiPending || _backgroundRetirement != null;
  bool _retiredScriptSurface = false;
  bool _confirmingAction = false;
  static const _minCardHeight = 1.0;
  ValueNotifier<double> _cardHeight = ValueNotifier<double>(_minCardHeight);
  bool _cardHeightMeasured = false;
  double _viewportHeight = 460;
  Map<String, Object?>? _lastScriptState;
  bool _hostReadyAnnounced = false;
  Widget? _inlineView;
  ({CompatibilityIssue issue, bool retry, Widget card})? _failureView;
  String? _publishedMessageKey;
  Widget? _publishedCard;
  CompatibilityAssets? _dependencyAssets;
  List<String> _dependencyDocuments = const [];
  CompatibilityBackgroundScriptSet? _dependencyScripts;
  CompatibilityDependencyInventory? _dependencyInventory;
  String? _backgroundScriptNotice;
  final _cardNotices = ValueNotifier<List<String>>(const []);
  bool _noticeUpdateScheduled = false;
  bool get _isPinnedSession => widget.targetSessionId != null;
  bool get _isSelectedSession =>
      !_isPinnedSession || widget.chat.sessionId == widget.targetSessionId;
  bool get _hostEnabled =>
      _isSelectedSession &&
      _foreground &&
      _cards &&
      _projection != null &&
      widget.chat.captureSettings() != null &&
      defaultTargetPlatform == TargetPlatform.android;
  bool get _enabled => widget.active && _hostEnabled;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.chat.addListener(_schedule);
    widget.chat.addDraftListener(_schedule);
    widget.display?.addListener(_schedule);
    _capture();
    unawaited(
      CardViewAuthorizationStore.ensureLoaded().then<void>(
        (_) {
          if (mounted) setState(_capture);
        },
        onError: (Object _, StackTrace _) {
          if (mounted) showNyxNotice(context, '无法读取卡片授权', isError: true);
        },
      ),
    );
  }

  @override
  void didUpdateWidget(TavernHelperSurfaceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.chat, widget.chat)) {
      oldWidget.chat.removeListener(_schedule);
      oldWidget.chat.removeDraftListener(_schedule);
      widget.chat.addListener(_schedule);
      widget.chat.addDraftListener(_schedule);
      _dropSurface();
    } else if (!identical(oldWidget.characters, widget.characters) ||
        oldWidget.targetSessionId != widget.targetSessionId) {
      _dropSurface();
    }
    if (!identical(oldWidget.display, widget.display)) {
      oldWidget.display?.removeListener(_schedule);
      widget.display?.addListener(_schedule);
    }
    _capture();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final height = MediaQuery.maybeSizeOf(context)?.height ?? 460.0;
    final viewport = height.clamp(_minCardHeight, 8192.0).toDouble();
    if (_viewportHeight == viewport) return;
    _viewportHeight = viewport;
    // 文档尚未回报真实高度时（脚本报错或首帧未测高）不能停在 1px：按视口兜底，
    // 让卡片静态内容至少可见；真正测到高度后立即改用实测值。
    if (!_cardHeightMeasured && _cardHeight.value <= _minCardHeight) {
      _cardHeight.value = viewport;
    }
    final surface = _surface;
    if (surface?.state.value == CompatibilitySurfaceState.ready) {
      unawaited(surface!.setViewportHeight(viewport));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 后台文档退休后，父页弹层也只能随新文档组恢复，不能继续复用旧监听器。
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _appVisible = false;
      _scheduleBackgroundRetirement();
    } else if (state == AppLifecycleState.detached) {
      _appVisible = false;
      _foreground = false;
      _dropSurface();
      if (mounted) setState(_capture);
    } else if (state == AppLifecycleState.resumed) {
      _backgroundRetirement?.cancel();
      _backgroundRetirement = null;
      _appVisible = true;
      _foreground = true;
      if (_retiredScriptSurface) {
        if (mounted) setState(_capture);
        return;
      }
      unawaited(_syncBackgroundScriptsForCurrentVisibility());
      final surface = _surface;
      if (surface != null &&
          _enabled &&
          (!_scripts || (_scriptHost != null && !_preparingScriptHost))) {
        unawaited(surface.syncScriptState());
      } else if (mounted) {
        setState(_capture);
      }
    }
  }

  void _scheduleBackgroundRetirement() {
    _backgroundRetirement?.cancel();
    // 原生先发布系统 UI 标记；留一轮通道派发，避免焦点通知抢先退休等待结果的文档。
    _backgroundRetirement = Timer(const Duration(milliseconds: 100), () {
      _backgroundRetirement = null;
      if (mounted && !_appVisible && !_systemUiPending) _pauseScriptHost();
    });
  }

  void _systemUiChanged(bool active, {required bool native}) {
    if (!mounted) return;
    if (native) {
      _nativeSystemUi = active;
    } else {
      _documentSystemUi = active;
    }
    if (_systemUiPending) {
      _backgroundRetirement?.cancel();
      _backgroundRetirement = null;
    } else if (!_appVisible) {
      _scheduleBackgroundRetirement();
    }
  }

  void _schedule() {
    if (!mounted) return;
    if (_isPinnedSession) {
      // 后台驻留会话离开焦点时立即挂起脚本宿主但保留 WebView；切回本会话时立即恢复。
      if (!_isSelectedSession || !widget.active) {
        setState(_capture);
        return;
      }
      if (_scriptHost == null) {
        setState(_capture);
        return;
      }
    } else if (_sessionId != widget.chat.sessionId || !widget.active) {
      // 独立组件模式下切会话、路由离开和移除文档先撤销旧资源。
      setState(_capture);
      return;
    }
    _refreshTimer ??= Timer(const Duration(milliseconds: 80), () {
      _refreshTimer = null;
      if (mounted) setState(_capture);
    });
  }

  bool _isPinnedSurfaceLive(int activation) =>
      mounted &&
      _foreground &&
      _cards &&
      _projection != null &&
      _activation == activation &&
      defaultTargetPlatform == TargetPlatform.android &&
      widget.chat.sessions.any((s) => s.id == widget.targetSessionId);

  Future<void> _setBackgroundScriptsActive(bool active) async {
    final surface = _surface;
    if (surface == null || !_scripts) return;
    final accepted = await surface.setBackgroundScriptsActive(active);
    if (active &&
        !accepted &&
        mounted &&
        identical(surface, _surface) &&
        _appVisible &&
        _enabled) {
      setState(() => _failure = CompatibilityIssue.unavailable);
    }
  }

  Future<void> _syncBackgroundScriptsForCurrentVisibility() async {
    final surface = _surface;
    if (surface == null || !_scripts) return;
    if (!_appVisible && _systemUiPending) return;
    final shouldRun =
        _hostEnabled &&
        _appVisible &&
        (!_isPinnedSession || (widget.active && _isSelectedSession)) &&
        _scriptHost != null &&
        !_preparingScriptHost;
    await _setBackgroundScriptsActive(shouldRun);
  }

  void _pauseScriptHost() {
    if (_scripts &&
        (_surface != null ||
            _scriptHost != null ||
            _attachingActivation == _activation)) {
      _retiredScriptSurface = true;
    }
    unawaited(_setBackgroundScriptsActive(false));
    _scriptRebindEpoch++;
    _preparingScriptHost = false;
    _scriptHost?.dispose();
    _scriptHost = null;
    _scriptHostSession = null;
    _hostReadyAnnounced = false;
  }

  void _capture() {
    final session = widget.chat.currentSession;
    if (_isPinnedSession) {
      final targetId = widget.targetSessionId!;
      if (session == null || session.id != targetId) {
        // 切换到其他会话：立刻释放旧脚本宿主（撤销在途请求），但保留 WebView 实例等待切回。
        _pauseScriptHost();
        if (_surface == null && _attachingActivation == _activation) {
          // 若尚未完成首次 WebView 挂载，取消本次未完成的挂载。
          _dropSurface();
        } else if (!widget.chat.sessions.any((s) => s.id == targetId)) {
          // 目标会话已被删除，彻底释放资源。
          _dropSurface();
        }
        return;
      }
      if (!_foreground ||
          widget.chat.loading ||
          widget.chat.loadFailed ||
          widget.chat.captureSettings() == null ||
          defaultTargetPlatform != TargetPlatform.android) {
        _pauseScriptHost();
        if (_attachingActivation == _activation || !_foreground) {
          _dropSurface();
        }
        return;
      }
      if (!widget.active) {
        _pauseScriptHost();
        return;
      }
      if (_sessionId != session.id) {
        _dropSurface();
        _sessionId = session.id;
        _promptedSessionId = null;
        _inlineMessageKey = null;
        _failure = null;
        _cards = false;
        _scripts = false;
      }
    } else {
      if (_sessionId != session?.id) {
        _dropSurface();
        _sessionId = session?.id;
        _promptedSessionId = null;
        _inlineMessageKey = null;
        _failure = null;
        _cards = false;
        _scripts = false;
      }
      if (session == null ||
          !widget.active ||
          !_foreground ||
          widget.chat.loading ||
          widget.chat.loadFailed ||
          widget.chat.captureSettings() == null ||
          defaultTargetPlatform != TargetPlatform.android) {
        _projection = null;
        _projectionIssue = null;
        if (_surface != null || _attachingActivation == _activation) {
          _dropSurface();
        }
        return;
      }
    }
    if (!_appVisible) {
      if (!_systemUiPending) _scheduleBackgroundRetirement();
      return;
    }
    if (_retiredScriptSurface ||
        (_scriptHost != null && !identical(_scriptHostSession, session))) {
      // 文档已经退休或其宿主快照已被替换：新建整个脚本面，父页不残留旧弹层的闭包。
      _dropSurface();
    }
    if (session.character.format == CharacterCardFormat.nyxCard) {
      // 声明式原生卡始终由 Flutter 呈现，不为正文或保留扩展创建 WebView。
      _projection = null;
      _projectionIssue = null;
      _inlineMessageKey = null;
      _dropSurface();
      return;
    }
    final protocol = session.character.runtimeProtocol;
    if (_runtimeProtocol != protocol) {
      _dropSurface();
      _runtimeProtocol = protocol;
      _cards = false;
      _scripts = false;
      _promptedSessionId = null;
      _failure = null;
    }
    final tavern = protocol == CharacterCardRuntimeProtocol.tavernCompatibility;
    if (!CardViewAuthorizationStore.isLoaded &&
        (tavern || session.character.hasEmbeddedScripts)) {
      // 等待本地会话授权表就绪后再挂载视图，避免旧会话在授权读出前先落入无脚本沙箱。
      return;
    }
    final authorizedLegacy =
        !tavern &&
        CardViewAuthorizationStore.isAuthorized(
          sessionId: session.id,
          characterId: session.character.id,
        );
    if (authorizedLegacy) {
      if (!_scripts) {
        _dropSurface();
      }
      _cards = true;
      _scripts = true;
      _promptedSessionId = session.id;
    } else if (!tavern) {
      // HTML 只决定显示形态；静态原生卡不加载作者脚本或申请酒馆权限。
      _cards = true;
    }
    final card = _project(session);
    // 后台脚本属于已授权的会话，不依赖正文是否还包含 HTML。
    final backgroundOnly =
        card == null &&
        session.character.hasEmbeddedScripts &&
        CardViewAuthorizationStore.isAuthorized(
          sessionId: session.id,
          characterId: session.character.id,
        );
    final projection =
        card?.projection ??
        (backgroundOnly ? CompatibilityProjection(messages: const []) : null);
    // 同会话换楼层由投影替换消息帧，保留后台脚本接收完整回复的生命周期。
    // 切会话、切授权及离开前台仍由前面的分支撤销整块脚本面。
    if ((_inlineMessageKey != card?.key && _surface == null) ||
        (_failure != null &&
            projection != null &&
            _projection?.sameAs(projection) == false)) {
      _dropSurface();
      _failure = null;
    }
    _inlineMessageKey = card?.key;
    _projection = projection;
    _projectionIssue = card?.issue;
    if (projection == null) {
      if (_surface != null || _attachingActivation == _activation) {
        _dropSurface();
      }
      return;
    }
    if (!_cards) {
      final sessionId = session.id;
      if (CardViewAuthorizationStore.isAuthorized(
        sessionId: sessionId,
        characterId: session.character.id,
      )) {
        _cards = true;
        _scripts = true;
        _promptedSessionId = sessionId;
      } else if (_promptedSessionId != sessionId) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_promptBuiltInView(sessionId));
        });
      }
    }
    final surface = _surface;
    if (!_enabled || _failure != null) return;
    _inspectRuntimeDependencies(projection);
    if (surface == null) {
      if (_viewHost case final host?) unawaited(_attach(host, _activation));
      return;
    }
    if (_preparingScriptHost) {
      return;
    }
    if (_scripts && _scriptHost == null) {
      unawaited(_rebindScriptHost(surface, widget.chat, session, _activation));
      return;
    }
    final epoch = _scriptRebindEpoch;
    unawaited(
      surface.replaceProjection(projection).then((accepted) {
        if (!mounted ||
            !identical(surface, _surface) ||
            epoch != _scriptRebindEpoch) {
          return;
        }
        if (accepted) {
          unawaited(surface.syncScriptState());
        }
      }),
    );
  }

  _InlineCardProjection? _project(ChatSession session) {
    for (final turn in session.turns.reversed) {
      if (turn.assistantVisibility != ChatMessageVisibility.visible ||
          turn.status == ChatTurnStatus.generating) {
        continue;
      }
      final card = _projectMessage(
        session,
        ChatDisplayText.replyKey(session.id, turn.id),
        turn.assistantText,
        turnId: turn.id,
        selection: turn.selectedReply,
      );
      if (card != null) return card;
    }
    if (session.openingVisibility != ChatMessageVisibility.visible) return null;
    return _projectMessage(
      session,
      ChatDisplayText.openingKey(session.id),
      session.openingText,
    );
  }

  _InlineCardProjection? _projectMessage(
    ChatSession session,
    String key,
    String rawText, {
    String? turnId,
    int selection = 0,
  }) {
    final text =
        widget.display?.of(key, rawText, sessionId: session.id) ?? rawText;
    if (!text.contains('<')) return null;
    try {
      final blocks = detectFrontendDocuments(text, extractFromMessage: true);
      if (blocks.isEmpty) return null;
      final stream = session.messageStream;
      final messageId = turnId == null
          ? stream.openingMessageId
          : stream.turnLinks
                .where((link) => link.state.id == turnId)
                .firstOrNull
                ?.assistantMessageId;
      final index = messageId == null ? -1 : stream.indexOfId(messageId);
      final swipe = index < 0 ? selection : stream.messages[index].swipeId;
      final message = _message(
        key,
        swipe,
        blocks,
        _scripts
            ? const {}
            : _tables(
                session,
                key,
                swipe,
                widget.readVariables?.call(session, {key}),
              ),
        messageIndex: index < 0 ? null : index,
      );
      final projection = CompatibilityProjection(
        messages: [message],
        renderDepth: 1,
        forwardStaticClickHandlers: !_scripts,
      );
      if (projection.frames.isEmpty) return null;
      return (key: key, projection: projection, issue: null);
    } on CompatibilityException catch (error) {
      return (key: key, projection: null, issue: error.issue);
    }
  }

  CompatibilityMessage _message(
    String key,
    int swipe,
    List<String> documents,
    Map<String, Map<String, Object?>> tables, {
    int? messageIndex,
  }) {
    final id = _identifier(key);
    try {
      return CompatibilityMessage(
        id: id,
        selection: swipe,
        messageIndex: messageIndex,
        text: documents.first,
        documents: documents,
        variables: tables,
      );
    } on CompatibilityException catch (failure) {
      if (tables.isEmpty || failure.issue != CompatibilityIssue.inputTooLarge) {
        rethrow;
      }
      // Variables have stricter renderer limits than persistent storage.
      // Keep the offline document usable without an oversized projection.
      return CompatibilityMessage(
        id: id,
        selection: swipe,
        messageIndex: messageIndex,
        text: documents.first,
        documents: documents,
      );
    }
  }

  Map<String, Map<String, Object?>> _tables(
    ChatSession session,
    String key,
    int swipe,
    ChatCompatibilityVariables? scoped,
  ) {
    final snapshot = scoped?.snapshot ?? widget.variables;
    if (snapshot == null) return const {};
    final result = <String, Map<String, Object?>>{};
    for (final (scope, address) in <(String, VariableAddress)>[
      ('global', VariableAddress.global()),
      ('character', VariableAddress.character(session.character.id)),
      ('chat', VariableAddress.chat(session.id)),
    ]) {
      final values = snapshot.values[address];
      if (values != null) result[scope] = values.entries;
    }
    final address = (scoped?.messageVariables ?? widget.messageVariables)[key];
    if (address != null &&
        address.scope == VariableScope.message &&
        address.ownerId == session.id &&
        address.swipeId == swipe) {
      final values = snapshot.values[address];
      if (values != null) result['message'] = values.entries;
    }
    return result;
  }

  /// 可逆编码而非清洗标点，避免不同稳定消息 key 被替换成同一地址。
  String _identifier(String key) {
    final encoded = base64Url.encode(utf8.encode(key)).replaceAll('=', '');
    if (!isCompatibilityIdentifier(encoded)) {
      throw const CompatibilityException(CompatibilityIssue.invalidInput);
    }
    return encoded;
  }

  /// 只推送宿主真实发生的状态变化；脚本事件不会变成生命周期事件。
  void _dispatchHostLifecycle(String event, [List<Object?> args = const []]) {
    final host = _scriptHost;
    if (!_scripts || host == null) return;
    unawaited(
      host
          .dispatchHostEvent(event, args)
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  /// 脚本按钮与注入只在当前会话仍持有脚本授权时对外可见。
  bool get _sessionScriptsLive =>
      _scripts &&
      _cards &&
      _enabled &&
      !_preparingScriptHost &&
      _scriptHost != null &&
      identical(_scriptHostSession, widget.chat.currentSession);

  List<({String id, String label})> scriptButtons() =>
      _sessionScriptsLive ? _scriptHost!.visibleScriptButtons : const [];

  List<NyxPromptInjection> promptInjections() =>
      _sessionScriptsLive ? _scriptHost!.promptInjections : const [];

  void consumePromptInjections(List<NyxPromptInjection> used) {
    if (!_sessionScriptsLive) return;
    _scriptHost?.consumePromptInjections(used);
  }

  Future<void> triggerScriptButton(String event) async {
    final host = _scriptHost;
    if (!_sessionScriptsLive || host == null) return;
    try {
      await host.triggerScriptButton(event);
    } on StateError {
      // 按钮已过期、会话已切换或授权已撤销：静默忽略，不产生副作用。
    }
  }

  Future<void> _deliverScriptEvent(
    ChatCardEventTransportDelivery delivery,
  ) async {
    final surface = _surface;
    final document = delivery.document;
    if (surface == null || !delivery.isCurrent()) {
      throw StateError('unavailable');
    }
    final accepted = await surface.dispatchScriptEvent(
      sessionId: document.sessionId,
      epoch: document.epoch,
      generation: document.generation,
      frameId: document.frameId,
      documentUrl: document.documentUrl,
      revision: document.revision,
      documentLeaseId: document.documentLeaseId,
      eventId: delivery.eventId,
      event: delivery.event,
      listenerId: delivery.listenerId,
      args: delivery.args,
    );
    if (!accepted || !delivery.isCurrent()) {
      throw StateError('unavailable');
    }
  }

  ChatCardScriptHost _createScriptHost(
    ChatCardSessionHost chat,
    ChatSession session,
    int activation,
  ) {
    bool hostCurrent() =>
        mounted &&
        (_isPinnedSession
            ? (_hostEnabled && widget.active && _runtimeAvailable)
            : _enabled) &&
        _activation == activation &&
        identical(chat, widget.chat) &&
        identical(session, chat.currentSession);
    bool scriptCurrent() => hostCurrent() && _scripts && _cards;
    final generationHost = chat.createCardGenerationHost(
      isAuthorized: scriptCurrent,
      // 卡片脚本的授权发生在启用内置视图时；之后与酒馆一致静默执行，
      // 每次调用仍由生成 owner 校验会话、来源楼层与租约。
      confirm: (request, {required isCurrent, required revoked}) async {
        return mounted && isCurrent() && scriptCurrent();
      },
    );
    return ChatCardScriptHost(
      chat: chat,
      nyx: widget.nativeHost?.registry.contextFor(
        TavernHelperPluginIds.manifestId,
      ),
      nyxContext: () => widget.nativeHost?.registry.contextFor(
        TavernHelperPluginIds.manifestId,
      ),
      characters: widget.characters,
      modelConnectionRepository: widget.modelConnectionRepository,
      display: widget.display,
      interactionService: PluginInteractionScope.maybeOf(context),
      onSystemUiChanged: (active) {
        if (mounted && _activation == activation) {
          _systemUiChanged(active, native: false);
        }
      },
      isCurrent: hostCurrent,
      isAuthorized: () => _scripts && _cards,
      generationCoordinator: generationHost,
      eventTransport: _deliverScriptEvent,
      eventEpoch: activation,
      enableStructuralWrites: true,
      confirmStructural:
          (proposal, {required isCurrent, required revoked}) async {
            // 已授权的卡片脚本与酒馆一致静默改写消息；成员、顺序与 revision
            // 仍由结构性写入 owner 在提交边界重新校验。
            return mounted && isCurrent() && scriptCurrent();
          },
      confirmWorldbookReplace: (proposal, {required isCurrent, required revoked}) async {
        if (!mounted || !isCurrent() || !scriptCurrent()) return false;
        // Existing selected-book deltas keep their established grant. A
        // catalog/binding operation always needs a separate native choice.
        if (!proposal.isManagement) return true;
        final action = switch (proposal.action) {
          ChatCardWorldbookAction.create => '创建世界书（不绑定）',
          ChatCardWorldbookAction.createAndBind => '创建并绑定当前聊天',
          ChatCardWorldbookAction.update => '替换当前会话世界书内容',
          ChatCardWorldbookAction.delete => '在当前会话删除世界书',
          ChatCardWorldbookAction.rebind => '更改当前聊天的世界书绑定',
        };
        final book = proposal.resultBook ?? proposal.originalBook!;
        final navigator = Navigator.of(context, rootNavigator: true);
        final route = DialogRoute<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text('允许卡片$action？'),
            content: SingleChildScrollView(
              child: Text(
                '世界书：${book.name}\n'
                '条目：${proposal.originalBook?.entries.length ?? 0} → '
                '${proposal.resultBook?.entries.length ?? 0}\n\n'
                '${proposal.nextSelection != null ? '将替换当前聊天的世界书绑定。不会改变角色或全局绑定。\n\n' : ''}'
                '${proposal.action == ChatCardWorldbookAction.create ? '创建后不会自动绑定。' : '仅更新当前会话，不改变工坊资源或其他会话。'}',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('允许本次操作'),
              ),
            ],
          ),
        );
        var finished = false;
        final cancellation = revoked.asStream().listen((_) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!finished && navigator.mounted && route.isActive) {
              navigator.removeRoute(route);
            }
          });
          WidgetsBinding.instance.ensureVisualUpdate();
        });
        try {
          final accepted = await navigator.push(route);
          return accepted == true && mounted && isCurrent() && scriptCurrent();
        } finally {
          finished = true;
          await cancellation.cancel();
        }
      },
      readScopedVariables: (scope) async {
        if (!scriptCurrent()) throw StateError('unavailable');
        switch (scope) {
          case 'global':
            return await chat.readVariableScope(NyxVariableScope.global);
          case 'character':
            return await chat.readVariableScope(NyxVariableScope.character);
          case 'chat':
            return Map<String, Object?>.unmodifiable(
              session.messageStream.chatVariables,
            );
          default:
            throw StateError('unavailable');
        }
      },
      writeScopedVariables:
          (
            scope,
            values, {
            required opId,
            required expectedRevision,
            required isCurrent,
            required revoked,
          }) async {
            if (!scriptCurrent()) throw StateError('unavailable');
            final target = switch (scope) {
              'global' => NyxVariableScope.global,
              'character' => NyxVariableScope.character,
              _ => throw StateError('unavailable'),
            };
            // The variable owner snapshots and CASes the scope itself. Check
            // the request's revision and native lease at durable admission.
            if (!isCurrent() || session.revision != expectedRevision) {
              throw StateError('stale');
            }
            final revision = await chat.replaceSharedPluginVariableScope(
              session.id,
              target,
              values,
              isCurrent: isCurrent,
              revoked: revoked,
            );
            if (!isCurrent() ||
                session.revision != expectedRevision ||
                revision == null) {
              return null;
            }
            // 共享表由各自仓库递增修订；不能为未改动的会话虚增修订号。
            return expectedRevision;
          },
      storageRepository: widget.storageRepository,
      prepareTimeout: const Duration(seconds: 20),
      onResourcesChanged: () {
        if (hostCurrent()) unawaited(_onCardResourcesChanged(session));
      },
    );
  }

  Future<void> _onCardResourcesChanged(ChatSession session) async {
    final chat = widget.chat;
    final revoke = CardViewAuthorizationStore.revoke(
      sessionId: session.id,
      characterId: session.character.id,
    );
    setState(() {
      _cards = false;
      _scripts = false;
      _promptedSessionId = session.id;
      _dropSurface();
    });
    // _dropSurface 会推进激活号以取消旧挂载；撤销后的恢复只与本次
    // 新激活绑定，否则资源变化永远无法重新弹出授权入口。
    final activation = _activation;
    try {
      await revoke;
    } catch (_) {
      if (mounted &&
          _activation == activation &&
          identical(chat, widget.chat) &&
          _sessionId == session.id) {
        showNyxNotice(context, '卡片授权撤销未保存', isError: true);
      }
      return;
    }
    if (!mounted ||
        _activation != activation ||
        !identical(chat, widget.chat) ||
        _sessionId != session.id) {
      return;
    }
    setState(() {
      _promptedSessionId = null;
      _capture();
    });
  }

  Future<void> _rebindScriptHost(
    CompatibilitySurface surface,
    ChatCardSessionHost chat,
    ChatSession session,
    int activation,
  ) async {
    final epoch = ++_scriptRebindEpoch;
    final host = _createScriptHost(chat, session, activation);
    _scriptHost = host;
    _scriptHostSession = session;
    _preparingScriptHost = true;
    try {
      await host.prepareMessages();
      await Future.wait([
        host.prepareWorldbooks(),
        host.prepareStorage(),
        host.prepareVariables(),
        host.prepareCompatibilityCatalogs(),
      ]);
    } catch (_) {
      host.dispose();
      if (mounted && identical(_scriptHost, host)) {
        _scriptHost = null;
        _scriptHostSession = null;
        _preparingScriptHost = false;
        if (_hostEnabled && _appVisible && _activation == activation) {
          setState(() => _failure = CompatibilityIssue.failed);
        }
      }
      return;
    }
    if (!mounted ||
        !identical(surface, _surface) ||
        !identical(_scriptHost, host) ||
        _scriptRebindEpoch != epoch ||
        !_hostEnabled ||
        (_isPinnedSession && (!widget.active || !_appVisible)) ||
        _activation != activation ||
        !identical(chat, widget.chat) ||
        !identical(session, chat.currentSession)) {
      host.dispose();
      if (identical(_scriptHost, host)) {
        _scriptHost = null;
        _scriptHostSession = null;
        _preparingScriptHost = false;
      }
      return;
    }
    _preparingScriptHost = false;
    final projection = _projection;
    if (projection != null) {
      await surface.replaceProjection(projection);
      if (!mounted ||
          !identical(surface, _surface) ||
          !identical(_scriptHost, host)) {
        return;
      }
    }
    _dispatchHostLifecycle('chat_id_changed', [session.id]);
    unawaited(_syncBackgroundScriptsForCurrentVisibility());
    unawaited(surface.syncScriptState(allowRevisionRollback: true));
  }

  Future<void> _attach(WebHostPort viewHost, int activation) async {
    final chat = widget.chat;
    final session = chat.currentSession;
    if (session == null || _sessionId != session.id) return;
    bool current() =>
        mounted &&
        (_isPinnedSession
            ? (_hostEnabled && widget.active && _appVisible)
            : _enabled) &&
        _activation == activation &&
        identical(chat, widget.chat) &&
        identical(session, chat.currentSession);
    if (!current() || _surface != null || _attachingActivation == activation) {
      return;
    }
    _attachingActivation = activation;
    try {
      await _attachCurrent(viewHost, chat, session, activation, current);
    } finally {
      if (_attachingActivation == activation) _attachingActivation = null;
    }
    // 准备期间同一会话可能换了快照。沿用已创建的平台视图，用最新快照重试准备。
    if (mounted &&
        _activation == activation &&
        _enabled &&
        _surface == null &&
        !identical(session, chat.currentSession)) {
      unawaited(_attach(viewHost, activation));
    }
  }

  Future<void> _attachCurrent(
    WebHostPort viewHost,
    ChatCardSessionHost chat,
    ChatSession session,
    int activation,
    bool Function() current,
  ) async {
    final scriptHost = _scripts
        ? _createScriptHost(chat, session, activation)
        : null;
    _scriptHost = scriptHost;
    _scriptHostSession = scriptHost == null ? null : session;
    _preparingScriptHost = scriptHost != null;
    if (scriptHost != null) {
      try {
        await scriptHost.prepareMessages();
      } catch (_) {
        scriptHost.dispose();
        if (mounted && identical(_scriptHost, scriptHost)) {
          _scriptHost = null;
          _scriptHostSession = null;
          _preparingScriptHost = false;
          if (current()) {
            setState(() => _failure = CompatibilityIssue.failed);
          }
        }
        return;
      }
    }
    final assetsFuture = loadChatCardAssets(
      widget.characters,
      session.character,
      includeBundledScripts: scriptHost != null,
    );
    final worldbookFuture =
        scriptHost?.prepareWorldbooks() ?? Future<void>.value();
    final storageFuture = scriptHost?.prepareStorage() ?? Future<void>.value();
    final variablesFuture =
        scriptHost?.prepareVariables() ?? Future<void>.value();
    final catalogFuture = scriptHost?.prepareCompatibilityCatalogs() ?? Future<void>.value();
    final scriptsFuture = _loadBackgroundScripts(session.character);
    final loadedAssets = await assetsFuture;
    final assets = scriptHost == null
        ? loadedAssets
        : CompatibilityAssets(
            files: loadedAssets.files,
            aliases: loadedAssets.aliases,
            scriptManifest: CompatibilityScriptManifest.reviewed([
              ...loadedAssets.scriptManifest.entries,
              ...TavernModuleAssets.assets,
            ]),
          );
    await worldbookFuture;
    await storageFuture;
    await variablesFuture;
    await catalogFuture;
    CompatibilityBackgroundScriptSet? backgroundScriptSet;
    String? backgroundScriptNotice;
    try {
      final loaded = await scriptsFuture;
      backgroundScriptSet = loaded.scripts;
      backgroundScriptNotice = loaded.notice;
    } on CompatibilityException catch (error) {
      if (scriptHost != null && identical(_scriptHost, scriptHost)) {
        _pauseScriptHost();
      }
      if (mounted && current() && _activation == activation) {
        setState(() => _failure = error.issue);
      }
      return;
    }
    final projection = _projection;
    if (!current() || projection == null || _surface != null) {
      scriptHost?.dispose();
      if (identical(_scriptHost, scriptHost)) {
        _scriptHost = null;
        _scriptHostSession = null;
        _preparingScriptHost = false;
      }
      return;
    }
    _preparingScriptHost = false;
    _dependencyAssets = assets;
    _dependencyScripts = _scripts ? backgroundScriptSet : null;
    _backgroundScriptNotice = backgroundScriptNotice;
    _inspectRuntimeDependencies(projection);
    Map<String, Object?> readScriptState() {
      final host = _scriptHost;
      if (host != null && !_preparingScriptHost) {
        try {
          return _lastScriptState = host.snapshot();
        } on StateError {
          if (!_isPinnedSession || _lastScriptState == null) rethrow;
        }
      }
      // 同步可能跨过一次会话切换；只重用该 WebView 已公开的同会话快照。
      // 请求仍要经过活跃宿主和 lease 校验，缓存不赋予后台会话写权限。
      return _lastScriptState ?? (throw StateError('unavailable'));
    }

    final nativeCapabilities =
        _scriptHost?.nativeCapabilities ?? const <String, Object>{};
    final enabledNativeMethods = nativeCapabilities.entries
        .where((entry) => entry.value == true || entry.value == 'partial')
        .map((entry) => entry.key)
        .toSet();

    // 绑定会话模式下允许 WebView 在后台驻留；脚本请求依然严格绑定当前激活的 _scriptHost。
    bool surfaceCurrent() => _isPinnedSession
        ? _isPinnedSurfaceLive(activation) && identical(chat, widget.chat)
        : current();
    final surface = CompatibilitySurface(
      sessionId: session.id,
      epoch: activation,
      projection: projection,
      assets: assets,
      externalResourcesEnabled: _scripts,
      backgroundScriptSet: _scripts ? backgroundScriptSet : null,
      backgroundScriptsInitiallyActive:
          _appVisible && (!_isPinnedSession || widget.active),
      isBackgroundScriptsVisible: () =>
          _runtimeAvailable && (!_isPinnedSession || widget.active),
      enabledScriptMethods: _scripts
          ? {..._tavernHelperScriptMethods, ...enabledNativeMethods}
          : const {},
      isCurrent: surfaceCurrent,
      onSystemUiChanged: (active) {
        if (mounted && _activation == activation) {
          _systemUiChanged(active, native: true);
        }
      },
      onReloadRequested: () {
        if (mounted && surfaceCurrent()) _retry();
      },
      onAction: (action) => unawaited(_confirmAction(action)),
      resolveStaticClickHandler: _scripts
          ? null
          : (_, source, _) => resolveTavernStaticCardReply(source),
      buildBridgeScript: !_scripts
          ? null
          : () {
              return const TavernCompatibilityBridge().generate(
                initialState: readScriptState(),
                hostCapabilities: _scriptHost?.nativeCapabilities ?? const {},
              );
            },
      readScriptState: _scripts ? readScriptState : null,
      onLeasedScriptRequest: !_scripts
          ? null
          : (frame, documentId, method, params, lease) {
              final activeHost = _scriptHost;
              if (activeHost == null) {
                throw StateError('unavailable');
              }
              final nativeRequest = TavernCompatibilityBridge.mapRequest(
                method,
                params,
              );
              return activeHost.dispatchNativeTrusted(
                nativeRequest.method,
                nativeRequest.params,
                request: ChatCardScriptRequestContext.fromLease(
                  messageIndex: frame.messageIndex!,
                  lease: lease,
                ),
              );
            },
      onBackgroundScriptRequest: !_scripts
          ? null
          : (script, method, params, lease) {
              final activeHost = _scriptHost;
              final currentSession = widget.chat.currentSession;
              if (activeHost == null || currentSession?.id != session.id) {
                throw StateError('unavailable');
              }
              final messages = currentSession!.messageStream.messages;
              if (messages.isEmpty) throw StateError('unavailable');
              final nativeRequest = TavernCompatibilityBridge.mapRequest(
                method,
                params,
              );
              return activeHost.dispatchNativeTrusted(
                nativeRequest.method,
                nativeRequest.params,
                request: ChatCardScriptRequestContext.fromLease(
                  messageIndex: messages.length - 1,
                  lease: lease,
                ),
              );
            },
    );
    _surface = surface;
    surface.state.addListener(_surfaceChanged);
    surface.diagnosticRevision.addListener(_diagnosticsChanged);
    surface.backgroundStatusRevision.addListener(_backgroundScriptsChanged);
    final accepted = await surface.attachHost(viewHost);
    if (!mounted || !identical(surface, _surface)) return;
    if (!accepted) {
      setState(() => _failure = surface.failure ?? CompatibilityIssue.failed);
    } else if (surface.state.value == CompatibilitySurfaceState.ready) {
      _surfaceChanged();
    }
  }

  Future<({CompatibilityBackgroundScriptSet? scripts, String? notice})>
  _loadBackgroundScripts(CharacterCard character) async {
    if (!_scripts) return (scripts: null, notice: null);
    CharacterScriptInventory inventory;
    try {
      if (widget.characters is! CharacterPublicDataRepository) {
        return (
          scripts: CompatibilityBackgroundScriptSet(const []),
          notice: character.hasEmbeddedScripts ? '无法读取角色后台脚本，部分交互未启动。' : null,
        );
      }
      // 本地读取会与素材加载共用角色锁；静态诊断的超时预算不能截断脚本初始化。
      final data = await (widget.characters as CharacterPublicDataRepository)
          .loadPublicData(character.id);
      if (!_scripts) return (scripts: null, notice: null);
      if (data == null || !data.containsKey('extensions')) {
        return (
          scripts: CompatibilityBackgroundScriptSet(const []),
          notice: character.hasEmbeddedScripts ? '角色后台脚本数据缺失，部分交互未启动。' : null,
        );
      }
      inventory = CharacterScriptInventory.extract({
        'extensions': data['extensions'],
      }, cardId: character.id);
      return (
        scripts: CompatibilityBackgroundScriptSet([
          for (final script in inventory.scripts)
            if (script.effectivelyEnabled)
              CompatibilityBackgroundScript(
                id: script.identity.externalId,
                content: script.content,
                initialData: switch (script.metadata['data']) {
                  Map<String, Object?> data => data,
                  _ => const <String, Object?>{},
                },
              ),
        ]),
        notice: null,
      );
    } on CharacterScriptInventoryException {
      return (
        scripts: CompatibilityBackgroundScriptSet(const []),
        notice: '角色后台脚本清单无法读取或超出上限，部分交互未启动。',
      );
    } on CompatibilityException catch (error) {
      return (
        scripts: CompatibilityBackgroundScriptSet(const []),
        notice: error.issue == CompatibilityIssue.inputTooLarge
            ? '角色后台脚本或初始数据超出运行上限，部分交互未启动。'
            : '角色后台脚本标识或初始数据无效，部分交互未启动。',
      );
    } catch (error, stack) {
      // 非清单异常多为存储超时或数据形状不符；调试构建保留原因便于定位。
      if (kDebugMode) {
        debugPrint('Nyx card background scripts failed: $error\n$stack');
      }
      return (
        scripts: CompatibilityBackgroundScriptSet(const []),
        notice: '角色后台脚本读取失败，可重试加载。',
      );
    }
  }

  void _inspectRuntimeDependencies(CompatibilityProjection projection) {
    final assets = _dependencyAssets;
    if (assets == null) return;
    final documents = [for (final frame in projection.frames) frame.document];
    if (listEquals(documents, _dependencyDocuments)) return;
    _dependencyDocuments = documents;
    // 输入就是本次实际挂载的文档、素材和启用脚本，不另读一份角色清单。
    try {
      _dependencyInventory = CompatibilityDependencyInventory.inspectSources(
        documents: documents,
        scripts:
            _dependencyScripts?.scripts.map((script) => script.content) ??
            const <String>[],
        assets: assets,
      );
    } catch (_) {
      // 诊断失败不能阻止卡片加载，也不输出作者源码。
      _dependencyInventory = null;
    }
    _scheduleCardNotices();
  }

  List<String> _readCardNotices() {
    final notices = <String>{?_backgroundScriptNotice};
    final surface = _surface;
    final issues = {
      for (final document
          in surface?.documents ?? const <CompatibilityDocumentStatus>[])
        ...document.issues,
    };
    for (final issue in issues) {
      notices.add(switch (issue) {
        CompatibilityDocumentIssue.missingResource =>
          _scripts ? '卡片有资源未能加载。' : '卡片缺少离线资源。',
        CompatibilityDocumentIssue.unsupportedDocument =>
          '卡片使用了当前视图不支持的脚本或嵌套页面。',
        CompatibilityDocumentIssue.layoutOverflow => '卡片布局超出显示范围。',
        CompatibilityDocumentIssue.loadFailed => '卡片文档加载失败。',
        CompatibilityDocumentIssue.scriptFailed => '卡片脚本执行失败。',
      });
    }
    final statuses =
        surface?.backgroundScriptStatuses.values ??
        const <CompatibilityBackgroundScriptStatus>[];
    final failed = statuses
        .where((status) => status == CompatibilityBackgroundScriptStatus.failed)
        .length;
    final timedOut = statuses
        .where(
          (status) => status == CompatibilityBackgroundScriptStatus.timeout,
        )
        .length;
    if (failed > 0) notices.add('后台脚本执行失败：$failed 项。');
    if (timedOut > 0) notices.add('后台脚本启动超时：$timedOut 项。');

    final inventory = _dependencyInventory;
    final counts =
        <(CompatibilityDependencyKind, CompatibilityDependencyReason), int>{};
    for (final dependency
        in inventory?.dependencies ?? const <CompatibilityDependency>[]) {
      if (dependency.status ==
              CompatibilityDependencyStatus.registeredOffline ||
          (_scripts &&
              dependency.status ==
                  CompatibilityDependencyStatus.blockedNetwork)) {
        continue;
      }
      final key = (dependency.kind, dependency.reason);
      counts.update(key, (count) => count + 1, ifAbsent: () => 1);
    }
    for (final entry in counts.entries) {
      final (kind, reason) = entry.key;
      final label = switch (kind) {
        CompatibilityDependencyKind.scriptSource => '脚本',
        CompatibilityDependencyKind.stylesheet => '样式',
        CompatibilityDependencyKind.moduleImport => '模块',
      };
      final count = entry.value;
      notices.add(switch (reason) {
        CompatibilityDependencyReason.networkNotAllowed =>
          '离线模式无法加载外部$label：$count 项。',
        CompatibilityDependencyReason.unregisteredResource =>
          '缺少本地登记的$label：$count 项。',
        CompatibilityDependencyReason.relativeBaseRequired =>
          '静态盘点未确定相对$label引用的基址：$count 项。',
        CompatibilityDependencyReason.bareModuleSpecifier =>
          '静态盘点未解析的裸模块名：$count 项。',
        _ => '静态盘点无法确认的$label引用：$count 项。',
      });
    }
    return List.unmodifiable(notices);
  }

  void _scheduleCardNotices() {
    if (_noticeUpdateScheduled) return;
    _noticeUpdateScheduled = true;
    // _capture 也会在父树构建时执行；延后通知保活的楼层，避免跨分支构建。
    scheduleMicrotask(() {
      _noticeUpdateScheduled = false;
      if (!mounted) return;
      final notices = _readCardNotices();
      if (!listEquals(notices, _cardNotices.value)) {
        _cardNotices.value = notices;
      }
    });
  }

  bool get _canRetryCardNotices =>
      _backgroundScriptNotice != null ||
      (_surface?.backgroundScriptStatuses.values.any(
            (status) => status != CompatibilityBackgroundScriptStatus.ready,
          ) ??
          false) ||
      (_surface?.documents.any(
            (document) => document.issues.any(
              (issue) =>
                  issue == CompatibilityDocumentIssue.loadFailed ||
                  issue == CompatibilityDocumentIssue.scriptFailed ||
                  issue == CompatibilityDocumentIssue.missingResource,
            ),
          ) ??
          false);

  Widget _buildCardNotices({bool allowRetry = true}) =>
      ValueListenableBuilder<List<String>>(
        valueListenable: _cardNotices,
        builder: (context, notices, _) {
          if (notices.isEmpty) return const SizedBox.shrink();
          return TextButton(
            onPressed: () async {
              final activation = _activation;
              final retry = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('卡片兼容诊断'),
                  content: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [for (final notice in notices) Text(notice)],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('关闭'),
                    ),
                    if (allowRetry && _canRetryCardNotices)
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('重试加载'),
                      ),
                  ],
                ),
              );
              if (retry == true &&
                  mounted &&
                  activation == _activation &&
                  _enabled) {
                _retry();
              }
            },
            child: Text('${notices.first} 查看详情'),
          );
        },
      );

  bool _ownsAction(ChatSession session, CompatibilityAction action) {
    final frame = action.frame;
    try {
      if (action.kind == CompatibilityActionKind.continueReply) {
        final turn = session.turns.lastOrNull;
        if (turn == null ||
            frame.sourceMessageId !=
                _identifier(ChatDisplayText.replyKey(session.id, turn.id))) {
          return false;
        }
      }
      return _project(session)?.projection?.frames.any(frame.sameAs) ?? false;
    } on CompatibilityException {
      return false;
    }
  }

  Future<void> _confirmAction(CompatibilityAction action) async {
    if (!mounted || !_enabled || _confirmingAction) return;
    final chat = widget.chat;
    final session = chat.currentSession;
    final settings = chat.captureSettings();
    if (session == null || settings == null || !_ownsAction(session, action)) {
      return;
    }
    final continuing = action.kind == CompatibilityActionKind.continueReply;
    if (!(continuing ? chat.canContinueLast : chat.canSend)) {
      _actionNotice(continuing ? '当前回复无法续写' : '当前无法发送回复');
      return;
    }

    final route = ModalRoute.of(context);
    _confirmingAction = true;
    try {
      final text = await confirmChatCardAction(context, action);
      if (text == null ||
          !mounted ||
          !_foreground ||
          !(route?.isCurrent ?? true) ||
          !identical(chat, widget.chat) ||
          !chat.isSettingsCurrent(settings)) {
        return;
      }
      // 确认层弹出时原卡片视图会暂停。分辨来源凭当前正文/版本，不沿用已卸载的视图租约。
      if (!_ownsAction(session, action)) {
        _actionNotice('卡片已变化，请重新选择');
        return;
      }
      final accepted = continuing ? chat.continueLast() : chat.send(text);
      if (!accepted) {
        _actionNotice(continuing ? '当前回复无法续写' : '当前无法发送回复');
        return;
      }
      _dispatchHostLifecycle('message_sent');
    } finally {
      _confirmingAction = false;
    }
  }

  void _actionNotice(String text) =>
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(text)));

  void _surfaceChanged() {
    final surface = _surface;
    if (!mounted || surface == null) return;
    switch (surface.state.value) {
      case CompatibilitySurfaceState.ready:
        unawaited(surface.setViewportHeight(_viewportHeight));
        _diagnosticsChanged();
        if (!_hostReadyAnnounced) {
          _hostReadyAnnounced = true;
          _dispatchHostLifecycle('app_ready');
        }
      case CompatibilitySurfaceState.failed:
        setState(() => _failure = surface.failure ?? CompatibilityIssue.failed);
      default:
        break;
    }
  }

  void _backgroundScriptsChanged() {
    if (mounted) _scheduleCardNotices();
  }

  void _diagnosticsChanged() {
    final surface = _surface;
    if (!mounted || surface == null) return;
    _scheduleCardNotices();
    final heights = [
      for (final doc in surface.documents)
        if (doc.height != null && doc.height! > 0) doc.height!,
    ];
    if (heights.isEmpty) return;
    _cardHeightMeasured = true;
    final total = heights.fold<double>(0, (sum, value) => sum + value);
    // 每帧已在原生侧限制到 32768；此处必须使用合计的实时高度，不能另截断或沿用旧峰值。
    final next = total < _minCardHeight ? _minCardHeight : total;
    if (next != _cardHeight.value) {
      _cardHeight.value = next;
    }
  }

  void _dropSurface() {
    _activation++;
    _backgroundRetirement?.cancel();
    _backgroundRetirement = null;
    _nativeSystemUi = false;
    _documentSystemUi = false;
    _retiredScriptSurface = false;
    _scriptRebindEpoch++;
    _preparingScriptHost = false;
    _inlineView = null;
    _failureView = null;
    _viewHost = null;
    _lastScriptState = null;
    _dependencyAssets = null;
    _dependencyDocuments = const [];
    _dependencyScripts = null;
    _dependencyInventory = null;
    _backgroundScriptNotice = null;
    _scheduleCardNotices();
    _cardHeightMeasured = false;
    // 旧卡片可能仍在同一帧的对话子树中，不能通知它在另一分支构建时重建。
    _cardHeight.dispose();
    // 重试、切会话或授权重建并不保证重新触发 didChangeDependencies；首帧仍用视口兜底。
    _cardHeight = ValueNotifier<double>(_viewportHeight);
    _scriptHost?.dispose();
    _scriptHost = null;
    _scriptHostSession = null;
    _hostReadyAnnounced = false;
    final surface = _surface;
    _surface = null;
    if (surface != null) {
      surface.state.removeListener(_surfaceChanged);
      surface.diagnosticRevision.removeListener(_diagnosticsChanged);
      surface.backgroundStatusRevision.removeListener(
        _backgroundScriptsChanged,
      );
      surface.dispose();
    }
  }

  void _retry() => setState(() {
    _dropSurface();
    _failure = null;
    _capture();
  });

  Future<void> _promptBuiltInView(String sessionId) async {
    final activation = _activation;
    final chat = widget.chat;
    final session = chat.currentSession;
    final token = chat.captureSettings();
    if (!CardViewAuthorizationStore.isLoaded) return;
    if (_authorizingScripts ||
        token == null ||
        session == null ||
        session.id != sessionId ||
        session.character.runtimeProtocol !=
            CharacterCardRuntimeProtocol.tavernCompatibility ||
        !mounted ||
        !widget.active ||
        !_foreground ||
        _sessionId != sessionId ||
        _promptedSessionId == sessionId ||
        _projection == null ||
        _cards) {
      return;
    }
    _authorizingScripts = true;
    _promptedSessionId = sessionId;
    try {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('启用卡片内置视图？'),
          content: const Text(
            '该对话包含卡片内置交互视图，可能依赖外部 HTTPS 资源与脚本。'
            '允许后卡片脚本将与本机原生会话对接，可读写聊天与楼层变量、'
            '增删改聊天消息、触发生成，并改写当前会话所选的酒馆世界书；'
            '这些操作授权后不再逐次询问。拒绝则保持原生阅读模式。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('保持原生'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('允许并进入'),
            ),
          ],
        ),
      );
      if (accepted != true ||
          !mounted ||
          !_foreground ||
          _activation != activation ||
          _sessionId != sessionId ||
          chat.currentSession?.character.runtimeProtocol !=
              CharacterCardRuntimeProtocol.tavernCompatibility ||
          !identical(chat, widget.chat) ||
          !chat.isSettingsCurrent(token)) {
        return;
      }
      try {
        await CardViewAuthorizationStore.grant(
          sessionId: sessionId,
          characterId: session.character.id,
        );
      } catch (_) {
        if (mounted && _activation == activation && _sessionId == sessionId) {
          showNyxNotice(context, '卡片授权未保存，请重新打开会话', isError: true);
        }
        return;
      }
      if (!mounted ||
          !_foreground ||
          _activation != activation ||
          _sessionId != sessionId ||
          !identical(chat, widget.chat) ||
          !chat.isSettingsCurrent(token) ||
          !CardViewAuthorizationStore.isAuthorized(
            sessionId: sessionId,
            characterId: session.character.id,
          )) {
        return;
      }
      setState(() {
        _cards = true;
        _scripts = true;
        _dropSurface();
        _capture();
      });
    } finally {
      _authorizingScripts = false;
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.chat.removeListener(_schedule);
    widget.chat.removeDraftListener(_schedule);
    widget.display?.removeListener(_schedule);
    _dropSurface();
    _cardHeight.dispose();
    _cardNotices.dispose();
    super.dispose();
  }

  bool _scrollInsideCard(double offset) {
    final surface = _surface;
    if (surface == null) return false;
    for (final document in surface.documents) {
      final height = document.height ?? 0;
      if (offset < height) {
        // 可见弹层和作者内部滚动区交给 WebView，普通流式正文仍由聊天列表滚动。
        return document.interactiveScroll ||
            height >= 32768 ||
            (height == _viewportHeight &&
                document.issues.contains(
                  CompatibilityDocumentIssue.layoutOverflow,
                ));
      }
      offset -= height;
    }
    return false;
  }

  Widget _buildInlineAndroidView() {
    final activation = _activation;
    return _KeptInlineCard(
      key: GlobalObjectKey(('nyx-inline-card', this, activation)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ValueListenableBuilder<double>(
            valueListenable: _cardHeight,
            builder: (context, height, child) =>
                SizedBox(width: double.infinity, height: height, child: child),
            child: AndroidCompatibilityView(
              gestureRecognizers: {
                Factory<TapGestureRecognizer>(() => TapGestureRecognizer()),
                Factory<HorizontalDragGestureRecognizer>(
                  () => HorizontalDragGestureRecognizer(),
                ),
                Factory<CardInteractionGestureRecognizer>(
                  () => CardInteractionGestureRecognizer(_scrollInsideCard),
                ),
              },
              onHostCreated: (host) {
                if (!mounted || activation != _activation) return;
                _viewHost = host;
                unawaited(_attach(host, activation));
              },
            ),
          ),
          _buildCardNotices(),
        ],
      ),
    );
  }

  Widget _parkInlineView(Widget view) => Positioned(
    left: 0,
    right: 0,
    top: 0,
    child: Offstage(
      offstage: true,
      child: TickerMode(enabled: false, child: view),
    ),
  );

  void _publishInlineCard(String? messageKey, Widget? card) {
    final notify = widget.onInlineCardChanged;
    if (notify == null) return;
    if (_publishedMessageKey == messageKey && identical(_publishedCard, card)) {
      return;
    }
    _publishedMessageKey = messageKey;
    _publishedCard = card;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_publishedMessageKey == messageKey &&
          identical(_publishedCard, card)) {
        widget.onInlineCardChanged?.call(messageKey, card);
      }
    });
  }

  Widget _inlineFailure(CompatibilityIssue issue) {
    final retry = _projectionIssue == null && _cards;
    final cached = _failureView;
    if (cached != null && cached.issue == issue && cached.retry == retry) {
      return cached.card;
    }
    final card = Semantics(
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            issue == CompatibilityIssue.inputTooLarge
                ? '卡片内容过长，无法显示。'
                : '卡片未能加载。',
          ),
          _buildCardNotices(allowRetry: false),
          if (retry) TextButton(onPressed: _retry, child: const Text('重试加载')),
        ],
      ),
    );
    _failureView = (issue: issue, retry: retry, card: card);
    return card;
  }

  @override
  Widget build(BuildContext context) {
    final messageKey = _inlineMessageKey;
    final issue = _projectionIssue ?? _failure;
    if (_isPinnedSession) {
      final canShow =
          widget.active &&
          _isSelectedSession &&
          _foreground &&
          messageKey != null &&
          (issue != null || _enabled);
      final card = !canShow
          ? null
          : issue == null
          ? (_inlineView ??= _buildInlineAndroidView())
          : _inlineFailure(issue);
      if (_isSelectedSession) {
        _publishInlineCard(canShow ? messageKey : null, card);
      }
      // 失败提示已改由当前可见楼层或池展示，不再把同一旧 GlobalKey 留在离屏树里。
      if (issue != null) return const SizedBox.shrink();
      // 纯文本楼层也为已授权后台脚本创建离屏宿主，不向正文发布空卡片。
      if (_inlineView == null && issue == null && _enabled) {
        _inlineView = _buildInlineAndroidView();
      }
      // 外层未挂载时由本侧托管同一视图，绝不同帧双挂载 GlobalKey。
      final parked = !widget.inlineMounted ? _inlineView : null;
      return parked == null ? const SizedBox.shrink() : _parkInlineView(parked);
    }
    if (!widget.active || !_foreground) return widget.fallback;
    if (messageKey == null) {
      if (!_enabled || issue != null) return widget.fallback;
      return Stack(
        fit: StackFit.passthrough,
        children: [
          widget.fallback,
          _parkInlineView(_inlineView ??= _buildInlineAndroidView()),
        ],
      );
    }
    if (issue == null && !_enabled) return widget.fallback;
    return ChatInlineCompatibilityScope(
      messageKey: messageKey,
      card: issue == null
          ? _inlineView ??= _buildInlineAndroidView()
          : _inlineFailure(issue),
      child: widget.fallback,
    );
  }
}

/// 懒加载楼层尚未构建时，平台视图仍由保活池托管。
class _InlineCardSlot extends StatefulWidget {
  const _InlineCardSlot({
    super.key,
    required this.onMount,
    required this.child,
  });

  final void Function(Object owner, bool attached) onMount;
  final Widget child;

  @override
  State<_InlineCardSlot> createState() => _InlineCardSlotState();
}

class _InlineCardSlotState extends State<_InlineCardSlot>
    with AutomaticKeepAliveClientMixin<_InlineCardSlot> {
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onMount(this, true);
    });
  }

  @override
  void dispose() {
    final onMount = widget.onMount;
    WidgetsBinding.instance.addPostFrameCallback((_) => onMount(this, false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _KeptInlineCard extends StatefulWidget {
  const _KeptInlineCard({super.key, required this.child});

  final Widget child;

  @override
  State<_KeptInlineCard> createState() => _KeptInlineCardState();
}

class _KeptInlineCardState extends State<_KeptInlineCard>
    with AutomaticKeepAliveClientMixin<_KeptInlineCard> {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// 酒馆助手对核心卡片视图扩展点的实现：按协议交出内置视图与跨会话保活池。
final class TavernHelperCardSurface implements ChatCardSurfaceRuntime {
  const TavernHelperCardSurface();

  @override
  String get pluginId => TavernHelperPluginIds.manifestId;

  /// 保留旧原生协议卡的 HTML 展示；脚本准入仍由视图内的协议与租约判定。
  @override
  Set<String> get protocols => const {
    'nyxNative',
    ...TavernHelperPluginIds.protocols,
  };

  @override
  Widget buildSurface(ChatCardSurfaceRequest request) =>
      TavernHelperSurfaceView(
        chat: request.chat,
        fallback: request.fallback,
        nativeHost: request.nativeHost,
        characters: request.characters,
        active: request.active,
        targetSessionId: request.targetSessionId,
        inlineMounted: request.inlineMounted,
        onInlineCardChanged: request.onInlineCardChanged,
        display: request.display,
        readVariables: request.readVariables,
        variables: request.variables,
        messageVariables: request.messageVariables,
        storageRepository: request.storageRepository,
        modelConnectionRepository: request.modelConnectionRepository,
      );

  @override
  Widget buildPool(ChatCardSurfacePoolRequest request) =>
      TavernHelperSurfacePool(
        chat: request.chat,
        builder: request.builder,
        nativeHost: request.nativeHost,
        characters: request.characters,
        active: request.active,
        inlineLayout: request.inlineLayout,
        inlineMessageFilter: request.inlineMessageFilter,
        display: request.display,
        readVariables: request.readVariables,
        storageRepository: request.storageRepository,
        modelConnectionRepository: request.modelConnectionRepository,
        maxRetainedSessions: request.maxRetainedSessions,
        onHandle: request.onHandle,
      );
}
