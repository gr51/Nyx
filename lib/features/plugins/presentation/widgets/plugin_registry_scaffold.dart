// 组合插件工坊标题、安装操作、搜索栏与列表，忙碌时阻止重复导入。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';

class PluginRegistryScaffold extends StatelessWidget {
  const PluginRegistryScaffold({
    super.key,
    required this.onImport,
    this.onDiagnoseExtension,
    this.onOpenCompatRuntime,
    this.onOpenMatrix,
    required this.searchField,
    required this.body,
    this.busy = false,
    this.error,
    required this.onDismissError,
    required this.onRetry,
  });
  final VoidCallback onImport;
  final VoidCallback? onDiagnoseExtension;
  final VoidCallback? onOpenCompatRuntime;
  final VoidCallback? onOpenMatrix;
  final Widget searchField;
  final Widget body;
  final bool busy;
  final String? error;
  final VoidCallback onDismissError;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => NyxPageScaffold(
    title: '插件 (.tpg)',
    actions: [
      if (onOpenCompatRuntime != null)
        IconButton(
          tooltip: 'ST 兼容运行时',
          onPressed: busy ? null : onOpenCompatRuntime,
          icon: const Icon(Icons.public_rounded),
        ),
      if (onOpenMatrix != null)
        IconButton(
          tooltip: '兼容矩阵',
          onPressed: busy ? null : onOpenMatrix,
          icon: const Icon(Icons.verified_outlined),
        ),
      if (onDiagnoseExtension != null)
        IconButton(
          tooltip: '检查 ST 扩展',
          onPressed: busy ? null : onDiagnoseExtension,
          icon: const Icon(Icons.fact_check_outlined),
        ),
      TextButton(
        onPressed: busy ? null : onImport,
        child: const Text('安装 .tpg'),
      ),
    ],
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: searchField,
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: NyxNoticeBanner(
              message: error!,
              actions: [
                TextButton(
                  onPressed: busy ? null : onRetry,
                  child: const Text('重试'),
                ),
                TextButton(
                  onPressed: onDismissError,
                  child: const Text('关闭提示'),
                ),
              ],
            ),
          ),
        Expanded(child: body),
      ],
    ),
  );
}
