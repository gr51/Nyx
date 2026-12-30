// 在更多资源或会话列表提供显式聊天文件交换入口及简短失败反馈。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_action_sheet.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';
import 'package:nyx/app/theme/nyx_theme.dart';

class ChatTransferActions extends StatelessWidget {
  const ChatTransferActions({
    super.key,
    this.onImport,
    this.onExportJsonl,
    this.onExportText,
    this.onExportMarkdown,
    this.onExportCardState,
    this.onImportCardState,
    this.error,
    this.asDrawerTile = false,
    this.pluginExports = const [],
  });

  final VoidCallback? onImport;
  final VoidCallback? onExportJsonl;
  final VoidCallback? onExportText;
  final VoidCallback? onExportMarkdown;
  final VoidCallback? onExportCardState;
  final VoidCallback? onImportCardState;
  final String? error;
  final bool asDrawerTile;

  /// 插件导出器：菜单标签与执行回调。
  final List<({String label, VoidCallback onExport})> pluginExports;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final enabled =
        onImport != null ||
        onExportJsonl != null ||
        onExportText != null ||
        onExportMarkdown != null ||
        onExportCardState != null ||
        onImportCardState != null ||
        pluginExports.isNotEmpty;
    final actions = <NyxSheetAction<VoidCallback>>[
      NyxSheetAction(
        value: () => onImport?.call(),
        label: s.text('导入聊天记录', 'Import chat'),
        icon: Icons.file_download_outlined,
        enabled: onImport != null,
      ),
      if (onExportJsonl != null)
        NyxSheetAction(
          value: onExportJsonl!,
          label: s.text('导出 Nyx 聊天', 'Export Nyx chat'),
          icon: Icons.file_upload_outlined,
        ),
      NyxSheetAction(
        value: () => onExportText?.call(),
        label: s.text('导出原文 TXT', 'Export TXT'),
        icon: Icons.description_outlined,
        enabled: onExportText != null,
      ),
      NyxSheetAction(
        value: () => onExportMarkdown?.call(),
        label: s.text('导出原文 Markdown', 'Export Markdown'),
        icon: Icons.article_outlined,
        enabled: onExportMarkdown != null,
      ),
      if (onExportCardState != null)
        NyxSheetAction(
          value: onExportCardState!,
          label: s.text('导出卡状态 JSON', 'Export card state JSON'),
          icon: Icons.data_object_rounded,
        ),
      if (onImportCardState != null)
        NyxSheetAction(
          value: onImportCardState!,
          label: s.text('导入卡状态 JSON', 'Import card state JSON'),
          icon: Icons.input_rounded,
        ),
      for (final item in pluginExports)
        NyxSheetAction(
          value: item.onExport,
          label: item.label,
          icon: Icons.extension_outlined,
        ),
    ];

    Future<void> openSheet() async {
      final callback = await showNyxActionSheet<VoidCallback>(
        context: context,
        title: s.text('聊天文件', 'Chat files'),
        actions: actions,
      );
      if (callback == null || !context.mounted) return;
      callback();
    }

    final menuButton = InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: enabled ? openSheet : null,
      child: asDrawerTile
          ? ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 10, 10),
                child: Row(
                  children: [
                    Icon(
                      Icons.folder_zip_outlined,
                      size: 20,
                      color: enabled ? nyx.muted : theme.disabledColor,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        s.text('聊天文件', 'Chat files'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: enabled ? nyx.text : theme.disabledColor,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: enabled
                          ? nyx.muted.withValues(alpha: 0.72)
                          : theme.disabledColor,
                    ),
                  ],
                ),
              ),
            )
          : ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.folder_zip_outlined,
                      size: 18,
                      color: enabled
                          ? colors.onSurfaceVariant
                          : colors.onSurface.withValues(alpha: 0.38),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        s.text('聊天文件', 'Chat files'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: enabled
                              ? colors.onSurface
                              : colors.onSurface.withValues(alpha: 0.38),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (asDrawerTile)
          menuButton
        else
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: colors.outlineVariant.withValues(alpha: 0.7),
                width: 0.8,
              ),
            ),
            child: menuButton,
          ),
        if (error != null)
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              asDrawerTile ? 14 : 0,
              6,
              asDrawerTile ? 14 : 0,
              asDrawerTile ? 8 : 0,
            ),
            child: NyxStatusBanner(compact: true, message: error!),
          ),
      ],
    );
  }
}

Future<bool> confirmReadableExport(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) {
        final s = NyxStrings.of(context);
        return AlertDialog(
          title: Text(s.text('导出对话原文', 'Export transcript')),
          scrollable: true,
          content: Text(
            s.text(
              '导出可见或折叠的正文，不包含隐藏、删除消息、草稿和提示词配置。',
              'Exports visible and folded messages. Excludes hidden/deleted messages, drafts, and prompt settings.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(s.text('导出', 'Export')),
            ),
          ],
        );
      },
    ) ??
    false;

/// 展示并复制独立的版本化 NyxCard 会话状态 JSON。
Future<void> showCardStateExportDialog(
  BuildContext context,
  String jsonText,
) async {
  await showDialog<void>(
    context: context,
    builder: (context) {
      final s = NyxStrings.of(context);
      return AlertDialog(
        title: Text(s.text('导出卡状态 JSON', 'Export card state JSON')),
        scrollable: true,
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SelectableText(
            jsonText,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(s.close),
          ),
          FilledButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: jsonText));
              if (context.mounted) Navigator.pop(context);
            },
            child: Text(s.text('复制 JSON', 'Copy JSON')),
          ),
        ],
      );
    },
  );
}

/// 粘贴并校验独立的 NyxCard 会话状态 JSON，按会话 CAS 写入。
Future<void> showCardStateImportDialog(
  BuildContext context,
  Future<bool> Function(String jsonText) onImport,
) async {
  final controller = TextEditingController();
  String? error;
  var busy = false;
  try {
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          final s = NyxStrings.of(context);
          return AlertDialog(
            title: Text(s.text('导入卡状态 JSON', 'Import card state JSON')),
            scrollable: true,
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: controller,
                    maxLines: 8,
                    decoration: InputDecoration(
                      hintText: s.text(
                        '粘贴 format="nyx_card_state" 的 JSON 快照',
                        'Paste a JSON snapshot with format="nyx_card_state"',
                      ),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: NyxStatusBanner(compact: true, message: error!),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(context),
                child: Text(s.cancel),
              ),
              FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        setState(() {
                          busy = true;
                          error = null;
                        });
                        try {
                          final applied = await onImport(controller.text);
                          if (!context.mounted) return;
                          if (applied) {
                            Navigator.pop(context);
                            return;
                          }
                          setState(() {
                            busy = false;
                            error = s.text(
                              '会话已变化或当前不可编辑，请重试。',
                              'Session changed or cannot be edited. Please try again.',
                            );
                          });
                        } on FormatException catch (failure) {
                          if (!context.mounted) return;
                          setState(() {
                            busy = false;
                            error = failure.message;
                          });
                        } catch (_) {
                          if (!context.mounted) return;
                          setState(() {
                            busy = false;
                            error = s.text(
                              '无法解析卡状态 JSON，请检查格式。',
                              'Could not parse card state JSON. Check the format.',
                            );
                          });
                        }
                      },
                child: Text(s.importLabel),
              ),
            ],
          );
        },
      ),
    );
  } finally {
    controller.dispose();
  }
}
