// 连接单条消息可见性操作、隐藏撤销和删除确认，不持有页面状态。
import 'package:material_ui/material_ui.dart';

import '../../domain/models/chat_message_visibility.dart';
import '../view_models/chat_message_target.dart';
import '../view_models/chat_view_model.dart';

final class ChatMessageActions {
  const ChatMessageActions(this.context, this.model);
  final BuildContext context;
  final ChatViewModel model;

  void change(ChatMessageTarget target, ChatMessageVisibility value) {
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (!model.setMessageVisibility(target, value)) {
      messenger.showSnackBar(const SnackBar(content: Text('消息已变化，请重新操作')));
      return;
    }
    if (value != ChatMessageVisibility.hidden) return;
    final undo = model.captureMessage(target.part, target.turn?.id);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: const Text('消息已隐藏，不再发送给模型'),
        action: SnackBarAction(label: '撤销', onPressed: () {
          if (undo != null) change(undo, target.visibility);
        }),
      ));
  }

  Future<void> delete(ChatMessageTarget target) async {
    if (!context.mounted || !model.isMessageCurrent(target)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这条消息？'),
        content: const Text('仅删除这条消息，删除后无法恢复，也不再发送给模型。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('删除')),
        ],
      ),
    );
    if (confirmed == true && context.mounted) change(target, ChatMessageVisibility.deleted);
  }
}
