// 将聊天面挂载到会话执行实例，并为真实加载、失败和未就绪状态提供恢复入口。
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/platform/local_plugin_runtime.dart';

/// 卡片面板承载的 WebView 需要直接接收点按与滚动；未声明识别器时 Flutter
/// 只在其他手势都不认领时才转发指针，导致界面按钮完全收不到触摸。
const _panelGestureRecognizers = <Factory<OneSequenceGestureRecognizer>>{
  Factory<TapGestureRecognizer>(TapGestureRecognizer.new),
  Factory<HorizontalDragGestureRecognizer>(HorizontalDragGestureRecognizer.new),
  Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
};

class PluginRuntimePanel extends StatefulWidget {
  const PluginRuntimePanel({
    super.key,
    required this.runtime,
    this.height = 120,
    this.compact = false,
    this.loadingLabel,
    this.failedLabel,
    this.unreadyLabel,
  });

  final LocalPluginRuntime runtime;
  final double height;
  final bool compact;
  final String? loadingLabel;
  final String? failedLabel;
  final String? unreadyLabel;

  @override
  State<PluginRuntimePanel> createState() => _PluginRuntimePanelState();
}

class _PluginRuntimePanelState extends State<PluginRuntimePanel> {
  bool _autoStarted = false;

  @override
  void initState() {
    super.initState();
    _ensureStarted();
  }

  @override
  void didUpdateWidget(PluginRuntimePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.runtime, widget.runtime)) {
      _autoStarted = false;
      _ensureStarted();
    }
  }

  void _ensureStarted() {
    if (_autoStarted) return;
    final runtime = widget.runtime;
    if (runtime.state.value == PluginRuntimeState.detached &&
        runtime.isCurrent()) {
      _autoStarted = true;
      unawaited(
        runtime.surfaceCreationParams != null
            ? runtime.reload()
            : runtime.start(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final runtime = widget.runtime;
    if (!runtime.configuration.capabilities.contains('ui.render')) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<PluginRuntimeState>(
      valueListenable: runtime.state,
      builder: (context, state, _) {
        if (state == PluginRuntimeState.disposed) {
          return const SizedBox.shrink();
        }
        final params = runtime.surfaceCreationParams;
        final panelHeight = widget.height.clamp(64, 1600).toDouble();
        final placeholderHeight = panelHeight.clamp(64, 240).toDouble();
        if (params != null && state == PluginRuntimeState.ready) {
          return LayoutBuilder(
            builder: (context, constraints) {
              final effectiveHeight = constraints.hasBoundedHeight
                  ? math.min(panelHeight, constraints.maxHeight)
                  : panelHeight;
              if (effectiveHeight <= 0) {
                return const SizedBox.shrink();
              }
              return SizedBox(
                height: effectiveHeight,
                child: PlatformViewLink(
                  key: ObjectKey(runtime),
                  viewType: localPluginViewType,
                  surfaceFactory: (context, controller) => AndroidViewSurface(
                    controller: controller as AndroidViewController,
                    gestureRecognizers: _panelGestureRecognizers,
                    hitTestBehavior: PlatformViewHitTestBehavior.opaque,
                  ),
                  onCreatePlatformView: (linkParams) =>
                      PlatformViewsService.initExpensiveAndroidView(
                        id: linkParams.id,
                        viewType: localPluginViewType,
                        layoutDirection: Directionality.maybeOf(context) ??
                            TextDirection.ltr,
                        creationParams: params,
                        creationParamsCodec: localPluginCreationParamsCodec,
                        onFocus: () => linkParams.onFocusChanged(true),
                      )
                        ..addOnPlatformViewCreatedListener(
                          linkParams.onPlatformViewCreated,
                        )
                        ..create(),
                ),
              );
            },
          );
        }
        final theme = Theme.of(context);
        final s = NyxStrings.of(context);
        final loading = state == PluginRuntimeState.loading;
        final failed = state == PluginRuntimeState.failed;
        final message = loading
            ? (widget.loadingLabel ?? s.text('正在加载插件', 'Loading plugin'))
            : failed
            ? (widget.failedLabel ?? s.text('插件未能运行', 'Plugin failed to run'))
            : (widget.unreadyLabel ?? s.text('插件界面尚未就绪', 'Plugin UI not ready'));
        if (widget.compact) {
          final compactBody = Semantics(
            liveRegion: true,
            child: ColoredBox(
              color: theme.colorScheme.surfaceContainerLow.withValues(
                alpha: theme.brightness == Brightness.dark ? 0.92 : 0.94,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (loading)
                        const SizedBox.square(
                          dimension: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else
                        ExcludeSemantics(
                          child: Icon(
                            failed
                                ? Icons.error_outline_rounded
                                : Icons.extension_outlined,
                            size: 16,
                            color: failed
                                ? theme.colorScheme.error
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          message,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (!loading) ...[
                        const SizedBox(width: 8),
                        TextButton(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: const Size(0, 32),
                          ),
                          onPressed: () => unawaited(runtime.reload()),
                          child: Text(s.text('重试', 'Retry')),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          );
          return LayoutBuilder(
            builder: (context, constraints) {
              if (!constraints.hasBoundedHeight || constraints.maxHeight >= 44) {
                return compactBody;
              }
              return SizedBox(
                height: constraints.maxHeight,
                child: ClipRect(
                  child: SingleChildScrollView(
                    physics: const NeverScrollableScrollPhysics(),
                    child: compactBody,
                  ),
                ),
              );
            },
          );
        }
        return Semantics(
          liveRegion: true,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final minHeight = constraints.hasBoundedHeight
                  ? math.min(placeholderHeight, constraints.maxHeight)
                  : placeholderHeight;
              return ConstrainedBox(
                constraints: BoxConstraints(minHeight: minHeight),
                child: ColoredBox(
                  color: theme.colorScheme.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                    if (loading)
                      const SizedBox.square(
                        dimension: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      ExcludeSemantics(
                        child: Icon(
                          failed
                              ? Icons.error_outline_rounded
                              : Icons.extension_outlined,
                          color: failed
                              ? theme.colorScheme.error
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                    if (!loading) ...[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: () => unawaited(runtime.reload()),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: Text(s.text('重新加载', 'Reload')),
                      ),
                    ],
                  ],
                ),
              ),
            ),
              );
            },
          ),
        );
      },
    );
  }
}
