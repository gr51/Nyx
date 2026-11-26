// 组合插件工坊标题、安装操作、搜索栏与列表，忙碌时阻止重复导入。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';

class PluginRegistryScaffold extends StatelessWidget {
  const PluginRegistryScaffold({
    super.key,
    required this.onImport,
    this.onDiagnoseExtension,
    required this.searchField,
    required this.body,
    this.busy = false,
    this.error,
    required this.onDismissError,
    required this.onRetry,
  });
  final VoidCallback onImport;
  final VoidCallback? onDiagnoseExtension;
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
            child: Semantics(
              liveRegion: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(error!),
                  Wrap(
                    alignment: WrapAlignment.end,
                    children: [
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
                ],
              ),
            ),
          ),
        Expanded(child: body),
      ],
    ),
  );
}
