// 组装工坊全局画布设置，通过调用方保存并仅在失败时提供重试。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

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
    title: NyxStrings.tr(context, '画布与背景', 'Canvas & Background'),
    body: CanvasSettingsControls(
      onBackgroundChanged: onBackgroundChanged,
      onDimChanged: onDimChanged,
      onBlurChanged: onBlurChanged,
      error: error,
      onRetry: onRetry,
    ),
  );
}
