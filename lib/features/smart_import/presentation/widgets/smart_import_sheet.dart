// 提供尚未接入文件流程的智能导入说明弹层，不选择、解析或保存文件。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/smart_import/presentation/widgets/smart_import_header.dart';
import 'package:nyx/features/smart_import/presentation/widgets/smart_import_options.dart';
import 'package:nyx/features/smart_import/presentation/widgets/smart_import_preview.dart';
import 'package:nyx/features/smart_import/presentation/widgets/smart_import_source.dart';

/// Presentational content for an app-owned smart-import modal sheet.
///
/// The host supplies the route, drag handle and top safe area; this content
/// handles the keyboard inset, bottom safe area and scrolling. No picker,
/// parser or confirmation is wired, so no selection is ever implied.
class SmartImportSheet extends StatelessWidget {
  const SmartImportSheet({super.key, this.characterOnly = false, this.onClose});

  /// Restricts wording to character cards and the no-create disclaimer.
  final bool characterOnly;

  /// Optional local dismissal; defaults to popping the current route.
  final VoidCallback? onClose;

  void _close(BuildContext context) {
    if (onClose != null) {
      onClose!();
      return;
    }
    final navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = characterOnly ? '角色卡导入说明' : '全格式智能嗅探导入';
    final formats = characterOnly
        ? 'PNG tEXt/iTXt · JSON SCHEMA · CHARX'
        : 'PNG tEXt/iTXt · JSON SCHEMA · .TPG · .ZIP';
    final sourceDescription = characterOnly
        ? '可导入 PNG 角色卡、JSON 或 CHARX。'
        : '可导入 PNG、JSON、.tpg 或 .zip。';
    final supported = characterOnly
        ? '支持格式：PNG 角色卡、JSON、CHARX'
        : '支持格式：PNG、JSON、.tpg、.zip';
    final disclaimer = characterOnly
        ? '文件选择、解析与保存尚未接入，本次预览不会创建角色。'
        : '文件选择、解析与保存尚未接入，本次预览不会创建任何内容。';

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final horizontal = constraints.maxWidth < 360 ? 20.0 : 28.0;
            return SingleChildScrollView(
              primary: false,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SmartImportHeader(
                      title: title,
                      formats: formats,
                      onClose: () => _close(context),
                    ),
                    const SizedBox(height: 20),
                    SmartImportSource(
                      description: sourceDescription,
                      supported: supported,
                    ),
                    const SizedBox(height: 24),
                    Divider(color: colors.outlineVariant, height: 1),
                    const SizedBox(height: 24),
                    SmartImportPreview(
                      emptyHint: characterOnly
                          ? '选择角色卡后才会显示解析结果。'
                          : '选择文件后才会显示嗅探与解析结果。',
                    ),
                    const SizedBox(height: 24),
                    Divider(color: colors.outlineVariant, height: 1),
                    const SizedBox(height: 24),
                    SmartImportOptions(
                      note: characterOnly
                          ? '归类与动作选项将在角色卡解析后可用；仅支持角色卡。'
                          : '归类与动作选项将在文件解析后可用。',
                      disclaimer: disclaimer,
                    ),
                    const SizedBox(height: 28),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: () => _close(context),
                      child: const Text('知道了', textAlign: TextAlign.center),
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
