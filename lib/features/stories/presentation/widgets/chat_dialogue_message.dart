// 以气泡或小说排版展示单条对话、替代回复与状态，并承接消息操作。
import 'dart:async' show Timer;
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:nyx/features/appearance/presentation/widgets/custom_style_scope.dart';
import 'package:nyx/features/library/presentation/widgets/character_portrait.dart';
import 'package:nyx/features/library/domain/repositories/character_repository.dart';
import 'package:nyx/features/library/domain/services/character_expression_marker.dart';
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

  String get speakerLabel {
    final name = speaker?.trim();
    return name == null || name.isEmpty ? (isUser ? '你' : '角色') : name;
  }

  int get replyCount =>
      isUser ? 1 : replyControls?.total ?? alternatives.length + 1;

  String get visibleText => isUser
      ? body
      : stripCharacterExpressionMarkers(
          stripVisibleThoughtTags(body),
          streaming: isStreaming,
        );

  String textAt(int replyIndex) => isHidden
      ? '消息已隐藏'
      : isFolded
      ? '消息已折叠'
      : replyControls != null || replyIndex == 0
      ? visibleText
      : stripCharacterExpressionMarkers(
          stripVisibleThoughtTags(alternatives[replyIndex - 1]),
        );

  VoidCallback? get onReveal => isHidden
      ? onHide
      : isFolded
      ? onFold
      : null;

  Widget withReply(int replyIndex) => replyControls != null || replyIndex == 0
      ? this
      : ChatDialogueMessage(
          key: key,
          body: textAt(replyIndex),
          images: images,
          isUser: isUser,
          sourceMessageId: sourceMessageId,
          sourceRecordId: sourceRecordId,
          sourceSwipeIndex: sourceSwipeIndex,
          compatibilityMessageKey: compatibilityMessageKey,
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
    final msgKey = compatibilityMessageKey ?? sourceRecordId;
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
            : _dismissThen(
                context,
                () => imageGen.onOpenStudio(
                  messageKey: msgKey,
                  sceneText: isHidden || isFolded ? null : visibleText,
                ),
              ),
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
              crossAxisAlignment: CrossAxisAlignment.start,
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
                        color: nyx.accent,
                      ),
                      Flexible(
                        child: Text(
                          s.text('已选中', 'Selected'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: nyx.text,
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
                          crossAxisAlignment: CrossAxisAlignment.start,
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
                    messageKey: compatibilityMessageKey ?? sourceRecordId,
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
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 5,
                      children: [
                        _speaker(theme, nyx),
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
                  crossAxisAlignment: CrossAxisAlignment.start,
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
                        Flexible(child: _speaker(theme, nyx)),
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
            name: speakerLabel,
            size: 26,
            avatarId: ChatMessageSourceScope.personaAvatarIdOf(context),
          )
        : CharacterPortrait(
            name: speakerLabel,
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
        padding: hasInlineCard
            ? const EdgeInsets.symmetric(horizontal: 6, vertical: 6)
            : const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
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
                : hasInlineCard
                ? CrossAxisAlignment.stretch
                : CrossAxisAlignment.start,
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
                    if (hasSpeakerName) _speaker(theme, nyx),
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

  Widget _speaker(ThemeData theme, NyxTheme nyx) => Text(
    speakerLabel,
    style: theme.textTheme.labelSmall?.copyWith(
      color: nyx.muted,
      fontWeight: FontWeight.w600,
    ),
  );
}

// 分页可在气泡实际宽度内换行，不缩小触控区或挤压备选计数。
class _MessageReplyPager extends StatelessWidget {
  const _MessageReplyPager({required this.controls});

  final ChatReplyControls controls;

  void _step(VoidCallback? callback) {
    if (callback == null) return;
    HapticFeedback.selectionClick();
    callback();
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final nyx = context.nyx;
    final pagerButtonStyle = IconButton.styleFrom(
      foregroundColor: nyx.muted,
      disabledForegroundColor: nyx.muted.withValues(alpha: 0.35),
      minimumSize: const Size(44, 40),
      fixedSize: const Size(44, 40),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.padded,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 4,
      children: [
        IconButton(
          tooltip: s.text('上一个备选回复', 'Previous reply'),
          style: pagerButtonStyle,
          onPressed: controls.previous == null
              ? null
              : () => _step(controls.previous),
          icon: const Icon(Icons.chevron_left_rounded, size: 18),
        ),
        Semantics(
          label: s.text('备选回复', 'Alternative replies'),
          value: s.text(
            '第 ${controls.index + 1} 条，共 ${controls.total} 条',
            '${controls.index + 1} of ${controls.total}',
          ),
          excludeSemantics: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text(
              '${controls.index + 1} / ${controls.total}',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: nyx.muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: s.text('下一个备选回复', 'Next reply'),
          style: pagerButtonStyle,
          onPressed: controls.next == null ? null : () => _step(controls.next),
          icon: const Icon(Icons.chevron_right_rounded, size: 18),
        ),
      ],
    );
  }
}

class _ReplyQuickBar extends StatelessWidget {
  const _ReplyQuickBar({
    this.onRegenerate,
    this.onResend,
    this.onContinue,
    this.onCopy,
    this.onMore,
  });

  final VoidCallback? onRegenerate;
  final VoidCallback? onResend;
  final VoidCallback? onContinue;
  final VoidCallback? onCopy;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final nyx = context.nyx;
    return Wrap(
      spacing: 2,
      runSpacing: 2,
      children: [
        if (onRegenerate != null)
          _QuickIconAction(
            tooltip: s.text('重新生成', 'Regenerate'),
            icon: Icons.refresh_rounded,
            color: nyx.muted,
            onPressed: onRegenerate!,
          ),
        if (onResend != null)
          _QuickIconAction(
            tooltip: s.text('重发', 'Resend'),
            icon: Icons.send_rounded,
            color: nyx.muted,
            onPressed: onResend!,
          ),
        if (onContinue != null)
          _QuickIconAction(
            tooltip: s.text('继续生成', 'Continue'),
            icon: Icons.fast_forward_rounded,
            color: nyx.muted,
            onPressed: onContinue!,
          ),
        if (onCopy != null)
          _QuickIconAction(
            tooltip: s.text('复制内容', 'Copy'),
            icon: Icons.content_copy_rounded,
            color: nyx.muted,
            onPressed: onCopy!,
          ),
        if (onMore != null)
          _QuickIconAction(
            tooltip: s.text('更多消息操作', 'More actions'),
            icon: Icons.more_horiz_rounded,
            color: nyx.muted,
            onPressed: onMore!,
          ),
      ],
    );
  }
}

class _QuickIconAction extends StatelessWidget {
  const _QuickIconAction({
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    constraints: const BoxConstraints.tightFor(width: 34, height: 30),
    padding: EdgeInsets.zero,
    visualDensity: VisualDensity.compact,
    style: IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      foregroundColor: color.withValues(alpha: 0.72),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    ),
    icon: Icon(icon, size: 15),
  );
}

/// 流式思考折叠面板：展开后自动跟随最新思考内容滚到底部，用户手动上滑时停止拉回。
class _ChatStreamingReasoningPanel extends StatefulWidget {
  const _ChatStreamingReasoningPanel({
    required this.text,
    this.isStreaming = false,
  });

  final String text;
  final bool isStreaming;

  @override
  State<_ChatStreamingReasoningPanel> createState() =>
      _ChatStreamingReasoningPanelState();
}

class _ChatStreamingReasoningPanelState
    extends State<_ChatStreamingReasoningPanel>
    with SingleTickerProviderStateMixin {
  static const double _bottomThreshold = 24;

  final ScrollController _scrollController = ScrollController();
  late final AnimationController _pulse;
  final Stopwatch _stopwatch = Stopwatch();
  Timer? _elapsedTimer;
  int _elapsedSeconds = 0;
  bool _animating = false;
  bool _expanded = false;
  bool _stickToBottom = true;
  bool _userDragging = false;
  bool _scrollScheduled = false;

  void _syncTiming() {
    if (widget.isStreaming && widget.text.isNotEmpty) {
      if (!_stopwatch.isRunning) {
        _stopwatch
          ..reset()
          ..start();
        _elapsedSeconds = 0;
      }
      _elapsedTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || !_stopwatch.isRunning) return;
        final seconds = _stopwatch.elapsed.inSeconds;
        if (seconds != _elapsedSeconds) {
          setState(() => _elapsedSeconds = seconds);
        }
      });
    } else {
      _elapsedTimer?.cancel();
      _elapsedTimer = null;
      if (_stopwatch.isRunning) {
        _stopwatch.stop();
        _elapsedSeconds = _stopwatch.elapsed.inSeconds;
      }
    }
  }

  void _syncPulse() {
    _syncTiming();
    final shouldAnimate =
        widget.isStreaming &&
        widget.text.isNotEmpty &&
        NyxMotion.ambient(context);
    if (shouldAnimate && !_animating) {
      _animating = true;
      _pulse.repeat();
    } else if (!shouldAnimate && _animating) {
      _animating = false;
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  void _scheduleScrollToBottom() {
    if (!_expanded || !_stickToBottom || _userDragging || _scrollScheduled) {
      return;
    }
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted ||
          !_expanded ||
          !_stickToBottom ||
          _userDragging ||
          !_scrollController.hasClients) {
        return;
      }
      final position = _scrollController.position;
      final gap = position.maxScrollExtent - position.pixels;
      if (gap.abs() > 0.5) {
        _scrollController.jumpTo(position.maxScrollExtent);
      }
    });
  }

  void _ensureOuterVisible() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_expanded || Scrollable.maybeOf(context) == null) {
        return;
      }
      Scrollable.ensureVisible(
        context,
        alignment: 1.0,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  void _toggleExpanded() {
    final nextExpanded = !_expanded;
    setState(() {
      _expanded = nextExpanded;
      if (nextExpanded) {
        _stickToBottom = true;
        _userDragging = false;
      }
    });
    if (nextExpanded) {
      _scheduleScrollToBottom();
      _ensureOuterVisible();
    }
  }

  bool _onInnerScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _userDragging = true;
    } else if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      _stickToBottom = notification.metrics.extentAfter < _bottomThreshold;
    } else if (notification is ScrollEndNotification) {
      _userDragging = false;
      if (notification.metrics.extentAfter < _bottomThreshold) {
        _stickToBottom = true;
      }
    }
    return false;
  }

  bool _onInnerMetricsNotification(ScrollMetricsNotification notification) {
    if (notification.depth != 0 || !_expanded || _userDragging) return false;
    if (_stickToBottom && notification.metrics.extentAfter > 0.5) {
      _scheduleScrollToBottom();
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1450),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPulse();
  }

  @override
  void didUpdateWidget(covariant _ChatStreamingReasoningPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isStreaming != widget.isStreaming ||
        oldWidget.text.isEmpty != widget.text.isEmpty) {
      _syncPulse();
    }
    if (oldWidget.text != widget.text &&
        _expanded &&
        _stickToBottom &&
        !_userDragging) {
      _scheduleScrollToBottom();
    }
  }

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    _stopwatch.stop();
    _pulse.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.text.isEmpty) return const SizedBox.shrink();
    final nyx = context.nyx;
    final theme = Theme.of(context);
    final reduced = NyxMotion.reduced(context);
    final icon = Icon(Icons.chevron_right_rounded, size: 17, color: nyx.muted);
    final bodyStyle = theme.textTheme.bodySmall?.copyWith(
      color: nyx.muted,
      fontSize: nyx.readingSize,
      fontFamily: nyx.readingFontFamily,
      height: nyx.lineHeight ?? 1.55,
    );
    final content = !_expanded
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsetsDirectional.only(start: 14, bottom: 10),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: BorderDirectional(
                  start: BorderSide(color: nyx.border, width: 2),
                ),
              ),
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 176),
                  child: NotificationListener<ScrollNotification>(
                    onNotification: _onInnerScrollNotification,
                    child: NotificationListener<ScrollMetricsNotification>(
                      onNotification: _onInnerMetricsNotification,
                      child: SingleChildScrollView(
                        controller: _scrollController,
                        primary: false,
                        child: widget.isStreaming
                            ? Text(widget.text, style: bodyStyle)
                            : SelectableText(widget.text, style: bodyStyle),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          expanded: _expanded,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: _toggleExpanded,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (reduced)
                        RotatedBox(quarterTurns: _expanded ? 1 : 0, child: icon)
                      else
                        AnimatedRotation(
                          turns: _expanded ? 0.25 : 0,
                          duration: NyxMotion.short,
                          curve: NyxMotion.curve,
                          child: icon,
                        ),
                      const SizedBox(width: 5),
                      RepaintBoundary(
                        child: SizedBox(
                          width: 12,
                          height: 12,
                          child: AnimatedBuilder(
                            animation: _pulse,
                            builder: (context, _) {
                              final t = _animating ? _pulse.value : 0.0;
                              final ringScale = 0.65 + 0.7 * t;
                              final ringAlpha = _animating
                                  ? (1.0 - t).clamp(0.0, 0.55)
                                  : 0.0;
                              final dotScale = _animating
                                  ? 0.86 + 0.2 * math.sin(t * 2 * math.pi)
                                  : 1.0;
                              return Stack(
                                alignment: Alignment.center,
                                children: [
                                  if (ringAlpha > 0)
                                    Transform.scale(
                                      scale: ringScale,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: nyx.accent.withValues(
                                              alpha: ringAlpha,
                                            ),
                                            width: 1.3,
                                          ),
                                        ),
                                        child: const SizedBox(
                                          width: 11,
                                          height: 11,
                                        ),
                                      ),
                                    ),
                                  Transform.scale(
                                    scale: dotScale,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: nyx.accent.withValues(
                                          alpha: widget.isStreaming
                                              ? 0.9
                                              : 0.65,
                                        ),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const SizedBox(
                                        width: 6,
                                        height: 6,
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          NyxStrings.tr(context, '思考过程', 'Thinking'),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: widget.isStreaming ? nyx.text : nyx.muted,
                            fontWeight: widget.isStreaming
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                      if (_elapsedSeconds > 0) ...[
                        const SizedBox(width: 6),
                        Text(
                          '${_elapsedSeconds}s',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: nyx.muted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (reduced)
          content
        else
          AnimatedSize(
            duration: NyxMotion.medium,
            curve: NyxMotion.curve,
            alignment: AlignmentDirectional.topStart,
            child: content,
          ),
      ],
    );
  }
}
