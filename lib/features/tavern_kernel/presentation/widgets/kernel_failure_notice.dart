// 仅在当前会话内核启动失败时显示恢复入口，正常启动和暂停不占用聊天空间。
import 'package:material_ui/material_ui.dart';

import '../view_models/kernel_diagnostics_view_model.dart';
import '../view_models/kernel_session_host_controller.dart';

final class KernelFailureNotice extends StatelessWidget {
  const KernelFailureNotice({super.key, required this.model});

  final KernelDiagnosticsViewModel model;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      if (model.state != KernelSessionHostState.failed) {
        return const SizedBox.shrink();
      }
      return Padding(
        padding: const EdgeInsets.only(left: 12, right: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '兼容内核启动失败',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
            TextButton(
              onPressed: model.canRetry ? model.retry : null,
              child: const Text('重试'),
            ),
          ],
        ),
      );
    },
  );
}
