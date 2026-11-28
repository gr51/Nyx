import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/platform/compatibility/chat_inline_compatibility_scope.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_markdown_body.dart';
import 'package:nyx/features/stories/presentation/widgets/galgame_scene.dart';
import 'package:nyx/features/stories/presentation/widgets/galgame_dialogue_box.dart';
import 'package:nyx/features/stories/presentation/widgets/galgame_reply_input.dart';
import 'package:nyx/features/stories/presentation/widgets/galgame_reply_swipe.dart';
import 'package:nyx/features/stories/presentation/widgets/galgame_reply_pager.dart';
import 'package:nyx/features/stories/presentation/widgets/nyx_streaming_indicator.dart';
import 'package:nyx/features/stories/presentation/widgets/chat_reasoning_panel.dart';
import 'package:nyx/features/appearance/presentation/widgets/appearance_backdrop.dart';

class _NyxGalgameStageState extends State<NyxGalgameStage> {
  bool _hidden = false;
  bool _replyOpen = false;
  final FocusNode _replyFocus = FocusNode();

  void _toggleChrome() => setState(() => _hidden = !_hidden);
  void _toggleReply() => setState(() => _replyOpen = !_replyOpen);

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    return Stack(
      fit: StackFit.expand,
      children: [
        GalgameScene(
          sprite: widget.sprite,
          backdrop: AppearanceBackdrop(
            fallback: GalgameSceneBackground(background: widget.background),
          ),
        ),
        if (!_hidden) ...[
          Positioned(
            left: 0, right: 0, bottom: 0,
            child: Column(
              children: [
                widget.header,
                GalgameDialogueBox(
                   speaker: widget.speaker,
                   dialogue: Text(widget.text),
                   footer: Container(),
                ),
              ],
            ),
          ),
          Column(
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
                        reverse: true,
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
                                TextButton(
                                  style: buttonStyle,
                                  onPressed: _toggleReply,
                                  child: Text(_replyOpen ? '收起' : '回复'),
                                ),
                              ],
                              dialogue: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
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
                                          widget.text,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodyMedium
                                              ?.copyWith(
                                                color: nyx.text,
                                                fontSize: nyx.readingSize,
                                                height: nyx.lineHeight ?? 1.65,
                                                letterSpacing: 0.12,
                                                fontFamily:
                                                    nyx.readingFontFamily,
                                              ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              footer: Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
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
                                  compact: widget.text.isNotEmpty,
                                  label: (widget.reasoning != null &&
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
                                inputEnabled: widget.inputEnabled,
                                focusNode: _replyFocus,
                              onSubmit: widget.onSubmit == null ? null : _submitReply,
                              onSend: widget.onSend == null ? null : _sendReply,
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
      ],
    );
  }
}
