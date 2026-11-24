// 渲染阅读外观示例，预览背景、气泡、排版与高亮颜色效果。
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/stories/presentation/widgets/galgame_dialogue_box.dart';
import 'package:nyx/features/stories/presentation/widgets/galgame_scene.dart';

import 'preview_background.dart';

class AppearancePreview extends StatelessWidget {
  const AppearancePreview({
    super.key,
    this.background = PreviewBackground.plain,
    this.backgroundDim = 0,
    this.backgroundBlur = 0,
    this.bubbleRadius = 18,
    this.bubbleBlur = 14,
    this.transparentCard,
    this.lineHeight = 1.68,
    this.quoteColor,
    this.actionColor,
  });

  final PreviewBackground background;
  final double backgroundDim;
  final double backgroundBlur;
  final double bubbleRadius;
  final double bubbleBlur;
  final bool? transparentCard;
  final double lineHeight;
  final Color? quoteColor;
  final Color? actionColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final style = theme.textTheme.bodyMedium?.copyWith(
      fontSize: nyx.readingSize,
      height: lineHeight,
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
    final layout = nyx.layoutMode;
    return Card.outlined(
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(
            child:
                layout == NyxLayoutMode.galgame &&
                    background == PreviewBackground.plain &&
                    backgroundDim == 0
                ? const GalgameScene()
                : PreviewBackdrop(
                    baseColor: nyx.bg,
                    background: background,
                    dim: backgroundDim,
                    blur: backgroundBlur,
                  ),
          ),
          if (layout == NyxLayoutMode.novel &&
              (background != PreviewBackground.plain || backgroundDim > 0))
            Positioned.fill(
              child: ColoredBox(color: nyx.bg.withValues(alpha: 0.84)),
            ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: switch (layout) {
              NyxLayoutMode.bubble => ClipRRect(
                borderRadius: BorderRadius.circular(bubbleRadius),
                child: BackdropFilter(
                  enabled: bubbleBlur > 0,
                  filter: ImageFilter.blur(
                    sigmaX: bubbleBlur,
                    sigmaY: bubbleBlur,
                  ),
                  child: ColoredBox(
                    color: nyx.bubbleAi.withValues(alpha: 0.94),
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
                  blur: bubbleBlur,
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
