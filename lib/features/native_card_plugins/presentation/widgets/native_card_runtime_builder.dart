// 订阅原生卡插件运行时的变更流并重建面板，统一展示配置错误与写入失败。
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../domain/services/native_card_plugin_runtime.dart';

final class NativeCardRuntimeBuilder<C extends Object> extends StatefulWidget {
  const NativeCardRuntimeBuilder({
    super.key,
    required this.runtime,
    required this.builder,
  });

  final NativeCardPluginRuntime<C> runtime;
  final Widget Function(BuildContext context, C config) builder;

  @override
  State<NativeCardRuntimeBuilder<C>> createState() => _NativeCardRuntimeBuilderState<C>();
}

class _NativeCardRuntimeBuilderState<C extends Object>
    extends State<NativeCardRuntimeBuilder<C>> {
  StreamSubscription<void>? _subscription;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(covariant NativeCardRuntimeBuilder<C> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.runtime, widget.runtime)) {
      unawaited(_subscription?.cancel());
      _listen();
    }
  }

  void _listen() {
    _subscription = widget.runtime.changes.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final runtime = widget.runtime;
    final theme = Theme.of(context);
    final config = runtime.config;
    if (config == null) {
      final error = runtime.configError;
      if (error == null) return const SizedBox.shrink();
      return Text(
        '卡片配置无效：$error',
        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
      );
    }
    final failure = runtime.failure;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        widget.builder(context, config),
        if (failure != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                failure,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
              ),
            ),
          ),
      ],
    );
  }
}

/// 用户动作统一入口：失败已记录在运行时并显示于面板，这里只吞掉异常。
Future<void> runNativeCardAction(Future<void> Function() action) async {
  try {
    await action();
  } on Object {
    // 失败原因由 NativeCardRuntimeBuilder 展示。
  }
}
