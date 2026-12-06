// 将聊天面挂载到会话执行实例，并为真实加载、失败和未就绪状态提供恢复入口。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/local_plugin_runtime.dart';

class PluginRuntimePanel extends StatelessWidget {
  const PluginRuntimePanel({
    super.key,
    required this.runtime,
    this.height = 120,
  });

  final LocalPluginRuntime runtime;
  final double height;

  @override
  Widget build(BuildContext context) {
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
        final panelHeight = height.clamp(64, 320).toDouble();
        if (params != null && state == PluginRuntimeState.ready) {
          return SizedBox(
            height: panelHeight,
            child: AndroidView(
              key: ObjectKey(runtime),
              viewType: localPluginViewType,
              creationParams: params,
              creationParamsCodec: localPluginCreationParamsCodec,
            ),
          );
        }
        final theme = Theme.of(context);
        final loading = state == PluginRuntimeState.loading;
        final failed = state == PluginRuntimeState.failed;
        final message = loading
            ? '正在加载插件'
            : failed
            ? '插件未能运行'
            : '插件界面尚未就绪';
        return Semantics(
          liveRegion: true,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: panelHeight),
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
                        label: const Text('重新加载'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
