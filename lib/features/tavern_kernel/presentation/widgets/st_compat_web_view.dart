// 挂载 Android 酒馆平台视图，将页面状态和回调连接到可撤销的运行时通道。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../data/services/st_compat_runtime_bridge.dart';
import '../../domain/models/st_compat_bundle.dart';

final class StCompatWebView extends StatefulWidget {
  const StCompatWebView({
    super.key,
    required this.sessionId,
    required this.bundle,
    required this.extensions,
    required this.initialRoute,
    required this.foreground,
    required this.configuration,
    required this.onReady,
    required this.onRouteChanged,
    required this.onRendererGone,
    required this.onLoadFailed,
  });

  final String sessionId;
  final StCompatBundleManifest bundle;
  final List<StExtensionEntry> extensions;
  final String initialRoute;
  final bool foreground;
  final StCompatWebViewConfiguration configuration;
  final void Function(
    Future<bool> Function() goBack,
    Future<void> Function() hideKeyboard,
  )
  onReady;
  final ValueChanged<String> onRouteChanged;
  final VoidCallback onRendererGone;
  final VoidCallback onLoadFailed;

  @override
  State<StCompatWebView> createState() => _StCompatWebViewState();
}

final class _StCompatWebViewState extends State<StCompatWebView> {
  static const _type = 'app.nyx/st_compat_webview';
  StCompatRuntimeBridge? _bridge;

  Future<void> _created(int id) async {
    final channel = MethodChannel('$_type/$id');
    final bridge = StCompatRuntimeBridge(
      channel: channel,
      sessionId: widget.sessionId,
      version: widget.bundle.jsrVersion,
      configuration: widget.configuration,
      onEvent: _event,
    );
    if (!mounted) {
      unawaited(bridge.close());
      return;
    }
    _bridge = bridge;
    try {
      await channel.invokeMethod<void>('start', {
        'sessionId': widget.sessionId,
        'publicRoot': widget.configuration.publicRoot,
        'dependencyRoot': widget.configuration.dependencyRoot,
        'remoteAllowlist': widget.configuration.remoteAllowlist,
        'entryHtmlPath': widget.bundle.entryHtmlPath,
        'initialRoute': widget.initialRoute,
        'foreground': widget.foreground,
        'thirdPartyExtensions': [
          for (final entry in widget.extensions)
            if (entry.id.startsWith('third-party/')) entry.id,
        ],
        'systemExtensions': [
          for (final entry in widget.extensions)
            if (!entry.id.startsWith('third-party/')) entry.id,
        ],
      });
    } catch (_) {
      if (mounted && identical(_bridge, bridge)) {
        await bridge.close();
        if (mounted) widget.onLoadFailed();
      }
    }
  }

  void _event(String event, Map<Object?, Object?> input) {
    if (!mounted) return;
    switch (event) {
      case 'ready':
        final bridge = _bridge;
        if (bridge != null) widget.onReady(bridge.goBack, bridge.hideKeyboard);
      case 'routeChanged':
        final route = input['route'];
        if (route is String) widget.onRouteChanged(route);
      case 'rendererGone':
        widget.onRendererGone();
      case 'loadFailed' || 'syncFailed':
        widget.onLoadFailed();
      case 'disposed':
        widget.onRendererGone();
    }
  }

  @override
  void didUpdateWidget(covariant StCompatWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.foreground != widget.foreground) {
      unawaited(_foreground(widget.foreground));
    }
  }

  Future<void> _foreground(bool value) async {
    final bridge = _bridge;
    if (bridge == null) return;
    try {
      await bridge.setForeground(value);
    } catch (_) {
      if (mounted && identical(bridge, _bridge)) widget.onLoadFailed();
    }
  }

  @override
  void dispose() {
    final bridge = _bridge;
    _bridge = null;
    if (bridge != null) unawaited(bridge.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const Center(child: Text('酒馆兼容运行时需要 Android。'));
    }
    return AndroidView(
      viewType: _type,
      layoutDirection: Directionality.of(context),
      onPlatformViewCreated: _created,
    );
  }
}
