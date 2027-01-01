// 连接单条消息可见性操作、隐藏撤销和删除确认，不持有页面状态。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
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
    final s = NyxStrings.of(context);
    if (!model.setMessageVisibility(target, value)) {
      showNyxNotice(
        context,
        s.text('消息已变化，请重新操作', 'Message changed. Please try again.'),
        isError: true,
      );
      return;
    }
    if (value != ChatMessageVisibility.hidden) return;
    final undo = model.captureMessage(target.part, target.turn?.id);
    showNyxNotice(
      context,
      s.text('消息已隐藏，不再发送给模型', 'Message hidden and will no longer be sent to the model.'),
      actionLabel: undo == null ? null : s.text('撤销', 'Undo'),
      onAction: undo == null ? null : () => change(undo, target.visibility),
      duration: const Duration(seconds: 6),
    );
  }

  Future<void> fork(ChatMessageTarget target) async {
    if (!context.mounted || !model.canForkMessage(target)) return;
    final s = NyxStrings.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(s.text('创建分支？', 'Create branch?')),
        content: Text(
          s.text(
            '复制当前对话及会话设置，原对话保持不变。草稿和插件授权不复制，不会自动发送。',
            'Duplicate the current chat and session settings without changing the original. Drafts and plugin grants are not copied, and nothing will be sent automatically.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(s.text('创建分支', 'Create Branch')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    if (!await model.forkMessage(target) && context.mounted) {
      showNyxNotice(
        context,
        s.text('分支未创建或会话已变化，请重试。', 'Branch was not created or the session changed. Please retry.'),
        isError: true,
      );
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
    if (payload.isEmpty || !model.resendHistoryMessage(payload)) {
      _messageChanged();
    }
  }

  Future<void> regenerate(ChatMessageTarget target) async {
    if (!context.mounted) return;
    final s = NyxStrings.of(context);
    if (ChatPreferencesScope.confirmationsOf(context).confirmBeforeRegenerate) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(s.text('重新生成回复？', 'Regenerate reply?')),
          content: Text(
            s.text('将基于当前上下文重新生成一条新回复。', 'Generate a new reply based on the current context.'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(s.text('重新生成', 'Regenerate')),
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
    final s = NyxStrings.of(context);
    final controller = TextEditingController();
    final presets = [
      s.text('更精炼紧凑', 'More concise and tight'),
      s.text('增加心理描写', 'More inner thoughts'),
      s.text('放慢剧情节奏', 'Slower story pacing'),
      s.text('加强情绪张力', 'Stronger emotional tension'),
    ];
    final separator = s.isEnglish ? '; ' : '；';
    String? guidance;
    try {
      guidance = await showDialog<String>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setState) => AlertDialog(
            title: Text(s.text('带意见重写', 'Rewrite with Guidance')),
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
                    decoration: InputDecoration(
                      hintText: s.text(
                        '输入本轮修改要求，例如：保留事件经过，减少旁白，增加对白细节',
                        'Describe how to revise this reply, e.g. keep the events, reduce narration, add more dialogue detail',
                      ),
                      border: const OutlineInputBorder(),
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
                                : '$current$separator$preset';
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
                child: Text(s.cancel),
              ),
              FilledButton(
                onPressed: controller.text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(context, controller.text.trim()),
                child: Text(s.text('重写', 'Rewrite')),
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
    final s = NyxStrings.of(context);
    if (ChatPreferencesScope.confirmationsOf(context).confirmBeforeDelete) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(s.text('删除当前版本？', 'Delete this version?')),
          content: Text(s.text('其他回复版本会保留。', 'Other reply versions will be kept.')),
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
      showNyxNotice(
        context,
        NyxStrings.tr(context, '正在翻译，请稍候', 'Translation in progress. Please wait.'),
        isError: true,
      );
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
    final s = NyxStrings.of(context);
    final started = model.translateMessages(ids, language);
    if (started == null) {
      showNyxNotice(
        context,
        s.text('没有可翻译的内容，或当前会话暂时无法编辑', 'Nothing to translate, or the current session cannot be edited right now.'),
        isError: true,
      );
      return;
    }
    _translating = true;
    final dismissProgress = showNyxNotice(
      context,
      s.text('正在翻译为${language.label}…', 'Translating to ${language.label}…'),
      actionLabel: s.cancel,
      onAction: started.job.cancel,
      // 翻译进行中必须保留取消入口，完成或失败时由调用方关闭。
      persistent: true,
    );
    try {
      final inserted = await started.done;
      dismissProgress();
      if (!context.mounted || started.job.isCancelled) return;
      if (!inserted) {
        _messageChanged();
      }
    } on ChatFailure catch (failure) {
      dismissProgress();
      if (context.mounted) {
        showNyxNotice(
          context,
          translationFailureText(failure.kind, NyxStrings.of(context)),
          isError: true,
        );
      }
    } catch (_) {
      dismissProgress();
      if (context.mounted) {
        showNyxNotice(
          context,
          s.text('翻译失败，请重试', 'Translation failed. Please retry.'),
          isError: true,
        );
      }
    } finally {
      _translating = false;
    }
  }

  void _messageChanged() => showNyxNotice(
    context,
    NyxStrings.tr(context, '消息已变化，请重新操作', 'Message changed. Please try again.'),
    isError: true,
  );

  Future<void> delete(ChatMessageTarget target) async {
    if (!context.mounted || !model.isMessageCurrent(target)) return;
    final s = NyxStrings.of(context);
    if (ChatPreferencesScope.confirmationsOf(context).confirmBeforeDelete) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(s.text('删除这条消息？', 'Delete this message?')),
          content: Text(
            s.text(
              '仅删除这条消息，删除后无法恢复，也不再发送给模型。',
              'Only this message will be deleted. It cannot be restored and will no longer be sent to the model.',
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
      if (confirmed != true || !context.mounted) return;
    }
    change(target, ChatMessageVisibility.deleted);
  }
}
