// 组装工坊气泡与排版页面，并为阅读模式提供标准触区与选择语义。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../widgets/appearance_controls.dart';
import '../widgets/appearance_page_body.dart';
import '../widgets/appearance_preview.dart';
import '../widgets/bubble_layout_controls.dart' show ComposerAppearanceControls;
import '../widgets/bubble_style_controls.dart';
import '../widgets/reading_layout_selector.dart';

class BubbleLayoutPage extends StatelessWidget {
  const BubbleLayoutPage({super.key, required this.appearance});
  final NyxAppearanceController appearance;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return NyxPageScaffold(
      title: s.text('气泡与排版', 'Bubbles & Layout'),
      body: ListenableBuilder(
        listenable: Listenable.merge([appearance, appearance.failure]),
        builder: (context, child) => AppearanceStickyPreviewLayout(
          preview: const AppearancePreview(),
          children: [
            if (appearance.failure.value != null)
              AppearanceErrorBanner(
                message: s.text('外观设置未能保存，请重试', 'Failed to save appearance settings. Please retry'),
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
      ),
    );
  }
}
