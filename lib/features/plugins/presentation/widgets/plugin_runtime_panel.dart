// 在有限高度的可见聊天局部区域承载插件，离开前台或移除面板时撤销运行实例。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/platform/local_plugin_runtime.dart';

/// 主线应在折叠、路由被覆盖、切会话或停用时移除此组件，不要用 Offstage 保活。
class PluginRuntimePanel extends StatelessWidget {
  const PluginRuntimePanel({
    super.key,
    required this.runtime,
    this.height = 120,
  });
  final LocalPluginRuntime runtime;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height.clamp(64, 320).toDouble(),
    child: _Panel(key: ObjectKey(runtime), runtime: runtime),
  );
}

class _Panel extends StatefulWidget {
  const _Panel({super.key, required this.runtime});
  final LocalPluginRuntime runtime;
  @override
  State<_Panel> createState() => _PanelState();
}

class _PanelState extends State<_Panel> with WidgetsBindingObserver {
  int generation = 0;
  late bool foreground;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    foreground =
        binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final next = state == AppLifecycleState.resumed;
    if (foreground == next) return;
    if (!next) {
      generation++;
      widget.runtime.detach();
    }
    setState(() => foreground = next);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.runtime.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final runtime = widget.runtime;
    final version = generation;
    if (!foreground) return const SizedBox.shrink();
    return ValueListenableBuilder<PluginRuntimeState>(
      valueListenable: runtime.state,
      builder: (context, state, _) {
        if (state == PluginRuntimeState.disposed) {
          return const SizedBox.shrink();
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            AndroidView(
              key: ValueKey(version),
              viewType: localPluginViewType,
              creationParams: localPluginCreationParams,
              creationParamsCodec: localPluginCreationParamsCodec,
              onPlatformViewCreated: (id) async {
                if (!mounted || generation != version || !foreground) return;
                try {
                  await runtime.attach(id);
                } on StateError {
                  runtime.reportViewFailure();
                }
              },
            ),
            if (state == PluginRuntimeState.failed)
              ColoredBox(
                color: Theme.of(context).colorScheme.surface,
                child: Center(
                  child: TextButton(
                    onPressed: () => unawaited(runtime.reload()),
                    child: const Text('插件未能运行，重试'),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
