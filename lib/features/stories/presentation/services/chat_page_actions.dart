// 承载聊天页级对话框、批量删除确认、会话统计与插件导出动作。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/services/chat_session_stats.dart';

import '../widgets/chat_session_stats_dialog.dart';
import 'package:nyx/features/stories/presentation/plugin_host/chat_native_plugin_host.dart';

/// 页面只传当前快照与回调，确认和展示流程集中在服务内。
class ChatPageActions {
  const ChatPageActions._();

  static Future<bool> confirmBatchDelete(
    BuildContext context,
    int count,
  ) async {
    final s = NyxStrings.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          s.text('删除选中的 $count 条消息？', 'Delete $count selected message(s)?'),
        ),
        content: Text(
          s.text(
            '删除后无法恢复，也不再发送给模型。',
            'Deleted messages cannot be restored and will no longer be sent to the model.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(s.cancel),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(s.delete),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  static Future<void> showSessionStats(
    BuildContext context,
    ChatSession session,
  ) {
    return showChatSessionStats(
      context,
      title: session.character.name,
      stats: ChatSessionStats.of(
        session.messageStream,
        createdAt: session.createdAt,
        now: DateTime.now(),
      ),
    );
  }

  /// 当前卡片运行时插件声明的导出动作；插件未接管时返回空表。
  static List<({String label, VoidCallback onExport})> pluginExports(
    BuildContext context,
    ChatNativePluginHost? host,
  ) {
    if (host == null) return const [];
    return [
      for (final item in host.registry.exporters)
        (
          label: item.value.label,
          onExport: () => unawaited(
            host.runExporter(item.value).catchError((Object _) {
              if (context.mounted) {
                showNyxNotice(
                  context,
                  NyxStrings.tr(context, '导出失败，请重试', 'Export failed. Please try again.'),
                  isError: true,
                );
              }
              return false;
            }),
          ),
        ),
    ];
  }
}
