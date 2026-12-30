// 提供主题自适应的微光骨架屏原语，用于列表与统计页加载态，减弱动效时平稳退回静态占位。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/theme/nyx_theme_tokens.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

class NyxSkeletonShimmer extends StatefulWidget {
  const NyxSkeletonShimmer({super.key, required this.child});

  final Widget child;

  @override
  State<NyxSkeletonShimmer> createState() => _NyxSkeletonShimmerState();
}

class _NyxSkeletonShimmerState extends State<NyxSkeletonShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  bool _animating = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    _opacity = Tween<double>(begin: 0.48, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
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
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_animating) return widget.child;
    return FadeTransition(opacity: _opacity, child: widget.child);
  }
}

class NyxSkeletonBox extends StatelessWidget {
  const NyxSkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = 8,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final tokens = NyxSurfaceTokens.of(Theme.of(context));
    final fill = tokens.brightness == Brightness.dark
        ? tokens.surfaceAlt
        : tokens.border.withValues(alpha: 0.45);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// 标准列表页骨架屏（适用于角色库、预设、世界书、正则、书签等）。
class NyxListSkeleton extends StatelessWidget {
  const NyxListSkeleton({
    super.key,
    this.itemCount = 5,
    this.showLeadingAvatar = true,
    this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 24),
  });

  final int itemCount;
  final bool showLeadingAvatar;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final tokens = NyxSurfaceTokens.of(Theme.of(context));
    return ExcludeSemantics(
      child: NyxSkeletonShimmer(
        child: Padding(
          padding: padding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var index = 0; index < itemCount; index++) ...[
                if (index > 0) const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: tokens.border.withValues(alpha: 0.65),
                    ),
                  ),
                  child: Row(
                    children: [
                      if (showLeadingAvatar) ...[
                        const NyxSkeletonBox(width: 44, height: 44, radius: 12),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            NyxSkeletonBox(
                              width: index.isEven ? 148 : 116,
                              height: 14,
                              radius: 6,
                            ),
                            const SizedBox(height: 8),
                            const NyxSkeletonBox(
                              width: double.infinity,
                              height: 11,
                              radius: 5,
                            ),
                            const SizedBox(height: 6),
                            NyxSkeletonBox(
                              width: index.isEven ? 180 : 210,
                              height: 11,
                              radius: 5,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
