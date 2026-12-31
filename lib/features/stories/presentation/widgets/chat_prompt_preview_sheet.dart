// 展示显式触发的请求文本估算，失效立即清除，只有点击复制才写剪贴板。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/platform/plain_text_clipboard.dart';

import '../../domain/models/chat_prompt_preview.dart';
import '../view_models/chat_prompt_preview_request.dart';
import '../view_models/chat_view_model.dart';

class ChatPromptPreviewSheet extends StatefulWidget {
  const ChatPromptPreviewSheet({
    super.key,
    required this.model,
    required this.request,
  });
  final ChatViewModel model;
  final ChatPromptPreviewRequest request;
  @override
  State<ChatPromptPreviewSheet> createState() => _ChatPromptPreviewSheetState();
}

class _ChatPromptPreviewSheetState extends State<ChatPromptPreviewSheet> {
  ChatPromptPreview? _preview;
  bool _loading = true;
  bool _stale = false;
  bool _failed = false;
  bool _copyFailed = false;
  @override
  void initState() {
    super.initState();
    widget.model.addListener(_changed);
    _load();
  }

  void _changed() {
    if (!mounted || widget.model.isPromptPreviewCurrent(widget.request)) return;
    setState(() {
      _stale = true;
      _loading = false;
      _preview = null;
      _copyFailed = false;
    });
  }

  Future<void> _load() async {
    try {
      final result = await widget.model.previewCurrentRequest(widget.request);
      if (!mounted) return;
      if (!widget.model.isPromptPreviewCurrent(widget.request)) {
        _changed();
        return;
      }
      setState(() {
        _preview = result;
        _loading = false;
        _failed = result == null;
      });
    } catch (_) {
      if (!mounted) return;
      if (!widget.model.isPromptPreviewCurrent(widget.request)) {
        _changed();
        return;
      }
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _copy() async {
    final preview = _preview;
    if (preview == null ||
        !widget.model.isPromptPreviewCurrent(widget.request)) {
      _changed();
      return;
    }
    try {
      await copyPlainText(preview.requestText);
      if (mounted) setState(() => _copyFailed = false);
    } catch (_) {
      if (mounted) setState(() => _copyFailed = true);
    }
  }

  @override
  void dispose() {
    widget.model.removeListener(_changed);
    widget.model.cancelPromptPreview(widget.request);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.82,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        s.text('当前提示词预览', 'Prompt preview'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: s.text('关闭预览', 'Close preview'),
                    onPressed: () => Navigator.pop(context),
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Text(
                    s.text(
                      '只读估算，未发送，不影响当前草稿与会话状态。',
                      'Read-only estimate. Nothing is sent or changed.',
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_stale)
                    Text(
                      s.text(
                        '会话、草稿或资源已变化，请重新打开预览。',
                        'Session, draft, or resources changed. Reopen preview.',
                      ),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    )
                  else if (_loading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_failed)
                    Text(
                      s.text(
                        '无法装配预览，请检查会话资源后重新打开。',
                        'Could not assemble preview. Check session resources and try again.',
                      ),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.error,
                      ),
                    )
                  else if (_preview case final preview?) ...[
                    if (preview.isRetry)
                      Text(
                        s.text(
                          '沿用原回合固定的资源修订。',
                          'Uses the resource revision pinned to the original turn.',
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    if (preview.estimatedTokens case final tokens?)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          preview.contextTokens != null
                              ? s.text(
                                  '词元：≈$tokens / ${preview.contextTokens}'
                                      '${preview.droppedHistoryMessages > 0 ? ' · 已裁剪 ${preview.droppedHistoryMessages} 条历史' : ''}'
                                      '${preview.droppedExampleBlocks > 0 ? ' · 已裁剪 ${preview.droppedExampleBlocks} 段示例' : ''}',
                                  'Tokens: ~$tokens / ${preview.contextTokens}'
                                      '${preview.droppedHistoryMessages > 0 ? ' · trimmed ${preview.droppedHistoryMessages} history' : ''}'
                                      '${preview.droppedExampleBlocks > 0 ? ' · trimmed ${preview.droppedExampleBlocks} examples' : ''}',
                                )
                              : s.text('词元：≈$tokens', 'Tokens: ~$tokens'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: preview.budgetExceeded
                                ? colors.error
                                : colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    if (preview.contentTokens case final content?
                        when preview.contentTokensExact)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          s.text('正文词元：$content', 'Content tokens: $content'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    if (preview.budgetExceeded)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          s.text(
                            '提示词与当前消息超出请求预算，请精简设定或消息。',
                            'Prompt and message exceed request budget. Shorten settings or message.',
                          ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.error,
                          ),
                        ),
                      ),
                    if (preview.omitted)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          s.text(
                            '内容较长，仅显示部分；复制也仅包含已显示文本。',
                            'Content truncated; copying includes only displayed text.',
                          ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    for (final (index, message) in preview.messages.indexed) ...[
                      const Divider(height: 24),
                      Text(
                        '${index + 1} · ${message.role.value}',
                        style: theme.textTheme.labelLarge,
                      ),
                      const SizedBox(height: 6),
                      Text(message.content),
                    ],
                  ],
                ],
              ),
            ),
            if (_copyFailed)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Text(
                  s.text('复制失败，请重试。', 'Copy failed. Please try again.'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.error,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('copy-prompt-request-text'),
                  onPressed: _preview == null || _stale ? null : _copy,
                  icon: const Icon(Icons.copy_rounded),
                  label: Text(
                    _preview?.omitted == true
                        ? s.text('复制已显示请求文本', 'Copy shown request text')
                        : s.text('复制请求文本', 'Copy request text'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
