// 展示原生卡蓝图校验诊断，诊断内容与当前功能所有者的加载代次绑定。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';

Future<void> showNativeCardDiagnostics(
  BuildContext context,
  List<NyxCardNativeDiagnostic> diagnostics,
) {
  if (diagnostics.isEmpty || !context.mounted) return Future.value();
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('NyxCard 诊断'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final diagnostic in diagnostics)
              ListTile(
                dense: true,
                leading: Text(
                  switch (diagnostic.severity) {
                    NyxCardDiagnosticSeverity.error => '错误',
                    NyxCardDiagnosticSeverity.warning => '警告',
                    NyxCardDiagnosticSeverity.info => '提示',
                  },
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: switch (diagnostic.severity) {
                      NyxCardDiagnosticSeverity.error =>
                        Theme.of(context).colorScheme.error,
                      NyxCardDiagnosticSeverity.warning =>
                        Theme.of(context).colorScheme.tertiary,
                      NyxCardDiagnosticSeverity.info =>
                        Theme.of(context).colorScheme.primary,
                    },
                  ),
                ),
                title: Text(diagnostic.message),
                subtitle: Text(diagnostic.path),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}
