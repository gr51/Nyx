// 展示角色头像及缺图占位，并提供可选的放大查看交互。
import 'package:material_ui/material_ui.dart';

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

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final provider = image;
    final fallback = ColoredBox(
      color: colors.secondaryContainer,
      child: Center(
        child: ExcludeSemantics(
          child: Text(
            portraitInitial(name),
            style: TextStyle(color: colors.onSecondaryContainer),
          ),
        ),
      ),
    );
    return SizedBox(
      width: width,
      height: height,
      child: Material(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: provider == null
            ? fallback
            : Stack(
                fit: StackFit.expand,
                children: [
                  Image(
                    image: ResizeImage(
                      provider,
                      width: (width * MediaQuery.devicePixelRatioOf(context))
                          .ceil(),
                      allowUpscaling: false,
                    ),
                    fit: BoxFit.cover,
                    alignment: const Alignment(0, -0.6),
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => fallback,
                  ),
                  if (canOpen && showZoomIcon)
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
                  if (canOpen)
                    Material(
                      type: MaterialType.transparency,
                      child: Tooltip(
                        message: '查看$name的原图',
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
      builder: (context) => Dialog(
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
                  tooltip: '关闭原图',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
              Expanded(
                child: InteractiveViewer(
                  child: Image(
                    image: provider,
                    fit: BoxFit.contain,
                    semanticLabel: '$name的角色图片',
                    errorBuilder: (_, _, _) =>
                        const Center(child: Text('无法打开图片')),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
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
