// 渲染阅读外观示例，预览背景、气泡、排版与高亮颜色效果。
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/galgame_dialogue_box.dart';
import 'package:nyx/core/widgets/galgame_scene.dart';

import 'appearance_backdrop.dart';

class AppearancePreview extends StatelessWidget {
  const AppearancePreview({
    super.key,
    this.bubbleRadius,
    this.bubbleBlur,
    this.transparentCard,
    this.lineHeight,
    this.quoteColor,
    this.actionColor,
  });

  final double? bubbleRadius;
  final double? bubbleBlur;
  final bool? transparentCard;
  final double? lineHeight;
  final Color? quoteColor;
  final Color? actionColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final style = theme.textTheme.bodyMedium?.copyWith(
      fontSize: nyx.readingSize,
      height: lineHeight ?? nyx.lineHeight ?? 1.68,
      fontFamily: nyx.readingFontFamily,
    );
    final sample = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        Text(
          '星芒在观测窗上微微闪烁。',
          style: style?.copyWith(
            color: actionColor ?? nyx.emColor,
            fontStyle: FontStyle.italic,
          ),
        ),
        Text(
          '“这里的排版、圆角与配色都是实时同步的。”',
          style: style?.copyWith(color: quoteColor ?? nyx.quoteColor),
        ),
        if (transparentCard case final transparent?)
          DecoratedBox(
            decoration: BoxDecoration(
              color: transparent ? null : nyx.surfaceAlt,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text('网页卡片示例', style: theme.textTheme.labelSmall),
            ),
          ),
      ],
    );
    final radius = bubbleRadius ?? nyx.bubbleRadius;
    final blur = bubbleBlur ?? nyx.bubbleBlur;
    final layout = nyx.layoutMode;
    return Card.outlined(
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(
            child: layout == NyxLayoutMode.galgame
                ? const GalgameScene(
                    backdrop: AppearanceBackdrop(
                      fallback: GalgameSceneBackground(),
                    ),
                  )
                : const AppearanceBackdrop(),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: switch (layout) {
              NyxLayoutMode.bubble => ClipRRect(
                borderRadius: BorderRadius.circular(radius),
                child: BackdropFilter(
                  enabled: blur > 0,
                  filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: nyx.bubbleAi.withValues(
                        alpha: blur > 0 ? 0.82 : 0.94,
                      ),
                      borderRadius: BorderRadius.circular(radius),
                      border: Border.all(
                        color: nyx.border.withValues(alpha: 0.85),
                        width: 0.8,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: sample,
                    ),
                  ),
                ),
              ),
              NyxLayoutMode.novel => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: [
                  Text(
                    '星野 · 零',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: nyx.muted,
                    ),
                  ),
                  sample,
                ],
              ),
              NyxLayoutMode.galgame => Padding(
                padding: const EdgeInsets.only(top: 24),
                child: GalgameDialogueBox(
                  speaker: '星野 · 零',
                  dialogue: sample,
                  blur: bubbleBlur ?? nyx.blurSigma,
                  minHeight: 0,
                ),
              ),
            },
          ),
        ],
      ),
    );
  }
}
