// 挂载真实会话的可信只读内核，按激活身份重建并在离页、后台及销毁时同步撤销。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:nyx/core/platform/kernel/kernel_host_platform.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../data/services/chat_kernel_session_data_source.dart';
import '../view_models/kernel_diagnostics_view_model.dart';
import '../view_models/kernel_session_host_controller.dart';

export '../view_models/kernel_session_host_controller.dart' show KernelSessionHostState;

final class KernelSessionMount extends StatefulWidget {
  const KernelSessionMount({
    super.key,
    required this.chat,
    required this.active,
    required this.catalog,
    required this.characters,
    required this.personas,
    required this.child,
    this.activation,
    this.diagnostics,
    this.platformFactory,
    this.onStateChanged,
  });

  final ChatViewModel chat;
  /// 路由不再显示当前会话时须为 false；不依赖 widget dispose 才撤销。
  final bool active;
  final ResourceCatalogRepository catalog;
  final CharacterRepository characters;
  final PersonaRepository personas;
  final Widget child;
  /// 同会话的宿主激活身份发生变化时重建；这不是卡片脚本的权限凭据。
  final Object? activation;
  final KernelDiagnosticsViewModel? diagnostics;
  final KernelHostTransport Function()? platformFactory;
  final ValueChanged<KernelSessionHostState>? onStateChanged;

  @override
  KernelSessionMountState createState() => KernelSessionMountState();
}

final class KernelSessionMountState extends State<KernelSessionMount>
    with WidgetsBindingObserver {
  KernelSessionHostController? _host;
  StreamSubscription<void>? _catalogChanges;
  Future<void> _cleanup = Future.value();
  static final Object _uninitialized = Object();
  Object? _activation = _uninitialized;
  int _generation = 0;
  int _epoch = 0;
  int? _viewId;
  bool _showView = false;
  bool _foreground = false;
  bool _inTree = true;
  bool _disposed = false;
  bool _buildScheduled = false;
  KernelSessionHostState _state = KernelSessionHostState.detached;

  KernelSessionHostState get state => _state;
  Set<String> get offeredFeatures => _host?.offeredFeatures ?? const {};
  Set<String> get negotiatedFeatures => _host?.negotiatedFeatures ?? const {};

  bool get _enabled => !_disposed && _inTree && widget.active && _foreground &&
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android &&
      !widget.chat.loading && !widget.chat.loadFailed &&
      !widget.chat.isCurrentSessionDeleting;

  @override
  void initState() {
    super.initState();
    _foreground = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    widget.chat.addListener(_sync);
    _listenCatalog();
    _sync();
  }

  void _listenCatalog() {
    _catalogChanges = widget.catalog.changes.listen((_) => _sync(force: true));
  }

  @override
  void didUpdateWidget(KernelSessionMount oldWidget) {
    super.didUpdateWidget(oldWidget);
    final force = !identical(oldWidget.chat, widget.chat) ||
        !identical(oldWidget.catalog, widget.catalog) ||
        !identical(oldWidget.characters, widget.characters) ||
        !identical(oldWidget.personas, widget.personas) ||
        oldWidget.platformFactory != widget.platformFactory ||
        !identical(oldWidget.activation, widget.activation);
    if (!identical(oldWidget.chat, widget.chat)) {
      oldWidget.chat.removeListener(_sync);
      widget.chat.addListener(_sync);
    }
    if (!identical(oldWidget.catalog, widget.catalog)) {
      unawaited(_catalogChanges?.cancel());
      _listenCatalog();
    }
    if (!identical(oldWidget.diagnostics, widget.diagnostics)) {
      oldWidget.diagnostics?.detach(this);
    }
    _sync(force: force);
    _report();
  }

  void _sync({bool force = false}) {
    if (_disposed) return;
    final chat = widget.chat;
    final session = chat.currentSession;
    final token = _enabled ? chat.captureSettings() : null;
    // 不因流式正文或草稿 revision 更改反复销毁 renderer；仅资源视图和激活身份改变重建。
    final next = token == null || session == null ? null : (
      chat, session, token.epoch, widget.activation,
      session.resources, session.characterOverrides, session.samplingOverrides,
      session.persona, session.opening, session.pluginGrants,
    );
    if (!force && next == _activation) return;
    _activation = next;
    final generation = ++_generation;
    final previous = _host;
    _host = null;
    _viewId = null;
    _showView = false;
    if (previous != null) {
      if (previous.epoch > _epoch) _epoch = previous.epoch;
      // close 在第一个 await 前撤销 bridge/adapter；不等 UI 下一帧才停止调用。
      final closing = previous.close();
      _cleanup = Future.wait<void>([_cleanup, closing]).then<void>((_) {});
    }
    _publish(next == null ? KernelSessionHostState.suspended : KernelSessionHostState.starting);
    _rebuild();
    if (next == null || token == null || session == null) return;

    final catalog = widget.catalog;
    final characters = widget.characters;
    final personas = widget.personas;
    final platformFactory = widget.platformFactory;
    bool current() => !_disposed && generation == _generation && _enabled &&
        identical(widget.chat, chat) && identical(chat.currentSession, session) &&
        chat.isSettingsCurrent(token);

    unawaited(() async {
      await _cleanup;
      if (!current()) return;
      late final KernelSessionHostController host;
      host = KernelSessionHostController(
        sessionId: session.id,
        epoch: ++_epoch,
        requestedFeatures: ChatKernelSessionDataSource.features,
        grantedFeatures: ChatKernelSessionDataSource.features,
        platformFactory: platformFactory,
        sourceFactory: (epoch) => ChatKernelSessionDataSource(
          sessionId: session.id, epoch: epoch,
          currentSession: () => current() ? session.snapshot() : null,
          variableSnapshot: (chatId) => current() && host.epoch == epoch
              ? chat.readActiveVariableSnapshot(chatId)
              : null,
          isCurrent: () => current() && host.epoch == epoch,
          catalog: catalog, characters: characters, personas: personas,
        ),
        onStateChanged: () {
          if (!current() || !identical(_host, host)) return;
          _publish(host.state);
        },
      );
      if (!current()) {
        await host.close();
        return;
      }
      _host = host;
      _showView = true;
      _publish(host.state);
      _rebuild();
    }());
  }

  void _onPlatformViewCreated(int viewId, int generation) {
    final host = _host;
    if (_disposed || !_enabled || generation != _generation || host == null ||
        host.state != KernelSessionHostState.detached) {
      return;
    }
    _viewId = viewId;
    unawaited(host.attach(viewId));
  }

  /// 失败后显式重试；等待旧 owner 回收，再以新 epoch/frame 和新数据源重新协商。
  Future<bool> retry() async {
    final host = _host;
    final viewId = _viewId;
    final generation = _generation;
    if (!_enabled || host == null || viewId == null ||
        host.state != KernelSessionHostState.failed) {
      return false;
    }
    final success = await host.retry(viewId: viewId);
    if (host.epoch > _epoch) _epoch = host.epoch;
    return success && !_disposed && generation == _generation && identical(_host, host);
  }

  void _publish(KernelSessionHostState state) {
    final changed = _state != state;
    _state = state;
    _report();
    if (changed) {
      try { widget.onStateChanged?.call(state); } catch (_) {}
    }
  }

  void _report() {
    if (_disposed) return;
    widget.diagnostics?.report(
      owner: this,
      state: _state,
      features: _state == KernelSessionHostState.active ? negotiatedFeatures : const {},
      retry: _state == KernelSessionHostState.failed && _enabled
          ? () async { await retry(); } : null,
    );
  }

  void _rebuild() {
    if (_disposed || !mounted || !_inTree) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      if (_buildScheduled) return;
      _buildScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _buildScheduled = false;
        if (!_disposed && mounted && _inTree) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  @override
  void deactivate() {
    _inTree = false;
    _sync();
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _inTree = true;
    _sync();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    widget.chat.removeListener(_sync);
    unawaited(_catalogChanges?.cancel());
    unawaited(_host?.close());
    _host = null;
    widget.diagnostics?.detach(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 捕获构建时的代次，旧 view 的迟到创建回调不能借用新代次。
    final generation = _generation;
    return Stack(fit: StackFit.expand, children: [
      widget.child,
      if (_showView && _enabled && _host != null)
        Positioned(
          key: ValueKey(generation), left: 0, top: 0, width: 1, height: 1,
          child: ExcludeSemantics(child: IgnorePointer(child: AndroidView(
            viewType: kernelHostViewType,
            onPlatformViewCreated: (id) => _onPlatformViewCreated(id, generation),
          ))),
        ),
    ]);
  }
}
