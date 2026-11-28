// 展示当前会话内核的真实状态和能力，在可恢复失败时提供重试入口。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../view_models/kernel_diagnostics_view_model.dart';
import '../view_models/kernel_session_host_controller.dart';

final class KernelDiagnosisPage extends StatelessWidget {
  const KernelDiagnosisPage({super.key, this.model});

  final KernelDiagnosticsViewModel? model;

  @override
  Widget build(BuildContext context) {
    final diagnostics = model;
    return diagnostics == null
        ? _page(context)
        : ListenableBuilder(
            listenable: diagnostics,
            builder: (context, _) => _page(context),
          );
  }

  Widget _page(BuildContext context) {
    final theme = Theme.of(context);
    final diagnostics = model;
    final state = diagnostics?.state ?? KernelSessionHostState.detached;
    final features = diagnostics?.features ?? const <String>{};
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value:
          (theme.brightness == Brightness.dark
                  ? SystemUiOverlayStyle.light
                  : SystemUiOverlayStyle.dark)
              .copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
              ),
      child: Scaffold(
        appBar: AppBar(title: const Text('内核诊断')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                state == KernelSessionHostState.failed
                    ? Icons.error_outline
                    : Icons.memory_outlined,
                color: state == KernelSessionHostState.failed
                    ? theme.colorScheme.error
                    : theme.colorScheme.onSurfaceVariant,
              ),
              title: Text(_stateLabel(state)),
              subtitle: switch (state) {
                KernelSessionHostState.detached ||
                KernelSessionHostState.closed => const Text(
                  '未挂载独立后台内核。卡片脚本在聊天内按需运行。',
                ),
                KernelSessionHostState.suspended => const Text('返回对话后恢复。'),
                KernelSessionHostState.failed => const Text('内核无法启动，普通聊天不受影响。'),
                _ => null,
              },
              trailing: diagnostics?.canRetry == true
                  ? TextButton(
                      onPressed: diagnostics!.retry,
                      child: const Text('重试'),
                    )
                  : null,
            ),
            if (state == KernelSessionHostState.active) ...[
              const SizedBox(height: 16),
              Semantics(
                header: true,
                child: Text('当前能力', style: theme.textTheme.titleSmall),
              ),
              const SizedBox(height: 8),
              for (final entry in _featureLabels.entries)
                if (features.contains(entry.key))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(entry.value),
                    leading: const Icon(Icons.check),
                  ),
            ],
          ],
        ),
      ),
    );
  }
}

String _stateLabel(KernelSessionHostState state) => switch (state) {
  KernelSessionHostState.detached => '尚未启动',
  KernelSessionHostState.starting => '启动中',
  KernelSessionHostState.active => '运行中',
  KernelSessionHostState.suspended => '已暂停',
  KernelSessionHostState.failed => '启动失败',
  KernelSessionHostState.closed => '已关闭',
};

const _featureLabels = {
  'state.v1': '会话状态',
  'resources.read.v1': '读取会话资源',
  'macros.read.v1': '只读宏',
  'slash.read.v1': '只读命令',
  'helper.version.v1': '兼容版本',
  'chat.read.v1': '读取消息',
  'vars.v1': '变量',
  'events.v1': '事件',
};
