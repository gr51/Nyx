// 展示会话待发图片和已发送图片；读取经仓储完成，移除与大图预览不修改文字草稿。
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import '../../domain/models/chat_image_attachment.dart';
import '../../domain/repositories/chat_image_repository.dart';
import '../../data/repositories/local_chat_image_repository.dart';

class ChatImageDraftScope extends InheritedWidget {
  const ChatImageDraftScope({super.key, required this.images,
    required this.onRemove, this.repository = const LocalChatImageRepository(),
    required super.child});
  final List<ChatImageAttachment> images;
  final ValueChanged<int>? onRemove;
  final ChatImageRepository repository;
  static ChatImageDraftScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatImageDraftScope>();
  /// 事件回调里只读取，不登记依赖；列表变化由页面重建传入。
  static bool hasImages(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ChatImageDraftScope>()
          ?.images.isNotEmpty ??
      false;
  @override
  bool updateShouldNotify(ChatImageDraftScope oldWidget) =>
      images != oldWidget.images || onRemove != oldWidget.onRemove || repository != oldWidget.repository;
}

class ChatDraftImageStrip extends StatelessWidget {
  const ChatDraftImageStrip({super.key});
  @override
  Widget build(BuildContext context) {
    final scope = ChatImageDraftScope.maybeOf(context);
    if (scope == null || scope.images.isEmpty) return const SizedBox.shrink();
    return ChatImageStrip(images: scope.images,
      repository: scope.repository, onRemove: scope.onRemove, draft: true);
  }
}

class ChatImageStrip extends StatelessWidget {
  const ChatImageStrip({super.key, required this.images,
    this.repository = const LocalChatImageRepository(), this.onRemove, this.draft = false});
  final List<ChatImageAttachment> images;
  final ChatImageRepository repository;
  final ValueChanged<int>? onRemove;
  final bool draft;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: SizedBox(height: draft ? 88 : 124,
      child: ListView.separated(scrollDirection: Axis.horizontal,
        itemCount: images.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) => _ChatImageThumbnail(
          key: ValueKey('${images[index].url}:$index'),
          image: images[index], repository: repository,
          size: draft ? 88 : 124,
          label: draft
              ? NyxStrings.tr(context, '待发送图片 ${index + 1}', 'Draft image ${index + 1}')
              : NyxStrings.tr(context, '图片 ${index + 1}', 'Image ${index + 1}'),
          onRemove: draft && onRemove != null ? () => onRemove!(index) : null,
        ),
      ),
    ),
  );
}

class _ChatImageThumbnail extends StatefulWidget {
  const _ChatImageThumbnail({super.key, required this.image, required this.repository,
    required this.size, required this.label, this.onRemove});
  final ChatImageAttachment image;
  final ChatImageRepository repository;
  final double size;
  final String label;
  final VoidCallback? onRemove;
  @override
  State<_ChatImageThumbnail> createState() => _ChatImageThumbnailState();
}

class _ChatImageThumbnailState extends State<_ChatImageThumbnail> {
  late Future<Uint8List> _bytes = widget.repository.read(widget.image);
  @override
  void didUpdateWidget(_ChatImageThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image.url != widget.image.url || oldWidget.repository != widget.repository) {
      _bytes = widget.repository.read(widget.image);
    }
  }
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(future: _bytes,
    builder: (context, snapshot) {
      final bytes = snapshot.data;
      return SizedBox(width: widget.size,
        child: Stack(fit: StackFit.expand, children: [
          Material(color: Theme.of(context).colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(10), clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: bytes == null ? null : () => showDialog<void>(context: context,
                builder: (context) => Dialog.fullscreen(
                  child: SafeArea(child: Column(children: [
                    Align(alignment: AlignmentDirectional.centerEnd,
                      child: IconButton(tooltip: NyxStrings.tr(context, '关闭图片', 'Close image'), icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(context))),
                    Expanded(child: InteractiveViewer(minScale: 0.5, maxScale: 5,
                      child: Image.memory(bytes, fit: BoxFit.contain, semanticLabel: widget.label))),
                  ])),
                )),
              child: bytes != null
                  ? Image.memory(bytes, fit: BoxFit.cover, semanticLabel: widget.label,
                      cacheWidth: (widget.size * 3).round())
                  : Center(child: snapshot.hasError
                      ? Tooltip(message: NyxStrings.tr(context, '图片无法读取', 'Image unavailable'), child: const Icon(Icons.broken_image_outlined))
                      : const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))),
            ),
          ),
          if (widget.onRemove != null)
            PositionedDirectional(top: 0, end: 0,
              child: IconButton.filledTonal(tooltip: NyxStrings.tr(context, '移除${widget.label}', 'Remove ${widget.label}'),
                onPressed: widget.onRemove, icon: const Icon(Icons.close_rounded, size: 18))),
        ]),
      );
    },
  );
}
