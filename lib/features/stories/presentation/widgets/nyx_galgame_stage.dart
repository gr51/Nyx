// 渲染可调高度的视觉小说舞台与回复区，流式文本跟随末尾并保留手动上翻位置。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/features/appearance/presentation/widgets/appearance_backdrop.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';

import '../../data/services/chat_readable_preview.dart';
import '../../domain/models/stage_action.dart';
import 'chat_compatibility_surface.dart';
import 'chat_reasoning_panel.dart';
import 'galgame_dialogue_box.dart';
import 'galgame_replies.dart';
import 'galgame_reply_input.dart';
import 'galgame_scene.dart';
import 'chat_resize_grip.dart';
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
    this.stageSnapshot = const StageSnapshot.initial(),
    this.onPreviousReply,
    this.onNextReply,
    this.greetingControls,
    this.compatibilityMessageKey,
    this.pluginContext = const {},
    this.isUser = false,
    this.isHidden = false,
    this.isFolded = false,
    this.isStreaming = false,
    this.nonStreaming = false,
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
    this.immersive = false,
    this.headerVisible = true,
    this.onToggleHeader,
    this.onChromeHiddenChanged,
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
  final StageSnapshot stageSnapshot;
  final VoidCallback? onPreviousReply;
  final VoidCallback? onNextReply;
  final Widget? greetingControls;
  final String? compatibilityMessageKey;
  final Map<String, Object?> pluginContext;
  final bool isUser;
  final bool isHidden;
  final bool isFolded;
  final bool isStreaming;
  final bool nonStreaming;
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
  final bool immersive;
  final bool headerVisible;
  final VoidCallback? onToggleHeader;
  final ValueChanged<bool>? onChromeHiddenChanged;

  @override
  State<NyxGalgameStage> createState() => _NyxGalgameStageState();
}

class _NyxGalgameStageState extends State<NyxGalgameStage> {
  final _ownedReplyFocus = FocusNode();
  final _dialogueScrollController = ScrollController();
  final _dialogueTextKey = GlobalKey();
  final _replyEditorKey = GlobalKey();
  FocusNode get _replyFocus => widget.draftFocus ?? _ownedReplyFocus;
  bool _hidden = false;
  bool _replyOpen = false;
  bool _inlineCardExpanded = false;
  bool _followDialogueEnd = true;
  bool _dialogueUserScrolling = false;
  bool _dialogueFollowScheduled = false;
  double? _dialogueTextHeight;
  double? _replyEditorHeight;

  @override
  void initState() {
    super.initState();
    _replyOpen = widget.keepReplyOpen;
    _scheduleDialogueFollow();
  }

  @override
  void didUpdateWidget(NyxGalgameStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.keepReplyOpen && !oldWidget.keepReplyOpen) _replyOpen = true;
    if ((oldWidget.inputEnabled && !widget.inputEnabled) ||
        (oldWidget.bottomOverlay == null && widget.bottomOverlay != null)) {
      _replyFocus.unfocus();
    }
    if (!oldWidget.isStreaming && widget.isStreaming && _inlineCardExpanded) {
      _inlineCardExpanded = false;
    }
    if (oldWidget.messageId != widget.messageId ||
        oldWidget.replyIndex != widget.replyIndex) {
      final finalizedStream = oldWidget.isStreaming && !widget.isStreaming;
      final switchedAlternative =
          oldWidget.messageId == widget.messageId &&
          oldWidget.replyIndex != widget.replyIndex;
      _followDialogueEnd = finalizedStream
          ? _followDialogueEnd
          : !switchedAlternative;
      _dialogueUserScrolling = false;
      _inlineCardExpanded = false;
      if (switchedAlternative && _dialogueScrollController.hasClients) {
        _dialogueScrollController.jumpTo(0);
      } else if (_followDialogueEnd) {
        _scheduleDialogueFollow();
      }
    }
    if (oldWidget.text != widget.text ||
        oldWidget.isStreaming != widget.isStreaming ||
        oldWidget.messageId != widget.messageId ||
        oldWidget.replyIndex != widget.replyIndex) {
      _scheduleDialogueFollow();
    }
  }

  void _scheduleDialogueFollow() {
    if (!_followDialogueEnd ||
        _dialogueUserScrolling ||
        _dialogueFollowScheduled) {
      return;
    }
    _dialogueFollowScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _dialogueFollowScheduled = false;
      if (!mounted ||
          !_followDialogueEnd ||
          _dialogueUserScrolling ||
          !_dialogueScrollController.hasClients) {
        return;
      }
      final position = _dialogueScrollController.position;
      if (position.hasContentDimensions && position.extentAfter > 0.5) {
        _dialogueScrollController.jumpTo(position.maxScrollExtent);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool _onDialogueScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _dialogueUserScrolling = true;
    } else if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      _dialogueUserScrolling = true;
      _followDialogueEnd = notification.metrics.extentAfter <= 24;
    } else if (notification is ScrollEndNotification) {
      final wasDragging = _dialogueUserScrolling;
      _dialogueUserScrolling = false;
      if (wasDragging) {
        _followDialogueEnd = notification.metrics.extentAfter <= 24;
      } else if (notification.metrics.extentAfter <= 24) {
        _followDialogueEnd = true;
      }
      if (_followDialogueEnd) {
        _scheduleDialogueFollow();
      }
    }
    return false;
  }

  bool _onDialogueMetrics(ScrollMetricsNotification notification) {
    if (notification.depth == 0 &&
        !_dialogueUserScrolling &&
        _followDialogueEnd &&
        notification.metrics.extentAfter > 0.5) {
      _scheduleDialogueFollow();
    }
    return false;
  }

  Widget _buildDialogueText(String text, double maximumHeight) {
    final nyx = context.nyx;
    final size = MediaQuery.sizeOf(context);
    // 适配 4:3 横幅剧情图：扣除顶部栏与 4:3 画面高度后，默认直接撑满至画面下沿，消除中间空白。
    final defaultHeight = math.max(
      260.0,
      math.min(380.0, size.height - size.width * 0.75 - 190.0),
    );
    final height = math.min(
      _dialogueTextHeight ?? defaultHeight,
      maximumHeight,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: text.isEmpty ? 0 : height,
        maxHeight: height,
      ),
      child: SizedBox(
        key: _dialogueTextKey,
        height: text.isEmpty ? null : height,
        child: NotificationListener<ScrollNotification>(
          onNotification: _onDialogueScroll,
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: _onDialogueMetrics,
            child: Scrollbar(
              thumbVisibility: true,
              controller: _dialogueScrollController,
              child: SingleChildScrollView(
                controller: _dialogueScrollController,
                primary: false,
                padding: const EdgeInsetsDirectional.only(end: 10),
                child: Text(
                  text,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: nyx.text,
                    fontSize: nyx.readingSize,
                    height: nyx.lineHeight ?? 1.65,
                    letterSpacing: 0.12,
                    fontFamily: nyx.readingFontFamily,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _dialogueScrollController.dispose();
    _ownedReplyFocus.dispose();
    super.dispose();
  }

  void _toggleChrome() {
    FocusManager.instance.primaryFocus?.unfocus();
    final nextHidden = !_hidden;
    setState(() {
      _hidden = nextHidden;
      if (nextHidden) _inlineCardExpanded = false;
    });
    widget.onChromeHiddenChanged?.call(nextHidden);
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
    final s = NyxStrings.of(context);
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
    final pureInlineCard = inlineCard != null && displayText.isEmpty;
    final showInlineOverlay =
        inlineCard != null && !pureInlineCard && _inlineCardExpanded;
    final safePadding = MediaQuery.paddingOf(context);
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final endSafeInset = isRtl ? safePadding.left : safePadding.right;
    final scrimColor = nyx.brightness == Brightness.dark
        ? Colors.black
        : nyx.bg;
    final compactActionStyle = TextButton.styleFrom(
      foregroundColor: nyx.muted,
      disabledForegroundColor: nyx.muted.withValues(alpha: 0.45),
      minimumSize: const Size(32, 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      textStyle: Theme.of(context).textTheme.labelMedium
          ?.copyWith(fontWeight: FontWeight.w500),
    );
    final primaryActionStyle = TextButton.styleFrom(
      backgroundColor: nyx.accent.withValues(alpha: 0.14),
      foregroundColor: nyx.accent,
      disabledForegroundColor: nyx.muted.withValues(alpha: 0.45),
      side: BorderSide(color: nyx.accent.withValues(alpha: 0.24), width: 0.7),
      minimumSize: const Size(32, 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      textStyle: Theme.of(context).textTheme.labelMedium
          ?.copyWith(fontWeight: FontWeight.w600),
    );
    final compactIconStyle = IconButton.styleFrom(
      foregroundColor: nyx.muted.withValues(alpha: 0.76),
      disabledForegroundColor: nyx.muted.withValues(alpha: 0.4),
      minimumSize: const Size(32, 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.all(5),
      iconSize: 16,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
    );
    final footerChildren = <Widget>[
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
          style: compactActionStyle,
          onPressed: widget.onStop,
          icon: const Icon(Icons.stop_rounded, size: 15),
          label: Text(s.text('停止生成', 'Stop')),
        ),
      if (widget.onContinue != null)
        TextButton(
          style: compactActionStyle,
          onPressed: widget.onContinue,
          child: Text(s.text('继续', 'Continue')),
        ),
    ];
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedScale(
          scale: switch (widget.stageSnapshot.camera) {
            StageCameraPreset.closeUp => 1.08,
            StageCameraPreset.wide => 0.96,
            _ => 1.0,
          },
          duration: widget.stageSnapshot.transition == StageTransitionKind.cut
              ? Duration.zero
              : const Duration(milliseconds: 360),
          curve: Curves.easeOutCubic,
          child: AnimatedSlide(
            offset: switch (widget.stageSnapshot.camera) {
              StageCameraPreset.panLeft => const Offset(-0.03, 0),
              StageCameraPreset.panRight => const Offset(0.03, 0),
              _ => Offset.zero,
            },
            duration: widget.stageSnapshot.transition == StageTransitionKind.cut
                ? Duration.zero
                : const Duration(milliseconds: 360),
            curve: Curves.easeOutCubic,
            child: GalgameScene(
              topInset: _hidden || (widget.immersive && !widget.headerVisible)
                  ? 0
                  : kToolbarHeight,
              softenEdges: !_hidden,
              sprite: widget.sprite,
              backdrop: widget.background != null
                  ? GalgameSceneBackground(background: widget.background)
                  : AppearanceBackdrop(
                      fallback: GalgameSceneBackground(
                        background: widget.background,
                      ),
                    ),
            ),
          ),
        ),
        Semantics(
          label: _hidden
              ? s.text('恢复对话界面', 'Show dialogue UI')
              : s.text('隐藏对话界面', 'Hide dialogue UI'),
          button: true,
          child: Material(
            type: MaterialType.transparency,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onVerticalDragEnd:
                  widget.immersive &&
                      !widget.headerVisible &&
                      widget.onToggleHeader != null
                  ? (details) {
                      if ((details.primaryVelocity ?? 0) > 180) {
                        widget.onToggleHeader!();
                      }
                    }
                  : null,
              child: InkWell(
                onTap: () {
                  if (widget.immersive &&
                      widget.headerVisible &&
                      !_hidden &&
                      widget.onToggleHeader != null) {
                    widget.onToggleHeader!();
                    return;
                  }
                  _toggleChrome();
                },
                splashColor: Colors.transparent,
                highlightColor: Colors.transparent,
              ),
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
                      color: nyx.surface.withValues(alpha: 0.86),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: nyx.border.withValues(alpha: 0.78),
                        width: 0.8,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      child: Text(
                        s.text('轻点屏幕恢复对话', 'Tap screen to restore UI'),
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
            height: math.min(360.0, screenHeight * 0.54),
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.35, 0.72, 1.0],
                    colors: [
                      Colors.transparent,
                      scrimColor.withValues(alpha: 0.22),
                      scrimColor.withValues(alpha: 0.62),
                      scrimColor.withValues(alpha: 0.88),
                    ],
                  ),
                ),
              ),
            ),
          ),
        // 页头右上角已有会话侧栏按钮；浮层避开状态栏与页头，避免遮住入口。
        PositionedDirectional(
          top: safePadding.top + kToolbarHeight + 8,
          end: endSafeInset + 8,
          child: const PluginSlotHost(slot: PluginSlotId.chatOverlay),
        ),
        Positioned(
          top: safePadding.top + 8,
          left: safePadding.left + 8,
          right: safePadding.right + 8,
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
              if (widget.immersive && !widget.headerVisible)
                SafeArea(
                  bottom: false,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onToggleHeader,
                    onVerticalDragEnd: (details) {
                      if ((details.primaryVelocity ?? 0) > 80) {
                        widget.onToggleHeader?.call();
                      }
                    },
                    child: Semantics(
                      button: true,
                      label: s.text('展开顶栏与侧边栏入口', 'Show header and sidebars'),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Center(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: nyx.surface.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: nyx.border.withValues(alpha: 0.65),
                                width: 0.7,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 3,
                              ),
                              child: Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 16,
                                color: nyx.muted,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              else
                widget.header,
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(bottom: viewInsetsBottom),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final compactHeight = constraints.maxHeight < 360;
                      return Align(
                        alignment: Alignment.bottomCenter,
                        child: SafeArea(
                          top: false,
                          bottom:
                              widget.bottomOverlay == null &&
                              viewInsetsBottom == 0,
                          minimum: EdgeInsets.fromLTRB(
                            8,
                            0,
                            8,
                            compactHeight ? 2 : 4,
                          ),
                          child: LayoutBuilder(
                            builder: (context, contentConstraints) {
                              final dialogueMaximum = math.max(
                                0.0,
                                contentConstraints.maxHeight * 0.62,
                              );
                              final replyMaximum =
                                  math.max(
                                    0.0,
                                    contentConstraints.maxHeight - 6,
                                  ) *
                                  0.65;
                              // 给把手、内边距和窄屏换行的按钮预留空间。
                              final editorMaximum = math.max(
                                0.0,
                                replyMaximum - 24 - 6 - 42,
                              );
                              final replyEditorHeight =
                                  _replyEditorHeight == null
                                  ? null
                                  : math.min(
                                      _replyEditorHeight!,
                                      editorMaximum,
                                    );
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: SingleChildScrollView(
                                      primary: false,
                                      reverse: true,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        mainAxisSize: MainAxisSize.min,
                                        spacing: 8,
                                        children: [
                                          GalgameDialogueBox(
                                            speaker: widget.speaker,
                                            minHeight:
                                                displayText.isEmpty &&
                                                    widget.isStreaming
                                                ? 0
                                                : (compactHeight ? 72 : 96),
                                            speakerAvatar:
                                                context.nyx.showAvatar
                                                ? widget.speakerAvatar
                                                : null,
                                            actions: [
                                              if (widget.onReveal != null)
                                                TextButton(
                                                  style: compactActionStyle,
                                                  onPressed: widget.onReveal,
                                                  child: Text(
                                                    s.text(
                                                      '展开消息',
                                                      'Show message',
                                                    ),
                                                  ),
                                                ),
                                              if (inlineCard != null &&
                                                  !pureInlineCard)
                                                TextButton.icon(
                                                  style: _inlineCardExpanded
                                                      ? primaryActionStyle
                                                      : compactActionStyle,
                                                  onPressed: () => setState(
                                                    () => _inlineCardExpanded =
                                                        !_inlineCardExpanded,
                                                  ),
                                                  icon: Icon(
                                                    _inlineCardExpanded
                                                        ? Icons
                                                              .close_rounded
                                                        : Icons
                                                              .dashboard_customize_outlined,
                                                    size: 15,
                                                  ),
                                                  label: Text(
                                                    _inlineCardExpanded
                                                        ? s.text(
                                                            '关闭状态栏',
                                                            'Close panel',
                                                          )
                                                        : s.text(
                                                            '状态栏',
                                                            'Panel',
                                                          ),
                                                  ),
                                                ),
                                              if (widget.onMessageActions ==
                                                      null &&
                                                  widget.onCopy != null)
                                                IconButton(
                                                  style: compactIconStyle,
                                                  tooltip: s.text('复制', 'Copy'),
                                                  onPressed: widget.onCopy,
                                                  icon: const Icon(
                                                    Icons.content_copy_rounded,
                                                  ),
                                                ),
                                              if (widget.onMessageActions ==
                                                      null &&
                                                  widget.onEdit != null)
                                                IconButton(
                                                  style: compactIconStyle,
                                                  tooltip: s.text(
                                                    '编辑消息',
                                                    'Edit message',
                                                  ),
                                                  onPressed: widget.onEdit,
                                                  icon: const Icon(
                                                    Icons.edit_outlined,
                                                  ),
                                                ),
                                              TextButton(
                                                style: compactActionStyle,
                                                onPressed: () {
                                                  _replyFocus.unfocus();
                                                  widget.onOpenBacklog();
                                                },
                                                child: Text(
                                                  s.text('履历', 'Log'),
                                                ),
                                              ),
                                              if (widget.bottomOverlay == null)
                                                TextButton(
                                                  style:
                                                      _replyOpen ||
                                                          widget.inputEnabled
                                                      ? primaryActionStyle
                                                      : compactActionStyle,
                                                  onPressed:
                                                      _replyOpen ||
                                                          widget.inputEnabled
                                                      ? _toggleReply
                                                      : null,
                                                  child: Text(
                                                    _replyOpen
                                                        ? s.text('收起', 'Hide')
                                                        : s.text('回复', 'Reply'),
                                                  ),
                                                ),
                                              if (widget.onMessageActions !=
                                                  null)
                                                IconButton(
                                                  style: compactIconStyle,
                                                  tooltip: s.text(
                                                    '更多操作',
                                                    'More actions',
                                                  ),
                                                  onPressed:
                                                      widget.onMessageActions,
                                                  icon: const Icon(
                                                    Icons.more_horiz_rounded,
                                                  ),
                                                ),
                                            ],
                                            dialogue: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              spacing: 8,
                                              children: [
                                                if (displayText.isNotEmpty)
                                                  ChatResizeGrip(
                                                    value: _dialogueTextHeight,
                                                    currentHeight: () =>
                                                        _dialogueTextKey
                                                            .currentContext
                                                            ?.size
                                                            ?.height,
                                                    label: s.text(
                                                      '调整剧情对话框高度',
                                                      'Resize dialogue box',
                                                    ),
                                                    maximumFraction: 0.62,
                                                    maximum: dialogueMaximum,
                                                    minimum: 52,
                                                    onChanged: (height) {
                                                      setState(() {
                                                        _dialogueTextHeight =
                                                            height;
                                                      });
                                                      _scheduleDialogueFollow();
                                                    },
                                                  ),
                                                if (widget.reasoning
                                                    case final text?
                                                    when text.isNotEmpty)
                                                  ChatReasoningPanel(
                                                    key: ValueKey((
                                                      widget.messageId,
                                                      widget.replyIndex,
                                                    )),
                                                    text: text,
                                                    isStreaming:
                                                        widget.onStop != null &&
                                                        displayText.isEmpty,
                                                  ),
                                                // 仅在有正文时才撑开滚动台词框，思考或等待首字阶段保持紧凑高度。
                                                if (displayText.isNotEmpty)
                                                  GalgameReplySwipe(
                                                    onPrevious:
                                                        widget.onPreviousReply,
                                                    onNext: widget.onNextReply,
                                                    child: _buildDialogueText(
                                                      displayText,
                                                      dialogueMaximum,
                                                    ),
                                                  ),
                                                if (pureInlineCard)
                                                  ConstrainedBox(
                                                    constraints: BoxConstraints(
                                                      maxHeight: math.max(
                                                        200.0,
                                                        dialogueMaximum,
                                                      ),
                                                    ),
                                                    child: ClipRRect(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            14,
                                                          ),
                                                      child:
                                                          SingleChildScrollView(
                                                            primary: false,
                                                            child: inlineCard,
                                                          ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                            footer: footerChildren.isEmpty
                                                ? null
                                                : Wrap(
                                                    crossAxisAlignment:
                                                        WrapCrossAlignment
                                                            .center,
                                                    spacing: 4,
                                                    runSpacing: 4,
                                                    children: footerChildren,
                                                  ),
                                          ),
                                          if (widget.onStop != null &&
                                              !(widget.reasoning != null &&
                                                  widget
                                                      .reasoning!
                                                      .isNotEmpty &&
                                                  displayText.isEmpty))
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                top: 6,
                                              ),
                                              child: NyxStreamingIndicator(
                                                compact: displayText.isNotEmpty,
                                                label: displayText.isNotEmpty
                                                    ? s.text(
                                                        '正在生成回复',
                                                        'Generating reply',
                                                      )
                                                    : widget.nonStreaming
                                                    ? s.text(
                                                        '正在等待完整回复（非流式）',
                                                        'Waiting for full reply (non-streaming)',
                                                      )
                                                    : s.text(
                                                        '正在等待模型响应',
                                                        'Waiting for response',
                                                      ),
                                                showElapsed:
                                                    displayText.isEmpty,
                                              ),
                                            ),
                                          if (widget.statusLabel != null)
                                            DecoratedBox(
                                              decoration: BoxDecoration(
                                                color: nyx.surface.withValues(
                                                  alpha: 0.88,
                                                ),
                                                borderRadius:
                                                    BorderRadius.circular(999),
                                                border: Border.all(
                                                  color: nyx.border.withValues(
                                                    alpha: 0.72,
                                                  ),
                                                  width: 0.8,
                                                ),
                                              ),
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 4,
                                                    ),
                                                child: Text(
                                                  widget.statusLabel!,
                                                  maxLines: 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .bodySmall
                                                      ?.copyWith(
                                                        color: nyx.text,
                                                      ),
                                                ),
                                              ),
                                            ),
                                          ?widget.status,
                                          ?widget.pluginPanel,
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (_replyOpen &&
                                      widget.bottomOverlay == null) ...[
                                    const SizedBox(height: 6),
                                    // 回复区独立于履历滚动；极短视口下仍能滚到发送操作。
                                    ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxHeight: replyMaximum,
                                      ),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          ChatResizeGrip(
                                            value: replyEditorHeight,
                                            currentHeight: () => _replyEditorKey
                                                .currentContext
                                                ?.size
                                                ?.height,
                                            label: s.text(
                                              '调整剧情回复框高度',
                                              'Resize reply box',
                                            ),
                                            minimum: 42,
                                            maximum: editorMaximum,
                                            maximumFraction: 0.58,
                                            onChanged: (height) => setState(
                                              () => _replyEditorHeight = height,
                                            ),
                                          ),
                                          Flexible(
                                            child: SingleChildScrollView(
                                              primary: false,
                                              reverse: true,
                                              child: GalgameReplyInput(
                                                controller: widget.draft,
                                                editor: widget.draftEditor,
                                                editorHeight: replyEditorHeight,
                                                editorKey: _replyEditorKey,
                                                onExpand: widget.onExpandDraft,
                                                onOpenActions:
                                                    widget.onOpenActions,
                                                inputEnabled:
                                                    widget.inputEnabled,
                                                focusNode: _replyFocus,
                                                onSubmit:
                                                    widget.onSubmit == null
                                                    ? null
                                                    : _submitReply,
                                                onSend: widget.onSend == null
                                                    ? null
                                                    : _sendReply,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              ?widget.bottomOverlay,
            ],
          ),
        ),
        if (inlineCard != null && !pureInlineCard)
          Positioned.fill(
            child: Visibility(
              visible: showInlineOverlay && !_hidden,
              maintainState: true,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _inlineCardExpanded = false),
                    child: ColoredBox(
                      color: Colors.black.withValues(
                        alpha: nyx.brightness == Brightness.dark ? 0.56 : 0.34,
                      ),
                    ),
                  ),
                  SafeArea(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          12,
                          kToolbarHeight + 12,
                          12,
                          12 + viewInsetsBottom,
                        ),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: 680,
                            maxHeight: math.max(260.0, screenHeight * 0.68),
                          ),
                          child: Material(
                            color: nyx.surface.withValues(alpha: 0.96),
                            elevation: 10,
                            clipBehavior: Clip.antiAlias,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(22),
                              side: BorderSide(
                                color: nyx.border.withValues(alpha: 0.72),
                                width: 0.9,
                              ),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    8,
                                    8,
                                    8,
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.dashboard_customize_outlined,
                                        size: 16,
                                        color: nyx.accent,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          s.text('状态栏', 'Status panel'),
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleSmall
                                              ?.copyWith(
                                                color: nyx.text,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: s.text('关闭', 'Close'),
                                        style: compactIconStyle,
                                        onPressed: () => setState(
                                          () => _inlineCardExpanded = false,
                                        ),
                                        icon: const Icon(Icons.close_rounded),
                                      ),
                                    ],
                                  ),
                                ),
                                Divider(
                                  height: 1,
                                  thickness: 0.6,
                                  color: nyx.border.withValues(alpha: 0.45),
                                ),
                                Flexible(
                                  child: SingleChildScrollView(
                                    primary: false,
                                    padding: const EdgeInsets.all(10),
                                    child: inlineCard,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
