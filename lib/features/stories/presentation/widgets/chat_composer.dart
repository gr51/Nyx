// 渲染三种聊天输入区样式，承载草稿与快捷操作，并按外观配置跳过玻璃模糊。
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/features/appearance/domain/models/appearance_defaults.dart';
import 'package:nyx/features/appearance/presentation/widgets/background_image_scope.dart';
import 'package:nyx/features/plugins/domain/models/plugin_abi_v2.dart';
import 'package:nyx/features/plugins/presentation/widgets/plugin_slot_host.dart';

class ChatComposer extends StatefulWidget {
  const ChatComposer({
    super.key,
    required this.onOpenActions,
    required this.controller,
    this.onSend,
    this.onSubmit,
    this.onStop,
    this.inputEnabled = true,
    this.editor,
    this.onExpand,
  });

  final VoidCallback onOpenActions;
  final TextEditingController controller;
  final ValueChanged<String>? onSend;
  final bool Function(String)? onSubmit;
  final VoidCallback? onStop;
  final bool inputEnabled;
  final Widget? editor;
  final VoidCallback? onExpand;

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<ChatComposer> {
  bool _focused = false;

  bool get _canSend =>
      widget.inputEnabled && (widget.onSubmit != null || widget.onSend != null);

  void _submit() {
    final text = widget.controller.text.trim();
    if (text.isEmpty || !_canSend) return;
    if (widget.onSubmit != null) {
      widget.onSubmit!(
        text,
      ); // The ViewModel owns draft clearing and error recovery.
    } else {
      widget.onSend!(text);
      widget.controller.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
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
    final editorColor = _focused
        ? colors.surface
        : Color.lerp(colors.surface, colors.surfaceContainerLow, 0.35)!;
    final borderColor = _focused ? colors.primary : colors.outline;

    final actionsButton = _ComposerButton(
      tooltip: '快捷动作',
      onPressed: widget.onOpenActions,
      background: colors.surfaceContainerHigh,
      foreground: colors.onSurface,
      icon: Icons.add_rounded,
    );
    final expandButton = widget.onExpand == null
        ? null
        : TextFieldTapRegion(
            child: _ComposerButton(
              tooltip: '展开草稿编辑器',
              onPressed: widget.inputEnabled ? widget.onExpand : null,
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
        minimum: EdgeInsets.only(bottom: floating ? 4 : 0),
        child: Padding(
          padding: floating
              ? const EdgeInsets.fromLTRB(12, 8, 12, 10)
              : const EdgeInsets.fromLTRB(8, 4, 8, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const PluginSlotHost(slot: PluginSlotId.composerSuggestions),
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
                    borderRadius: BorderRadius.circular(floating ? 26 : 12),
                    border: Border.all(
                      color: floating || _focused
                          ? borderColor
                          : Colors.transparent,
                      width: _focused ? 1.6 : 1.0,
                    ),
                    boxShadow: floating
                        ? [
                            BoxShadow(
                              color: _focused
                                  ? colors.primary.withValues(
                                      alpha: isDark ? 0.18 : 0.12,
                                    )
                                  : Colors.black.withValues(
                                      alpha: isDark ? 0.24 : 0.05,
                                    ),
                              blurRadius: _focused ? 16 : 12,
                              spreadRadius: _focused ? 1 : 0,
                              offset: Offset(0, _focused ? 3 : 2),
                            ),
                          ]
                        : null,
                  ),
                  padding: EdgeInsets.symmetric(
                    horizontal: floating ? 8 : 3,
                    vertical: floating ? 6 : 4,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (!toolbar) actionsButton,
                      const PluginSlotHost(slot: PluginSlotId.composerLeading),
                      const SizedBox(width: 4),
                      Expanded(
                        key: const ValueKey('composer-editor'),
                        child: widget.editor ?? _buildEditor(theme),
                      ),
                      if (!toolbar && expandButton != null) ...[
                        const SizedBox(width: 2),
                        expandButton,
                      ],
                      const PluginSlotHost(slot: PluginSlotId.composerTrailing),
                      const SizedBox(width: 4),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: widget.controller,
                        builder: (context, draft, child) => _ComposerButton(
                          tooltip: widget.onStop != null
                              ? '停止生成'
                              : (_canSend ? '发送' : '发送（暂不可用）'),
                          onPressed:
                              widget.onStop ??
                              (_canSend && draft.text.trim().isNotEmpty
                                  ? _submit
                                  : null),
                          background: colors.primary,
                          foreground: colors.onPrimary,
                          icon: widget.onStop != null
                              ? Icons.stop_rounded
                              : Icons.arrow_upward_rounded,
                        ),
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

  Widget _buildEditor(ThemeData theme) {
    final colors = theme.colorScheme;
    return Semantics(
      label: '消息',
      child: TextField(
        controller: widget.controller,
        enabled: widget.inputEnabled,
        keyboardType: TextInputType.multiline,
        textInputAction: TextInputAction.newline,
        minLines: 1,
        maxLines: 4,
        onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        decoration: InputDecoration(
          hintText: '输入对话或 *动作*…',
          hintStyle: theme.textTheme.bodyMedium?.copyWith(
            color: colors.onSurfaceVariant.withValues(alpha: 0.78),
            fontSize: 14,
          ),
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          disabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 8,
          ),
          isDense: true,
        ),
        style: theme.textTheme.bodyMedium?.copyWith(
          fontSize: 14,
          height: 1.45,
          color: colors.onSurface,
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
    constraints: const BoxConstraints.tightFor(width: 36, height: 36),
    padding: EdgeInsets.zero,
    style: IconButton.styleFrom(
      fixedSize: const Size(36, 36),
      minimumSize: const Size(36, 36),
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
