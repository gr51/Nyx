// 组装工坊气泡与排版页面，并为阅读模式提供标准触区与选择语义。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_appearance_controller.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';

import '../widgets/appearance_controls.dart';
import '../widgets/appearance_page_body.dart';
import '../widgets/appearance_preview.dart';
import '../widgets/bubble_layout_controls.dart' show ComposerAppearanceControls;
import '../widgets/bubble_style_controls.dart';

class BubbleLayoutPage extends StatelessWidget {
  const BubbleLayoutPage({super.key, required this.appearance});
  final NyxAppearanceController appearance;

  @override
  Widget build(BuildContext context) => NyxPageScaffold(
    title: '气泡与排版',
    body: ListenableBuilder(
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
              _ReadingLayoutControl(onChanged: appearance.setLayout),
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

class _ReadingLayoutControl extends StatelessWidget {
  const _ReadingLayoutControl({required this.onChanged});

  final ValueChanged<NyxLayoutMode> onChanged;

  @override
  Widget build(BuildContext context) {
    const fontSize = 12.0;
    const horizontalPadding = 8.0;
    final textSize = MediaQuery.textScalerOf(context).scale(fontSize);
    return LayoutBuilder(
      builder: (context, constraints) {
        final vertical =
            constraints.maxWidth < 3 * (6 * textSize + 2 * horizontalPadding);
        return SegmentedButton<NyxLayoutMode>(
          direction: vertical ? Axis.vertical : Axis.horizontal,
          expandedInsets: vertical ? null : EdgeInsets.zero,
          showSelectedIcon: false,
          style: const ButtonStyle(
            textStyle: WidgetStatePropertyAll(TextStyle(fontSize: fontSize)),
            padding: WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: horizontalPadding),
            ),
            visualDensity: VisualDensity.standard,
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
          segments: const [
            ButtonSegment(value: NyxLayoutMode.bubble, label: Text('气泡模式')),
            ButtonSegment(value: NyxLayoutMode.novel, label: Text('小说模式')),
            ButtonSegment(value: NyxLayoutMode.galgame, label: Text('视觉小说模式')),
          ],
          selected: {context.nyx.layoutMode},
          onSelectionChanged: (selection) => onChanged(selection.single),
        );
      },
    );
  }
}
