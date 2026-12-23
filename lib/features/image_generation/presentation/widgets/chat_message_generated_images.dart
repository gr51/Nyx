// 在任意聊天模式（气泡/小说流/视觉小说）的消息下方完整展示配图与生成进度；点击可放大预览、重新生成与存至本地。
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/models/image_generation_protocol.dart';
import '../../domain/models/session_visual_cast.dart';
import '../../domain/services/image_generation_scheduler.dart';
import 'image_generation_scope.dart';

class ChatMessageGeneratedImages extends StatelessWidget {
  const ChatMessageGeneratedImages({super.key, required this.messageKey});

  final String? messageKey;

  @override
  Widget build(BuildContext context) {
    final key = messageKey;
    final scope = ImageGenerationScope.maybeOf(context);
    final sessionId = scope?.sessionId;
    if (key == null || key.isEmpty || scope == null || sessionId == null) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: scope.scheduler,
      builder: (context, _) {
        final state = scope.scheduler.stateOf(sessionId);
        final images = state.imagesForMessage(key);
        final tasks = scope.scheduler.tasksForMessage(sessionId, key);
        if (images.isEmpty && tasks.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              for (final task in tasks)
                _InlineTaskChip(
                  task: task,
                  onDismiss: () => scope.scheduler.dismissTask(task.id),
                ),
              for (final item in images)
                _InlineGeneratedImageCard(
                  item: item,
                  scheduler: scope.scheduler,
                  sessionId: sessionId,
                ),
            ],
          ),
        );
      },
    );
  }
}

class _InlineTaskChip extends StatelessWidget {
  const _InlineTaskChip({required this.task, required this.onDismiss});
  final ImageGenerationTask task;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final failed = task.status == ImageGenerationTaskStatus.failed;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: failed
            ? theme.colorScheme.errorContainer.withValues(alpha: 0.45)
            : nyx.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (failed)
              Icon(
                Icons.error_outline_rounded,
                size: 15,
                color: theme.colorScheme.error,
              )
            else
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                failed
                    ? (task.errorMessage ??
                          NyxStrings.tr(context, '生图失败', 'Image generation failed'))
                    : (task.status == ImageGenerationTaskStatus.queued
                          ? NyxStrings.tr(
                              context,
                              '正在排队生成配图…',
                              'Queued for image generation…',
                            )
                          : NyxStrings.tr(
                              context,
                              '正在生成配图…',
                              'Generating image…',
                            )),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall,
              ),
            ),
            if (failed)
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                onPressed: onDismiss,
                icon: const Icon(Icons.close_rounded, size: 15),
              ),
          ],
        ),
      ),
    );
  }
}

class _InlineGeneratedImageCard extends StatelessWidget {
  const _InlineGeneratedImageCard({
    required this.item,
    required this.scheduler,
    required this.sessionId,
  });

  final SessionGeneratedImage item;
  final ImageGenerationScheduler scheduler;
  final String sessionId;

  @override
  Widget build(BuildContext context) {
    final bytes = scheduler.cachedImageBytes(item.imagePath);
    final failed = bytes == null && scheduler.isImageLoadFailed(item.imagePath);
    final nyx = context.nyx;
    final s = NyxStrings.of(context);
    return Semantics(
      button: bytes != null || failed,
      label: bytes != null
          ? s.text('预览生成图片', 'Preview generated image')
          : failed
          ? s.text('图片加载失败，点击重试', 'Failed to load image, tap to retry')
          : s.text('正在加载图片', 'Loading image'),
      child: Material(
        color: nyx.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: bytes != null
              ? () => _showImagePreview(context, bytes, item)
              : failed
              ? () => scheduler.retryLoadImageBytes(item.imagePath)
              : null,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: nyx.border.withValues(alpha: 0.6)),
            ),
            child: bytes != null
                ? Image.memory(
                    bytes,
                    width: double.infinity,
                    fit: BoxFit.fitWidth,
                    alignment: Alignment.topCenter,
                    cacheWidth: 720,
                    gaplessPlayback: true,
                    errorBuilder: (context, error, stackTrace) => SizedBox(
                      height: 120,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 6,
                          children: [
                            Icon(
                              Icons.broken_image_outlined,
                              size: 24,
                              color: nyx.muted,
                            ),
                            Text(
                              s.text('图片文件已损坏', 'Image file is corrupted'),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: nyx.muted),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : failed
                ? SizedBox(
                    height: 120,
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 6,
                        children: [
                          Icon(
                            Icons.broken_image_outlined,
                            size: 24,
                            color: nyx.muted,
                          ),
                          Text(
                            s.text('图片加载失败，点击重试', 'Image unavailable, tap to retry'),
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: nyx.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : const SizedBox(
                    height: 160,
                    child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Future<void> _showImagePreview(
    BuildContext context,
    Uint8List bytes,
    SessionGeneratedImage item,
  ) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.all(14),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: InteractiveViewer(
                minScale: 0.8,
                maxScale: 4.0,
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () {
                      Navigator.pop(dialogContext);
                      scheduler.enqueue(
                        sessionId: sessionId,
                        prompt: item.prompt,
                        aspectRatio: ImageAspectRatio.fromId(
                          item.aspectRatioId,
                        ),
                        messageKey: item.messageKey,
                        castMemberIds: item.castMemberIds,
                        isPortraitSheet: item.isPortraitSheet,
                      );
                    },
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                    label: Text(
                      NyxStrings.tr(dialogContext, '重新生成', 'Regenerate'),
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      final savedPath = await _saveImageLocally(bytes, item.id);
                      if (!dialogContext.mounted) return;
                      showNyxNotice(
                        dialogContext,
                        savedPath != null
                            ? NyxStrings.tr(
                                dialogContext,
                                '已保存：$savedPath',
                                'Saved: $savedPath',
                              )
                            : NyxStrings.tr(
                                dialogContext,
                                '保存失败，请重试',
                                'Failed to save. Please try again.',
                              ),
                        isError: savedPath == null,
                      );
                    },
                    icon: const Icon(Icons.download_rounded, size: 17),
                    label: Text(
                      NyxStrings.tr(dialogContext, '存至本地', 'Save locally'),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: Text(NyxStrings.of(dialogContext).close),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<String?> _saveImageLocally(Uint8List bytes, String id) async {
    final safeName = 'nyx_${id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}.png';
    try {
      if (Platform.isAndroid) {
        final dir = Directory('/storage/emulated/0/Pictures/Nyx');
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        final file = File('${dir.path}/$safeName');
        await file.writeAsBytes(bytes, flush: true);
        return file.path;
      }
      final location = await getSaveLocation(
        suggestedName: safeName,
        acceptedTypeGroups: const [
          XTypeGroup(label: 'PNG', extensions: ['png']),
        ],
      );
      if (location != null) {
        final file = File(location.path);
        await file.writeAsBytes(bytes, flush: true);
        return file.path;
      }
    } catch (_) {
      try {
        final fallbackDir =
            await getExternalStorageDirectory() ??
            await getApplicationDocumentsDirectory();
        final file = File('${fallbackDir.path}/$safeName');
        await file.writeAsBytes(bytes, flush: true);
        return file.path;
      } catch (_) {}
    }
    return null;
  }
}
