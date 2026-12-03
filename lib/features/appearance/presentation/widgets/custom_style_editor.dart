// 实时预览两条原生气泡，并显式保存工坊默认样式草稿。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';

import '../../domain/models/appearance_defaults.dart';
import '../../domain/models/custom_bubble_style.dart';
import '../view_models/custom_style_view_model.dart';
import 'appearance_controls.dart';
import 'appearance_page_body.dart';

const _sampleCss = '''.msg-bubble {
  background-color: #26344A;
  color: #F0F4FA;
  border-color: #586B89;
  border-radius: 24px;
}''';

class CustomStyleEditor extends StatefulWidget {
  const CustomStyleEditor({super.key, required this.controller});

  final CustomStyleViewModel? controller;

  @override
  State<CustomStyleEditor> createState() => _CustomStyleEditorState();
}

class _CustomStyleEditorState extends State<CustomStyleEditor> {
  final _input = TextEditingController();
  var _committed = CustomStyleDocument.empty;
  var _draft = CustomStyleDraft.fromDocument(CustomStyleDocument.empty);
  bool _saveFailed = false;

  bool _hasChanges() => _input.text != _committed.source;

  @override
  void initState() {
    super.initState();
    _syncCommitted();
    _input.addListener(_edit);
  }

  @override
  void didUpdateWidget(covariant CustomStyleEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncCommitted();
  }

  void _syncCommitted() {
    final controller = widget.controller;
    if (controller != null &&
        controller.loadState != CustomStyleLoadState.ready) {
      return;
    }
    final document = controller?.document ?? CustomStyleDocument.empty;
    if (identical(document, _committed)) return;
    final clean = !_hasChanges();
    _committed = document;
    if (clean) _resetDraft(document);
    if (!_hasChanges()) _saveFailed = false;
  }

  void _resetDraft(CustomStyleDocument document) {
    _draft = CustomStyleDraft.fromDocument(document);
    if (_input.text != document.source) _writeInput(document.source);
  }

  void _writeInput(String source) {
    _input.value = TextEditingValue(
      text: source,
      selection: TextSelection.collapsed(offset: source.length),
    );
  }

  void _edit() {
    final source = _input.text;
    if (source == _draft.source) return;
    setState(() {
      _draft = _draft.edit(source);
      _saveFailed = false;
    });
  }

  Future<void> _save(CustomStyleViewModel controller) async {
    final document = _draft.document;
    if (document == null || controller.isSaving) return;
    final submitted = _input.text;
    final saved = await controller.save(document);
    if (!mounted || !identical(controller, widget.controller)) return;
    setState(() {
      if (saved) _committed = controller.document;
      if (_input.text != submitted) return;
      _saveFailed = !saved;
      if (saved) _resetDraft(_committed);
    });
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final controller = widget.controller;
    final loadFailed = controller?.loadState == CustomStyleLoadState.failed;
    final loaded =
        controller == null || controller.loadState == CustomStyleLoadState.ready;
    final saving = controller?.isSaving ?? false;
    final editable = loaded && !saving;
    final canSave =
        editable &&
        !(controller?.isWriteFrozen ?? false) &&
        _draft.document != null &&
        _hasChanges();
    final storageError = loadFailed
        ? '无法读取已保存的样式。'
        : _saveFailed
        ? '无法保存样式。'
        : null;
    return DraftPageScaffold(
      title: '自定义气泡样式',
      changes: _input,
      hasChanges: _hasChanges,
      busy: saving,
      saveEnabled: controller != null && (loadFailed || canSave),
      saveLabel: loadFailed
          ? '重试读取'
          : _saveFailed
          ? '重试保存'
          : '保存为默认',
      onSave: () {
        if (controller == null) return;
        if (loadFailed) {
          controller.load();
        } else {
          _save(controller);
        }
      },
      error: storageError,
      body: AppearancePageBody(
        children: [
          _CustomStylePreview(style: _draft.preview),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              const AppearanceSectionHeading('样式规则'),
              Text(
                controller == null
                    ? '仅供预览，不运行脚本。'
                    : '只在气泡模式下生效，不运行脚本。会话自定义配色与圆角优先。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const NyxFieldLabel('气泡 CSS'),
              TextField(
                controller: _input,
                enabled: loaded,
                readOnly: saving,
                minLines: 3,
                maxLines: 7,
                keyboardType: TextInputType.multiline,
                autocorrect: false,
                enableSuggestions: false,
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontFamily: 'monospace',
                ),
                decoration: InputDecoration(
                  hintText: '.msg-bubble {\n  border-radius: 24px;\n}',
                  hintMaxLines: 3,
                  errorText: _draft.error,
                  errorMaxLines: 3,
                ),
              ),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 4,
                children: [
                  TextButton(
                    onPressed: editable ? () => _writeInput(_sampleCss) : null,
                    child: const Text('填入示例'),
                  ),
                  TextButton(
                    onPressed: editable && _input.text.isNotEmpty
                        ? () => _writeInput('')
                        : null,
                    child: const Text('清空'),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CustomStylePreview extends StatelessWidget {
  const _CustomStylePreview({required this.style});

  final CustomBubbleStyle? style;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      const AppearanceSectionHeading('实时预览'),
      Card.outlined(
        margin: EdgeInsets.zero,
        color: context.nyx.bg,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            spacing: 12,
            children: [
              _PreviewBubble(isUser: true, style: style, text: '还要往前走吗？'),
              _PreviewBubble(isUser: false, style: style, text: '走吧，前面还有一盏灯。'),
            ],
          ),
        ),
      ),
    ],
  );
}

class _PreviewBubble extends StatelessWidget {
  const _PreviewBubble({
    required this.isUser,
    required this.style,
    required this.text,
  });

  final bool isUser;
  final CustomBubbleStyle? style;
  final String text;

  @override
  Widget build(BuildContext context) {
    final nyx = context.nyx;
    final theme = Theme.of(context);
    final atEnd = switch (nyx.bubbleAlignment) {
      BubbleAlignment.bySpeaker => isUser,
      BubbleAlignment.start => false,
      BubbleAlignment.end => true,
    };
    final round = Radius.circular(nyx.bubbleRadius);
    final tail = Radius.circular(math.min(nyx.bubbleRadius, 6.0));
    final background = style?.backgroundColor;
    final foreground = style?.textColor;
    final borderColor = style?.borderColor;
    final radius = style?.radius;
    return Align(
      alignment: atEnd
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: nyx.bubbleMaxWidth),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: atEnd
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Text(
              isUser ? '你' : '角色',
              style: theme.textTheme.labelSmall?.copyWith(color: nyx.muted),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: background != null
                    ? Color(background)
                    : (isUser ? nyx.bubbleUser : nyx.bubbleAi).withValues(
                        alpha: nyx.bubbleBlur > 0 ? 0.90 : 1,
                      ),
                borderRadius: radius != null
                    ? BorderRadius.circular(radius)
                    : BorderRadiusDirectional.only(
                        topStart: atEnd ? round : tail,
                        topEnd: atEnd ? tail : round,
                        bottomStart: round,
                        bottomEnd: round,
                      ),
                border: borderColor != null
                    ? Border.all(color: Color(borderColor), width: 1)
                    : isUser
                    ? Border.all(
                        color: nyx.bubbleUser.withValues(alpha: 0.2),
                        width: 0.5,
                      )
                    : Border.all(
                        color: nyx.border.withValues(alpha: 0.85),
                        width: 0.8,
                      ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                child: Text(
                  text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: foreground != null
                        ? Color(foreground)
                        : isUser
                        ? nyx.bubbleUserText
                        : nyx.text,
                    fontSize: nyx.readingSize,
                    height: nyx.lineHeight ?? 1.55,
                    fontFamily: nyx.readingFontFamily,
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
