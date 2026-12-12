// 渲染三种聊天输入区样式，承载草稿、语音输入与快捷操作，按外观配置跳过玻璃模糊并遵循发送键设置。
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:nyx/features/appearance/presentation/widgets/background_image_scope.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';
import 'package:nyx/features/speech_input/presentation/widgets/speech_input_button.dart';
import 'package:nyx/features/speech_input/presentation/widgets/speech_input_scope.dart';

import '../view_models/chat_input_state.dart';
import 'chat_draft_field.dart';
import 'chat_send_key_scope.dart';
import 'chat_image_strip.dart';
import 'chat_resize_grip.dart';

/// 将会话快照缩减为输入权限，草稿和菜单变化不触发整块输入区重建。
class ChatInputStateBuilder extends StatefulWidget {
  const ChatInputStateBuilder({
    super.key,
    this.inputState,
    required this.builder,
  });

  final ValueListenable<ChatInputState>? inputState;
  final Widget Function(BuildContext context, ChatInputControls? controls)
  builder;

  @override
  State<ChatInputStateBuilder> createState() => _ChatInputStateBuilderState();
}

class _ChatInputStateBuilderState extends State<ChatInputStateBuilder> {
  ChatInputControls? _controls;

  @override
  void initState() {
    super.initState();
    _controls = widget.inputState?.value.controls;
    widget.inputState?.addListener(_onInputChanged);
  }

  @override
  void didUpdateWidget(ChatInputStateBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.inputState, widget.inputState)) return;
    oldWidget.inputState?.removeListener(_onInputChanged);
    _controls = widget.inputState?.value.controls;
    widget.inputState?.addListener(_onInputChanged);
  }

  void _onInputChanged() {
    final next = widget.inputState?.value.controls;
    if (_controls == next) return;
    setState(() => _controls = next);
  }

  @override
  void dispose() {
    widget.inputState?.removeListener(_onInputChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controls);
}

class ChatComposer extends StatefulWidget {
  const ChatComposer({
    super.key,
    required this.onOpenActions,
    required this.controller,
    this.inputState,
    this.onSend,
    this.onSubmit,
    this.onStop,
    this.inputEnabled = true,
    this.editor,
    this.onExpand,
    this.showResizeGrip = false,
  });

  final VoidCallback onOpenActions;
  final TextEditingController controller;

  /// 有状态源时以快照权限为准；回调始终传递真实发送和停止入口。
  final ValueListenable<ChatInputState>? inputState;
  final ValueChanged<String>? onSend;
  final bool Function(String)? onSubmit;
  final VoidCallback? onStop;
  final bool inputEnabled;
  final Widget? editor;
  final VoidCallback? onExpand;
  final bool showResizeGrip;

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<ChatComposer> {
  bool _focused = false;
  double? _editorHeight;
  final _editorKey = GlobalKey();
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_scrollToEndWhenImpersonating);
  }

  @override
  void didUpdateWidget(covariant ChatComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_scrollToEndWhenImpersonating);
      widget.controller.addListener(_scrollToEndWhenImpersonating);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_scrollToEndWhenImpersonating);
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToEndWhenImpersonating() {
    if (widget.inputState?.value.impersonating != true) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final max = _scrollController.position.maxScrollExtent;
      if (_scrollController.offset < max) {
        _scrollController.jumpTo(max);
      }
    });
  }

  bool get _inputEnabled =>
      widget.inputState?.value.inputEnabled ?? widget.inputEnabled;
  bool get _canStop =>
      widget.inputState?.value.canStop ?? (widget.onStop != null);
  bool get _canSend =>
      _inputEnabled &&
      !_canStop &&
      (widget.inputState?.value.canSend ?? true) &&
      (widget.onSubmit != null || widget.onSend != null);

  void _submit() {
    final text = widget.controller.text.trim();
    if ((text.isEmpty && !ChatImageDraftScope.hasImages(context)) ||
        !_canSend) {
      return;
    }
    if (widget.onSubmit != null) {
      widget.onSubmit!(
        text,
      ); // The ViewModel owns draft clearing and error recovery.
    } else {
      widget.onSend!(text);
      widget.controller.clear();
    }
  }

  void _stop() {
    // 同一帧内快照也可能已切换，不能仅凭旧按钮仍显示停止来调用入口。
    if (_canStop) widget.onStop?.call();
  }

  @override
  Widget build(BuildContext context) => ChatInputStateBuilder(
    inputState: widget.inputState,
    builder: (context, controls) => _buildComposer(context, controls),
  );

  Widget _buildComposer(BuildContext context, ChatInputControls? controls) {
    final inputEnabled = controls?.inputEnabled ?? widget.inputEnabled;
    final canStop = controls?.canStop ?? (widget.onStop != null);
    final canSend =
        inputEnabled &&
        !canStop &&
        (controls?.canSend ?? true) &&
        (widget.onSubmit != null || widget.onSend != null);
    final onStop = canStop && widget.onStop != null ? _stop : null;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final style = nyx.composerStyle;
    final floating = style == ComposerStyle.floating;
    final toolbar = style == ComposerStyle.toolbar;
    final selection =
        BackgroundImageSelectionScope.maybeOf(context) ??
        BackgroundImageScope.maybeOf(context)?.selection;
    final hasTexture =
        selection?.asset != null ||
        nyx.background != AppearanceBackground.plain;
    final needsBlur = hasTexture && !nyx.glassDegradeOnLowPerf;
    final duration = NyxMotion.duration(context, NyxMotion.short);
    final isDark = theme.brightness == Brightness.dark;
    final editorHeight = _editorHeight == null
        ? null
        : math.min(
            _editorHeight!,
            ChatResizeGrip.maximumHeightOf(context, 0.42),
          );
    final editorColor = _focused
        ? colors.surface
        : Color.lerp(colors.surface, colors.surfaceContainerLow, 0.35)!;

    final s = NyxStrings.of(context);
    final actionsButton = _ComposerButton(
      tooltip: s.text('快捷动作', 'Quick actions'),
      onPressed: widget.onOpenActions,
      background: Colors.transparent,
      foreground: colors.onSurfaceVariant,
      icon: Icons.add_rounded,
    );
    final expandButton = widget.onExpand == null
        ? null
        : TextFieldTapRegion(
            child: _ComposerButton(
              tooltip: s.text('展开草稿编辑器', 'Expand draft editor'),
              onPressed: inputEnabled ? widget.onExpand : null,
              background: Colors.transparent,
              foreground: colors.onSurfaceVariant,
              icon: Icons.open_in_full_rounded,
              iconSize: 17,
            ),
          );
    const pluginToolbar = PluginSlotHost(slot: PluginSlotId.composerToolbar);

    final surface = DecoratedBox(
      decoration: BoxDecoration(
        gradient: floating && !hasTexture
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  theme.scaffoldBackgroundColor.withValues(alpha: 0),
                  theme.scaffoldBackgroundColor.withValues(alpha: 0.92),
                  theme.scaffoldBackgroundColor,
                ],
                stops: const [0, 0.32, 1],
              )
            : null,
        color: floating && !hasTexture
            ? null
            : colors.surface.withValues(alpha: needsBlur ? 0.82 : 1),
        border: floating
            ? null
            : Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        minimum: EdgeInsets.only(bottom: floating ? 4 : 2),
        child: Padding(
          padding: floating
              ? const EdgeInsets.fromLTRB(10, 4, 10, 0)
              : const EdgeInsets.fromLTRB(8, 2, 8, 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.showResizeGrip)
                ChatResizeGrip(
                  value: editorHeight,
                  currentHeight: () => _editorKey.currentContext?.size?.height,
                  label: s.text('调整输入框高度', 'Resize input height'),
                  minimum: 38,
                  maximumFraction: 0.42,
                  onChanged: (height) => setState(() {
                    // 拖回默认单行高度区间时清空固定高度，使输入区回到自适应居中排版，避免光标停在顶部。
                    _editorHeight = height <= 48 ? null : height;
                  }),
                  onReset: () => setState(() => _editorHeight = null),
                ),
              const PluginSlotHost(slot: PluginSlotId.composerSuggestions),
              const ChatDraftImageStrip(),
              if (toolbar)
                DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: colors.outlineVariant),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
                    child: Row(
                      spacing: 6,
                      children: [
                        actionsButton,
                        const Expanded(child: pluginToolbar),
                        ?expandButton,
                      ],
                    ),
                  ),
                )
              else
                pluginToolbar,
              Focus(
                onFocusChange: (focused) {
                  if (_focused != focused) setState(() => _focused = focused);
                },
                child: AnimatedContainer(
                  duration: duration,
                  curve: NyxMotion.curve,
                  decoration: BoxDecoration(
                    color: floating ? editorColor : null,
                    borderRadius: BorderRadius.circular(floating ? 20 : 12),
                    border: Border.all(
                      color: _focused
                          ? nyx.accent.withValues(alpha: 0.82)
                          : floating
                          ? nyx.border.withValues(alpha: isDark ? 0.72 : 0.85)
                          : Colors.transparent,
                      width: _focused ? 1.2 : 0.75,
                    ),
                    boxShadow: floating
                        ? [
                            BoxShadow(
                              color: _focused
                                  ? colors.primary.withValues(
                                      alpha: isDark ? 0.14 : 0.07,
                                    )
                                  : nyx.text.withValues(
                                      alpha: isDark ? 0.14 : 0.03,
                                    ),
                              blurRadius: _focused ? 12 : 8,
                              offset: Offset(0, _focused ? 2 : 1),
                            ),
                          ]
                        : null,
                  ),
                  padding: EdgeInsets.symmetric(
                    horizontal: floating ? 8 : 3,
                    vertical: floating ? 3 : 2,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (!toolbar) actionsButton,
                      const PluginSlotHost(slot: PluginSlotId.composerLeading),
                      const SizedBox(width: 4),
                      Expanded(
                        key: const ValueKey('composer-editor'),
                        child: SizedBox(
                          key: _editorKey,
                          height: editorHeight,
                          child: ChatDraftLayout(
                            fillHeight: editorHeight != null,
                            child:
                                widget.editor ??
                                _buildEditor(
                                  theme,
                                  inputEnabled,
                                  editorHeight != null,
                                ),
                          ),
                        ),
                      ),
                      if (!toolbar && expandButton != null) ...[
                        const SizedBox(width: 2),
                        expandButton,
                      ],
                      const PluginSlotHost(slot: PluginSlotId.composerTrailing),
                      const SizedBox(width: 4),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: widget.controller,
                        builder: (context, draft, child) {
                          final hasPayload =
                              draft.text.trim().isNotEmpty ||
                              ChatImageDraftScope.hasImages(context);
                          final speech = SpeechInputScope.maybeOf(context);
                          final listening =
                              speech?.isListeningTo(widget.controller) ?? false;
                          final showSpeechOnly =
                              speech != null &&
                              !speech.unavailable &&
                              !canStop &&
                              (listening || !hasPayload);
                          if (showSpeechOnly) {
                            return TextFieldTapRegion(
                              child: SpeechInputButton(
                                controller: widget.controller,
                                enabled: inputEnabled,
                                size: 38,
                              ),
                            );
                          }
                          return _ComposerActionButton(
                            canStop: canStop,
                            tooltip: canStop
                                ? s.text('停止生成', 'Stop generating')
                                : (canSend
                                      ? s.text('发送', 'Send')
                                      : s.text('发送（暂不可用）', 'Send (unavailable)')),
                            onPressed:
                                onStop ??
                                (canSend && hasPayload ? _submit : null),
                            background: colors.primary,
                            foreground: colors.onPrimary,
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          // 只在需要时挂载滤镜，输入区本身始终留在原位。
          Positioned.fill(
            child: needsBlur
                ? ClipRect(
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                      child: const SizedBox.expand(),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          surface,
        ],
      ),
    );
  }

  Widget _buildEditor(ThemeData theme, bool inputEnabled, bool fillHeight) {
    final colors = theme.colorScheme;
    final sendKey = chatSendKeyBehavior(context, _submit, widget.controller);
    final field = TextField(
      controller: widget.controller,
      scrollController: _scrollController,
      enabled: inputEnabled,
      keyboardType: TextInputType.multiline,
      textInputAction: sendKey.action,
      onSubmitted: sendKey.onSubmitted,
      onEditingComplete: sendKey.onEditingComplete,
      minLines: fillHeight ? null : 1,
      maxLines: fillHeight ? null : 4,
      expands: fillHeight,
      textAlignVertical: fillHeight
          ? TextAlignVertical.top
          : TextAlignVertical.center,
      onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
      decoration: InputDecoration(
        hintText: NyxStrings.tr(
          context,
          '输入对话或 *动作*…',
          'Type dialogue or *actions*...',
        ),
        hintStyle: theme.textTheme.bodyMedium?.copyWith(
          color: colors.onSurfaceVariant.withValues(alpha: 0.78),
          fontSize: 14,
        ),
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        contentPadding: EdgeInsets.symmetric(
          horizontal: 8,
          vertical: fillHeight ? 10 : 8,
        ),
        isDense: true,
      ),
      style: theme.textTheme.bodyMedium?.copyWith(
        fontSize: 14,
        height: 1.45,
        color: colors.onSurface,
      ),
    );
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: sendKey.onKeyEvent,
      child: Semantics(
        label: NyxStrings.tr(context, '消息', 'Message'),
        child: fillHeight
            ? field
            : ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 38),
                child: Align(alignment: Alignment.centerLeft, child: field),
              ),
      ),
    );
  }
}

class _ComposerButton extends StatelessWidget {
  const _ComposerButton({
    required this.tooltip,
    required this.onPressed,
    required this.background,
    required this.foreground,
    required this.icon,
    this.iconSize = 18,
  });

  final String tooltip;
  final VoidCallback? onPressed;
  final Color? background;
  final Color? foreground;
  final IconData icon;
  final double iconSize;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    constraints: const BoxConstraints.tightFor(width: 38, height: 38),
    padding: EdgeInsets.zero,
    style: IconButton.styleFrom(
      fixedSize: const Size(38, 38),
      minimumSize: const Size(38, 38),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      backgroundColor: background,
      foregroundColor: foreground,
      disabledBackgroundColor: background == Colors.transparent
          ? Colors.transparent
          : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.08),
      disabledForegroundColor: Theme.of(context).colorScheme.onSurfaceVariant
          .withValues(alpha: 0.55),
      shape: const CircleBorder(),
    ),
    icon: Icon(icon, size: iconSize),
  );
}

class _ComposerActionButton extends StatefulWidget {
  const _ComposerActionButton({
    required this.canStop,
    required this.tooltip,
    required this.onPressed,
    required this.background,
    required this.foreground,
  });

  final bool canStop;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color background;
  final Color foreground;

  @override
  State<_ComposerActionButton> createState() => _ComposerActionButtonState();
}

class _ComposerActionButtonState extends State<_ComposerActionButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  bool _animating = false;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPulse();
  }

  @override
  void didUpdateWidget(covariant _ComposerActionButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.canStop != widget.canStop) {
      _syncPulse();
    }
  }

  void _syncPulse() {
    final shouldAnimate = widget.canStop && NyxMotion.ambient(context);
    if (shouldAnimate && !_animating) {
      _animating = true;
      _pulse.repeat(reverse: true);
    } else if (!shouldAnimate && _animating) {
      _animating = false;
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final onPressed = widget.onPressed;
    final button = _ComposerButton(
      tooltip: widget.tooltip,
      onPressed: onPressed == null
          ? null
          : () {
              HapticFeedback.lightImpact();
              onPressed();
            },
      background: widget.background,
      foreground: widget.foreground,
      icon: widget.canStop ? Icons.stop_rounded : Icons.arrow_upward_rounded,
    );
    if (!widget.canStop) return button;
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, child) {
        final t = _animating ? Curves.easeInOut.transform(_pulse.value) : 0.4;
        return DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: widget.background.withValues(alpha: 0.18 + 0.18 * t),
                blurRadius: 6 + 6 * t,
                spreadRadius: 1 + 1.5 * t,
              ),
            ],
          ),
          child: child,
        );
      },
      child: button,
    );
  }
}
