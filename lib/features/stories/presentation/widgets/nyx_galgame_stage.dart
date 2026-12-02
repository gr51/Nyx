// 展示舞台聊天排版，并传递会话保存反馈与输入可用状态。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/appearance/presentation/widgets/appearance_backdrop.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';

import '../../data/services/chat_readable_preview.dart';
import 'chat_compatibility_surface.dart';
import 'chat_reasoning_panel.dart';
import 'galgame_dialogue_box.dart';
import 'galgame_replies.dart';
import 'galgame_reply_input.dart';
import 'galgame_scene.dart';
import 'nyx_streaming_indicator.dart';

class NyxGalgameStage extends StatefulWidget {
  const NyxGalgameStage({
    super.key,
    required this.header,
    required this.speaker,
    required this.text,
    required this.replyIndex,
    required this.replyCount,
    required this.draft,
    required this.onOpenBacklog,
    this.onOpenActions,
    this.speakerAvatar,
    this.background,
    this.sprite,
    this.onPreviousReply,
    this.onNextReply,
    this.greetingControls,
    this.compatibilityMessageKey,
    this.pluginContext = const {},
    this.isUser = false,
    this.isHidden = false,
    this.isFolded = false,
    this.isStreaming = false,
    this.onSend,
    this.onSubmit,
    this.onStop,
    this.onContinue,
    this.onCopy,
    this.onEdit,
    this.onMessageActions,
    this.onReveal,
    this.messageId,
    this.status,
    this.statusLabel,
    this.reasoning,
    this.pluginPanel,
    this.bottomOverlay,
    this.inputEnabled = true,
    this.draftEditor,
    this.draftFocus,
    this.keepReplyOpen = false,
    this.onExpandDraft,
  });

  final Widget header;
  final String speaker;
  final String text;
  final int replyIndex;
  final int replyCount;
  final TextEditingController draft;
  final VoidCallback onOpenBacklog;
  final VoidCallback? onOpenActions;
  final Widget? speakerAvatar;
  final ImageProvider? background;
  final ImageProvider? sprite;
  final VoidCallback? onPreviousReply;
  final VoidCallback? onNextReply;
  final Widget? greetingControls;
  final String? compatibilityMessageKey;
  final Map<String, Object?> pluginContext;
  final bool isUser;
  final bool isHidden;
  final bool isFolded;
  final bool isStreaming;
  final ValueChanged<String>? onSend;
  final bool Function(String)? onSubmit;
  final VoidCallback? onStop;
  final VoidCallback? onContinue;
  final VoidCallback? onCopy;
  final VoidCallback? onEdit;
  final VoidCallback? onMessageActions;
  final VoidCallback? onReveal;
  final Object? messageId;
  final Widget? status;
  final String? statusLabel;
  final String? reasoning;
  final Widget? pluginPanel;
  final Widget? bottomOverlay;
  final bool inputEnabled;
  final Widget? draftEditor;
  final FocusNode? draftFocus;
  final bool keepReplyOpen;
  final VoidCallback? onExpandDraft;

  @override
  State<NyxGalgameStage> createState() => _NyxGalgameStageState();
}

class _NyxGalgameStageState extends State<NyxGalgameStage> {
  final _ownedReplyFocus = FocusNode();
  FocusNode get _replyFocus => widget.draftFocus ?? _ownedReplyFocus;
  bool _hidden = false;
  bool _replyOpen = false;

  @override
  void initState() {
    super.initState();
    _replyOpen = widget.keepReplyOpen;
  }

  @override
  void didUpdateWidget(NyxGalgameStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.keepReplyOpen && !oldWidget.keepReplyOpen) _replyOpen = true;
    if ((oldWidget.inputEnabled && !widget.inputEnabled) ||
        (oldWidget.bottomOverlay == null && widget.bottomOverlay != null)) {
      _replyFocus.unfocus();
    }
  }

  @override
  void dispose() {
    _ownedReplyFocus.dispose();
    super.dispose();
  }

  void _toggleChrome() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _hidden = !_hidden);
  }

  void _toggleReply() {
    setState(() => _replyOpen = !_replyOpen);
    if (!_replyOpen) {
      _replyFocus.unfocus();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _replyOpen &&
          !_hidden &&
          widget.inputEnabled &&
          widget.bottomOverlay == null) {
        _replyFocus.requestFocus();
      }
    });
  }

  void _sendReply(String text) {
    widget.onSend?.call(text);
    if (!mounted) return;
    _replyFocus.unfocus();
    setState(() => _replyOpen = false);
  }

  bool _submitReply(String text) {
    if (!(widget.onSubmit?.call(text) ?? false)) return false;
    if (mounted) {
      _replyFocus.unfocus();
      setState(() => _replyOpen = false);
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final inlineCard =
        !widget.isUser &&
            !widget.isHidden &&
            !widget.isFolded &&
            !widget.isStreaming &&
            widget.compatibilityMessageKey != null
        ? ChatInlineCompatibilityScope.maybeOf(context)
              ?.cardFor(widget.compatibilityMessageKey!)
        : null;
    final displayText = inlineCard != null
        ? readableInlineCardText(widget.text)
        : (!widget.isUser &&
                  !widget.isHidden &&
                  !widget.isFolded &&
                  !widget.isStreaming
              ? readableCharacterCardText(widget.text)
              : widget.text);
    final buttonStyle = TextButton.styleFrom(
      backgroundColor: nyx.surface.withValues(alpha: 0.84),
      foregroundColor: nyx.text,
      minimumSize: const Size(44, 44),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      side: BorderSide(color: nyx.border.withValues(alpha: 0.7), width: 0.8),
      textStyle: Theme.of(context).textTheme.labelMedium,
    );
    final iconButtonStyle = IconButton.styleFrom(
      backgroundColor: nyx.surface.withValues(alpha: 0.84),
      foregroundColor: nyx.text,
      side: BorderSide(color: nyx.border.withValues(alpha: 0.7), width: 0.8),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        GalgameScene(
          sprite: widget.sprite,
          backdrop: AppearanceBackdrop(
            fallback: GalgameSceneBackground(background: widget.background),
          ),
        ),
        Semantics(
          label: _hidden ? '恢复对话界面' : '隐藏对话界面',
          button: true,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: _toggleChrome,
              splashColor: Colors.transparent,
              highlightColor: Colors.transparent,
            ),
          ),
        ),
        if (_hidden)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              minimum: const EdgeInsets.only(bottom: 18),
              child: IgnorePointer(
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: nyx.surface.withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: nyx.border.withValues(alpha: 0.7),
                        width: 0.8,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      child: Text(
                        '轻点屏幕恢复对话',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: nyx.text),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          )
        else
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 320,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      (nyx.brightness == Brightness.dark
                              ? Colors.black
                              : nyx.bg)
                          .withValues(alpha: 0.72),
                    ],
                  ),
                ),
              ),
            ),
          ),
        // 页头右上角已有会话侧栏按钮；浮层从页头下方开始，避免遮住该入口。
        Positioned(
          top: kToolbarHeight + 8,
          right: 8,
          child: PluginSlotHost(slot: PluginSlotId.chatOverlay),
        ),
        Positioned(
          top: 8,
          left: 8,
          right: 8,
          child: Align(
            alignment: Alignment.topCenter,
            child: PluginSlotHost(
              slot: PluginSlotId.stageOverlay,
              contextData: {...widget.pluginContext, 'isStageHidden': _hidden},
            ),
          ),
        ),
        // 隐藏舞台时保留消息槽与 Android 卡片视图，避免恢复后沿用旧通道。
        Visibility(
          visible: !_hidden,
          maintainState: true,
          child: Column(
            children: [
              widget.header,
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) => Align(
                    alignment: Alignment.bottomCenter,
                    child: SafeArea(
                      top: false,
                      minimum: const EdgeInsets.fromLTRB(14, 0, 14, 16),
                      child: SingleChildScrollView(
                        primary: false,
                        reverse: inlineCard == null,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 8,
                          children: [
                            GalgameDialogueBox(
                              speaker: widget.speaker,
                              speakerAvatar: context.nyx.showAvatar
                                  ? widget.speakerAvatar
                                  : null,
                              actions: [
                                if (widget.onMessageActions != null)
                                  IconButton(
                                    style: iconButtonStyle,
                                    tooltip: '消息操作',
                                    onPressed: widget.onMessageActions,
                                    icon: const Icon(Icons.more_horiz_rounded),
                                  ),
                                if (widget.onReveal != null)
                                  TextButton(
                                    style: buttonStyle,
                                    onPressed: widget.onReveal,
                                    child: const Text('展开消息'),
                                  ),
                                if (widget.onEdit != null)
                                  IconButton(
                                    style: iconButtonStyle,
                                    tooltip: '编辑消息',
                                    onPressed: widget.onEdit,
                                    icon: const Icon(Icons.edit_outlined),
                                  ),
                                TextButton(
                                  style: buttonStyle,
                                  onPressed: () {
                                    _replyFocus.unfocus();
                                    widget.onOpenBacklog();
                                  },
                                  child: const Text('对话履历'),
                                ),
                                if (widget.bottomOverlay == null)
                                  TextButton(
                                    style: buttonStyle,
                                    onPressed: _replyOpen || widget.inputEnabled
                                        ? _toggleReply
                                        : null,
                                    child: Text(_replyOpen ? '收起' : '回复'),
                                  ),
                              ],
                              dialogue: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                spacing: 8,
                                children: [
                                  if (widget.reasoning case final text?
                                      when text.isNotEmpty)
                                    ChatReasoningPanel(
                                      key: ValueKey((
                                        widget.messageId,
                                        widget.replyIndex,
                                      )),
                                      text: text,
                                    ),
                                  if (displayText.isNotEmpty)
                                    GalgameReplySwipe(
                                      onPrevious: widget.onPreviousReply,
                                      onNext: widget.onNextReply,
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                          maxHeight: math.min(
                                            168.0,
                                            math.max(
                                              52.0,
                                              constraints.maxHeight * 0.36,
                                            ),
                                          ),
                                        ),
                                        child: SingleChildScrollView(
                                          key: ValueKey((
                                            widget.messageId ?? widget.speaker,
                                            widget.replyIndex,
                                          )),
                                          primary: false,
                                          child: Text(
                                            displayText,
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodyMedium
                                                ?.copyWith(
                                                  color: nyx.text,
                                                  fontSize: nyx.readingSize,
                                                  height:
                                                      nyx.lineHeight ?? 1.65,
                                                  letterSpacing: 0.12,
                                                  fontFamily:
                                                      nyx.readingFontFamily,
                                                ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ?inlineCard,
                                ],
                              ),
                              footer: Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  ?widget.greetingControls,
                                  if (widget.replyCount > 1)
                                    GalgameReplyPager(
                                      index: widget.replyIndex,
                                      total: widget.replyCount,
                                      onPrevious: widget.onPreviousReply,
                                      onNext: widget.onNextReply,
                                    ),
                                  if (widget.onStop != null)
                                    TextButton.icon(
                                      onPressed: widget.onStop,
                                      icon: const Icon(Icons.stop_rounded),
                                      label: const Text('停止生成'),
                                    ),
                                  if (widget.onCopy != null)
                                    TextButton.icon(
                                      onPressed: widget.onCopy,
                                      icon: const Icon(
                                        Icons.content_copy_rounded,
                                        size: 15,
                                      ),
                                      label: const Text('复制'),
                                    ),
                                  if (widget.onContinue != null)
                                    TextButton(
                                      onPressed: widget.onContinue,
                                      child: const Text('继续剧情'),
                                    ),
                                ],
                              ),
                            ),
                            if (widget.onStop != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: NyxStreamingIndicator(
                                  compact: displayText.isNotEmpty,
                                  label:
                                      (widget.reasoning != null &&
                                          widget.reasoning!.isNotEmpty &&
                                          widget.text.isEmpty)
                                      ? '正在深度思考'
                                      : '正在组织回复',
                                ),
                              ),
                            if (widget.statusLabel != null)
                              Text(
                                widget.statusLabel!,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ?widget.status,
                            ?widget.pluginPanel,
                            if (_replyOpen && widget.bottomOverlay == null)
                              GalgameReplyInput(
                                controller: widget.draft,
                                editor: widget.draftEditor,
                                onExpand: widget.onExpandDraft,
                                onOpenActions: widget.onOpenActions,
                                inputEnabled: widget.inputEnabled,
                                focusNode: _replyFocus,
                                onSubmit: widget.onSubmit == null
                                    ? null
                                    : _submitReply,
                                onSend: widget.onSend == null
                                    ? null
                                    : _sendReply,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              ?widget.bottomOverlay,
            ],
          ),
        ),
      ],
    );
  }
}
