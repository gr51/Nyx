// 展示对话标题、角色头像与左右侧栏入口，纯色背景跳过离屏模糊以保持高帧率。
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/theme/nyx_icons.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:nyx/features/appearance/presentation/widgets/background_image_scope.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';

class ChatHeader extends StatelessWidget {
  const ChatHeader({
    super.key,
    required this.title,
    required this.onOpenHistory,
    required this.onOpenSessionContext,
    this.subtitle,
    this.portrait,
    this.progress,
    this.isGenerating = false,
    this.generatingLabel,
    this.diagnosticCount = 0,
    this.onShowDiagnostics,
    this.onOpenWorldMap,
    this.worldMapSyncing = false,
  });

  final String title;

  /// 为空时不渲染副标题，避免常态占一行空白。
  final String? subtitle;
  final Widget? portrait;
  final double? progress;
  final bool isGenerating;
  final String? generatingLabel;
  final int diagnosticCount;
  final VoidCallback? onShowDiagnostics;
  final VoidCallback? onOpenWorldMap;
  final bool worldMapSyncing;
  final VoidCallback onOpenHistory;
  final VoidCallback onOpenSessionContext;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final resolvedGeneratingLabel =
        generatingLabel ?? s.text('正在回应', 'Responding');
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = theme.extension<NyxTheme>();
    final hasImage =
        BackgroundImageScope.maybeOf(context)?.selection.asset != null;
    final needsBlur =
        !(nyx?.smoothPriority ?? false) &&
        (hasImage ||
            (nyx != null &&
                (nyx.background != AppearanceBackground.plain ||
                    nyx.layoutMode == NyxLayoutMode.galgame)));
    final body = DecoratedBox(
      decoration: BoxDecoration(
        color: needsBlur
            ? colors.surface.withValues(alpha: 0.82)
            : colors.surface.withValues(alpha: 0.96),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SafeArea(
            bottom: false,
            minimum: const EdgeInsets.fromLTRB(6, 2, 6, 3),
            child: Row(
              children: [
                _HeaderButton(
                  tooltip: s.text('打开对话抽屉', 'Open conversations drawer'),
                  icon: NyxIcons.drawer,
                  onPressed: onOpenHistory,
                ),
                if (portrait case final image?) ...[
                  const SizedBox(width: 6),
                  image,
                ],
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 1,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              height: 1.25,
                              color: colors.onSurface,
                            ),
                          ),
                        ),
                        if (subtitle case final value? when value.isNotEmpty)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 6,
                            children: [
                              Flexible(
                                child: Text(
                                  value,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    height: 1.25,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              if (isGenerating)
                                _HeaderGeneratingTag(
                                  label: resolvedGeneratingLabel,
                                  color: nyx?.accent ?? colors.primary,
                                  labelColor: colors.onSurfaceVariant,
                                  style: theme.textTheme.bodySmall,
                                ),
                            ],
                          )
                        else if (isGenerating)
                          _HeaderGeneratingTag(
                            label: resolvedGeneratingLabel,
                            color: nyx?.accent ?? colors.primary,
                            labelColor: colors.onSurfaceVariant,
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: (MediaQuery.sizeOf(context).width * 0.28).clamp(
                      48.0,
                      144.0,
                    ),
                  ),
                  child: ShaderMask(
                    shaderCallback: (bounds) => const LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        Colors.transparent,
                        Colors.white,
                        Colors.white,
                        Colors.transparent,
                      ],
                      stops: [0.0, 0.04, 0.92, 1.0],
                    ).createShader(bounds),
                    blendMode: BlendMode.dstIn,
                    child: const SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: EdgeInsets.symmetric(horizontal: 4),
                      child: PluginSlotHost(
                        slot: PluginSlotId.chatAppBarActions,
                      ),
                    ),
                  ),
                ),
                if (diagnosticCount > 0 && onShowDiagnostics != null)
                  _HeaderButton(
                    tooltip: s.text(
                      '查看 NyxCard 的 $diagnosticCount 项诊断',
                      'View $diagnosticCount NyxCard diagnostics',
                    ),
                    icon: Icons.warning_amber_rounded,
                    color: colors.error,
                    onPressed: onShowDiagnostics!,
                  ),
                if (onOpenWorldMap != null)
                  _HeaderButton(
                    tooltip: worldMapSyncing
                        ? s.text('世界地图同步中', 'Syncing world map')
                        : s.text('世界地图与人物关系', 'World map & relations'),
                    icon: Icons.map_outlined,
                    color: worldMapSyncing
                        ? (nyx?.accent ?? colors.primary)
                        : null,
                    onPressed: onOpenWorldMap!,
                  ),
                _HeaderButton(
                  tooltip: s.text('打开当前会话侧栏', 'Open session sidebar'),
                  icon: NyxIcons.sessionPanel,
                  onPressed: onOpenSessionContext,
                ),
              ],
            ),
          ),
          if (progress case final value?)
            LinearProgressIndicator(
              semanticsLabel: s.text('会话进度', 'Session progress'),
              value: value.clamp(0.0, 1.0),
              minHeight: 1.5,
              backgroundColor: colors.outlineVariant.withValues(alpha: 0.35),
              color: colors.primary,
            )
          else if (isGenerating)
            _HeaderGeneratingBar(color: nyx?.accent ?? colors.primary)
          else
            Divider(
              height: 1,
              thickness: 0.5,
              color: (nyx?.border ?? colors.outlineVariant).withValues(
                alpha: 0.55,
              ),
            ),
        ],
      ),
    );
    if (!needsBlur) {
      return RepaintBoundary(child: body);
    }
    return RepaintBoundary(
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: body,
        ),
      ),
    );
  }
}

class _HeaderGeneratingTag extends StatefulWidget {
  const _HeaderGeneratingTag({
    required this.label,
    required this.color,
    required this.labelColor,
    required this.style,
  });

  final String label;
  final Color color;
  final Color labelColor;
  final TextStyle? style;

  @override
  State<_HeaderGeneratingTag> createState() => _HeaderGeneratingTagState();
}

class _HeaderGeneratingTagState extends State<_HeaderGeneratingTag>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  bool _animating = false;

  void _syncAnimation() {
    final animate = NyxMotion.ambient(context);
    if (animate && !_animating) {
      _animating = true;
      _controller.repeat(reverse: true);
    } else if (!animate && _animating) {
      _animating = false;
      _controller.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOutSine,
    );
    return AnimatedBuilder(
      animation: curve,
      builder: (context, child) {
        final t = _animating ? curve.value : 1.0;
        final dotOpacity = 0.32 + 0.68 * t;
        final dotScale = 0.82 + 0.28 * t;
        final textOpacity = 0.62 + 0.38 * t;
        return Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          children: [
            Transform.scale(
              scale: dotScale,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: widget.color.withValues(alpha: dotOpacity),
                  shape: BoxShape.circle,
                ),
                child: const SizedBox(width: 5, height: 5),
              ),
            ),
            Text(
              widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: widget.style?.copyWith(
                height: 1.2,
                color: widget.labelColor.withValues(alpha: textOpacity),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.color,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final foreground = color ?? Theme.of(context).colorScheme.onSurface;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        foregroundColor: foreground,
        tapTargetSize: MaterialTapTargetSize.padded,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      icon: Icon(icon, size: 20, color: foreground),
    );
  }
}

class _HeaderGeneratingBar extends StatelessWidget {
  const _HeaderGeneratingBar({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    final animate = NyxMotion.ambient(context);
    if (!animate) {
      return SizedBox(
        height: 1.5,
        child: ColoredBox(color: color.withValues(alpha: 0.55)),
      );
    }
    return LinearProgressIndicator(
      semanticsLabel: NyxStrings.tr(context, '正在生成回复', 'Generating reply'),
      minHeight: 1.5,
      backgroundColor: color.withValues(alpha: 0.12),
      color: color.withValues(alpha: 0.85),
    );
  }
}
