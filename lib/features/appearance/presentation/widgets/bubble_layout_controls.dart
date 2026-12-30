// 组装工坊气泡预览及受控设置，保存由应用级外观控制器串行处理。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';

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
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([appearance, appearance.failure]),
      builder: (context, child) => AppearanceStickyPreviewLayout(
        preview: const AppearancePreview(),
        children: [
          if (appearance.failure.value != null)
            AppearanceErrorBanner(
              message: s.text(
                '外观设置未能保存，请重试',
                'Failed to save appearance settings. Please retry',
              ),
              onRetry: appearance.retrySave,
            ),
          AppearanceControlPanel(
            children: [
              AppearanceSectionHeading(
                s.text('阅读排版', 'Reading Layout'),
                trailing: AppearanceResetButton(
                  tooltip: s.text('重置阅读排版', 'Reset reading layout'),
                  onPressed: appearance.hasCustomBubbleLayout
                      ? appearance.resetBubbleLayout
                      : null,
                ),
              ),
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
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        AppearanceSectionHeading(s.text('输入区样式', 'Composer Style')),
        NyxSegmentedControl<ComposerStyle>(
          segments: [
            NyxSegment(
              value: ComposerStyle.floating,
              label: s.text('悬浮胶囊', 'Floating Pill'),
            ),
            NyxSegment(
              value: ComposerStyle.standard,
              label: s.text('常规贴底', 'Docked'),
            ),
            NyxSegment(
              value: ComposerStyle.toolbar,
              label: s.text('独立工具带', 'Toolbar'),
            ),
          ],
          selected: composerStyle,
          onChanged: onComposerStyleChanged,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(s.text('输入区毛玻璃模糊', 'Composer Blur Effect')),
          subtitle: Text(
            s.text('关闭后在低配设备上更流畅', 'Turn off for smoother performance on lower-end devices'),
          ),
          value: !glassDegradeOnLowPerf,
          onChanged: onGlassDegradeChanged == null
              ? null
              : (enabled) => onGlassDegradeChanged!(!enabled),
        ),
      ],
    );
  }
}
