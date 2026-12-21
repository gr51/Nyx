// 组装按内容识别的单文件导入流程，预览确认后返回结果，保存期间阻止关闭。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';

import '../../domain/models/smart_import_detection.dart';
import '../../domain/models/smart_import_preview.dart';
import '../view_models/smart_import_view_model.dart';
import 'smart_import_feedback.dart';
import 'smart_import_header.dart';
import 'smart_import_layout.dart';
import 'smart_import_result_preview.dart';

/// The caller owns and disposes [viewModel] after the modal route has left.
class SmartImportSheet extends StatelessWidget {
  const SmartImportSheet({
    super.key,
    required this.viewModel,
    this.onOpenDedicated,
    this.onClose,
  });

  final SmartImportViewModel viewModel;
  final ValueChanged<SmartImportKind>? onOpenDedicated;
  final VoidCallback? onClose;

  void _close(BuildContext context) {
    if (!viewModel.busy) {
      if (onClose case final close?) {
        close();
      } else {
        Navigator.of(context).maybePop();
      }
    }
  }

  Future<void> _confirm(BuildContext context) async {
    final confirmed = await viewModel.confirm();
    if (context.mounted &&
        confirmed &&
        ModalRoute.isCurrentOf(context) == true) {
      Navigator.of(context).pop(viewModel.result);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: viewModel,
    builder: (context, _) {
      final preview = viewModel.preview;
      final busy = viewModel.busy;
      final s = NyxStrings.of(context);
      return PopScope<SmartImportResult>(
        canPop: !busy,
        child: SmartImportLayout(
          footer: OverflowBar(
            alignment: MainAxisAlignment.end,
            overflowAlignment: OverflowBarAlignment.end,
            spacing: 8,
            overflowSpacing: 8,
            children: [
              TextButton(
                onPressed: busy ? null : () => _close(context),
                child: Text(s.cancel),
              ),
              if (preview == null || preview.canImport)
                FilledButton(
                  key: const Key('smart-import-confirm'),
                  onPressed: busy || preview?.canImport != true
                      ? null
                      : () => _confirm(context),
                  child: Text(s.text('确认导入', 'Import')),
                )
              else if (onOpenDedicated != null &&
                  (preview.kind == SmartImportKind.plugin ||
                      preview.kind == SmartImportKind.modelConfiguration))
                FilledButton(
                  key: const Key('smart-import-dedicated'),
                  onPressed: busy
                      ? null
                      : () {
                          Navigator.of(context).pop();
                          onOpenDedicated!(preview.kind);
                        },
                  child: Text(
                    preview.kind == SmartImportKind.plugin
                        ? s.text('前往插件', 'Go to Plugins')
                        : s.text('前往模型配置', 'Go to Model Configuration'),
                  ),
                ),
            ],
          ),
          children: [
            SmartImportHeader(
              title: s.text('智能导入', 'Smart Import'),
              formats: s.text(
                '角色卡、预设、世界书、正则、快捷短语与资源包',
                'Character cards, presets, worldbooks, regex, quick phrases, and resource bundles',
              ),
              onClose: busy ? null : () => _close(context),
            ),
            const SizedBox(height: 20),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                key: const Key('smart-import-pick'),
                onPressed: busy ? null : viewModel.pick,
                icon: const Icon(Icons.file_open_outlined),
                label: Text(preview == null
                    ? s.text('选择文件', 'Choose File')
                    : s.text('重新选择', 'Choose Another File')),
              ),
            ),
            if (busy) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(
                semanticsLabel: viewModel.phase == SmartImportPhase.saving
                    ? s.text('导入中', 'Importing')
                    : s.text('读取文件', 'Reading file'),
              ),
            ],
            if (viewModel.error case final error?) ...[
              const SizedBox(height: 16),
              NyxStatusBanner(message: smartImportErrorLabel(error, s)),
            ],
            if (preview != null) ...[
              const SizedBox(height: 20),
              SmartImportResultPreview(preview: preview, busy: busy),
            ],
          ],
        ),
      );
    },
  );
}
