// 提供历史对话的搜索过滤、清晰清除入口及进行中/已归档视图分段切换。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

class ChatHistoryControls extends StatefulWidget {
  const ChatHistoryControls({
    super.key,
    required this.query,
    required this.archivedView,
    required this.onQueryChanged,
    required this.onArchivedViewChanged,
    this.enabled = true,
    this.loadFailed = false,
    this.saveFailed = false,
    this.onRetry,
  });

  final String query;
  final bool archivedView;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<bool> onArchivedViewChanged;
  final bool enabled;
  final bool loadFailed;
  final bool saveFailed;
  final VoidCallback? onRetry;

  @override
  State<ChatHistoryControls> createState() => _ChatHistoryControlsState();
}

class _ChatHistoryControlsState extends State<ChatHistoryControls> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.query,
  );
  bool _focused = false;

  @override
  void didUpdateWidget(covariant ChatHistoryControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.query,
        selection: TextSelection.collapsed(offset: widget.query.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _clear() {
    _controller.clear();
    widget.onQueryChanged('');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final duration = NyxMotion.duration(context, NyxMotion.short);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Focus(
          onFocusChange: (focused) {
            if (_focused != focused) setState(() => _focused = focused);
          },
          child: AnimatedContainer(
            duration: duration,
            curve: NyxMotion.curve,
            decoration: BoxDecoration(
              color: _focused ? nyx.surface : colors.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: _focused ? nyx.accent : colors.outline,
                width: _focused ? 1.6 : 1.0,
              ),
              boxShadow: _focused
                  ? [
                      BoxShadow(
                        color: nyx.accent.withValues(alpha: 0.12),
                        blurRadius: 10,
                        spreadRadius: 1,
                      ),
                    ]
                  : const [],
            ),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _controller,
              builder: (context, value, _) => TextField(
                key: const ValueKey('chat-history-search'),
                controller: _controller,
                enabled: widget.enabled,
                onChanged: widget.onQueryChanged,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: '搜索标题或角色',
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 19,
                    color: _focused ? nyx.accent : nyx.muted,
                  ),
                  suffixIcon: value.text.isEmpty || !widget.enabled
                      ? null
                      : IconButton(
                          tooltip: '清空搜索',
                          onPressed: _clear,
                          icon: const Icon(Icons.close_rounded, size: 17),
                        ),
                  filled: false,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 11,
                  ),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: nyx.border.withValues(alpha: 0.85),
              width: 0.8,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Row(
              children: [
                Expanded(
                  child: _HistoryFilterTab(
                    key: const ValueKey('chat-history-active'),
                    icon: Icons.chat_bubble_outline_rounded,
                    label: '对话',
                    selected: !widget.archivedView,
                    enabled: widget.enabled,
                    duration: duration,
                    onTap: () => widget.onArchivedViewChanged(false),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: _HistoryFilterTab(
                    key: const ValueKey('chat-history-archived'),
                    icon: Icons.inventory_2_outlined,
                    label: '已归档',
                    selected: widget.archivedView,
                    enabled: widget.enabled,
                    duration: duration,
                    onTap: () => widget.onArchivedViewChanged(true),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (widget.loadFailed || widget.saveFailed) ...[
          const SizedBox(height: 6),
          Semantics(
            liveRegion: true,
            child: Text(
              widget.loadFailed ? '无法读取置顶和归档设置。' : '置顶或归档未保存，请重新读取后重试。',
              style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: widget.onRetry,
              child: const Text('重新读取设置'),
            ),
          ),
        ],
      ],
    );
  }
}

class _HistoryFilterTab extends StatelessWidget {
  const _HistoryFilterTab({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.duration,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool enabled;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final foreground = !enabled
        ? nyx.muted.withValues(alpha: 0.4)
        : selected
        ? nyx.text
        : nyx.muted;
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: label,
      child: AnimatedContainer(
        duration: duration,
        curve: NyxMotion.curve,
        decoration: BoxDecoration(
          color: selected ? nyx.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          border: selected
              ? Border.all(color: nyx.border.withValues(alpha: 0.9), width: 0.8)
              : null,
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: nyx.brightness == Brightness.dark ? 0.25 : 0.06,
                    ),
                    blurRadius: 6,
                    offset: const Offset(0, 1),
                  ),
                ]
              : const [],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? onTap : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 15, color: foreground),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontSize: 13,
                          color: foreground,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
