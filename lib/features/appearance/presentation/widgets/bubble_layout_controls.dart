// 组装工坊气泡预览及受控设置，保存由应用级外观控制器串行处理。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';

import 'appearance_controls.dart';
import 'appearance_page_body.dart';
import 'appearance_preview.dart';
import 'bubble_style_controls.dart';
import 'reading_layout_selector.dart';

class BubbleLayoutControls extends StatelessWidget {
  const BubbleLayoutControls({super.key, required this.appearance});
  final NyxAppearanceController appearance;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([appearance, appearance.failure]),
    builder: (context, child) => AppearancePageBody(
      children: [
        const AppearancePreview(),
        if (appearance.failure.value != null)
          ListTile(
            title: const Text('外观设置未能保存，请重试'),
            trailing: TextButton(
              onPressed: appearance.retrySave,
              child: const Text('重试'),
            ),
          ),
        AppearanceControlPanel(
          children: [
            const AppearanceSectionHeading('阅读排版'),
            ReadingLayoutSelector(onChanged: appearance.setLayout),
            BubbleStyleControls(
              onRadiusChanged: appearance.setBubbleRadius,
              onBlurChanged: appearance.setBubbleBlur,
              onMaxWidthChanged: appearance.setBubbleMaxWidth,
              onSpacingChanged: appearance.setMessageSpacing,
              onAlignmentChanged: appearance.setBubbleAlignment,
              onShowAvatarChanged: appearance.setShowAvatar,
              onShowNameChanged: appearance.setShowName,
            ),
          ],
        ),
      ],
    ),
  );
}
