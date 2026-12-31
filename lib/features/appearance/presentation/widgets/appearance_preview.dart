// 渲染阅读外观示例，预览背景、气泡、排版与高亮颜色效果。
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/galgame_dialogue_box.dart';
import 'package:nyx/core/widgets/galgame_scene.dart';

import '../../domain/models/appearance_defaults.dart';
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
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final style = theme.textTheme.bodyMedium?.copyWith(
      fontSize: nyx.readingSize,
      height: lineHeight ?? nyx.lineHeight ?? 1.68,
      fontFamily: nyx.readingFontFamily,
    );
    final userSpeaker = s.text('你', 'You');
    final userAvatar = s.text('你', 'Y');
    final aiSpeaker = s.text('星野 · 零', 'Hoshino · Zero');
    final aiAvatar = s.text('零', 'Z');
    final userLine = s.text('今晚月色真好。', 'The moonlight is lovely tonight.');
    final sample = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        Text(
          s.text(
            '星芒在观测窗上微微闪烁。',
            'Starlight flickers softly across the observation window.',
          ),
          style: style?.copyWith(
            color: actionColor ?? nyx.emColor,
            fontStyle: FontStyle.italic,
          ),
        ),
        Text(
          s.text(
            '“这里的排版、圆角与配色都是实时同步的。”',
            '"Layout, corners, and colors update here in real time."',
          ),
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
              child: Text(
                s.text('网页卡片示例', 'Web Card Sample'),
                style: theme.textTheme.labelSmall,
              ),
            ),
          ),
      ],
    );
    final radius = bubbleRadius ?? nyx.bubbleRadius;
    final blur = bubbleBlur ?? nyx.bubbleBlur;
    final layout = nyx.layoutMode;
    final layoutBadge = switch (layout) {
      NyxLayoutMode.bubble => s.text('气泡', 'BUBBLE'),
      NyxLayoutMode.novel => s.text('小说', 'NOVEL'),
      NyxLayoutMode.galgame => s.text('视觉小说', 'VN'),
    };
    return Material(
      color: nyx.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: nyx.border.withValues(alpha: 0.78),
          width: 0.9,
        ),
      ),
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
          Positioned(
            top: 8,
            right: 10,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: nyx.surface.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: nyx.border.withValues(alpha: 0.7),
                    width: 0.6,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 5,
                  children: [
                    Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        color: nyx.accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    Text(
                      layoutBadge,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: nyx.text,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: switch (layout) {
              NyxLayoutMode.bubble => LayoutBuilder(
                builder: (context, constraints) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 24),
                    _PreviewBubbleRow(
                      isUser: true,
                      speaker: userSpeaker,
                      avatarLabel: userAvatar,
                      maxWidth: constraints.maxWidth,
                      radius: radius,
                      blur: blur,
                      nyx: nyx,
                      body: Text(
                        userLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style?.copyWith(color: nyx.bubbleUserText),
                      ),
                    ),
                    SizedBox(height: nyx.messageSpacing),
                    _PreviewBubbleRow(
                      isUser: false,
                      speaker: aiSpeaker,
                      avatarLabel: aiAvatar,
                      maxWidth: constraints.maxWidth,
                      radius: radius,
                      blur: blur,
                      nyx: nyx,
                      body: sample,
                    ),
                  ],
                ),
              ),
              NyxLayoutMode.novel => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: nyx.surfaceAlt.withValues(alpha: 0.52),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: nyx.border.withValues(alpha: 0.65),
                        width: 0.7,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 3,
                        children: [
                          if (nyx.showName)
                            Text(
                              userSpeaker,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: nyx.muted,
                              ),
                            ),
                          Text(
                            userLine,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: style?.copyWith(color: nyx.text),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(height: nyx.messageSpacing),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      if (nyx.showName)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 6,
                          children: [
                            Container(
                              width: 2.5,
                              height: 11,
                              decoration: BoxDecoration(
                                color: nyx.accent.withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            Text(
                              aiSpeaker,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: nyx.muted,
                              ),
                            ),
                          ],
                        ),
                      sample,
                    ],
                  ),
                ],
              ),
              NyxLayoutMode.galgame => Padding(
                padding: const EdgeInsets.only(top: 20),
                child: GalgameDialogueBox(
                  speaker: nyx.showName ? aiSpeaker : '',
                  speakerAvatar: nyx.showAvatar
                      ? _PreviewAvatar(
                          label: aiAvatar,
                          isUser: false,
                          nyx: nyx,
                          size: 22,
                        )
                      : null,
                  dialogue: sample,
                  blur: bubbleBlur ?? (nyx.bubbleBlur > 0 ? nyx.bubbleBlur : nyx.blurSigma),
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

class _PreviewBubbleRow extends StatelessWidget {
  const _PreviewBubbleRow({
    required this.isUser,
    required this.speaker,
    required this.avatarLabel,
    required this.maxWidth,
    required this.radius,
    required this.blur,
    required this.nyx,
    required this.body,
  });

  final bool isUser;
  final String speaker;
  final String avatarLabel;
  final double maxWidth;
  final double radius;
  final double blur;
  final NyxTheme nyx;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = nyx.brightness == Brightness.dark;
    final atEnd = switch (nyx.bubbleAlignment) {
      BubbleAlignment.bySpeaker => isUser,
      BubbleAlignment.start => false,
      BubbleAlignment.end => true,
    };
    final tailCorner = Radius.circular(math.min(radius, 6.0));
    final roundCorner = Radius.circular(radius);
    final bubbleRadius = BorderRadiusDirectional.only(
      topStart: atEnd ? roundCorner : tailCorner,
      topEnd: atEnd ? tailCorner : roundCorner,
      bottomStart: roundCorner,
      bottomEnd: roundCorner,
    );
    final bubbleBox = DecoratedBox(
      decoration: BoxDecoration(
        color: (isUser ? nyx.bubbleUser : nyx.bubbleAi).withValues(
          alpha: blur > 0
              ? (0.86 - (blur / 24) * 0.28).clamp(0.56, 0.86)
              : 0.96,
        ),
        borderRadius: bubbleRadius,
        border: Border.all(
          color: isUser
              ? nyx.bubbleUser.withValues(alpha: 0.16)
              : nyx.border.withValues(alpha: isDark ? 0.45 : 0.85),
          width: 0.8,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        child: body,
      ),
    );
    final bubbleSurface = blur > 0
        ? ClipRRect(
            borderRadius: bubbleRadius,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
              child: bubbleBox,
            ),
          )
        : bubbleBox;
    final avatar = _PreviewAvatar(
      label: avatarLabel,
      isUser: isUser,
      nyx: nyx,
      size: 28,
    );
    final clampedMaxWidth = nyx.bubbleMaxWidth >= maxBubbleMaxWidth
        ? maxWidth
        : math.min(
            nyx.bubbleMaxWidth + (nyx.showAvatar ? 36 : 0),
            maxWidth,
          );

    return Align(
      alignment: atEnd
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: clampedMaxWidth),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: nyx.showAvatar ? 8 : 0,
          children: [
            if (nyx.showAvatar && !atEnd)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: avatar,
              ),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment:
                    atEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  if (nyx.showName)
                    Text(
                      speaker,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: nyx.muted,
                      ),
                    ),
                  bubbleSurface,
                ],
              ),
            ),
            if (nyx.showAvatar && atEnd)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: avatar,
              ),
          ],
        ),
      ),
    );
  }
}

class _PreviewAvatar extends StatelessWidget {
  const _PreviewAvatar({
    required this.label,
    required this.isUser,
    required this.nyx,
    required this.size,
  });

  final String label;
  final bool isUser;
  final NyxTheme nyx;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: isUser
          ? nyx.accent.withValues(alpha: 0.16)
          : nyx.surfaceAlt,
      shape: BoxShape.circle,
      border: Border.all(
        color: isUser
            ? nyx.accent.withValues(alpha: 0.35)
            : nyx.border.withValues(alpha: 0.8),
        width: 0.8,
      ),
    ),
    alignment: Alignment.center,
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: isUser ? nyx.accent : nyx.text,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
