// 封装视觉小说模式的说话人标签、台词面板及动作区外观。
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/theme/nyx_theme_tokens.dart';

/// The speaker tab and frosted panel used by the stage and its local preview.
class GalgameDialogueBox extends StatelessWidget {
  const GalgameDialogueBox({
    super.key,
    required this.speaker,
    required this.dialogue,
    this.speakerAvatar,
    this.actions = const [],
    this.footer,
    this.blur,
    this.minHeight = 132,
  });

  final String speaker;
  final Widget dialogue;
  final Widget? speakerAvatar;
  final List<Widget> actions;
  final Widget? footer;
  final double? blur;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = NyxSurfaceTokens.of(theme);
    final sigma = blur ?? nyx.blurSigma;
    const corners = BorderRadius.only(
      topRight: Radius.circular(16),
      bottomLeft: Radius.circular(16),
      bottomRight: Radius.circular(16),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.end,
          spacing: 6,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: nyx.accent,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(10),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                child: Text(
                  speaker,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: nyx.accentText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            if (actions.isNotEmpty)
              Wrap(alignment: WrapAlignment.end, spacing: 4, children: actions),
          ],
        ),
        RepaintBoundary(
          child: ClipRRect(
            borderRadius: corners,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
              enabled: sigma > 0,
              child: Container(
                constraints: BoxConstraints(minHeight: minHeight),
                decoration: BoxDecoration(
                  color: nyx.surface.withValues(alpha: sigma > 0 ? 0.84 : 0.94),
                  border: Border.all(
                    color: nyx.border.withValues(alpha: 0.78),
                    width: 0.85,
                  ),
                  borderRadius: corners,
                ),
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    if (speakerAvatar case final avatar?)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 12,
                        children: [
                          avatar,
                          Expanded(child: dialogue),
                        ],
                      )
                    else
                      dialogue,
                    ?footer,
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
