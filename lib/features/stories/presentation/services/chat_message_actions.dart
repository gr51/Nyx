// 连接单条消息可见性操作、隐藏撤销和删除确认，不持有页面状态。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';

import 'package:nyx/features/translate/domain/models/translation_language.dart';
import 'package:nyx/features/translate/presentation/widgets/translation_language_picker.dart';

import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../view_models/chat_generation_attempt.dart';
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('创建分支？'),
        content: const Text('复制当前对话及会话设置，原对话保持不变。草稿和插件授权不复制，不会自动发送。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('创建分支'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    if (!await model.forkMessage(target) && context.mounted) {
      showNyxNotice(context, '分支未创建或会话已变化，请重试。', isError: true);
    }
  }

  void resend(ChatMessageTarget? target, String text) {
    if (!context.mounted) return;
    if (target != null && model.isMessageCurrent(target)) {
      final turn = target.turn;
      if (turn != null &&
          model.turns.isNotEmpty &&
          model.turns.last.id == turn.id &&
          model.canRegenerate) {
        if (!model.regenerateLast()) {
          _messageChanged();
        }
        return;
      }
    }
    final payload = text.trim();
    if (payload.isEmpty || !model.send(payload)) {
      _messageChanged();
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

  /// 收集本轮临时重写意见并重新生成最新一条回复，原版本保留为候选。
  Future<void> regenerateWithGuidance(ChatMessageTarget target) async {
    if (!context.mounted) return;
    final controller = TextEditingController();
    const presets = ['更精炼紧凑', '增加心理描写', '放慢剧情节奏', '加强情绪张力'];
    String? guidance;
    try {
      guidance = await showDialog<String>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setState) => AlertDialog(
            title: const Text('带意见重写'),
            scrollable: true,
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: controller,
                    autofocus: true,
                    minLines: 3,
                    maxLines: 6,
                    maxLength: ChatGenerationAttempt.maxGuidanceLength,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      hintText: '输入本轮修改要求，例如：保留事件经过，减少旁白，增加对白细节',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final preset in presets)
                        Builder(
                          builder: (context) {
                            final current = controller.text.trim();
                            final alreadyAdded = current.contains(preset);
                            final candidate = current.isEmpty
                                ? preset
                                : '$current；$preset';
                            final fits =
                                candidate.length <=
                                ChatGenerationAttempt.maxGuidanceLength;
                            return ActionChip(
                              label: Text(preset),
                              onPressed: alreadyAdded || !fits
                                  ? null
                                  : () {
                                      controller.text = candidate;
                                      controller.selection =
                                          TextSelection.collapsed(
                                            offset: controller.text.length,
                                          );
                                      setState(() {});
                                    },
                            );
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: controller.text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(context, controller.text.trim()),
                child: const Text('重写'),
              ),
            ],
          ),
        ),
      );
    } finally {
      controller.dispose();
    }
    if (guidance == null || guidance.isEmpty || !context.mounted) return;
    if (!model.isMessageCurrent(target) ||
        model.turns.isEmpty ||
        model.turns.last.id != target.turn?.id ||
        !model.regenerateLast(guidance: guidance)) {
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

  /// 选择目标语言后翻译本条消息；同一页面同时只进行一次翻译。
  Future<void> translate(ChatMessageTarget target) async {
    final id = target.record?.id;
    if (!context.mounted || id == null || !model.isMessageCurrent(target)) {
      return;
    }
    if (_translating) {
      showNyxNotice(context, '正在翻译，请稍候', isError: true);
      return;
    }
    final language = await pickTranslationLanguage(context);
    if (language == null || !context.mounted) return;
    if (!model.isMessageCurrent(target)) return _messageChanged();
    await _runTranslation([id], language);
  }

  static bool _translating = false;

  Future<void> _runTranslation(
    List<String> ids,
    TranslationLanguage language,
  ) async {
    final started = model.translateMessages(ids, language);
    if (started == null) {
      showNyxNotice(context, '没有可翻译的内容，或当前会话暂时无法编辑', isError: true);
      return;
    }
    _translating = true;
    showNyxNotice(
      context,
      '正在翻译为${language.label}…',
      actionLabel: '取消',
      onAction: started.job.cancel,
      duration: const Duration(seconds: 6),
    );
    try {
      final inserted = await started.done;
      if (!context.mounted || started.job.isCancelled) return;
      if (inserted) {
        showNyxNotice(context, '译文已插入原消息之后');
      } else {
        _messageChanged();
      }
    } on ChatFailure catch (failure) {
      if (context.mounted) {
        showNyxNotice(
          context,
          translationFailureText(failure.kind),
          isError: true,
        );
      }
    } catch (_) {
      if (context.mounted) {
        showNyxNotice(context, '翻译失败，请重试', isError: true);
      }
    } finally {
      _translating = false;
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
