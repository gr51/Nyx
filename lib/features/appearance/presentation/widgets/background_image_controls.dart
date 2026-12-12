// 选择私有背景资产，只向当前工坊或会话作用域提交选择。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../../domain/models/background_image.dart';
import 'appearance_controls.dart';
import 'background_image_builder.dart';
import 'background_image_scope.dart';

class BackgroundImageControls extends StatefulWidget {
  const BackgroundImageControls({
    super.key,
    this.session = false,
    this.selection,
    this.onChanged,
    this.enabled = true,
  });
  final bool session;
  final BackgroundImageSelection? selection;
  final Future<bool> Function(BackgroundImageSelection?)? onChanged;
  final bool enabled;
  @override
  State<BackgroundImageControls> createState() =>
      _BackgroundImageControlsState();
}

class _BackgroundImageControlsState extends State<BackgroundImageControls> {
  bool _busy = false;
  bool get _current =>
      mounted && widget.enabled && (ModalRoute.isCurrentOf(context) ?? true);
  Future<void> _change({
    bool pick = false,
    BackgroundImageSelection? value,
  }) async {
    final s = NyxStrings.of(context);
    final controller = BackgroundImageScope.maybeOf(context);
    if (!_current ||
        _busy ||
        controller == null ||
        !controller.storageAvailable ||
        !controller.canPickImage ||
        (widget.session
            ? widget.onChanged == null
            : !controller.canSelectDefault)) {
      return;
    }
    final generation = controller.storageGeneration;
    final session = widget.session;
    bool isCurrent() =>
        _current &&
        widget.session == session &&
        controller.storageAvailable &&
        controller.storageGeneration == generation &&
        identical(BackgroundImageScope.maybeOf(context), controller);
    final initial = session ? widget.selection : controller.selection;
    setState(() => _busy = true);
    try {
      var next = value;
      if (pick) {
        final asset = await controller.pickImage();
        if (asset == null || !isCurrent()) return;
        final current = session ? widget.selection : controller.selection;
        if (current != initial) return;
        next = BackgroundImageSelection.image(asset);
      }
      if (!isCurrent()) return;
      final accepted = session
          ? await widget.onChanged?.call(next) ?? false
          : await controller.select(
              next ?? const BackgroundImageSelection.none(),
            );
      if (!isCurrent()) return;
      if (!accepted) {
        _error(
          s.text('未能应用背景，请重试', 'Failed to apply background. Please retry'),
        );
      }
      if (accepted && pick) controller.refreshAssets();
    } on BackgroundImageException catch (error) {
      if (isCurrent()) {
        _error(switch (error.issue) {
          BackgroundImageIssue.tooLarge => s.text(
            '图片不得超过 16 MiB、4096 像素边长或 1258 万像素',
            'Image must be under 16 MiB, 4096 px per side, and 12.58 MP',
          ),
          BackgroundImageIssue.invalidImage => s.text(
            '请选择静态 PNG 或 JPEG 图片',
            'Please choose a static PNG or JPEG image',
          ),
          BackgroundImageIssue.unavailable => s.text(
            '无法读取图片，请重新选择',
            'Unable to read the image. Please choose another',
          ),
          BackgroundImageIssue.storage => s.text(
            '无法保存图片，请检查存储空间',
            'Unable to save the image. Check available storage',
          ),
        });
      }
    } catch (_) {
      if (isCurrent()) {
        _error(
          s.text(
            '无法保存背景，请检查存储空间',
            'Unable to save background. Check available storage',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _error(String text) =>
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(text)));
  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final controller = BackgroundImageScope.maybeOf(context);
    if (controller == null) return const SizedBox.shrink();
    final selection = widget.session ? widget.selection : controller.selection;
    final effective = selection ?? controller.selection;
    final enabled =
        widget.enabled &&
        !_busy &&
        controller.storageAvailable &&
        controller.canPickImage &&
        (widget.session
            ? widget.onChanged != null
            : controller.canSelectDefault);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        AppearanceSectionHeading(
          s.text('自定义背景图', 'Custom Background Image'),
          detail: widget.session && selection == null
              ? s.text('跟随全局', 'Follow global')
              : null,
        ),
        if (effective.asset != null)
          BackgroundImageBuilder(
            selection: selection,
            builder: (context, image, unavailable) => unavailable
                ? TextButton(
                    onPressed:
                        widget.enabled &&
                        !_busy &&
                        controller.storageAvailable &&
                        controller.canPickImage
                        ? controller.refreshAssets
                        : null,
                    child: Text(
                      s.text(
                        '图片不可用，重试或重新选择',
                        'Image unavailable. Retry or choose another',
                      ),
                    ),
                  )
                : image == null
                ? const SizedBox.shrink()
                : ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image(
                      image: image,
                      height: 112,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                      errorBuilder: (context, error, stack) => Text(
                        s.text('图片不可用，请重新选择', 'Image unavailable. Please choose another'),
                      ),
                    ),
                  ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: enabled && controller.canPickImage
                  ? () => _change(pick: true)
                  : null,
              icon: const Icon(Icons.image_outlined),
              label: Text(s.text('选择图片', 'Choose Image')),
            ),
            TextButton(
              onPressed: enabled && (widget.session || effective.asset != null)
                  ? () => _change(value: const BackgroundImageSelection.none())
                  : null,
              child: Text(s.text('移除图片', 'Remove Image')),
            ),
            if (widget.session)
              TextButton(
                onPressed: enabled && selection != null
                    ? () => _change()
                    : null,
                child: Text(s.text('恢复全局图片', 'Use Global Image')),
              ),
            if (!widget.session && controller.loadFailed)
              TextButton(
                onPressed: widget.enabled &&
                      !_busy &&
                      controller.storageAvailable &&
                      controller.canPickImage
                    ? controller.reload
                    : null,
                child: Text(
                  s.text('默认背景读取失败，重试', 'Failed to load default background. Retry'),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
