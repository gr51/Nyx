// 列出应用私有背景引用，并通过受备份管理的控制器导入、预览及设置工坊默认。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/features/appearance/domain/models/background_image.dart';
import 'package:nyx/features/appearance/domain/repositories/background_image_repository.dart';
import 'package:nyx/features/appearance/presentation/view_models/background_image_view_model.dart';
import 'package:nyx/features/appearance/presentation/widgets/background_image_scope.dart';

import 'local_asset_empty_content.dart';
import 'local_background_preview.dart';

class LocalAssetList extends StatefulWidget {
  const LocalAssetList({super.key, required this.onImport});

  final VoidCallback onImport;

  @override
  State<LocalAssetList> createState() => _LocalAssetListState();
}

class _LocalAssetListState extends State<LocalAssetList> {
  BackgroundImageViewModel? _controller;
  int? _revision;
  Future<BackgroundImageCatalogSnapshot?>? _catalog;
  bool _previewOpen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = BackgroundImageScope.maybeOf(context);
    final revision = controller?.assetRevision;
    if (!identical(controller, _controller) ||
        revision != _revision ||
        controller?.storageAvailable != true) {
      _controller = controller;
      _revision = revision;
      _catalog = null;
    }
  }

  bool _isCurrent(BackgroundImageViewModel controller) =>
      mounted &&
      identical(controller, _controller) &&
      controller.storageAvailable &&
      (ModalRoute.isCurrentOf(context) ?? true);

  void _retryCatalog(BackgroundImageViewModel controller) {
    if (!_isCurrent(controller)) return;
    setState(() => _catalog = null);
  }

  Future<void> _pick(BackgroundImageViewModel controller) async {
    if (!_isCurrent(controller) || _previewOpen) return;
    try {
      final asset = await controller.pickImage();
      if (asset != null && _isCurrent(controller)) {
        await _preview(controller, asset);
      }
    } on BackgroundImageException catch (error) {
      if (!mounted || !_isCurrent(controller)) return;
      final s = NyxStrings.of(context);
      _showError(switch (error.issue) {
        BackgroundImageIssue.tooLarge =>
          s.text('图片过大，请选择较小的图片', 'Image is too large, please choose a smaller one'),
        BackgroundImageIssue.invalidImage =>
          s.text('请选择静态 PNG 或 JPEG 图片', 'Please choose a static PNG or JPEG image'),
        BackgroundImageIssue.unavailable =>
          s.text('无法读取图片，请重新选择', 'Unable to read image, please choose again'),
        BackgroundImageIssue.storage =>
          s.text('无法导入图片，请检查存储空间后重试', 'Unable to import image, check storage and retry'),
      });
    }
  }

  Future<void> _preview(
    BackgroundImageViewModel controller,
    BackgroundImageRef asset,
  ) async {
    if (!_isCurrent(controller) || !controller.canPickImage || _previewOpen) {
      return;
    }
    _previewOpen = true;
    final revision = controller.assetRevision;
    try {
      final apply = await showDialog<bool>(
        context: context,
        builder: (context) => LocalBackgroundPreview(
          controller: controller,
          asset: asset,
          revision: revision,
        ),
      );
      if (apply == true && revision == controller.assetRevision) {
        await _setDefault(controller, BackgroundImageSelection.image(asset));
      }
    } finally {
      _previewOpen = false;
    }
  }

  Future<void> _setDefault(
    BackgroundImageViewModel controller,
    BackgroundImageSelection selection,
  ) async {
    if (!_isCurrent(controller) || !controller.canSelectDefault) return;
    try {
      if (await controller.select(selection)) return;
    } on BackgroundImageException {
      // 失败时仍保留原选择，可再次预览或移除默认设置。
    }
    if (mounted && _isCurrent(controller)) {
      _showError(NyxStrings.tr(context, '无法更改工坊默认，请重试', 'Unable to update Workshop default, please retry'));
    }
  }

  Future<void> _confirmRemoveDefault(BackgroundImageViewModel controller) async {
    if (!_isCurrent(controller) || !controller.canSelectDefault || _previewOpen) {
      return;
    }
    final selection = controller.selection;
    final revision = controller.assetRevision;
    _previewOpen = true;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) {
          final s = NyxStrings.of(context);
          return AlertDialog(
            title: Text(s.text('移除工坊默认？', 'Remove Workshop default?')),
            scrollable: true,
            content: Text(s.text('保留图片与会话自选背景。', 'Keeps the image and per-session custom backgrounds.')),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(s.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(s.text('移除', 'Remove')),
              ),
            ],
          );
        },
      );
      if (confirmed == true &&
          selection == controller.selection &&
          revision == controller.assetRevision) {
        await _setDefault(controller, const BackgroundImageSelection.none());
      }
    } finally {
      _previewOpen = false;
    }
  }

  void _showError(String message) => ScaffoldMessenger.maybeOf(context)
      ?.showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return _genericImport(context);
    final catalog = controller.storageAvailable && controller.supportsCatalog
        ? (_catalog ??= controller.listImages())
        : null;
    return FutureBuilder<BackgroundImageCatalogSnapshot?>(
      key: ObjectKey(catalog),
      future: catalog,
      builder: (context, snapshot) {
        final assets = snapshot.data?.assets ?? const <BackgroundImageRef>[];
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          itemCount: assets.isEmpty ? 2 : 1 + assets.length,
          itemBuilder: (context, index) {
            if (index == 0) {
              return _header(controller, truncated: snapshot.data?.truncated);
            }
            if (assets.isEmpty) return _catalogStatus(controller, snapshot);
            final asset = assets[index - 1];
            final theme = Theme.of(context);
            final s = NyxStrings.of(context);
            final isDefault = !controller.loadFailed &&
                asset == controller.selection.asset;
            return ListTile(
              key: ValueKey(asset),
              enabled: controller.canPickImage,
              selected: isDefault,
              title: Text(s.text('背景图 $index', 'Background $index')),
              subtitle: isDefault
                  ? Text(
                      s.text('工坊默认', 'Workshop default'),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    )
                  : null,
              trailing: Text(
                s.text('预览', 'Preview'),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: controller.canPickImage
                      ? theme.hintColor
                      : theme.disabledColor,
                ),
              ),
              onTap: controller.canPickImage
                  ? () => _preview(controller, asset)
                  : null,
            );
          },
        );
      },
    );
  }

  Widget _header(BackgroundImageViewModel controller, {bool? truncated}) {
    final theme = Theme.of(context);
    final s = NyxStrings.of(context);
    final caption = theme.textTheme.bodySmall?.copyWith(color: theme.hintColor);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Semantics(
                header: true,
                child: Text(s.text('背景图', 'Backgrounds'), style: theme.textTheme.titleSmall),
              ),
              IconButton(
                tooltip: s.text('刷新背景图', 'Refresh backgrounds'),
                onPressed: controller.canPickImage
                    ? controller.refreshAssets
                    : null,
                icon: const Icon(Icons.refresh_rounded),
              ),
              FilledButton.tonalIcon(
                onPressed: controller.canPickImage ? () => _pick(controller) : null,
                icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                label: Text(s.text('导入背景图', 'Import Background')),
              ),
            ],
          ),
          if (controller.loadFailed)
            LocalAssetEmptyContent(
              message: s.text('无法读取工坊默认', 'Unable to load Workshop default'),
              onRetry: controller.canPickImage ? controller.reload : null,
            )
          else if (controller.selection.asset != null)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: controller.canSelectDefault
                      ? () => _confirmRemoveDefault(controller)
                      : null,
                  child: Text(s.text('移除工坊默认', 'Remove Workshop default')),
                ),
                Text(s.text('保留图片与会话自选背景。', 'Keeps the image and per-session custom backgrounds.'), style: caption),
              ],
            ),
          if (truncated == true) ...[
            const SizedBox(height: 8),
            Text(s.text('仅显示部分背景图', 'Showing only part of the backgrounds'), style: caption),
          ],
        ],
      ),
    );
  }

  Widget _catalogStatus(
    BackgroundImageViewModel controller,
    AsyncSnapshot<BackgroundImageCatalogSnapshot?> snapshot,
  ) {
    final s = NyxStrings.of(context);
    if (!controller.storageAvailable) {
      return LocalAssetEmptyContent(message: s.text('背景图暂不可用', 'Backgrounds are currently unavailable'));
    }
    if (!controller.supportsCatalog) {
      return LocalAssetEmptyContent(message: s.text('此存储不提供背景目录', 'This storage does not provide a background catalog'));
    }
    if (snapshot.connectionState == ConnectionState.waiting) {
      return LinearProgressIndicator(semanticsLabel: s.text('正在读取背景图', 'Loading backgrounds'));
    }
    if (snapshot.hasError || snapshot.data == null) {
      return LocalAssetEmptyContent(
        message: s.text('无法读取背景图', 'Unable to load backgrounds'),
        onRetry: () => _retryCatalog(controller),
      );
    }
    return LocalAssetEmptyContent(
      message: snapshot.data!.truncated
          ? s.text('未列出背景图', 'Backgrounds not listed')
          : s.text('暂无背景图', 'No backgrounds yet'),
    );
  }

  Widget _genericImport(BuildContext context) {
    final s = NyxStrings.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        Semantics(
          header: true,
          child: Text(s.text('资源列表', 'Resource List'), style: Theme.of(context).textTheme.titleSmall),
        ),
        const SizedBox(height: 12),
        LocalAssetEmptyContent(message: s.text('列表为空', 'List is empty')),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: widget.onImport,
          icon: const Icon(Icons.file_open_outlined, size: 20),
          label: Text(s.text('选择文件导入', 'Select File to Import')),
        ),
      ],
    );
  }
}
