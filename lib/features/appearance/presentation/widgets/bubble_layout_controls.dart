// 组装工坊气泡预览及受控设置，保存由应用级外观控制器串行处理。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';

import '../../domain/models/appearance_defaults.dart';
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
          AppearanceErrorBanner(
            message: '外观设置未能保存，请重试',
            onRetry: appearance.retrySave,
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
        AppearanceControlPanel(
          children: [
            ComposerAppearanceControls(
              composerStyle: appearance.composerStyle,
              glassDegradeOnLowPerf: appearance.glassDegradeOnLowPerf,
              onComposerStyleChanged: appearance.setComposerStyle,
              onGlassDegradeChanged: appearance.setGlassDegradeOnLowPerf,
            ),
          ],
        ),
      ],
    ),
  );
}

/// 工坊与会话共用的输入区外观控件，只回传用户明确选择。
class ComposerAppearanceControls extends StatelessWidget {
  const ComposerAppearanceControls({
    super.key,
    required this.composerStyle,
    required this.glassDegradeOnLowPerf,
    this.onComposerStyleChanged,
    this.onGlassDegradeChanged,
  });

  final ComposerStyle composerStyle;
  final bool glassDegradeOnLowPerf;
  final ValueChanged<ComposerStyle>? onComposerStyleChanged;
  final ValueChanged<bool>? onGlassDegradeChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      const AppearanceSectionHeading('输入区样式'),
      LayoutBuilder(
        builder: (context, constraints) {
          final vertical =
              constraints.maxWidth <
              3 * (MediaQuery.textScalerOf(context).scale(14) * 5 + 32);
          return SegmentedButton<ComposerStyle>(
            direction: vertical ? Axis.vertical : Axis.horizontal,
            expandedInsets: vertical ? null : EdgeInsets.zero,
            showSelectedIcon: false,
            style: const ButtonStyle(
              visualDensity: VisualDensity.standard,
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            segments: const [
              ButtonSegment(value: ComposerStyle.floating, label: Text('悬浮胶囊')),
              ButtonSegment(value: ComposerStyle.standard, label: Text('常规贴底')),
              ButtonSegment(value: ComposerStyle.toolbar, label: Text('独立工具带')),
            ],
            selected: {composerStyle},
            onSelectionChanged: onComposerStyleChanged == null
                ? null
                : (selection) => onComposerStyleChanged!(selection.single),
          );
        },
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('关闭输入区模糊'),
        subtitle: const Text('低配设备上更流畅'),
        value: glassDegradeOnLowPerf,
        onChanged: onGlassDegradeChanged,
      ),
    ],
  );
}
