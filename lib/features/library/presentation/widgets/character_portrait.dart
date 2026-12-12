// 展示角色头像及缺图占位，并提供可选的放大查看交互。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

class CharacterPortrait extends StatelessWidget {
  const CharacterPortrait({
    super.key,
    required this.name,
    required this.width,
    required this.height,
    this.image,
    this.radius = 8,
    this.showZoomIcon = true,
    this.canOpen = true,
  });

  final String name;
  final double width;
  final double height;
  final ImageProvider<Object>? image;
  final double radius;
  final bool showZoomIcon;
  final bool canOpen;

  static const _fallbackTintsLight = <(Color, Color, Color)>[
    (Color(0xFFECEFF4), Color(0xFFDCE3EE), Color(0xFF3B4A62)),
    (Color(0xFFF2EDF5), Color(0xFFE3D8EB), Color(0xFF564066)),
    (Color(0xFFEDF3F0), Color(0xFFD9E6DF), Color(0xFF355447)),
    (Color(0xFFF5EFE8), Color(0xFFE8DDD0), Color(0xFF614B35)),
    (Color(0xFFEDF1F5), Color(0xFFDCE4ED), Color(0xFF3A4E63)),
    (Color(0xFFF4ECEE), Color(0xFFE7D8DC), Color(0xFF633E47)),
  ];

  static const _fallbackTintsDark = <(Color, Color, Color)>[
    (Color(0xFF232833), Color(0xFF1A1E27), Color(0xFFC2CEE0)),
    (Color(0xFF2A2433), Color(0xFF1F1A26), Color(0xFFD0C1E0)),
    (Color(0xFF202B27), Color(0xFF18211E), Color(0xFFBAD6CA)),
    (Color(0xFF2E2822), Color(0xFF231E19), Color(0xFFDCCAB6)),
    (Color(0xFF212933), Color(0xFF192028), Color(0xFFBDD0E3)),
    (Color(0xFF2E2327), Color(0xFF231A1D), Color(0xFFDDC2CA)),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final provider = image;
    final palette = isDark ? _fallbackTintsDark : _fallbackTintsLight;
    final hash = name.codeUnits.fold<int>(0, (acc, unit) => (acc * 31 + unit) & 0x7fffffff);
    final (topColor, bottomColor, initialColor) = palette[hash % palette.length];
    final initialFontSize = (width * 0.36).clamp(13.0, 28.0);
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [topColor, bottomColor],
        ),
      ),
      child: Center(
        child: ExcludeSemantics(
          child: Text(
            portraitInitial(name),
            style: TextStyle(
              color: initialColor,
              fontSize: initialFontSize,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.2,
            ),
          ),
        ),
      ),
    );
    return SizedBox(
      width: width,
      height: height,
      child: Material(
        color: topColor,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            fallback,
            if (provider != null)
              Image(
                image: ResizeImage(
                  provider,
                  width: (width * MediaQuery.devicePixelRatioOf(context)).ceil(),
                  allowUpscaling: false,
                ),
                fit: BoxFit.cover,
                alignment: const Alignment(0, -0.6),
                excludeFromSemantics: true,
                frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                  if (wasSynchronouslyLoaded) return child;
                  return AnimatedOpacity(
                    opacity: frame == null ? 0.0 : 1.0,
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    child: child,
                  );
                },
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(
                    color: colors.onSurface.withValues(alpha: isDark ? 0.1 : 0.07),
                    width: 0.75,
                  ),
                ),
              ),
            ),
            if (provider != null && canOpen && showZoomIcon)
              const Align(
                alignment: AlignmentDirectional.bottomEnd,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: Colors.black54),
                  child: Padding(
                    padding: EdgeInsets.all(3),
                    child: Icon(
                      Icons.zoom_in_rounded,
                      size: 16,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            if (provider != null && canOpen)
              Material(
                type: MaterialType.transparency,
                child: Tooltip(
                  message: NyxStrings.tr(
                    context,
                    '查看$name的原图',
                    'View full portrait of $name',
                  ),
                  child: Semantics(
                    button: true,
                    child: InkWell(
                      onTap: () => _viewPortrait(context, provider),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _viewPortrait(BuildContext context, ImageProvider<Object> provider) {
    showDialog<void>(
      context: context,
      builder: (context) {
        final s = NyxStrings.of(context);
        return Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: 560,
            height: MediaQuery.sizeOf(context).height * 0.82,
            child: Column(
              children: [
                ListTile(
                  title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: IconButton(
                    tooltip: s.text('关闭原图', 'Close image'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ),
                Expanded(
                  child: InteractiveViewer(
                    child: Image(
                      image: provider,
                      fit: BoxFit.contain,
                      semanticLabel: s.text('$name的角色图片', 'Portrait of $name'),
                      errorBuilder: (_, _, _) => Center(
                        child: Text(s.text('无法打开图片', 'Could not open image')),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 占位头像的首字：跳过开头的空白、标点与符号；全是这类字符时取第一个字符。
String portraitInitial(String name) {
  if (name.isEmpty) return '';
  for (final char in name.characters) {
    if (!_leadingSkip.hasMatch(char)) return char;
  }
  return name.characters.first;
}

final _leadingSkip = RegExp(r'^[\s\p{P}\p{S}]+$', unicode: true);
