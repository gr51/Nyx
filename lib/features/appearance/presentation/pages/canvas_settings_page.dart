// 组装工坊全局画布设置，通过调用方保存并仅在失败时提供重试。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';

import '../../domain/models/appearance_defaults.dart';
import '../widgets/canvas_settings_controls.dart';

class CanvasSettingsPage extends StatelessWidget {
  const CanvasSettingsPage({
    super.key,
    required this.onBackgroundChanged,
    required this.onDimChanged,
    required this.onBlurChanged,
    this.error,
    this.onRetry,
  });
  final ValueChanged<AppearanceBackground> onBackgroundChanged;
  final ValueChanged<double> onDimChanged;
  final ValueChanged<double> onBlurChanged;
  final String? error;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => NyxPageScaffold(
    title: '画布与背景',
    actions: [
      IconButton(
        tooltip: '材质降级说明',
        icon: const Icon(Icons.info_outline),
        onPressed: () => showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('低性能材质降级'),
            content: const Text(
              '可在工坊“气泡与排版”中开启，跳过输入区玻璃模糊；'
              '当前会话可在“会话外观”中单独覆盖。背景模糊仍由本页滑块设置。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('知道了'),
              ),
            ],
          ),
        ),
      ),
    ],
    body: CanvasSettingsControls(
      onBackgroundChanged: onBackgroundChanged,
      onDimChanged: onDimChanged,
      onBlurChanged: onBlurChanged,
      error: error,
      onRetry: onRetry,
    ),
  );
}
