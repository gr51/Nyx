// 提供历史对话的搜索过滤、清晰清除入口及进行中/已归档视图分段切换。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';
import 'package:nyx/core/widgets/nyx_status_banner.dart';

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
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final nyx = context.nyx;
    final duration = NyxMotion.duration(context, NyxMotion.short);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NyxSearchCapsule(
          fieldKey: const ValueKey('chat-history-search'),
          controller: _controller,
          enabled: widget.enabled,
          compact: true,
          hintText: s.text('搜索标题或角色', 'Search title or character'),
          hasQuery: widget.query.isNotEmpty,
          onChanged: widget.onQueryChanged,
          onClear: _clear,
        ),
        const SizedBox(height: 8),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(10),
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
                    label: s.conversationsTitle,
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
                    label: s.archivedTitle,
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
          const SizedBox(height: 8),
          NyxStatusBanner(
            compact: true,
            message: widget.loadFailed
                ? s.text(
                    '无法读取置顶和归档设置。',
                    'Could not load pin and archive settings.',
                  )
                : s.text(
                    '置顶或归档未保存，请重新读取后重试。',
                    'Pin or archive was not saved. Reload and try again.',
                  ),
            actions: [
              TextButton(
                onPressed: widget.onRetry,
                style: nyxBannerActionStyle(context),
                child: Text(s.text('重新读取设置', 'Reload settings')),
              ),
            ],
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
          borderRadius: BorderRadius.circular(7.5),
          border: selected
              ? Border.all(color: nyx.border.withValues(alpha: 0.9), width: 0.8)
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(7.5),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? onTap : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 34),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 5,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 14.5, color: foreground),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontSize: 12.5,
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
