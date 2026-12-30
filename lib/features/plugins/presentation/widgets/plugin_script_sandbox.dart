// 用公开沙箱扩展承载插件的显式脚本文档，复用 Android 文档、后台脚本及逐调用租约。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:nyx/core/diagnostics/nyx_perf_trace.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/platform/script_sandbox/android_sandbox_view.dart';
import 'package:nyx/core/platform/script_sandbox/sandbox_action.dart';
import 'package:nyx/core/platform/script_sandbox/sandbox_assets.dart';
import 'package:nyx/core/platform/script_sandbox/sandbox_projection.dart';
import 'package:nyx/core/platform/script_sandbox/sandbox_surface.dart';
import 'package:nyx/core/platform/script_sandbox/frontend_document_detector.dart';
import 'package:nyx/core/platform/web_host_port.dart';

import '../../domain/services/nyx_plugin_sdk.dart';

/// 身份由展示宿主传入，不从文档内容或消息参数中读取。
final class PluginScriptSandbox extends StatefulWidget {
  const PluginScriptSandbox({
    super.key,
    required this.registry,
    required this.pluginId,
    required this.cardId,
    required this.protocol,
    required this.document,
    required this.isCurrent,
    this.conversationProjection,
    this.onlyFrameIndex,
    this.onlyFrameId,
    this.conversationMessageIds = const {},
    this.conversationAssets,
    this.conversationScripts,
    this.includeDocumentBackgroundScripts = true,
    this.isFrameCurrent,
    this.onFailureChanged,
    this.onReadyChanged,
    this.staticMode = false,
    this.onAction,
  });

  final NyxPluginRuntimeRegistry registry;
  final String pluginId;
  final String cardId;
  final String protocol;
  final NyxScriptSandboxDocument document;
  final bool Function() isCurrent;
  final SandboxProjection? conversationProjection;
  final int? onlyFrameIndex;
  final String? onlyFrameId;
  final Map<String, String> conversationMessageIds;
  final SandboxAssets? conversationAssets;
  final SandboxBackgroundScriptSet? conversationScripts;
  final bool includeDocumentBackgroundScripts;
  final bool Function(SandboxFrame)? isFrameCurrent;
  final ValueChanged<bool>? onFailureChanged;
  final ValueChanged<bool>? onReadyChanged;
  final bool staticMode;
  final ValueChanged<SandboxAction>? onAction;

  @override
  State<PluginScriptSandbox> createState() => _PluginScriptSandboxState();
}

final class _PluginScriptSandboxState extends State<PluginScriptSandbox>
    with WidgetsBindingObserver {
  final _owner = Object();
  StreamSubscription<int>? _changes;
  StreamSubscription<void>? _contentChanges;
  NyxScriptSandboxConnection? _connection;
  SandboxSurface? _surface;
  Completer<void>? _staticBatch;
  SandboxProjection? _staticOriginal;
  SandboxProjection? _staticRendered;
  int _epoch = 0;
  int _hostStateRevision = 0;
  bool _visible = true;
  bool _failed = false;
  bool _ready = false;
  Timer? _readySettleTimer;
  double _height = 180;
  bool _interactiveScroll = false;
  bool _perfHeightReadyLogged = false;

  bool get _current =>
      mounted &&
      _visible &&
      widget.isCurrent() &&
      _connection?.isCurrent == true;

  static bool _isLifecycleVisible(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _visible = _isLifecycleVisible(WidgetsBinding.instance.lifecycleState);
    _bindRegistry();
    _prepare();
  }

  void _bindRegistry() {
    unawaited(_changes?.cancel());
    unawaited(_contentChanges?.cancel());
    final registry = widget.registry;
    _changes = widget.registry.changes.listen((_) {
      if (!mounted || !identical(widget.registry, registry)) return;
      if (kDebugMode) {
        debugPrint(
          '[NyxPluginSandbox] registry change current=${widget.isCurrent()} conn=${_connection?.isCurrent}',
        );
      }
      if (!widget.isCurrent()) {
        if (_connection != null || _surface != null || _staticBatch != null) {
          _release();
          setState(() {});
        }
      } else if (_connection?.isCurrent != true) {
        setState(_prepare);
      }
    });
    _contentChanges = registry.sandboxContentChanges.listen((_) {
      if (!mounted || !identical(widget.registry, registry) || !_current) {
        return;
      }
      if (widget.staticMode) {
        unawaited(_refreshStatic());
      } else {
        _hostStateRevision++;
        unawaited(_surface?.syncScriptState());
      }
    });
  }

  @override
  void didUpdateWidget(PluginScriptSandbox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.registry, widget.registry)) _bindRegistry();
    if (!widget.isCurrent()) {
      _release();
      return;
    }
    if (!identical(oldWidget.registry, widget.registry) ||
        oldWidget.pluginId != widget.pluginId ||
        oldWidget.cardId != widget.cardId ||
        oldWidget.protocol != widget.protocol ||
        oldWidget.staticMode != widget.staticMode ||
        oldWidget.onlyFrameIndex != widget.onlyFrameIndex ||
        oldWidget.onlyFrameId != widget.onlyFrameId ||
        oldWidget.includeDocumentBackgroundScripts !=
            widget.includeDocumentBackgroundScripts ||
        !identical(oldWidget.document, widget.document) ||
        (widget.staticMode &&
            !mapEquals(
              oldWidget.conversationMessageIds,
              widget.conversationMessageIds,
            )) ||
        !identical(oldWidget.conversationAssets, widget.conversationAssets) ||
        !identical(oldWidget.conversationScripts, widget.conversationScripts) ||
        !_current) {
      _prepare();
    } else {
      final projection = widget.conversationProjection;
      if (projection != null &&
          oldWidget.conversationProjection?.sameAs(projection) != true) {
        if (widget.staticMode) {
          unawaited(_refreshStatic());
        } else {
          unawaited(_surface?.replaceProjection(_projection(widget.document)));
        }
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = _isLifecycleVisible(state);
    if (visible == _visible) return;
    _visible = visible;
    if (visible) {
      if (mounted) setState(_prepare);
    } else {
      _release();
      if (mounted) setState(() {});
    }
  }

  void _release() {
    _readySettleTimer?.cancel();
    _readySettleTimer = null;
    if (_connection == null && _surface == null && _staticBatch == null) return;
    if (kDebugMode) {
      debugPrint(
        '[NyxPluginSandbox] release epoch=$_epoch surface=${_surface != null}',
      );
    }
    _epoch++;
    _cancelStaticBatch();
    _connection?.close();
    _connection = null;
    final surface = _surface;
    _surface = null;
    surface?.state.removeListener(_changed);
    surface?.diagnosticRevision.removeListener(_changed);
    surface?.dispose();
  }

  void _prepare() {
    _perfHeightReadyLogged = false;
    nyxPerfTrace('cardSandbox.prepare', {
      'static': widget.staticMode,
      'visible': _visible,
    });
    if (kDebugMode) {
      debugPrint(
        '[NyxPluginSandbox] prepare visible=$_visible current=${widget.isCurrent()} static=${widget.staticMode}',
      );
    }
    _release();
    _setFailed(false);
    _setReady(false);
    _height = 180;
    _interactiveScroll = false;
    if (!_visible ||
        !widget.isCurrent() ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    try {
      final document = widget.document;
      if (widget.protocol.isEmpty ||
          widget.protocol.length > 128 ||
          document.protocol != widget.protocol) {
        throw const FormatException();
      }
      final connection = widget.registry.openScriptSandbox(
        cardId: widget.cardId,
        protocol: widget.protocol,
        pluginId: widget.pluginId,
      );
      if (connection == null) throw StateError('unavailable');
      _connection = connection;
      final projection = _projection(document);
      final epoch = _epoch;
      bool current() =>
          _current && epoch == _epoch && identical(_connection, connection);
      if (widget.staticMode) {
        unawaited(_refreshStatic());
        return;
      }
      final surface = SandboxSurface(
        sessionId: widget.registry.sessionId,
        epoch: epoch,
        ownerKey: _owner,
        projection: projection,
        assets: widget.conversationAssets ?? SandboxAssets(),
        externalResourcesEnabled: document.externalResourcesEnabled,
        isCurrent: current,
        onOverscroll: _forwardOverscroll,
        buildBridgeScript: () => _bridge(document.bridgeScript),
        initialDataJson: document.initialDataJson,
        readScriptState: () => {
          'revision': _hostStateRevision,
          'sessionId': widget.registry.sessionId,
        },
        enabledScriptMethods: const {'sandbox.message'},
        backgroundScriptSet: SandboxBackgroundScriptSet([
          ...?widget.conversationScripts?.scripts,
          if (widget.includeDocumentBackgroundScripts)
            for (final script in document.backgroundScripts)
              SandboxBackgroundScript(
                id: script.id,
                content: script.source,
                initialData: script.initialData,
                module: script.module,
              ),
        ]),
        isBackgroundScriptsVisible: current,
        onLeasedScriptRequest: (frame, _, method, params, lease) =>
            connection.sendMessage(
              {
                'method': method,
                'params': params,
                'documentId': lease.identity.documentLeaseId,
                'frameId': lease.identity.frameId,
                'requestId': lease.identity.requestId,
                'messageIndex': frame.messageIndex,
                'selection': frame.selection,
              },
              isCurrent: () {
                final surface = current();
                final leased = lease.isCurrent();
                final frameCurrent = widget.isFrameCurrent?.call(frame) ?? true;
                if (kDebugMode && !(surface && leased && frameCurrent)) {
                  debugPrint(
                    '[NyxPluginSandbox] request stale surface=$surface '
                    'lease=$leased frame=$frameCurrent epoch=$_epoch '
                    'live=$_current connected=${_connection?.isCurrent} '
                    'msg=${frame.messageId}/${frame.messageIndex}',
                  );
                }
                return surface && leased && frameCurrent;
              },
              revoked: lease.ended.then<void>((_) {}),
            ),
        onBackgroundScriptRequest: (script, method, params, lease) =>
            connection.sendMessage(
              {
                'method': method,
                'params': params,
                'documentId': lease.identity.documentLeaseId,
                'frameId': lease.identity.frameId,
                'requestId': lease.identity.requestId,
                'backgroundScriptId': script.id,
              },
              isCurrent: () => current() && lease.isCurrent(),
              revoked: lease.ended.then<void>((_) {}),
            ),
        onReloadRequested: () {
          if (mounted && current()) {
            setState(_prepare);
          }
        },
      );
      _bindSurface(surface);
    } on Object {
      _release();
      _setFailed(true);
    }
  }

  void _cancelStaticBatch() {
    final batch = _staticBatch;
    _staticBatch = null;
    _staticOriginal = null;
    _staticRendered = null;
    if (batch != null && !batch.isCompleted) batch.complete();
  }

  Future<void> _refreshStatic() async {
    final connection = _connection;
    if (!widget.staticMode || connection == null || !_current) return;
    _cancelStaticBatch();
    final batch = Completer<void>();
    _staticBatch = batch;
    final epoch = _epoch;
    SandboxProjection? original;
    bool current() =>
        _current &&
        epoch == _epoch &&
        identical(_connection, connection) &&
        identical(_staticBatch, batch) &&
        !batch.isCompleted &&
        (original?.frames.every(
              (frame) => widget.isFrameCurrent?.call(frame) ?? true,
            ) ??
            true);
    try {
      final projection = _projection(widget.document);
      original = projection;
      if (!current()) return;
      final renderedDocuments = <String, String>{};
      for (final frame in projection.frames) {
        final output = await connection.renderStaticDocument(
          NyxScriptSandboxStaticDocument(
            frameId: frame.messageId,
            messageId:
                widget.conversationMessageIds[frame.sourceMessageId] ??
                frame.sourceMessageId,
            messageIndex: frame.messageIndex,
            selection: frame.selection,
            html: frame.document,
          ),
          isCurrent: current,
          revoked: batch.future,
        );
        if (!current()) return;
        final html = detectFrontendDocument(output ?? frame.document);
        if (html == null) throw const FormatException();
        renderedDocuments[frame.messageId] = html;
      }
      final allFrames = projection.allFrames;
      final rendered = SandboxProjection(
        messages: [
          for (final message in projection.messages)
            SandboxMessage(
              id: message.id,
              text: message.text,
              selection: message.selection,
              messageIndex: message.messageIndex,
              documents: [
                for (final frame in allFrames.where(
                  (frame) => frame.sourceMessageId == message.id,
                ))
                  renderedDocuments[frame.messageId] ?? frame.document,
              ],
              variables: {
                for (final entry in (jsonDecode(
                  message.variablesJson,
                ) as Map<String, dynamic>).entries)
                  entry.key: (entry.value as Map).cast<String, Object?>(),
              },
            ),
        ],
        renderDepth: projection.renderDepth,
        forwardStaticClickHandlers: projection.forwardStaticClickHandlers,
        onlyFrameIndex: null,
      );
      final matchedStaticIndex = projection.onlyFrameId != null
          ? allFrames.indexWhere(
              (frame) => frame.messageId == projection.onlyFrameId,
            )
          : projection.onlyFrameIndex;
      final renderedProjection = matchedStaticIndex == null
          ? rendered
          : matchedStaticIndex < 0
          ? SandboxProjection(
              messages: const [],
              renderDepth: rendered.renderDepth,
              forwardStaticClickHandlers: rendered.forwardStaticClickHandlers,
            )
          : SandboxProjection(
              messages: rendered.messages,
              renderDepth: rendered.renderDepth,
              forwardStaticClickHandlers: rendered.forwardStaticClickHandlers,
              onlyFrameIndex: matchedStaticIndex,
            );
      // 立即检查帧数和整个投影预算，避免把部分成功的输出交给展示宿主。
      if (renderedProjection.frames.length != projection.frames.length) {
        throw const FormatException();
      }
      if (!current()) return;
      final surface = _surface;
      if (surface == null) {
        _bindSurface(
          _createStaticSurface(connection, renderedProjection, epoch),
        );
      } else {
        final accepted = await surface.replaceProjection(renderedProjection);
        if (!current() || !identical(_surface, surface)) return;
        if (!accepted) throw StateError('unavailable');
      }
      _staticOriginal = projection;
      _staticRendered = rendered;
      if (mounted) setState(() {});
    } on Object {
      if (current()) {
        setState(() {
          _release();
          _setFailed(true);
        });
      }
    }
  }

  SandboxFrame? _originalStaticFrame(SandboxFrame frame) {
    if (!_current || _staticRendered?.frames.any(frame.sameAs) != true) {
      return null;
    }
    final original = _staticOriginal?.frames
        .where((candidate) => candidate.messageId == frame.messageId)
        .firstOrNull;
    if (original == null || !(widget.isFrameCurrent?.call(original) ?? true)) {
      return null;
    }
    return original;
  }

  SandboxSurface _createStaticSurface(
    NyxScriptSandboxConnection connection,
    SandboxProjection projection,
    int epoch,
  ) {
    bool current() =>
        _current && epoch == _epoch && identical(_connection, connection);
    return SandboxSurface(
      sessionId: widget.registry.sessionId,
      epoch: epoch,
      ownerKey: _owner,
      projection: projection,
      assets: widget.conversationAssets ?? SandboxAssets(),
      isCurrent: current,
      onOverscroll: _forwardOverscroll,
      onAction: (action) {
        final original = _originalStaticFrame(action.frame);
        if (!current() || original == null) return;
        widget.onAction?.call(
          SandboxAction(frame: original, kind: action.kind, text: action.text),
        );
      },
      resolveStaticClickHandler: (frame, source, isCurrent) {
        final original = _originalStaticFrame(frame);
        final batch = _staticBatch;
        if (!current() || original == null || batch == null) return null;
        return connection.resolveStaticClick(
          source,
          isCurrent: () =>
              current() &&
              isCurrent() &&
              identical(_staticBatch, batch) &&
              _originalStaticFrame(frame) != null,
          revoked: batch.future,
        );
      },
    );
  }

  void _bindSurface(SandboxSurface surface) {
    _surface = surface;
    surface.state.addListener(_changed);
    surface.diagnosticRevision.addListener(_changed);
  }

  /// 卡内滚动到达顶部/底部后继续滑动时，把越界增量交给外层可滚动列表。
  void _forwardOverscroll(double deltaY) {
    if (!mounted) return;
    final scrollable = Scrollable.maybeOf(context);
    if (scrollable == null) return;
    final position = scrollable.position;
    if (!position.hasPixels || !position.hasContentDimensions) return;
    final target = (position.pixels + deltaY).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() < 0.5) return;
    // 用 user drag 语义推动位置，确保外层 ChatTranscript 把它识别为用户主动向上拖离底部。
    final drag = position.drag(DragStartDetails(), () {});
    drag.update(
      DragUpdateDetails(
        globalPosition: Offset.zero,
        delta: Offset(0, -deltaY),
        primaryDelta: -deltaY,
      ),
    );
    drag.end(DragEndDetails());
  }

  void _setFailed(bool failed) {
    if (_failed == failed) return;
    _failed = failed;
    if (widget.onFailureChanged == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _failed == failed) widget.onFailureChanged?.call(failed);
    });
  }

  void _setReady(bool ready, {bool settle = false}) {
    _readySettleTimer?.cancel();
    _readySettleTimer = null;
    if (!ready) {
      if (!_ready) return;
      _ready = false;
      if (widget.onReadyChanged == null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_ready) widget.onReadyChanged?.call(false);
      });
      return;
    }
    if (_ready) return;
    if (settle) {
      _readySettleTimer = Timer(const Duration(milliseconds: 250), () {
        _readySettleTimer = null;
        if (!mounted || _ready || _failed) return;
        _ready = true;
        widget.onReadyChanged?.call(true);
      });
      return;
    }
    _ready = true;
    if (widget.onReadyChanged == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _ready) widget.onReadyChanged?.call(true);
    });
  }

  SandboxProjection _projection(NyxScriptSandboxDocument document) {
    if (document.useConversationDocuments) {
      final projection = widget.conversationProjection;
      if (projection == null || widget.conversationAssets == null) {
        throw const FormatException();
      }
      if (!widget.staticMode &&
          widget.onlyFrameIndex == null &&
          widget.onlyFrameId == null) {
        return projection;
      }
      return SandboxProjection(
        messages: projection.messages,
        renderDepth: projection.renderDepth,
        forwardStaticClickHandlers: widget.staticMode
            ? _connection?.handlesStaticClicks == true
            : projection.forwardStaticClickHandlers,
        onlyFrameIndex: widget.onlyFrameIndex,
        onlyFrameId: widget.onlyFrameId,
      );
    }
    final html = detectFrontendDocument(document.html);
    if (html == null) throw const FormatException();
    return SandboxProjection(
      messages: [
        SandboxMessage(
          id: 'sandbox-content',
          text: html,
          documents: [html],
          messageIndex: 0,
        ),
      ],
    );
  }

  String _bridge(String source) {
    final identity = jsonEncode({
      'sessionId': widget.registry.sessionId,
      'cardId': widget.cardId,
      'protocol': widget.protocol,
    });
    return '''
(() => {
  'use strict';
  const transport = window.__nyxCompatBridge;
  const context = Object.freeze($identity);
  Object.defineProperty(window, 'NyxSandbox', {value: Object.freeze({
    context,
    initialData: window.__nyxSandboxInitialData ?? {},
    request(message, options) {
      return transport.request('sandbox.message', {message}, options);
    }
  })});
})();
$source
''';
  }

  void _changed() {
    if (!mounted) return;
    final surface = _surface;
    final heights = surface?.documents.map((item) => item.height).nonNulls;
    final dockOnly =
        (heights == null || heights.isEmpty) &&
        widget.document.useConversationDocuments &&
        (widget.conversationProjection?.frames.isEmpty ?? false);
    final dockHeight = surface?.floatingDockHeight ?? 0;
    const maxInlineFrameHeight = 1200.0;
    final clampedHeights = heights?.map(
      (value) => value.clamp(40.0, maxInlineFrameHeight).toDouble(),
    );
    final anyClamped =
        heights?.any((value) => value > maxInlineFrameHeight) ?? false;
    final height = clampedHeights != null && clampedHeights.isNotEmpty
        ? clampedHeights.fold<double>(0, (sum, value) => sum + value)
        : (dockOnly ? dockHeight : _height);
    if (!_perfHeightReadyLogged &&
        ((heights?.any((value) => value >= 40) ?? false) ||
            (dockOnly && dockHeight >= 40))) {
      _perfHeightReadyLogged = true;
      nyxPerfTrace('cardSandbox.heightReady', {
        'state': surface?.state.value.name,
        'height': height,
        'docs': surface?.documents.length ?? 0,
      });
    }
    // 卡内有可滚动容器或单帧超限启用内部滚动时把纵向拖动交给平台视图，否则手势会先被聊天列表吞掉。
    final interactiveScroll =
        anyClamped ||
        (surface?.documents.any((item) => item.interactiveScroll) ?? false) ||
        (dockOnly && dockHeight > 120);
    if (kDebugMode) {
      debugPrint(
        '[NyxPluginSandbox] changed state=${surface?.state.value} docs=${surface?.documents.length} '
        'heights=${surface?.documents.map((d) => d.height).toList()} dock=$dockHeight height=$height scroll=$interactiveScroll',
      );
    }
    final previousHeight = _height;
    final nextHeight = dockOnly
        ? height.clamp(0, 4096).toDouble()
        : height.clamp(40, 8192).toDouble();
    setState(() {
      _height = nextHeight;
      _interactiveScroll = interactiveScroll;
      final isFailed = surface?.state.value == SandboxSurfaceState.failed;
      _setFailed(isFailed);
      final isReady =
          !isFailed &&
          surface?.state.value == SandboxSurfaceState.ready &&
          ((heights != null && heights.any((h) => h >= 40)) ||
              (dockOnly && dockHeight >= 40));
      _setReady(isReady, settle: isReady);
    });
    if (previousHeight - nextHeight > 80) {
      // 卡片高度显著收缩（如切换页签）后，若外层列表偏移越过新底部则钳制，避免视口悬空在空白区。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final scrollable = Scrollable.maybeOf(context);
        if (scrollable == null) return;
        final pos = scrollable.position;
        if (pos.hasPixels &&
            pos.hasContentDimensions &&
            pos.pixels > pos.maxScrollExtent + 0.5) {
          pos.jumpTo(pos.maxScrollExtent);
        }
      });
    }
  }

  Future<void> _attach(WebHostPort host, int epoch) async {
    final attachWatch = nyxPerfTraceEnabled ? (Stopwatch()..start()) : null;
    nyxPerfTrace('cardSandbox.attach.begin');
    final surface = _surface;
    final connection = _connection;
    if (surface == null || connection == null || epoch != _epoch || !_current) {
      return;
    }
    try {
      if (!widget.staticMode) await connection.attach();
      if (attachWatch != null) {
        nyxPerfTrace('cardSandbox.attach.connection', {
          'ms': attachWatch.elapsedMilliseconds,
        });
      }
      attachWatch?.reset();
      if (!mounted ||
          epoch != _epoch ||
          !_current ||
          !identical(_surface, surface) ||
          !identical(_connection, connection)) {
        return;
      }
      final accepted = await surface.attachHost(host);
      if (attachWatch != null) {
        nyxPerfTrace('cardSandbox.attach.host', {
          'ms': attachWatch.elapsedMilliseconds,
          'accepted': accepted,
        });
      }
      if (!mounted || epoch != _epoch || !identical(_surface, surface)) return;
      if (!accepted) setState(() => _setFailed(true));
    } on Object {
      if (mounted && epoch == _epoch) setState(() => _setFailed(true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_changes?.cancel());
    unawaited(_contentChanges?.cancel());
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      final s = NyxStrings.of(context);
      return Row(
        children: [
          Expanded(
            child: Text(s.text('脚本视图加载失败', 'Failed to load script view')),
          ),
          TextButton(onPressed: () => setState(_prepare), child: Text(s.retry)),
        ],
      );
    }
    if (_surface == null || !_current) return const SizedBox.shrink();
    final epoch = _epoch;
    return SizedBox(
      height: _height,
      width: double.infinity,
      child: AndroidSandboxView(
        key: ValueKey((_owner, epoch)),
        interactiveScroll: _interactiveScroll,
        onHostCreated: (host) => unawaited(_attach(host, epoch)),
      ),
    );
  }
}
