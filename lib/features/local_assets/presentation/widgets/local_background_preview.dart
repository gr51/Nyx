// 按需预览单张私有背景图，并将设为工坊默认的选择返回给列表。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/features/appearance/domain/models/background_image.dart';
import 'package:nyx/features/appearance/presentation/view_models/background_image_view_model.dart';

class LocalBackgroundPreview extends StatefulWidget {
  const LocalBackgroundPreview({
    super.key,
    required this.controller,
    required this.asset,
    required this.revision,
  });

  final BackgroundImageViewModel controller;
  final BackgroundImageRef asset;
  final int revision;

  @override
  State<LocalBackgroundPreview> createState() => _LocalBackgroundPreviewState();
}

class _LocalBackgroundPreviewState extends State<LocalBackgroundPreview> {
  static const _maxPreviewPixels = 1024;
  late final Future<ResizeImage> _preview;
  ResizeImage? _image;
  bool _decoded = false;

  @override
  void initState() {
    super.initState();
    _preview = widget.controller.resolve(widget.asset).then((bytes) {
      final image = ResizeImage(
        MemoryImage(bytes),
        width: _maxPreviewPixels,
        height: _maxPreviewPixels,
        policy: ResizeImagePolicy.fit,
      );
      if (mounted) _image = image;
      return image;
    });
  }

  @override
  void dispose() {
    // 预览键与聊天背景不同，离开对话框后不在图片缓存中积留源字节。
    unawaited(_image?.evict());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    final s = NyxStrings.of(context);
    return FutureBuilder<ResizeImage>(
      future: _preview,
      builder: (context, snapshot) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final available = controller.storageAvailable &&
              controller.assetRevision == widget.revision;
          final image = available ? snapshot.data : null;
          final isDefault = available &&
              !controller.loadFailed &&
              widget.asset == controller.selection.asset;
          final message = !available
              ? s.text('预览已失效，请重新打开', 'Preview expired, please reopen')
              : s.text('无法预览图片，请关闭后重试', 'Unable to preview image, close and retry');
          return AlertDialog(
            title: Text(
              isDefault
                  ? s.text('工坊默认背景', 'Workshop Default Background')
                  : s.text('背景预览', 'Background Preview'),
            ),
            scrollable: true,
            backgroundColor: theme.colorScheme.surface,
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: ColoredBox(
                      color: theme.colorScheme.surfaceContainerHighest,
                      child: AspectRatio(
                        aspectRatio: 4 / 3,
                        child: image != null
                            ? _renderImage(image, message, s)
                            : available && !snapshot.hasError
                            ? Center(
                                child: CircularProgressIndicator(
                                  semanticsLabel: s.text('正在读取背景图', 'Loading background'),
                                ),
                              )
                            : _message(message),
                      ),
                    ),
                  ),
                  if (!isDefault && image != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      s.text('仅影响跟随工坊默认的会话。', 'Only affects sessions following the Workshop default.'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.hintColor,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(s.close),
              ),
              if (!isDefault)
                FilledButton(
                  onPressed: image != null &&
                          _decoded &&
                          controller.canSelectDefault
                      ? () => Navigator.of(context).pop(true)
                      : null,
                  child: Text(s.text('设为工坊默认', 'Set as Workshop Default')),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _renderImage(ResizeImage image, String message, NyxStrings s) => Image(
    image: image,
    fit: BoxFit.contain,
    semanticLabel: s.text('背景图预览', 'Background preview'),
    frameBuilder: _frameBuilder,
    // 极窄图片的缩放短边可能小于一像素，退回已验证的受限源图。
    errorBuilder: (_, _, _) => Image(
      image: image.imageProvider,
      fit: BoxFit.contain,
      semanticLabel: s.text('背景图预览', 'Background preview'),
      frameBuilder: _frameBuilder,
      errorBuilder: (_, _, _) => _message(message),
    ),
  );

  Widget _frameBuilder(
    BuildContext context,
    Widget child,
    int? frame,
    bool wasSynchronouslyLoaded,
  ) {
    if (!_decoded && frame != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_decoded) setState(() => _decoded = true);
      });
    }
    return child;
  }

  Widget _message(String message) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Text(message, textAlign: TextAlign.center),
    ),
  );
}
