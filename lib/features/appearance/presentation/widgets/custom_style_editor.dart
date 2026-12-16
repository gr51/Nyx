// 吸顶预览两条原生气泡，提供可视化色板/圆角编辑与 CSS 代码双模式并显式保存工坊默认样式草稿。
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/app/widgets/draft_page_scaffold.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';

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

const _swatchPalette = <int>[
  0xFF16181F,
  0xFF26344A,
  0xFF2C2638,
  0xFF1F3630,
  0xFF3A2628,
  0xFF332D22,
  0xFFF6F5F1,
  0xFFECEFF4,
  0xFFF0F4FA,
  0xFFDFE6F2,
  0xFFE8DED2,
  0xFF586B89,
  0xFF7B6CF6,
  0xFF2E8B7D,
  0xFFC46B52,
  0xFF1A1A1E,
];

enum _CustomStyleMode { visual, css }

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
  var _mode = _CustomStyleMode.visual;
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

  void _applyVisual({
    int? backgroundColor,
    bool clearBackground = false,
    int? textColor,
    bool clearText = false,
    int? borderColor,
    bool clearBorder = false,
    double? radius,
    bool clearRadius = false,
  }) {
    final current = _draft.preview;
    final bg = clearBackground
        ? null
        : (backgroundColor ?? current?.backgroundColor);
    final fg = clearText ? null : (textColor ?? current?.textColor);
    final border = clearBorder ? null : (borderColor ?? current?.borderColor);
    final rad = clearRadius ? null : (radius ?? current?.radius);
    final lines = <String>[
      if (bg != null) '  background-color: ${_toHex(bg)};',
      if (fg != null) '  color: ${_toHex(fg)};',
      if (border != null) '  border-color: ${_toHex(border)};',
      if (rad != null) '  border-radius: ${_formatRadius(rad)}px;',
    ];
    if (lines.isEmpty) {
      _writeInput('');
      return;
    }
    _writeInput('.msg-bubble {\n${lines.join('\n')}\n}');
  }

  static String _toHex(int argb) =>
      '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  static String _formatRadius(double value) {
    final rounded = value.roundToDouble();
    return (value - rounded).abs() < 0.01
        ? rounded.toInt().toString()
        : value.toStringAsFixed(1);
  }

  Future<void> _pickColor({
    required String label,
    required int? current,
    required ValueChanged<int?> onSelected,
  }) async {
    final result = await showModalBottomSheet<_ColorPickResult>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ColorPickerSheet(label: label, initial: current),
    );
    if (!mounted || result == null) return;
    onSelected(result.value);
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
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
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
        ? s.text('无法读取已保存的样式。', 'Unable to load saved style.')
        : _saveFailed
        ? s.text('无法保存样式。', 'Unable to save style.')
        : null;
    final style = _draft.preview;
    final bgColorLabel = s.text('背景颜色', 'Background Color');
    final textColorLabel = s.text('文字颜色', 'Text Color');
    final borderColorLabel = s.text('边框颜色', 'Border Color');
    return DraftPageScaffold(
      title: s.text('自定义气泡样式', 'Custom Bubble Style'),
      changes: _input,
      hasChanges: _hasChanges,
      busy: saving,
      saveEnabled: controller != null && (loadFailed || canSave),
      saveLabel: loadFailed
          ? s.text('重试读取', 'Retry Load')
          : _saveFailed
          ? s.text('重试保存', 'Retry Save')
          : s.text('保存为默认', 'Save Default'),
      onSave: () {
        if (controller == null) return;
        if (loadFailed) {
          controller.load();
        } else {
          _save(controller);
        }
      },
      error: storageError,
      body: AppearanceStickyPreviewLayout(
        preview: _CustomStylePreview(style: style),
        headerExtra: NyxSegmentedControl<_CustomStyleMode>(
          compact: true,
          segments: [
            NyxSegment(
              value: _CustomStyleMode.visual,
              label: s.text('可视化', 'Visual'),
            ),
            NyxSegment(
              value: _CustomStyleMode.css,
              label: s.text('CSS 代码', 'CSS Code'),
            ),
          ],
          selected: _mode,
          onChanged: (next) => setState(() => _mode = next),
        ),
        children: [
          if (_mode == _CustomStyleMode.visual) ...[
            if (_draft.error != null)
              AppearanceControlPanel(
                children: [
                  Text(
                    s.text(
                      '当前 CSS 有语法错误：${_draft.error}',
                      'CSS syntax error: ${_draft.error}',
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: () =>
                          setState(() => _mode = _CustomStyleMode.css),
                      child: Text(s.text('前往 CSS 代码修正', 'Edit CSS to Fix')),
                    ),
                  ),
                ],
              )
            else
              AppearanceControlPanel(
                children: [
                  AppearanceSectionHeading(s.text('配色', 'Colors')),
                  _ColorRow(
                    label: bgColorLabel,
                    color: style?.backgroundColor,
                    enabled: editable,
                    onTap: () => _pickColor(
                      label: bgColorLabel,
                      current: style?.backgroundColor,
                      onSelected: (v) => _applyVisual(
                        backgroundColor: v,
                        clearBackground: v == null,
                      ),
                    ),
                    onClear: editable && style?.backgroundColor != null
                        ? () => _applyVisual(clearBackground: true)
                        : null,
                  ),
                  Divider(
                    height: 1,
                    color: nyx.border.withValues(alpha: 0.45),
                  ),
                  _ColorRow(
                    label: textColorLabel,
                    color: style?.textColor,
                    enabled: editable,
                    onTap: () => _pickColor(
                      label: textColorLabel,
                      current: style?.textColor,
                      onSelected: (v) =>
                          _applyVisual(textColor: v, clearText: v == null),
                    ),
                    onClear: editable && style?.textColor != null
                        ? () => _applyVisual(clearText: true)
                        : null,
                  ),
                  Divider(
                    height: 1,
                    color: nyx.border.withValues(alpha: 0.45),
                  ),
                  _ColorRow(
                    label: borderColorLabel,
                    color: style?.borderColor,
                    enabled: editable,
                    onTap: () => _pickColor(
                      label: borderColorLabel,
                      current: style?.borderColor,
                      onSelected: (v) =>
                          _applyVisual(borderColor: v, clearBorder: v == null),
                    ),
                    onClear: editable && style?.borderColor != null
                        ? () => _applyVisual(clearBorder: true)
                        : null,
                  ),
                ],
              ),
            if (_draft.error == null)
              AppearanceControlPanel(
                children: [
                  AppearanceSlider(
                    label: s.text('气泡圆角', 'Bubble Radius'),
                    value: style?.radius ?? nyx.bubbleRadius,
                    min: 0,
                    max: 40,
                    divisions: 40,
                    formatValue: (v) => style?.radius == null
                        ? s.text(
                            '跟随主题 (${v.round()}px)',
                            'Theme (${v.round()}px)',
                          )
                        : '${v.round()}px',
                    onChanged: (v) {
                      if (editable) _applyVisual(radius: v.roundToDouble());
                    },
                  ),
                  if (style?.radius != null)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton(
                        onPressed: editable
                            ? () => _applyVisual(clearRadius: true)
                            : null,
                        child: Text(s.text('恢复主题圆角', 'Reset Theme Radius')),
                      ),
                    ),
                ],
              ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: editable ? () => _writeInput(_sampleCss) : null,
                  child: Text(s.text('填入示例', 'Fill Sample')),
                ),
                TextButton(
                  onPressed: editable && _input.text.isNotEmpty
                      ? () => _writeInput('')
                      : null,
                  child: Text(s.text('清空', 'Clear')),
                ),
              ],
            ),
          ] else
            AppearanceControlPanel(
              children: [
                NyxFieldLabel(s.text('气泡 CSS', 'Bubble CSS')),
                TextField(
                  controller: _input,
                  enabled: loaded,
                  readOnly: saving,
                  minLines: 4,
                  maxLines: 8,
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
                      child: Text(s.text('填入示例', 'Fill Sample')),
                    ),
                    TextButton(
                      onPressed: editable && _input.text.isNotEmpty
                          ? () => _writeInput('')
                          : null,
                      child: Text(s.text('清空', 'Clear')),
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

class _ColorPickResult {
  const _ColorPickResult(this.value);
  final int? value;
}

class _ColorRow extends StatelessWidget {
  const _ColorRow({
    required this.label,
    required this.color,
    required this.enabled,
    required this.onTap,
    this.onClear,
  });

  final String label;
  final int? color;
  final bool enabled;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final hex = color == null
        ? s.text('跟随主题', 'Theme')
        : '#${(color! & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
        child: Row(
          children: [
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color != null ? Color(color!) : nyx.surfaceAlt,
                border: Border.all(color: nyx.border, width: 1),
              ),
              child: color == null
                  ? Icon(Icons.auto_awesome_outlined, size: 13, color: nyx.muted)
                  : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Text(
              hex,
              style: theme.textTheme.bodySmall?.copyWith(
                color: nyx.muted,
                fontFamily: color == null ? null : 'monospace',
              ),
            ),
            if (onClear != null) ...[
              const SizedBox(width: 4),
              IconButton(
                tooltip: s.text('恢复默认', 'Reset to default'),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 30,
                  height: 30,
                ),
                padding: EdgeInsets.zero,
                onPressed: onClear,
                icon: Icon(Icons.close_rounded, size: 16, color: nyx.muted),
              ),
            ] else ...[
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, size: 18, color: nyx.muted),
            ],
          ],
        ),
      ),
    );
  }
}

class _ColorPickerSheet extends StatefulWidget {
  const _ColorPickerSheet({required this.label, required this.initial});
  final String label;
  final int? initial;

  @override
  State<_ColorPickerSheet> createState() => _ColorPickerSheetState();
}

class _ColorPickerSheetState extends State<_ColorPickerSheet> {
  late final TextEditingController _hexController;
  String? _error;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _hexController = TextEditingController(
      text: initial == null
          ? ''
          : '#${(initial & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}',
    );
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  void _submitHex() {
    final raw = _hexController.text.trim();
    if (raw.isEmpty) {
      Navigator.pop(context, const _ColorPickResult(null));
      return;
    }
    final normalized = raw.startsWith('#') ? raw.substring(1) : raw;
    if (!RegExp(r'^[0-9a-fA-F]{6}$|^[0-9a-fA-F]{3}$').hasMatch(normalized)) {
      setState(
        () => _error = NyxStrings.tr(
          context,
          '请输入 3 位或 6 位十六进制色值',
          'Enter a 3- or 6-digit hex color',
        ),
      );
      return;
    }
    final hex6 = normalized.length == 3
        ? '${normalized[0]}${normalized[0]}${normalized[1]}${normalized[1]}${normalized[2]}${normalized[2]}'
        : normalized;
    Navigator.pop(
      context,
      _ColorPickResult(0xFF000000 | int.parse(hex6, radix: 16)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    final theme = Theme.of(context);
    final nyx = context.nyx;
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + viewInsets),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.label,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (widget.initial != null)
                TextButton(
                  onPressed: () =>
                      Navigator.pop(context, const _ColorPickResult(null)),
                  child: Text(s.text('恢复默认', 'Reset Default')),
                ),
            ],
          ),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final swatch in _swatchPalette)
                GestureDetector(
                  onTap: () => Navigator.pop(context, _ColorPickResult(swatch)),
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: Color(swatch),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: widget.initial == swatch
                            ? nyx.accent
                            : nyx.border,
                        width: widget.initial == swatch ? 2.5 : 1,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Expanded(
                child: TextField(
                  controller: _hexController,
                  decoration: InputDecoration(
                    hintText: '#26344A',
                    errorText: _error,
                    isDense: true,
                  ),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontFamily: 'monospace',
                  ),
                  onSubmitted: (_) => _submitHex(),
                ),
              ),
              FilledButton(
                onPressed: _submitHex,
                child: Text(s.text('应用', 'Apply')),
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
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return Card.outlined(
      margin: EdgeInsets.zero,
      color: context.nyx.bg,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          spacing: 10,
          children: [
            _PreviewBubble(
              isUser: true,
              style: style,
              text: s.text('还要往前走吗？', 'Shall we keep going?'),
            ),
            _PreviewBubble(
              isUser: false,
              style: style,
              text: s.text('走吧，前面还有一盏灯。', 'Let us go. There is still a light ahead.'),
            ),
          ],
        ),
      ),
    );
  }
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
    final s = NyxStrings.of(context);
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
          spacing: 3,
          children: [
            Text(
              isUser ? s.text('你', 'You') : s.text('角色', 'Character'),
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
                  horizontal: 13,
                  vertical: 9,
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
