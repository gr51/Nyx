// 连接单条消息可见性操作、隐藏撤销和删除确认，不持有页面状态。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';

import '../../domain/models/chat_message_visibility.dart';
import '../view_models/chat_message_target.dart';
import '../view_models/chat_view_model.dart';
import '../widgets/chat_preferences_scope.dart';

final class ChatMessageActions {
  const ChatMessageActions(this.context, this.model);
  final BuildContext context;
  final ChatViewModel model;

  void change(ChatMessageTarget target, ChatMessageVisibility value) {
    if (!context.mounted) return;
    if (!model.setMessageVisibility(target, value)) {
      showNyxNotice(context, '消息已变化，请重新操作', isError: true);
      return;
    }
    if (value != ChatMessageVisibility.hidden) return;
    final undo = model.captureMessage(target.part, target.turn?.id);
    showNyxNotice(
      context,
      '消息已隐藏，不再发送给模型',
      actionLabel: undo == null ? null : '撤销',
      onAction: undo == null ? null : () => change(undo, target.visibility),
    );
  }

  Future<void> fork(ChatMessageTarget target) async {
    if (!context.mounted || !model.canForkMessage(target)) return;
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('创建分支？'),
      content: const Text('复制当前对话及会话设置，原对话保持不变。草稿和插件授权不复制，不会自动发送。'),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('创建分支'))]));
    if (confirmed != true || !context.mounted) return;
    if (!await model.forkMessage(target) && context.mounted) {
      showNyxNotice(context, '分支未创建或会话已变化，请重试。', isError: true);
    }
  }

  Future<void> regenerate(ChatMessageTarget target) async {
    if (!context.mounted) return;
    if (ChatPreferencesScope.confirmationsOf(context).confirmBeforeRegenerate) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('重新生成回复？'),
          content: const Text('将基于当前上下文重新生成一条新回复。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('重新生成'),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
    }
    if (!model.isMessageCurrent(target) ||
        model.turns.isEmpty ||
        model.turns.last.id != target.turn?.id ||
        !model.regenerateLast()) {
      _messageChanged();
    }
  }

  void continueLast(ChatMessageTarget target) {
    if (!context.mounted) return;
    if (!model.isMessageCurrent(target) ||
        model.turns.isEmpty ||
        model.turns.last.id != target.turn?.id ||
        !model.continueLast()) {
      _messageChanged();
    }
  }

  Future<void> deleteReply(ChatMessageTarget target) async {
    if (!context.mounted || !model.canDeleteReply(target)) return;
    if (ChatPreferencesScope.confirmationsOf(context).confirmBeforeDelete) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('删除当前版本？'),
          content: const Text('其他回复版本会保留。'),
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
      if (confirmed != true || !context.mounted) return;
    }
    if (!model.deleteReply(target)) {
      _messageChanged();
    }
  }

  void _messageChanged() =>
      showNyxNotice(context, '消息已变化，请重新操作', isError: true);

  Future<void> delete(ChatMessageTarget target) async {
    if (!context.mounted || !model.isMessageCurrent(target)) return;
    if (ChatPreferencesScope.confirmationsOf(context).confirmBeforeDelete) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('删除这条消息？'),
          content: const Text('仅删除这条消息，删除后无法恢复，也不再发送给模型。'),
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
      if (confirmed != true || !context.mounted) return;
    }
    change(target, ChatMessageVisibility.deleted);
  }
}
