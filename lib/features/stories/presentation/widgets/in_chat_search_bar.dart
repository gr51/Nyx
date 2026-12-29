// 提供会话搜索输入、可访问的匹配计数与前后导航和关闭入口。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

import '../view_models/chat_search_view_model.dart';

class InChatSearchBar extends StatelessWidget {
  const InChatSearchBar({
    super.key,
    required this.onQueryChanged,
    required this.onClose,
    this.controller,
    this.focusNode,
    this.autofocus = false,
    this.matchCount,
    this.currentMatch,
    this.searching = false,
    this.limited = false,
    this.onPrevious,
    this.onNext,
    this.onJumpToMatch,
  });

  final ValueChanged<String> onQueryChanged;
  final VoidCallback onClose;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final bool autofocus;
  final int? matchCount;
  final int? currentMatch;
  final bool searching;
  final bool limited;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback? onJumpToMatch;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final colors = Theme.of(context).colorScheme;
    final count = searching
        ? s.text('搜索中…', 'Searching...')
        : matchCount == 0
        ? s.text(
            '无匹配${limited ? ' · 已限量' : ''}',
            'No matches${limited ? ' · limited' : ''}',
          )
        : '${currentMatch ?? 0}/$matchCount${limited ? '+' : ''}';
    return Material(
      color: colors.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 4, 6),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                    autofocus: autofocus,
                    onChanged: onQueryChanged,
                    onSubmitted: (_) => onNext?.call(),
                    inputFormatters: [
                      TextInputFormatter.withFunction(
                        (previous, next) =>
                            next.text.length <=
                                ChatSearchViewModel.maxQueryLength
                            ? next
                            : previous,
                      ),
                    ],
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: s.text('搜索当前对话内容', 'Search in conversation'),
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 34,
                      ),
                      isDense: true,
                      filled: true,
                      fillColor: colors.surfaceContainerHighest.withValues(
                        alpha: 0.55,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: colors.primary.withValues(alpha: 0.5),
                        ),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 9,
                      ),
                    ),
                  ),
                ),
                if (searching || matchCount != null) ...[
                  const SizedBox(width: 8),
                  Semantics(
                    liveRegion: true,
                    excludeSemantics: true,
                    label: searching
                        ? s.text('正在搜索', 'Searching')
                        : s.text(
                            '${matchCount == 0 ? '无匹配' : '第${currentMatch ?? 0}个匹配，共$matchCount个'}${limited ? '，搜索达到上限，仅显示部分结果' : ''}',
                            '${matchCount == 0 ? 'No matches' : 'Match ${currentMatch ?? 0} of $matchCount'}${limited ? ', search limit reached' : ''}',
                          ),
                    child: Text(
                      count,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
                if (onJumpToMatch != null &&
                    currentMatch != null &&
                    (matchCount ?? 0) > 0)
                  TextButton(
                    onPressed: onJumpToMatch,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 36),
                    ),
                    child: Text(s.text('定位', 'Jump')),
                  ),
                IconButton(
                  tooltip: s.text('上一个匹配', 'Previous match'),
                  visualDensity: VisualDensity.compact,
                  onPressed: currentMatch == null || currentMatch! <= 1
                      ? null
                      : onPrevious,
                  icon: const Icon(Icons.keyboard_arrow_up_rounded),
                ),
                IconButton(
                  tooltip: s.text('下一个匹配', 'Next match'),
                  visualDensity: VisualDensity.compact,
                  onPressed:
                      currentMatch == null ||
                          currentMatch! >= (matchCount ?? 0)
                      ? null
                      : onNext,
                  icon: const Icon(Icons.keyboard_arrow_down_rounded),
                ),
                IconButton(
                  tooltip: s.text('关闭搜索', 'Close search'),
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Divider(
            height: 1,
            thickness: 0.6,
            color: colors.outlineVariant.withValues(alpha: 0.7),
          ),
        ],
      ),
    );
  }
}
