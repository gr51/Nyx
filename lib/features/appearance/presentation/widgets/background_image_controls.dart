// 选择私有背景资产，只向当前工坊或会话作用域提交选择。
import 'package:material_ui/material_ui.dart';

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
      if (!accepted) _error('未能应用背景，请重试');
      if (accepted && pick) controller.refreshAssets();
    } on BackgroundImageException catch (error) {
      if (isCurrent()) {
        _error(switch (error.issue) {
          BackgroundImageIssue.tooLarge => '图片不得超过 16 MiB、4096 像素边长或 1258 万像素',
          BackgroundImageIssue.invalidImage => '请选择静态 PNG 或 JPEG 图片',
          BackgroundImageIssue.unavailable => '无法读取图片，请重新选择',
          BackgroundImageIssue.storage => '无法保存图片，请检查存储空间',
        });
      }
    } catch (_) {
      if (isCurrent()) _error('无法保存背景，请检查存储空间');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _error(String text) =>
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(text)));
  @override
  Widget build(BuildContext context) {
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
          '自定义背景图',
          detail: widget.session && selection == null ? '跟随全局' : null,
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
                    child: const Text('图片不可用，重试或重新选择'),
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
                      errorBuilder: (context, error, stack) =>
                          const Text('图片不可用，请重新选择'),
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
              label: const Text('选择图片'),
            ),
            TextButton(
              onPressed: enabled && (widget.session || effective.asset != null)
                  ? () => _change(value: const BackgroundImageSelection.none())
                  : null,
              child: const Text('移除图片'),
            ),
            if (widget.session)
              TextButton(
                onPressed: enabled && selection != null
                    ? () => _change()
                    : null,
                child: const Text('恢复全局图片'),
              ),
            if (!widget.session && controller.loadFailed)
              TextButton(
                onPressed: widget.enabled &&
                      !_busy &&
                      controller.storageAvailable &&
                      controller.canPickImage
                    ? controller.reload
                    : null,
                child: const Text('默认背景读取失败，重试'),
              ),
          ],
        ),
      ],
    );
  }
}
