// 以气泡或小说排版展示单条对话、替代回复与状态，并承接消息操作。
import 'dart:async' show Timer;
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:nyx/features/appearance/presentation/widgets/custom_style_scope.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/personas/presentation/widgets/persona_avatar.dart';

import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_extension_views.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';
import 'package:nyx/features/image_generation/presentation/widgets/chat_message_generated_images.dart';
import 'package:nyx/features/image_generation/presentation/widgets/image_generation_scope.dart';

import '../../domain/models/chat_bookmark.dart';
import '../../domain/models/chat_message_visibility.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/services/chat_reasoning_splitter.dart';
import '../../domain/services/chat_tts_narration.dart';
import '../../domain/services/chat_tts_service.dart';
import '../../domain/services/stage_action_parser.dart';
import '../../domain/services/story_volume_recall.dart';
import 'chat_appearance_scope.dart';
import 'chat_inline_card_scope.dart';
import 'chat_markdown_body.dart';
import 'chat_image_strip.dart';
import '../../domain/models/chat_image_attachment.dart';
import 'chat_compatibility_surface.dart';
import 'chat_search_text.dart';
import 'chat_speech_scope.dart';
import 'galgame_replies.dart';
import 'message_context_sheet.dart';
import 'nyx_streaming_indicator.dart';

part 'chat_dialogue_message_parts.dart';

typedef ChatReplyControls = ({
  int index,
  int total,
  VoidCallback? previous,
  VoidCallback? next,
});

/// 为消息槽位提供真实会话；避免从显示正文和候选索引反推表格提取来源。
class ChatMessageSourceScope extends InheritedWidget {
  const ChatMessageSourceScope({
    super.key,
    required this.readSession,
    this.characterRepository,
    required super.child,
  });

  final ChatSession? Function() readSession;
  final CharacterRepository? characterRepository;

  static ChatMessageSourceScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatMessageSourceScope>();

  /// 只读取一次，不订阅；供点击回调取当前会话。
  static ChatMessageSourceScope? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ChatMessageSourceScope>();

  /// 当前会话人设的头像引用；没有会话、人设或头像时为 null。
  static String? personaAvatarIdOf(BuildContext context) =>
      maybeOf(context)?.readSession()?.persona?.avatarId;

  @override
  bool updateShouldNotify(ChatMessageSourceScope oldWidget) =>
      oldWidget.readSession != readSession ||
      oldWidget.characterRepository != characterRepository;
}

/// A conversation turn. Alternatives are additional versions of [body].
class ChatDialogueMessage extends StatelessWidget {
  const ChatDialogueMessage({
    super.key,
    required this.body,
    this.images = const [],
    required this.isUser,
    this.sourceMessageId,
    this.sourceRecordId,
    this.sourceSwipeIndex,
    this.compatibilityMessageKey,
    this.imageMessageKey,
    this.speaker,
    this.portrait,
    this.alternatives = const [],
    this.replyControls,
    this.greetingControls,
    this.onRegenerate,
    this.onRegenerateWithGuidance,
    this.onContinue,
    this.onDeleteReply,
    this.onTranslate,
    this.onCopy,
    this.onResend,
    this.onEdit,
    this.onHide,
    this.onFold,
    this.onDelete,
    this.bookmark,
    this.onBookmark,
    this.onFork,
    this.onSelectToHere,
    this.batchSelected = false,
    this.onToggleBatchSelect,
    this.bookmarked = false,
    this.isFolded = false,
    this.isHidden = false,
    this.statusLabel,
    this.reasoning,
    this.isStreaming = false,
    this.nonStreaming = false,
    this.hasInlineCardSlot = false,
  });

  final String body;
  final List<ChatImageAttachment> images;
  final bool isUser;
  final String? sourceMessageId;
  final String? sourceRecordId;
  final int? sourceSwipeIndex;
  final String? compatibilityMessageKey;
  final String? imageMessageKey;
  final String? speaker;
  final ImageProvider<Object>? portrait;
  final List<String> alternatives;
  final ChatReplyControls? replyControls;
  final Widget? greetingControls;
  final VoidCallback? onRegenerate;
  final VoidCallback? onRegenerateWithGuidance;
  final VoidCallback? onContinue;
  final VoidCallback? onDeleteReply;

  /// 翻译本条消息，译文作为新消息插在其后。
  final VoidCallback? onTranslate;
  final VoidCallback? onCopy;
  final VoidCallback? onResend;
  final VoidCallback? onEdit;
  final VoidCallback? onHide;
  final VoidCallback? onFold;
  final VoidCallback? onDelete;
  final ChatBookmark? bookmark;
  final VoidCallback? onBookmark;
  final VoidCallback? onFork;
  final VoidCallback? onSelectToHere;
  final bool batchSelected;
  final VoidCallback? onToggleBatchSelect;
  final bool bookmarked;
  final bool isFolded;
  final bool isHidden;
  final String? statusLabel;
  final String? reasoning;
  final bool isStreaming;
  final bool nonStreaming;
  final bool hasInlineCardSlot;

  String get speakerLabel => speakerLabelFor();

  String speakerLabelFor([NyxStrings? s]) {
    final name = speaker?.trim();
    if (name != null && name.isNotEmpty) return name;
    return isUser
        ? (s?.text('你', 'You') ?? '你')
        : (s?.text('角色', 'Character') ?? '角色');
  }

  int get replyCount =>
      isUser ? 1 : replyControls?.total ?? alternatives.length + 1;

  /// 清理助手正文中的舞台与召回控制指令，供展示、复制与朗读统一使用。
  static String cleanAssistantDisplay(String raw) =>
      StageActionParser.stripDirectives(
        StoryVolumeRecallService.stripDirectives(stripVisibleThoughtTags(raw)),
      );

  String get visibleText => isUser ? body : cleanAssistantDisplay(body);

  String textAt(int replyIndex, [NyxStrings? s]) => isHidden
      ? (s?.text('消息已隐藏', 'Message hidden') ?? '消息已隐藏')
      : isFolded
      ? (s?.text('消息已折叠', 'Message folded') ?? '消息已折叠')
      : replyControls != null || replyIndex == 0
      ? visibleText
      : cleanAssistantDisplay(alternatives[replyIndex - 1]);

  VoidCallback? get onReveal => isHidden
      ? onHide
      : isFolded
      ? onFold
      : null;

  Widget withReply(int replyIndex, [NyxStrings? s]) =>
      replyControls != null || replyIndex == 0
      ? this
      : ChatDialogueMessage(
          key: key,
          body: textAt(replyIndex, s),
          images: images,
          isUser: isUser,
          sourceMessageId: sourceMessageId,
          sourceRecordId: sourceRecordId,
          sourceSwipeIndex: sourceSwipeIndex,
          compatibilityMessageKey: compatibilityMessageKey,
          imageMessageKey: imageMessageKey,
          speaker: speaker,
          portrait: portrait,
          onCopy: onCopy,
          onTranslate: onTranslate,
          greetingControls: greetingControls,
          onEdit: onEdit,
          onHide: onHide,
          onFold: onFold,
          onDelete: onDelete,
          bookmark: bookmark,
          onBookmark: onBookmark,
          onFork: onFork,
          bookmarked: bookmarked,
          isFolded: isFolded,
          isHidden: isHidden,
          statusLabel: statusLabel,
          reasoning: reasoning,
          isStreaming: isStreaming,
          nonStreaming: nonStreaming,
          hasInlineCardSlot: hasInlineCardSlot,
        );

  /// 本条消息的朗读内容：与气泡显示同一份正文，经会话宏展开后再清理。
  /// 隐藏、折叠、生成中或无稳定键的消息不朗读。
  ChatSpeechItem? speechItem(MacroContext? macros) {
    final speechKey = key;
    if (speechKey == null || isHidden || isFolded || isStreaming) return null;
    final text = narrationText(visibleText, macros: macros);
    return text.isEmpty ? null : (key: speechKey, text: text);
  }

  Future<void> showContextSheet(BuildContext context) {
    // 弹层位于独立路由，朗读与生图入口须在打开前从消息所在位置取得。
    final speech = ChatSpeechScope.read(context);
    final imageGen = ImageGenerationScope.maybeOf(context);
    final msgKey = imageMessageKey ?? compatibilityMessageKey ?? sourceRecordId;
    final item = speech == null ? null : speechItem(speech.macros());
    final speaking = speech?.controller.speakingKey != null;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (context) => MessageContextSheet(
        preview: isHidden || isFolded ? null : visibleText,
        onCopy: onCopy,
        onResend: _dismissThen(context, onResend),
        onSpeak: item == null
            ? null
            : _dismissThen(context, () => speech!.controller.speak([item])),
        onSpeakAll: speech == null
            ? null
            : _dismissThen(
                context,
                () => speech.controller.speak(speech.conversation()),
              ),
        onStopSpeaking: speaking
            ? _dismissThen(context, speech!.controller.stop)
            : null,
        onTranslate: _dismissThen(context, onTranslate),
        onGenerateImage: imageGen == null || imageGen.sessionId == null
            ? null
            : _dismissThen(context, () {
                final cleanedScene = isHidden || isFolded
                    ? null
                    : narrationText(visibleText, macros: speech?.macros());
                imageGen.onOpenStudio(
                  messageKey: msgKey,
                  sceneText: cleanedScene != null && cleanedScene.isNotEmpty
                      ? cleanedScene
                      : null,
                );
              }),
        onEdit: onEdit == null
            ? null
            : () {
                Navigator.pop(context);
                onEdit!();
              },
        onHide: _dismissThen(context, onHide),
        onFold: _dismissThen(context, onFold),
        onDelete: _dismissThen(context, onDelete),
        onRegenerate: _dismissThen(context, onRegenerate),
        onRegenerateWithGuidance: _dismissThen(
          context,
          onRegenerateWithGuidance,
        ),
        onContinue: _dismissThen(context, onContinue),
        onDeleteReply: _dismissThen(context, onDeleteReply),
        onBookmark: _dismissThen(context, onBookmark),
        onFork: _dismissThen(context, onFork),
        onSelectToHere: _dismissThen(context, onSelectToHere),
        bookmarked: bookmarked,
        isFolded: isFolded,
        isHidden: isHidden,
      ),
    );
  }

  VoidCallback? _dismissThen(BuildContext context, VoidCallback? action) =>
      action == null
      ? null
      : () {
          Navigator.pop(context);
          action();
        };

  Map<String, Object?> buildPluginContext(BuildContext context) {
    final data = <String, Object?>{
      'isUser': isUser,
      'isHidden': isHidden,
      'isFolded': isFolded,
      'isStreaming': isStreaming,
      'isSearching':
          context.dependOnInheritedWidgetOfExactType<ChatSearchModeScope>() !=
          null,
      'body': body,
      'rawText': body,
    };
    final scope = ChatMessageSourceScope.maybeOf(context);
    if (scope == null) {
      return {
        ...data,
        if (sourceMessageId != null) 'sourceMessageId': sourceMessageId,
        if (sourceSwipeIndex != null) 'sourceSwipeIndex': sourceSwipeIndex,
      };
    }
    final session = scope.readSession();
    final turnId = sourceMessageId;
    if (session == null || isUser || isHidden || isFolded || isStreaming) {
      return data;
    }
    if (turnId == null) {
      final opening = session.messageStream.opening;
      final recordId = sourceRecordId;
      if (opening == null ||
          recordId == null ||
          opening.id != recordId ||
          opening.hidden ||
          session.openingVisibility != ChatMessageVisibility.visible) {
        return data;
      }
      final candidateId = opening.candidateIdAt(opening.swipeId);
      if (candidateId == null) return data;
      return {
        ...data,
        'rawText': opening.mes,
        'sourceMessageId': opening.id,
        'sourceSwipeIndex': opening.swipeId,
        'sourceCandidateId': candidateId,
        'sourceSessionRevision': session.revision,
        'isOpening': true,
      };
    }
    final stream = session.messageStream;
    final link = stream.turnLinks
        .where((item) => item.state.id == turnId)
        .firstOrNull;
    final record = link == null
        ? null
        : stream.messageAt(stream.indexOfId(link.assistantMessageId));
    if (record == null || record.hidden || record.id != sourceRecordId) {
      return data;
    }
    final swipeId = record.swipeId;
    final candidateId = record.candidateIdAt(swipeId);
    if (candidateId == null || swipeId != sourceSwipeIndex) {
      return data;
    }
    return {
      ...data,
      'rawText': record.mes,
      'sourceMessageId': record.id,
      'sourceSwipeIndex': swipeId,
      'sourceCandidateId': candidateId,
      'sourceSessionRevision': session.revision,
    };
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final novel = nyx.layoutMode == NyxLayoutMode.novel;
    final searching =
        context.dependOnInheritedWidgetOfExactType<ChatSearchModeScope>() !=
        null;
    final pluginScope = PluginSlotScope.maybeOf(context);
    final showInlineCardSlot =
        pluginScope != null &&
        hasInlineCardSlot &&
        !isHidden &&
        !isFolded &&
        !isStreaming &&
        !searching;
    final needsPluginContext =
        pluginScope != null && (!novel || showInlineCardSlot);
    final pluginData = needsPluginContext
        ? buildPluginContext(context)
        : const <String, Object?>{};
    final userBubble = isUser && !novel;
    final style = nyx.layoutMode == NyxLayoutMode.bubble
        ? CustomStyleScope.maybeOf(context)?.style
        : null;
    final appearance = style == null
        ? null
        : ChatAppearanceScope.overridesOf(context);
    // 工坊 CSS 是默认值；会话显式选择的配色与圆角优先。
    final inheritsPalette = nyx.brightness == Brightness.dark
        ? appearance?.darkPreset == null
        : appearance?.lightPreset == null;
    final customFill = inheritsPalette ? style?.backgroundColor : null;
    final customText = inheritsPalette ? style?.textColor : null;
    final customBorder = inheritsPalette ? style?.borderColor : null;
    final customRadius = appearance?.bubbleRadius == null
        ? style?.radius
        : null;
    final inlineScope = ChatInlineCompatibilityScope.maybeOf(context);
    final hasInlineCard =
        !searching &&
        !isUser &&
        !isHidden &&
        !isFolded &&
        !isStreaming &&
        compatibilityMessageKey != null &&
        (inlineScope?.cardFor(compatibilityMessageKey!) != null ||
            inlineScope?.segmentsFor(compatibilityMessageKey!).isNotEmpty ==
                true);
    final visibleBody = visibleText;
    final content = GestureDetector(
      onTap: hasInlineCard ? null : onToggleBatchSelect,
      onLongPress: hasInlineCard
          ? null
          : (onToggleBatchSelect ?? () => showContextSheet(context)),
      child: Semantics(
        hint: onToggleBatchSelect != null
            ? s.text('轻点切换批量选中状态', 'Tap to toggle selection')
            : s.text('长按打开消息操作', 'Long press for message actions'),
        child: DecoratedBox(
          decoration: batchSelected
              ? BoxDecoration(
                  color: nyx.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: nyx.accent.withValues(alpha: 0.55),
                    width: 1,
                  ),
                )
              : const BoxDecoration(),
          child: Padding(
            padding: batchSelected
                ? const EdgeInsets.symmetric(horizontal: 6, vertical: 4)
                : EdgeInsets.zero,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [
                if (batchSelected)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      Icon(
                        Icons.check_circle_rounded,
                        size: 14,
                        color: userBubble ? nyx.bubbleUserText : nyx.accent,
                      ),
                      Flexible(
                        child: Text(
                          s.text('已选中', 'Selected'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: userBubble ? nyx.bubbleUserText : nyx.text,
                          ),
                        ),
                      ),
                    ],
                  ),
                if (!searching &&
                    !isUser &&
                    !isHidden &&
                    !isFolded &&
                    isStreaming &&
                    reasoning != null &&
                    reasoning!.isNotEmpty)
                  _ChatStreamingReasoningPanel(
                    text: reasoning!,
                    isStreaming: visibleBody.isEmpty,
                  ),
                if (!isHidden && !isFolded && images.isNotEmpty)
                  ChatImageStrip(images: images),
                if (isHidden || isFolded)
                  TextButton.icon(
                    onPressed: onReveal,
                    style: userBubble
                        ? TextButton.styleFrom(
                            foregroundColor: nyx.bubbleUserText,
                            disabledForegroundColor: nyx.bubbleUserText
                                .withValues(alpha: 0.78),
                          )
                        : null,
                    icon: Icon(
                      isHidden
                          ? Icons.visibility_outlined
                          : Icons.unfold_more_rounded,
                    ),
                    label: Text(
                      isHidden
                          ? s.text('消息已隐藏 · 恢复显示', 'Message hidden · Show')
                          : s.text('消息已折叠 · 展开', 'Message folded · Expand'),
                    ),
                  )
                else if (visibleBody.isNotEmpty)
                  Builder(
                    builder: (context) {
                      Widget markdown(BuildContext context, String text) =>
                          ChatMarkdownBody(
                            text,
                            collapseHtmlCard: !isUser,
                            compatibilityMessageKey: compatibilityMessageKey,
                            isStreaming: isStreaming,
                            useSemanticTones: !userBubble && customText == null,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: customText == null
                                  ? (userBubble ? nyx.bubbleUserText : nyx.text)
                                  : Color(customText),
                              fontSize: nyx.readingSize,
                              height: nyx.lineHeight ?? (novel ? 1.75 : 1.55),
                              letterSpacing: novel ? 0.15 : null,
                              fontFamily: nyx.readingFontFamily,
                            ),
                          );
                      if (searching) return markdown(context, visibleBody);
                      final scope = ChatInlineCompatibilityScope.maybeOf(
                        context,
                      );
                      final slots = compatibilityMessageKey == null
                          ? const <
                              ({
                                int start,
                                int end,
                                int frameIndex,
                                Widget card,
                              })
                            >[]
                          : scope?.segmentsFor(compatibilityMessageKey!) ??
                                const <
                                  ({
                                    int start,
                                    int end,
                                    int frameIndex,
                                    Widget card,
                                  })
                                >[];
                      Widget mixed(BuildContext context, String text) {
                        if (slots.isEmpty) return markdown(context, text);
                        final ordered = [...slots]
                          ..sort((left, right) => left.start - right.start);
                        final showHistoricalBanner =
                            compatibilityMessageKey != null &&
                            scope?.isHistoricalMessageFor(
                                  compatibilityMessageKey!,
                                ) ==
                                true;
                        var addedBanner = false;
                        final children = <Widget>[];
                        var cursor = 0;
                        for (final slot in ordered) {
                          final start = slot.start.clamp(0, text.length);
                          final end = slot.end.clamp(start, text.length);
                          if (start > cursor) {
                            final textPart = text.substring(cursor, start);
                            if (textPart.trim().isNotEmpty) {
                              children.add(
                                ChatMarkdownBody(
                                  textPart,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: customText == null
                                        ? (userBubble
                                              ? nyx.bubbleUserText
                                              : nyx.text)
                                        : Color(customText),
                                    fontSize: nyx.readingSize,
                                    height:
                                        nyx.lineHeight ?? (novel ? 1.75 : 1.55),
                                    letterSpacing: novel ? 0.15 : null,
                                    fontFamily: nyx.readingFontFamily,
                                  ),
                                  collapseHtmlCard: false,
                                  compatibilityMessageKey: null,
                                ),
                              );
                            }
                          }
                          if (showHistoricalBanner && !addedBanner) {
                            addedBanner = true;
                            children.add(
                              ChatHistoricalStatusBarBanner(
                                onReturnToLatest: scope!.onReturnToLatest!,
                              ),
                            );
                          }
                          children.add(slot.card);
                          cursor = end;
                        }
                        if (cursor < text.length) {
                          final textPart = text.substring(cursor);
                          if (textPart.trim().isNotEmpty) {
                            children.add(
                              ChatMarkdownBody(
                                textPart,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: customText == null
                                      ? (userBubble
                                            ? nyx.bubbleUserText
                                            : nyx.text)
                                      : Color(customText),
                                  fontSize: nyx.readingSize,
                                  height:
                                      nyx.lineHeight ?? (novel ? 1.75 : 1.55),
                                  letterSpacing: novel ? 0.15 : null,
                                  fontFamily: nyx.readingFontFamily,
                                ),
                                collapseHtmlCard: false,
                                compatibilityMessageKey: null,
                              ),
                            );
                          }
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          spacing: 4,
                          children: children,
                        );
                      }

                      final renderSegments = slots.isNotEmpty;
                      return PluginMessageBody(
                        message: NyxMessageRenderContext(
                          messageId: sourceMessageId,
                          role: isUser ? 'user' : 'assistant',
                          text: visibleBody,
                          isStreaming: isStreaming,
                        ),
                        markdown: renderSegments
                            ? (context, text) => text == visibleBody
                                  ? mixed(context, text)
                                  : markdown(context, text)
                            : markdown,
                        fallback: (context) => mixed(context, visibleBody),
                      );
                    },
                  ),
                if (isStreaming &&
                    visibleBody.isEmpty &&
                    !isHidden &&
                    !isFolded &&
                    !searching &&
                    !(reasoning != null && reasoning!.isNotEmpty))
                  NyxStreamingIndicator(
                    label: nonStreaming
                        ? s.text('正在等待完整回复', 'Waiting for full reply')
                        : s.text('正在思考', 'Thinking'),
                    showElapsed: true,
                  ),
                if (statusLabel != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: nyx.surfaceAlt,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      statusLabel!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: nyx.text,
                      ),
                    ),
                  ),
                if (!isHidden && !isFolded && !searching)
                  ChatMessageGeneratedImages(
                    messageKey:
                        imageMessageKey ??
                        compatibilityMessageKey ??
                        sourceRecordId,
                  ),
                if (showInlineCardSlot)
                  PluginSlotHost(
                    slot: PluginSlotId.messageInlineCard,
                    contextData: pluginData,
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    final controls = replyControls;
    final pager = controls == null
        ? null
        : _MessageReplyPager(controls: controls);
    final quickActions =
        (!searching &&
            !isHidden &&
            !isFolded &&
            !isStreaming &&
            (onRegenerate != null ||
                onContinue != null ||
                onCopy != null ||
                onEdit != null ||
                onHide != null ||
                onFold != null ||
                onDelete != null))
        ? _ReplyQuickBar(
            onRegenerate: isUser ? null : onRegenerate,
            onResend: isUser ? onResend : null,
            onContinue: isUser ? null : onContinue,
            onCopy: onCopy,
            onMore: () => showContextSheet(context),
          )
        : null;
    final greetingBar = searching ? null : greetingControls;
    final speech = searching ? null : ChatSpeechScope.maybeOf(context);
    final stopSpeaking = key != null && speech?.controller.speakingKey == key
        ? _QuickIconAction(
            tooltip: s.text('停止朗读', 'Stop reading'),
            icon: Icons.stop_circle_outlined,
            color: nyx.accent,
            onPressed: speech!.controller.stop,
          )
        : null;
    final interactiveContent = controls == null
        ? content
        : GalgameReplySwipe(
            onPrevious: controls.previous,
            onNext: controls.next,
            child: content,
          );

    if (novel) {
      return RepaintBoundary(
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: isUser ? 2 : 0,
            vertical: isUser ? 6 : 8,
          ),
          child: isUser
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    color: nyx.surfaceAlt.withValues(alpha: 0.52),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: nyx.border.withValues(alpha: 0.65),
                      width: 0.7,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 5,
                      children: [
                        _speaker(theme, nyx, s),
                        interactiveContent,
                        if (greetingBar != null ||
                            pager != null ||
                            quickActions != null ||
                            stopSpeaking != null)
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              ?greetingBar,
                              ?pager,
                              ?quickActions,
                              ?stopSpeaking,
                            ],
                          ),
                      ],
                    ),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 6,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 6,
                      children: [
                        Container(
                          width: 2.5,
                          height: 11,
                          decoration: BoxDecoration(
                            color: nyx.accent.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        Flexible(child: _speaker(theme, nyx, s)),
                      ],
                    ),
                    interactiveContent,
                    if (greetingBar != null ||
                        pager != null ||
                        quickActions != null ||
                        stopSpeaking != null)
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ?greetingBar,
                          ?pager,
                          ?quickActions,
                          ?stopSpeaking,
                        ],
                      ),
                  ],
                ),
        ),
      );
    }

    final atEnd = switch (nyx.bubbleAlignment) {
      BubbleAlignment.bySpeaker => isUser,
      BubbleAlignment.start => false,
      BubbleAlignment.end => true,
    };
    final tailCorner = Radius.circular(math.min(nyx.bubbleRadius, 6.0));
    final roundCorner = Radius.circular(nyx.bubbleRadius);
    final BorderRadiusGeometry bubbleRadius = customRadius == null
        ? BorderRadiusDirectional.only(
            topStart: atEnd ? roundCorner : tailCorner,
            topEnd: atEnd ? tailCorner : roundCorner,
            bottomStart: roundCorner,
            bottomEnd: roundCorner,
          )
        : BorderRadius.circular(customRadius);
    final avatar = isUser
        ? PersonaAvatar(
            name: speakerLabelFor(s),
            size: 26,
            avatarId: ChatMessageSourceScope.personaAvatarIdOf(context),
          )
        : CharacterPortrait(
            name: speakerLabelFor(s),
            image: portrait,
            width: 26,
            height: 26,
            radius: 13,
            canOpen: false,
            showZoomIcon: false,
          );
    final isDark = nyx.brightness == Brightness.dark;
    final bubbleBox = DecoratedBox(
      decoration: BoxDecoration(
        color: customFill != null
            ? Color(customFill)
            : (userBubble ? nyx.bubbleUser : nyx.bubbleAi).withValues(
                alpha: nyx.bubbleBlur > 0
                    ? (0.86 - (nyx.bubbleBlur / 24) * 0.28).clamp(0.56, 0.86)
                    : 1,
              ),
        border: customBorder != null
            ? Border.all(color: Color(customBorder))
            : userBubble
            ? Border.all(
                color: nyx.bubbleUser.withValues(alpha: 0.16),
                width: 0.5,
              )
            : Border.all(
                color: nyx.border.withValues(alpha: isDark ? 0.28 : 0.16),
                width: 0.5,
              ),
        boxShadow: customBorder != null || userBubble || isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.04),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ],
        borderRadius: bubbleRadius,
      ),
      child: Padding(
        // 流式与完成态（含内联卡片）共用同一内边距，避免收尾时正文横向跳动。
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: interactiveContent,
      ),
    );
    // 增量与完成态共用同一表面结构，不随生成状态切换滤镜和边框几何；流畅优先或内嵌 WebView 卡片时关闭毛玻璃，避免每帧触发 SaveLayer 离屏渲染。
    final bubbleSurface =
        !hasInlineCard &&
            !nyx.smoothPriority &&
            nyx.bubbleBlur > 0 &&
            customFill == null
        ? ClipRRect(
            borderRadius: bubbleRadius,
            child: BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: nyx.bubbleBlur,
                sigmaY: nyx.bubbleBlur,
              ),
              child: bubbleBox,
            ),
          )
        : bubbleBox;
    // 同一会话内普通消息、流式消息、内联卡片和用户消息采用统一宽度上限：
    // 默认自适应手机/平板全宽，用户手动调窄气泡最大宽度时全会话同步生效。
    final bubbleMaxWidth = nyx.bubbleMaxWidth >= maxBubbleMaxWidth
        ? double.infinity
        : nyx.bubbleMaxWidth;
    final hasSpeakerName =
        nyx.showName && (speaker?.trim().isNotEmpty ?? false);
    final hasHeaderRow = nyx.showAvatar || hasSpeakerName;
    return RepaintBoundary(
      child: Align(
        alignment: atEnd
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: bubbleMaxWidth),
          child: Column(
            crossAxisAlignment: atEnd
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              if (hasHeaderRow)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  spacing: 8,
                  children: [
                    if (nyx.showAvatar && !atEnd) avatar,
                    if (hasSpeakerName) _speaker(theme, nyx, s),
                    if (nyx.showAvatar && atEnd) avatar,
                  ],
                ),
              SizedBox(width: double.infinity, child: bubbleSurface),
              if (greetingBar != null ||
                  pager != null ||
                  quickActions != null ||
                  stopSpeaking != null)
                Wrap(
                  alignment: atEnd ? WrapAlignment.end : WrapAlignment.start,
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ?greetingBar,
                    ?pager,
                    ?quickActions,
                    ?stopSpeaking,
                    if (pluginScope != null)
                      PluginSlotHost(
                        slot: PluginSlotId.messageActionMenu,
                        contextData: pluginData,
                      ),
                  ],
                ),
              if (pluginScope != null)
                PluginSlotHost(
                  slot: PluginSlotId.messageAfterContent,
                  contextData: pluginData,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _speaker(ThemeData theme, NyxTheme nyx, NyxStrings s) => Text(
    speakerLabelFor(s),
    style: theme.textTheme.labelSmall?.copyWith(
      color: nyx.muted,
      fontWeight: FontWeight.w600,
    ),
  );
}

// 分页可在气泡实际宽度内换行，不缩小触控区或挤压备选计数。
