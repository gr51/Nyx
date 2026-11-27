// 仅将已改写的聊天显示文本安全呈现为有限 Markdown 富文本，并用主题语义色区分对白引号与动作旁白。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/core/widgets/nyx_notice.dart';

import 'chat_markdown_document.dart';
import 'chat_search_text.dart';

/// 匹配角色扮演正文中的中英文引号对白，不跨越换行，避免失配污染整段。
final _dialogueQuotePattern = RegExp(
  r'「[^「」\n]+」|『[^『』\n]+』|“[^“”\n]+”|"[^"\n]+"',
);

class ChatMarkdownBody extends StatefulWidget {
  const ChatMarkdownBody(
    this.text, {
    super.key,
    this.style,
    this.isStreaming = false,
    this.useSemanticTones = true,
  });
  final String text;
  final TextStyle? style;
  final bool isStreaming;
  final bool useSemanticTones;
  @override
  State<ChatMarkdownBody> createState() => _ChatMarkdownBodyState();
}

class _ChatMarkdownBodyState extends State<ChatMarkdownBody> {
  String? _source;
  ChatMarkdownDocument? _document;
  @override
  Widget build(BuildContext context) {
    final searching = context.dependOnInheritedWidgetOfExactType<ChatSearchModeScope>() != null;
    final match = context.dependOnInheritedWidgetOfExactType<ChatSearchScope>()?.match;
    final nyx = context.nyx;
    if (searching || match != null || widget.isStreaming ||
        nyx.layoutMode == NyxLayoutMode.galgame ||
        MediaQuery.maybeOf(context)?.accessibleNavigation == true) {
      _source = null;
      _document = null;
      return ChatSearchText(widget.text, style: widget.style);
    }
    if (!identical(_source, widget.text)) {
      _source = widget.text;
      _document = ChatMarkdownDocument.parse(widget.text);
    }
    final document = _document;
    if (document == null || document.blocks.isEmpty) {
      return Text(widget.text, style: widget.style);
    }
    if (document.blocks.length == 1) {
      final block = document.blocks.single;
      if (block.kind == ChatMarkdownBlockKind.paragraph &&
          block.runs.every((run) => !run.bold && !run.italic && !run.code) &&
          (!widget.useSemanticTones || !_dialogueQuotePattern.hasMatch(widget.text))) {
        return Text(widget.text, style: widget.style);
      }
    }
    final isNovel = nyx.layoutMode == NyxLayoutMode.novel;
    final children = <Widget>[
      for (var index = 0; index < document.blocks.length; index++) ...[
        if (index > 0) SizedBox(height: isNovel ? 11 : 8),
        _block(context, document.blocks[index], nyx),
      ],
    ];
    if (children.length == 1) return children.single;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  Widget _block(BuildContext context, ChatMarkdownBlock block, NyxTheme nyx) => switch (block.kind) {
    ChatMarkdownBlockKind.paragraph => Text.rich(
      _span(block.runs, nyx, semanticTones: widget.useSemanticTones),
      style: widget.style,
    ),
    ChatMarkdownBlockKind.quote => Container(
      padding: const EdgeInsetsDirectional.only(start: 12),
      decoration: BoxDecoration(
        border: BorderDirectional(start: BorderSide(color: nyx.accent, width: 2.5)),
      ),
      child: Text.rich(
        _span(block.runs, nyx, semanticTones: widget.useSemanticTones),
        style: widget.style?.copyWith(color: nyx.muted),
      ),
    ),
    ChatMarkdownBlockKind.listItem => Padding(
      padding: const EdgeInsetsDirectional.only(start: 8),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: '${block.marker} '),
            _span(block.runs, nyx, semanticTones: widget.useSemanticTones),
          ],
        ),
        style: widget.style,
      ),
    ),
    ChatMarkdownBlockKind.code => _codeBlock(context, block.text, nyx),
  };

  static TextSpan _span(
    List<ChatMarkdownRun> runs,
    NyxTheme nyx, {
    required bool semanticTones,
  }) {
    final children = <InlineSpan>[];
    for (final run in runs) {
      if (run.code) {
        children.add(
          TextSpan(
            text: run.text,
            style: TextStyle(
              fontFamily: 'monospace',
              backgroundColor: nyx.border.withValues(alpha: 0.38),
              fontWeight: run.bold ? FontWeight.w700 : null,
              fontStyle: run.italic ? FontStyle.italic : null,
            ),
          ),
        );
        continue;
      }
      if (run.italic && !run.bold && semanticTones) {
        children.add(
          TextSpan(
            text: run.text,
            style: TextStyle(
              fontStyle: FontStyle.italic,
              color: nyx.emColor,
            ),
          ),
        );
        continue;
      }
      if (semanticTones && !run.italic && _dialogueQuotePattern.hasMatch(run.text)) {
        var cursor = 0;
        for (final match in _dialogueQuotePattern.allMatches(run.text)) {
          if (match.start > cursor) {
            children.add(
              TextSpan(
                text: run.text.substring(cursor, match.start),
                style: run.bold ? const TextStyle(fontWeight: FontWeight.w700) : null,
              ),
            );
          }
          children.add(
            TextSpan(
              text: match.group(0),
              style: TextStyle(
                color: nyx.quoteColor,
                fontWeight: run.bold ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          );
          cursor = match.end;
        }
        if (cursor < run.text.length) {
          children.add(
            TextSpan(
              text: run.text.substring(cursor),
              style: run.bold ? const TextStyle(fontWeight: FontWeight.w700) : null,
            ),
          );
        }
        continue;
      }
      children.add(
        TextSpan(
          text: run.text,
          style: TextStyle(
            fontWeight: run.bold ? FontWeight.w700 : null,
            fontStyle: run.italic ? FontStyle.italic : null,
          ),
        ),
      );
    }
    return TextSpan(children: children);
  }

  Widget _codeBlock(BuildContext context, String code, NyxTheme nyx) => Container(
    width: double.infinity,
    padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 4, 8),
    decoration: BoxDecoration(color: nyx.surface, border: Border.all(color: nyx.border), borderRadius: BorderRadius.circular(4)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Align(alignment: AlignmentDirectional.centerEnd, child: IconButton(
        tooltip: '复制代码',
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        onPressed: () async {
          var label = '代码已复制';
          try {
            await Clipboard.setData(ClipboardData(text: code));
          } on PlatformException {
            label = '无法复制代码，请重试';
          } on MissingPluginException {
            label = '无法复制代码，请重试';
          }
          if (!context.mounted) return;
          showNyxNotice(context, label, isError: label.startsWith('无法'));
        },
        icon: const Icon(Icons.copy_rounded, size: 18),
      )),
      SingleChildScrollView(scrollDirection: Axis.horizontal, primary: false,
        child: Text(code, softWrap: false, style: (widget.style ?? DefaultTextStyle.of(context).style)
            .copyWith(color: nyx.text, fontFamily: 'monospace'))),
    ]),
  );
}
