// 为模型与路由成员多选提供全屏容器、固定搜索和独立确认操作。
import 'package:material_ui/material_ui.dart';

class ModelPickerScaffold extends StatelessWidget {
  const ModelPickerScaffold({
    super.key,
    required this.title,
    required this.search,
    required this.body,
    required this.selectedCount,
    required this.onCancel,
    required this.onConfirm,
    this.confirmLabel,
  });

  final String title;
  final Widget search;
  final Widget body;
  final int selectedCount;
  final VoidCallback onCancel;
  final VoidCallback? onConfirm;
  final String? confirmLabel;

  @override
  Widget build(BuildContext context) => Dialog.fullscreen(
    child: Scaffold(
      appBar: AppBar(
        leading: IconButton(
          key: const Key('model-picker-close'),
          tooltip: '取消选择',
          onPressed: onCancel,
          icon: const Icon(Icons.close_rounded),
        ),
        title: Text(title),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: search,
            ),
            Expanded(child: body),
          ],
        ),
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(height: 1),
          SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(20, 10, 20, 12),
            child: FilledButton(
              key: const Key('model-picker-confirm'),
              onPressed: onConfirm,
              child: Text(confirmLabel ?? '添加（$selectedCount）'),
            ),
          ),
        ],
      ),
    ),
  );
}
