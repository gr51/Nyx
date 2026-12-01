// 展示显式触发的请求文本估算，失效立即清除，只有点击复制才写剪贴板。
import 'package:material_ui/material_ui.dart';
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
  Widget build(BuildContext context) => SizedBox(
    height: MediaQuery.sizeOf(context).height * 0.82,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '当前提示词预览',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: '关闭预览',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const Text('只读估算，未发送。随机结果与实际请求可能不同。'),
              const SizedBox(height: 8),
              const Text('不检查连接、不执行路由或插件；不改变草稿、会话时序或资源选择。'),
              const SizedBox(height: 12),
              if (_stale)
                const Text('会话、草稿或资源已变化，请重新打开预览。')
              else if (_loading)
                const Center(child: CircularProgressIndicator())
              else if (_failed)
                const Text('无法装配预览，请检查会话资源后重新打开。')
              else if (_preview case final preview?) ...[
                if (preview.isRetry) const Text('沿用原回合固定的资源修订。'),
                if (preview.estimatedTokens case final tokens?)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      preview.contextTokens != null
                          ? '词元：≈$tokens / ${preview.contextTokens}'
                                '${preview.droppedHistoryMessages > 0 ? ' · 已裁剪 ${preview.droppedHistoryMessages} 条历史' : ''}'
                                '${preview.droppedExampleBlocks > 0 ? ' · 已裁剪 ${preview.droppedExampleBlocks} 段示例' : ''}'
                          : '词元：≈$tokens',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: preview.budgetExceeded
                            ? Theme.of(context).colorScheme.error
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                if (preview.contentTokens case final content?
                    when preview.contentTokensExact)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '正文词元：$content',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                if (preview.budgetExceeded)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '提示词与当前消息超出请求预算，请精简设定或消息。',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (preview.omitted) const Text('内容较长，仅显示部分；复制也仅包含已显示文本。'),
                for (final (index, message) in preview.messages.indexed) ...[
                  const Divider(height: 24),
                  Text(
                    '${index + 1} · ${message.role.value}',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(message.content),
                ],
              ],
            ],
          ),
        ),
        if (_copyFailed) const Text('复制失败，请重试。'),
        Padding(
          padding: const EdgeInsets.all(12),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('copy-prompt-request-text'),
              onPressed: _preview == null || _stale ? null : _copy,
              icon: const Icon(Icons.copy_rounded),
              label: Text(_preview?.omitted == true ? '复制已显示请求文本' : '复制请求文本'),
            ),
          ),
        ),
      ],
    ),
  );
}
