// 承载酒馆兼容 WebView，展示依赖和扩展状态并协调会话恢复与 Android 返回操作。
import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../../data/services/st_compat_runtime_bridge.dart';
import '../../domain/models/st_compat_bundle.dart';
import '../widgets/st_compat_web_view.dart';

/// 由宿主区分同进程页面重建和从磁盘恢复的进程重建。
typedef StCompatRuntimeRecovery = ({
  StCompatRuntimeSnapshot snapshot,
  bool processRecreated,
});

/// 注入的 Android WebView 使用这些配置挂载已校验的包。foreground 改变时
/// 暂停或恢复原实例；组件卸载时销毁 WebView 并关闭该实例的请求通道。
final class StCompatWebViewMount {
  StCompatWebViewMount._({
    required this.sessionId,
    required this.bundle,
    required this.jsr,
    required this.enabledExtensions,
    required this.initialRoute,
    required this.foreground,
    required this.onReady,
    required this.onRouteChanged,
    required this.onRendererGone,
    required this.onLoadFailed,
    required this.onKeyboardReady,
  });

  final String sessionId;
  final StCompatBundleManifest bundle;
  final JsrBundleDescriptor? jsr;
  final List<StExtensionEntry> enabledExtensions;
  final String initialRoute;
  bool foreground;

  /// 宿主在真正加载成功后提供返回操作；消费了本次返回时返回 true。
  final void Function(Future<bool> Function() goBack) onReady;
  final ValueChanged<String> onRouteChanged;
  final VoidCallback onRendererGone;
  final VoidCallback onLoadFailed;
  final void Function(Future<void> Function() hideKeyboard) onKeyboardReady;
}

final class StCompatRuntimePage extends StatefulWidget {
  StCompatRuntimePage({
    super.key,
    required this.sessionId,
    required this.bundle,
    required this.jsr,
    required Iterable<StExtensionEntry> extensions,
    this.buildWebView,
    this.webViewConfiguration,
    required this.loadSnapshot,
    required this.saveSnapshot,
    required this.onDownloadBundle,
    this.onPrepareJsr,
    this.onSetExtensionEnabled,
    this.onStartup,
    this.onRegisterFreeze,
  }) : assert(buildWebView != null || webViewConfiguration != null),
       extensions = List.unmodifiable(extensions);

  final String sessionId;
  final StCompatBundleManifest? bundle;
  final JsrBundleDescriptor? jsr;
  final List<StExtensionEntry> extensions;
  final Widget Function(BuildContext, StCompatWebViewMount)? buildWebView;
  final StCompatWebViewConfiguration? webViewConfiguration;
  final Future<StCompatRuntimeRecovery?> Function(String sessionId)
  loadSnapshot;

  /// 按会话原子持久化，舍弃滞后于已存版本的快照。进程回收前不保证有回调。
  final Future<void> Function(StCompatRuntimeSnapshot snapshot) saveSnapshot;

  /// 仅由用户点击触发；宿主负责授权来源、下载及校验，并发布新的包状态。
  final Future<void> Function() onDownloadBundle;
  final Future<void> Function()? onPrepareJsr;
  final Future<void> Function(String id, bool enabled)? onSetExtensionEnabled;

  /// 未安装时可以进入安装页；已安装时须等 WebView 真正就绪。
  final ValueChanged<bool>? onStartup;
  final ValueChanged<Future<void> Function(bool frozen)?>? onRegisterFreeze;

  @override
  State<StCompatRuntimePage> createState() => _StCompatRuntimePageState();
}

final class _StCompatRuntimePageState extends State<StCompatRuntimePage>
    with WidgetsBindingObserver {
  AppLifecycleState? _appState;
  bool _routeVisible = false;
  bool _restoring = true;
  bool _recoveredProcess = false;
  bool _rendererRetried = false;
  bool _ready = false;
  bool _showDetails = false;
  bool _allowPop = false;
  bool _handlingBack = false;
  bool _busy = false;
  bool _frozen = false;
  String? _runtimeFailure;
  String? _operationFailure;
  String _activeRoute = '/';
  String _initialRoute = '/';
  int _scope = 0;
  int _mount = 0;
  int _revision = 0;
  Future<bool> Function()? _webGoBack;
  Future<void> Function()? _hideWebKeyboard;
  StCompatWebViewMount? _webMount;
  Timer? _checkpointTimer;
  Future<void> _saveTail = Future<void>.value();
  bool _snapshotSaveFailed = false;
  StCompatRuntimeSnapshot? _lastQueued;

  bool get _hasBundle => _usableBundle(widget.bundle);
  JsrBundleDescriptor? get _usableJsr => _resolveJsr(widget);
  bool get _foreground =>
      !_frozen &&
      _routeVisible &&
      (_appState == null || _appState == AppLifecycleState.resumed);

  static JsrBundleDescriptor? _resolveJsr(StCompatRuntimePage page) {
    final jsr = page.jsr;
    if (jsr == null ||
        !jsr.isReady ||
        jsr.version != page.bundle?.jsrVersion ||
        !_localResource(jsr.entryScriptPath) ||
        !jsr.stylePaths.every(_localResource)) {
      return null;
    }
    return jsr;
  }

  static bool _usableBundle(StCompatBundleManifest? bundle) =>
      bundle != null && bundle.isUsable && _localResource(bundle.entryHtmlPath);

  static bool _localResource(String path) {
    final route = path.startsWith('/') ? path : '/$path';
    return route != '/' && _safeRoute(route) != null;
  }

  static List<StExtensionEntry> _enabledExtensions(StCompatRuntimePage page) {
    final hasJsr = _resolveJsr(page) != null;
    return [
      for (final entry in page.extensions)
        if (entry.enabled && (!entry.requiresJsr || hasJsr)) entry,
    ];
  }

  StCompatLifecycleState get _lifecycle {
    if (!_hasBundle) return StCompatLifecycleState.uninstalled;
    if (_runtimeFailure != null) return StCompatLifecycleState.failed;
    if (_appState == AppLifecycleState.paused ||
        _appState == AppLifecycleState.hidden ||
        _appState == AppLifecycleState.detached) {
      return StCompatLifecycleState.backgrounded;
    }
    if (!_foreground) return StCompatLifecycleState.paused;
    if (_restoring) return StCompatLifecycleState.ready;
    if (_recoveredProcess) return StCompatLifecycleState.processRecreated;
    return _ready
        ? StCompatLifecycleState.running
        : StCompatLifecycleState.loading;
  }

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    _appState = binding.lifecycleState;
    binding.addObserver(this);
    widget.onRegisterFreeze?.call(_freezeAndCheckpoint);
    unawaited(_restore());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = ModalRoute.isCurrentOf(context) ?? true;
    if (visible == _routeVisible) return;
    _routeVisible = visible;
    _checkpoint();
  }

  @override
  void didUpdateWidget(covariant StCompatRuntimePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onRegisterFreeze != widget.onRegisterFreeze) {
      oldWidget.onRegisterFreeze?.call(null);
      widget.onRegisterFreeze?.call(_freezeAndCheckpoint);
    }
    if (oldWidget.sessionId != widget.sessionId) {
      _checkpointTimer?.cancel();
      _lastQueued = null;
      _revision = 0;
      _activeRoute = '/';
      _recoveredProcess = false;
      _restoring = true;
      _busy = false;
      _operationFailure = null;
      _snapshotSaveFailed = false;
      _frozen = false;
      _allowPop = false;
      _handlingBack = false;
      _resetMount();
      unawaited(_restore());
      return;
    }
    final changedBundle =
        oldWidget.bundle?.bundleDigestSha256 !=
            widget.bundle?.bundleDigestSha256 ||
        oldWidget.bundle?.entryHtmlPath != widget.bundle?.entryHtmlPath ||
        _usableBundle(oldWidget.bundle) != _hasBundle;
    if (changedBundle) _activeRoute = '/';
    if (changedBundle ||
        oldWidget.webViewConfiguration != widget.webViewConfiguration ||
        _resolveJsr(oldWidget) != _usableJsr ||
        !listEquals(
          _enabledExtensions(oldWidget),
          _enabledExtensions(widget),
        )) {
      _resetMount();
      _checkpoint();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final previous = _appState;
    if (!mounted || state == previous) return;
    final wasBackgrounded = previous == AppLifecycleState.paused ||
        previous == AppLifecycleState.hidden ||
        previous == AppLifecycleState.detached;
    final isBackgrounded = state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    setState(() {
      _appState = state;
      if (isBackgrounded) _showDetails = true;
    });
    if (_webMount case final mount?) {
      mount.foreground = !_frozen &&
          _routeVisible &&
          (state == AppLifecycleState.resumed);
    }
    if (wasBackgrounded || isBackgrounded) {
      unawaited(_checkpoint(force: true));
    } else {
      _checkpoint();
    }
  }

  Future<void> _restore() async {
    final scope = ++_scope;
    final sessionId = widget.sessionId;
    final loadSnapshot = widget.loadSnapshot;
    StCompatRuntimeRecovery? recovery;
    var readFailed = false;
    try {
      recovery = await loadSnapshot(sessionId);
    } catch (_) {
      readFailed = true;
    }
    if (!mounted || scope != _scope) return;
    final snapshot = recovery?.snapshot;
    setState(() {
      _restoring = false;
      if (readFailed) {
        _runtimeFailure = '无法恢复兼容会话。';
      } else if (snapshot != null && snapshot.sessionId == sessionId) {
        if (snapshot.revision >= 0) _revision = snapshot.revision;
        _activeRoute = _safeRoute(snapshot.activeRoute) ?? '/';
        _initialRoute = _activeRoute;
        _recoveredProcess = recovery!.processRecreated;
      }
    });
    if (readFailed || !_hasBundle) {
      widget.onStartup?.call(!readFailed && widget.bundle == null);
    }
    if (!readFailed) _checkpoint();
  }

  void _resetMount({bool retryingRenderer = false}) {
    _mount++;
    _initialRoute = _activeRoute;
    _webGoBack = null;
    _hideWebKeyboard = null;
    _webMount = null;
    _ready = false;
    _runtimeFailure = null;
    _rendererRetried = retryingRenderer;
  }

  Future<void> _checkpoint({StCompatLifecycleState? state, bool force = false}) {
    _checkpointTimer?.cancel();
    if (_restoring || !_hasBundle || (_frozen && !force)) return _saveTail;
    final lifecycle = state ?? _lifecycle;
    final enabled = _enabledExtensions(widget)
        .map((entry) => entry.id)
        .toList();
    final previous = _lastQueued;
    if (previous != null &&
        previous.lifecycleState == lifecycle &&
        previous.activeRoute == _activeRoute &&
        listEquals(previous.enabledExtensionIds, enabled)) {
      return _saveTail;
    }
    final now = DateTime.now();
    final clockRevision = now.microsecondsSinceEpoch;
    _revision = clockRevision > _revision ? clockRevision : _revision + 1;
    final snapshot = StCompatRuntimeSnapshot(
      sessionId: widget.sessionId,
      lifecycleState: lifecycle,
      activeRoute: _activeRoute,
      enabledExtensionIds: enabled,
      capturedAt: now,
      revision: _revision,
    );
    _lastQueued = snapshot;
    final saveSnapshot = widget.saveSnapshot;
    final scope = _scope;
    _saveTail = _saveTail.then((_) async {
      try {
        await saveSnapshot(snapshot);
        if (scope == _scope) _snapshotSaveFailed = false;
      } catch (_) {
        if (scope == _scope) _snapshotSaveFailed = true;
        if (!mounted || scope != _scope || !identical(_lastQueued, snapshot)) {
          return;
        }
        setState(() {
          _lastQueued = null;
          _operationFailure = '无法保存兼容会话的恢复位置。';
        });
      }
    });
    return _saveTail;
  }

  Future<void> _freezeAndCheckpoint(bool frozen) async {
    if (_frozen == frozen) return;
    if (frozen && (_busy || _handlingBack || _restoring)) {
      throw StateError('酒馆兼容页正在处理操作');
    }
    setState(() => _frozen = frozen);
    if (!frozen) {
      await _checkpoint();
      return;
    }
    await WidgetsBinding.instance.endOfFrame;
    await _checkpoint(state: StCompatLifecycleState.paused, force: true);
    if (_snapshotSaveFailed) throw StateError('无法保存兼容会话的恢复位置');
  }

  void _webEvent(int mount, VoidCallback callback) {
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (mounted && mount == _mount && _hasBundle && _runtimeFailure == null) {
        callback();
      }
    });
    binding.ensureVisualUpdate();
  }

  Widget _webView(BuildContext context) {
    final mountId = _mount;
    final mount = _webMount ??= StCompatWebViewMount._(
      sessionId: widget.sessionId,
      bundle: widget.bundle!,
      jsr: _usableJsr,
      enabledExtensions: List.unmodifiable(_enabledExtensions(widget)),
      initialRoute: _initialRoute,
      foreground: _foreground,
      onReady: (goBack) => _webEvent(mountId, () {
        setState(() {
          _webGoBack = goBack;
          _ready = true;
          _recoveredProcess = false;
        });
        widget.onStartup?.call(true);
        _checkpoint();
      }),
      onRouteChanged: (newRoute) => _webEvent(mountId, () {
        if (_frozen) return;
        final route = _safeRoute(newRoute);
        if (route == null || route == _activeRoute) return;
        _activeRoute = route;
        _checkpointTimer?.cancel();
        _checkpointTimer = Timer(
          const Duration(milliseconds: 250),
          _checkpoint,
        );
      }),
      onRendererGone: () => _webEvent(mountId, () {
        setState(() {
          if (_rendererRetried) {
            _webGoBack = null;
            _runtimeFailure = '兼容页面意外关闭。';
          } else {
            _recoveredProcess = true;
            _resetMount(retryingRenderer: true);
          }
        });
        if (_runtimeFailure != null) widget.onStartup?.call(false);
        _checkpoint();
      }),
      onLoadFailed: () => _webEvent(mountId, () {
        setState(() {
          _webGoBack = null;
          _runtimeFailure = '无法载入兼容页面。';
        });
        widget.onStartup?.call(false);
        _checkpoint();
      }),
      onKeyboardReady: (hideKeyboard) => _webEvent(mountId, () {
        _hideWebKeyboard = hideKeyboard;
      }),
    );
    mount.foreground = _foreground;
    return KeyedSubtree(
      key: ValueKey(mountId),
      child: Builder(
        builder: (context) => (widget.buildWebView ?? _nativeWebView)(context, mount),
      ),
    );
  }

  Widget _nativeWebView(BuildContext context, StCompatWebViewMount mount) {
    final configuration = widget.webViewConfiguration;
    if (configuration == null) {
      mount.onLoadFailed();
      return const SizedBox.shrink();
    }
    return StCompatWebView(
      sessionId: mount.sessionId,
      bundle: mount.bundle,
      extensions: mount.enabledExtensions,
      initialRoute: mount.initialRoute,
      foreground: mount.foreground,
      configuration: configuration,
      onReady: (goBack, hideKeyboard) {
        mount.onKeyboardReady(hideKeyboard);
        mount.onReady(goBack);
      },
      onRouteChanged: mount.onRouteChanged,
      onRendererGone: mount.onRendererGone,
      onLoadFailed: mount.onLoadFailed,
    );
  }

  static String? _safeRoute(String value) {
    if (value.length > 1024 ||
        !value.startsWith('/') ||
        value.startsWith('//')) {
      return null;
    }
    // 只保存路径，避免把令牌、外部 URL 或 WebView 私有源写入快照。
    if (value == '/') return value;
    for (final part in value.substring(1).split('/')) {
      final String decoded;
      try {
        decoded = Uri.decodeComponent(part);
      } on FormatException {
        return null;
      } on ArgumentError {
        return null;
      }
      if (decoded.isEmpty ||
          decoded.startsWith('.') ||
          _unsafeRouteSegment.hasMatch(decoded)) {
        return null;
      }
    }
    return value;
  }

  static final _unsafeRouteSegment = RegExp(r'[/\\:%?#\x00-\x1f\x7f-\x9f]');

  Future<void> _onBack(Object? result) async {
    if (_handlingBack || _frozen) return;
    _handlingBack = true;
    final scope = _scope;
    final mount = _mount;
    try {
      if (MediaQuery.viewInsetsOf(context).bottom > 0) {
        FocusManager.instance.primaryFocus?.unfocus();
        try {
          await _hideWebKeyboard?.call();
        } catch (_) {
          /* 宿主可已销毁。 */
        }
        return;
      }
      if (_showDetails) {
        setState(() => _showDetails = false);
        return;
      }
      final goBack = _webGoBack;
      if (goBack != null) {
        try {
          if (await goBack()) return;
        } catch (_) {
          // WebView 已失效时允许退出页面。
        }
      }
      if (!mounted || scope != _scope || mount != _mount) return;
      await _checkpoint(state: StCompatLifecycleState.paused);
      if (!mounted || scope != _scope || _snapshotSaveFailed) return;
      setState(() => _allowPop = true);
      await WidgetsBinding.instance.endOfFrame;
      if (mounted &&
          scope == _scope &&
          ModalRoute.isCurrentOf(context) != false) {
        await Navigator.of(context).maybePop(result);
      }
    } finally {
      if (mounted && scope == _scope) {
        setState(() {
          _allowPop = false;
          _handlingBack = false;
        });
      }
    }
  }

  Future<void> _perform(Future<void> Function() action, String failure) async {
    if (_busy || _frozen) return;
    final scope = _scope;
    setState(() {
      _busy = true;
      _operationFailure = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted && scope == _scope) {
        setState(() => _operationFailure = failure);
      }
    } finally {
      if (mounted && scope == _scope) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _checkpoint(state: StCompatLifecycleState.paused);
    widget.onRegisterFreeze?.call(null);
    ++_scope;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showWebView = _hasBundle && !_restoring && _runtimeFailure == null;
    return PopScope<Object?>(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_onBack(result));
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: AppBar(
          title: const Text('酒馆兼容'),
          actions: [
            if (showWebView)
              IconButton(
                tooltip: _showDetails ? '收起运行时设置' : '运行时设置',
                icon: Icon(_showDetails ? Icons.expand_less : Icons.tune),
                onPressed: () => setState(() => _showDetails = !_showDetails),
              ),
          ],
        ),
        body: AbsorbPointer(
          absorbing: _frozen,
          child: SafeArea(
          child: Column(
            children: [
              if (_busy || (showWebView && !_ready))
                const LinearProgressIndicator(),
              if (showWebView && _operationFailure != null && !_showDetails)
                _operationNotice(),
              if (showWebView && _showDetails) Flexible(child: _details()),
              Expanded(
                key: const ValueKey('compatibility-surface'),
                child: showWebView ? _webView(context) : _details(),
              ),
            ],
          ),
          ),
        ),
      ),
    );
  }

  Widget _details() {
    final bundle = widget.bundle;
    final prepareJsr = widget.onPrepareJsr;
    final toggleExtension = widget.onSetExtensionEnabled;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        if (_operationFailure != null) _operationNotice(),
        if (_hasBundle)
          ListTile(
            title: Text('兼容包 ${bundle!.stVersion}'),
            subtitle: Text(_lifecycleLabel(_lifecycle)),
          )
        else
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(bundle == null ? '尚未安装酒馆兼容包' : '兼容包校验未通过'),
                  const SizedBox(height: 8),
                  const Text('需要运行酒馆扩展时，可按需下载兼容包。'),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : () =>
                              _perform(widget.onDownloadBundle, '无法下载或校验兼容包。'),
                    child: Text(bundle == null ? '下载兼容包' : '重新下载'),
                  ),
                ],
              ),
            ),
          ),
        if (_runtimeFailure case final failure? when _hasBundle)
          ListTile(
            title: Text(failure),
            trailing: TextButton(
              onPressed: () {
                setState(() {
                  _restoring = true;
                  _lastQueued = null;
                  _resetMount();
                });
                unawaited(_restore());
              },
              child: const Text('重试'),
            ),
          ),
        ListTile(
          title: const Text('JSR 依赖'),
          subtitle: Text(switch (widget.jsr) {
            null => '未安装',
            final JsrBundleDescriptor jsr when _usableJsr != null =>
              '${jsr.version} · 可用',
            final JsrBundleDescriptor jsr
                when !jsr.isReady ||
                    !_localResource(jsr.entryScriptPath) ||
                    !jsr.stylePaths.every(_localResource) =>
              '${jsr.version} · 校验未通过',
            final JsrBundleDescriptor jsr => '${jsr.version} · 与兼容包不匹配',
          }),
          trailing: _hasBundle && _usableJsr == null && prepareJsr != null
              ? TextButton(
                  onPressed: _busy
                      ? null
                      : () => _perform(prepareJsr, '无法准备 JSR 依赖。'),
                  child: const Text('准备 JSR'),
                )
              : null,
        ),
        const Divider(),
        const ListTile(title: Text('酒馆扩展')),
        if (widget.extensions.isEmpty) const ListTile(subtitle: Text('未发现扩展。')),
        for (final entry in widget.extensions)
          SwitchListTile(
            title: Text(entry.displayName),
            subtitle: Text(
              [
                if (entry.version.isNotEmpty) entry.version,
                if (entry.requiresJsr && _usableJsr == null)
                  '等待 JSR'
                else if (entry.requiresJsr)
                  '需要 JSR',
              ].join(' · '),
            ),
            value: entry.enabled,
            onChanged:
                _busy ||
                    !_hasBundle ||
                    toggleExtension == null ||
                    (!entry.enabled && entry.requiresJsr && _usableJsr == null)
                ? null
                : (enabled) => _perform(
                    () => toggleExtension(entry.id, enabled),
                    '无法更改扩展状态。',
                  ),
          ),
      ],
    );
  }

  Widget _operationNotice() => ListTile(
    title: Text(_operationFailure!),
    trailing: IconButton(
      tooltip: '关闭提示',
      onPressed: () => setState(() => _operationFailure = null),
      icon: const Icon(Icons.close),
    ),
  );

  static String _lifecycleLabel(StCompatLifecycleState state) =>
      switch (state) {
        StCompatLifecycleState.uninstalled => '未安装',
        StCompatLifecycleState.ready => '正在准备',
        StCompatLifecycleState.loading => '正在载入',
        StCompatLifecycleState.running => '运行中',
        StCompatLifecycleState.paused => '已暂停',
        StCompatLifecycleState.backgrounded => '在后台',
        StCompatLifecycleState.processRecreated => '正在恢复',
        StCompatLifecycleState.failed => '运行失败',
      };
}
