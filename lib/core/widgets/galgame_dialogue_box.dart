// 封装视觉小说模式的说话人标签、台词面板及底部工具栏外观。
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
    this.minHeight = 96,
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
    final isDark = nyx.brightness == Brightness.dark;
    const corners = BorderRadius.all(Radius.circular(20));
    final speakerName = speaker.trim();
    final avatar = speakerAvatar;
    final hasName = speakerName.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasName || avatar != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 6, bottom: 6),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color.lerp(
                    nyx.surface,
                    nyx.accent,
                    isDark ? 0.18 : 0.10,
                  )!.withValues(alpha: sigma > 0 ? 0.88 : 0.96),
                  border: Border.all(
                    color: nyx.accent.withValues(alpha: isDark ? 0.36 : 0.28),
                    width: 0.75,
                  ),
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.22 : 0.05,
                      ),
                      blurRadius: 10,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Padding(
                  padding: avatar != null
                      ? EdgeInsetsDirectional.fromSTEB(
                          3,
                          3,
                          hasName ? 11 : 3,
                          3,
                        )
                      : const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 4,
                        ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      if (avatar != null)
                        SizedBox.square(
                          dimension: 22,
                          child: ClipOval(
                            child: FittedBox(
                              fit: BoxFit.cover,
                              child: avatar,
                            ),
                          ),
                        )
                      else
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: nyx.accent,
                            shape: BoxShape.circle,
                          ),
                          child: const SizedBox(width: 6, height: 6),
                        ),
                      if (hasName)
                        Flexible(
                          child: Text(
                            speakerName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: nyx.text,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.15,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: corners,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.34 : 0.08),
                blurRadius: 20,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: RepaintBoundary(
            child: ClipRRect(
              borderRadius: corners,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                enabled: sigma > 0,
                child: Container(
                  constraints: BoxConstraints(minHeight: minHeight),
                  decoration: BoxDecoration(
                    color: nyx.surface.withValues(
                      alpha: sigma > 0 ? (isDark ? 0.84 : 0.88) : 0.96,
                    ),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.10)
                          : nyx.border.withValues(alpha: 0.55),
                      width: 0.8,
                    ),
                    borderRadius: corners,
                  ),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      dialogue,
                      if (actions.isNotEmpty || footer != null)
                        Container(
                          padding: const EdgeInsets.only(top: 6),
                          decoration: BoxDecoration(
                            border: Border(
                              top: BorderSide(
                                color: nyx.border.withValues(
                                  alpha: isDark ? 0.28 : 0.32,
                                ),
                                width: 0.5,
                              ),
                            ),
                          ),
                          child: LayoutBuilder(
                            builder: (context, barConstraints) {
                              final actionGroup = Wrap(
                                alignment: WrapAlignment.end,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 2,
                                runSpacing: 4,
                                children: actions,
                              );
                              if (footer == null) {
                                return Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: actionGroup,
                                );
                              }
                              if (actions.isEmpty) return footer!;
                              if (barConstraints.maxWidth < 320) {
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  mainAxisSize: MainAxisSize.min,
                                  spacing: 4,
                                  children: [
                                    footer!,
                                    Align(
                                      alignment: AlignmentDirectional.centerEnd,
                                      child: actionGroup,
                                    ),
                                  ],
                                );
                              }
                              return Row(
                                spacing: 6,
                                children: [
                                  Expanded(child: footer!),
                                  actionGroup,
                                ],
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
