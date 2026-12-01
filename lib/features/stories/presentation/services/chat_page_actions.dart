// 承载聊天页级对话框、批量删除确认、会话统计与插件导出动作。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/services/chat_session_stats.dart';

import '../widgets/chat_session_stats_dialog.dart';
import 'chat_native_plugin_host.dart';

/// 页面只传当前快照与回调，确认和展示流程集中在服务内。
class ChatPageActions {
  const ChatPageActions._();

  static Future<void> showNativeCardDiagnostics(
    BuildContext context,
    List<NyxCardNativeDiagnostic> diagnostics,
  ) {
    if (diagnostics.isEmpty || !context.mounted) return Future.value();
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('NyxCard 诊断'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final diagnostic in diagnostics)
                ListTile(
                  dense: true,
                  title: Text(diagnostic.message),
                  subtitle: Text(diagnostic.path),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  static Future<bool> confirmBatchDelete(
    BuildContext context,
    int count,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除选中的 $count 条消息？'),
        content: const Text('删除后无法恢复，也不再发送给模型。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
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
                showNyxNotice(context, '导出失败，请重试', isError: true);
              }
              return false;
            }),
          ),
        ),
    ];
  }
}
