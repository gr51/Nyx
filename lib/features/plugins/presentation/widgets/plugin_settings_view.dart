// 将插件声明式设置字段渲染为可嵌入的表单，并按编辑顺序即时保存。
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_select_field.dart';

import '../../domain/models/plugin_abi_v2.dart';

typedef PluginSettingChanged = FutureOr<void> Function(
  String key,
  Object? value,
);

/// 可嵌入页面或面板；滚动由外层宿主管理。
class PluginSettingsView extends StatefulWidget {
  const PluginSettingsView({
    super.key,
    required this.fields,
    this.values = const {},
    required this.onChanged,
  });

  final List<PluginSettingField> fields;
  final Map<String, Object?> values;
  final PluginSettingChanged onChanged;

  @override
  State<PluginSettingsView> createState() => _PluginSettingsViewState();
}

class _PluginSettingsViewState extends State<PluginSettingsView> {
  final _edits = <String, _SettingEdit>{};
  Future<void> _saves = Future<void>.value();
  int _resetRevision = 0;

  @override
  void didUpdateWidget(covariant PluginSettingsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final fields = {for (final field in widget.fields) field.key: field};
    _edits.removeWhere((key, edit) {
      final field = fields[key];
      return field == null ||
          field.type != edit.type ||
          !field.isValidValue(edit.value) ||
          (edit.saved &&
              (oldWidget.values[key] != widget.values[key] ||
                  widget.values[key] == edit.value));
    });
  }

  void _save(PluginSettingField field, Object? value, {bool retry = false}) {
    if (!field.isValidValue(value)) return;
    final previous = _edits[field.key];
    if (!retry && previous != null && previous.value == value) return;
    final edit = _SettingEdit(field.type, value);
    setState(() => _edits[field.key] = edit);
    final save = widget.onChanged;
    _saves = _saves.then((_) async {
      try {
        await save(field.key, value);
        edit.saved = true;
      } catch (_) {
        if (mounted && identical(_edits[field.key], edit)) {
          setState(() => edit.failed = true);
        }
      }
    });
  }

  Future<void> _reset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final s = NyxStrings.of(context);
        return AlertDialog(
          title: Text(s.text('恢复默认值？', 'Restore Defaults?')),
          content: Text(s.text('当前插件的所有选项将恢复默认值。', 'All options for this plugin will be restored to default values.')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(s.text('恢复默认值', 'Restore Defaults')),
            ),
          ],
        );
      },
    );
    if (!mounted || confirmed != true) return;
    setState(() => _resetRevision++);
    for (final field in widget.fields) {
      _save(
        field,
        field.defaultValue,
        retry: _edits[field.key]?.failed == true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final field in widget.fields)
          Padding(
            key: ValueKey((field.key, field.type)),
            padding: const EdgeInsets.only(bottom: 16),
            child: _buildField(context, field),
          ),
        if (widget.fields.isNotEmpty)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: _reset,
              child: Text(s.text('恢复默认值', 'Restore Defaults')),
            ),
          ),
      ],
    );
  }

  Widget _buildField(BuildContext context, PluginSettingField field) {
    final edit = _edits[field.key];
    final stored = widget.values[field.key];
    final value = edit != null
        ? edit.value
        : stored != null && field.isValidValue(stored)
        ? stored
        : field.defaultValue;
    final description = field.description;
    void onChanged(Object? next) => _save(field, next);
    final Widget control;
    switch (field.type) {
      case PluginSettingFieldType.toggle:
        control = SwitchListTile(
          title: Text(field.label),
          subtitle: description == null ? null : Text(description),
          contentPadding: EdgeInsets.zero,
          value: value == true,
          onChanged: onChanged,
        );
      case PluginSettingFieldType.text:
      case PluginSettingFieldType.number:
        control = _SettingTextField(
          field: field,
          value: value,
          onChanged: onChanged,
          resetRevision: _resetRevision,
        );
      case PluginSettingFieldType.select:
        control = NyxSelectField<String?>(
          label: field.label,
          helperText: description,
          value: value is String && field.options.contains(value)
              ? value
              : null,
          enabled: field.options.isNotEmpty,
          options: [
            for (final option in field.options)
              NyxSelectOption<String?>(value: option, label: option),
          ],
          onChanged: field.options.isEmpty ? null : onChanged,
        );
      case PluginSettingFieldType.slider:
        control = _SettingSlider(
          field: field,
          value: value,
          onChanged: onChanged,
          resetRevision: _resetRevision,
        );
    }
    if (edit?.failed != true) return control;
    final s = NyxStrings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        control,
        Semantics(
          liveRegion: true,
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                s.text('保存失败', 'Save failed'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              TextButton.icon(
                onPressed: () => _save(field, edit!.value, retry: true),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(
                  s.text('重试保存${field.label}', 'Retry saving ${field.label}'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SettingSlider extends StatefulWidget {
  const _SettingSlider({
    required this.field,
    required this.value,
    required this.onChanged,
    required this.resetRevision,
  });

  final PluginSettingField field;
  final Object? value;
  final ValueChanged<Object?> onChanged;
  final int resetRevision;

  @override
  State<_SettingSlider> createState() => _SettingSliderState();
}

class _SettingSliderState extends State<_SettingSlider> {
  double? _draft;

  @override
  void didUpdateWidget(covariant _SettingSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value ||
        oldWidget.resetRevision != widget.resetRevision) {
      _draft = null;
    }
  }

  String _label(double value) {
    if (value == value.roundToDouble()) return value.toStringAsFixed(0);
    return value
        .toStringAsPrecision(4)
        .replaceFirst(RegExp(r'(\.\d*?[1-9])0+$'), r'$1')
        .replaceFirst(RegExp(r'\.0+$'), '');
  }

  @override
  Widget build(BuildContext context) {
    final field = widget.field;
    final min = field.min ?? 0.0;
    final max = field.max ?? 1.0;
    final value = widget.value;
    final position =
        (_draft ?? (value is num && value.isFinite ? value.toDouble() : min))
            .clamp(min, max)
            .toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 4,
          children: [
            Text(field.label, style: Theme.of(context).textTheme.titleSmall),
            Text(
              _label(position),
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ],
        ),
        if (field.description != null) ...[
          const SizedBox(height: 4),
          Text(field.description!),
        ],
        Slider(
          min: min,
          max: max,
          value: position,
          label: _label(position),
          semanticFormatterCallback: (current) =>
              '${field.label} ${_label(current)}',
          onChanged: (next) => setState(() => _draft = next),
          onChangeEnd: widget.onChanged,
        ),
      ],
    );
  }
}

final class _SettingEdit {
  _SettingEdit(this.type, this.value);

  final PluginSettingFieldType type;
  final Object? value;
  bool saved = false;
  bool failed = false;
}

class _SettingTextField extends StatefulWidget {
  const _SettingTextField({
    required this.field,
    required this.value,
    required this.onChanged,
    required this.resetRevision,
  });

  final PluginSettingField field;
  final Object? value;
  final ValueChanged<Object?> onChanged;
  final int resetRevision;

  @override
  State<_SettingTextField> createState() => _SettingTextFieldState();
}

class _SettingTextFieldState extends State<_SettingTextField> {
  late final _controller = TextEditingController(
    text: widget.value?.toString(),
  );
  final _focus = FocusNode();
  String? _error;

  bool get _numeric => widget.field.type == PluginSettingFieldType.number;

  @override
  void didUpdateWidget(covariant _SettingTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resetRevision != widget.resetRevision ||
        (!_focus.hasFocus && oldWidget.value != widget.value)) {
      _controller.text = widget.value?.toString() ?? '';
      _error = null;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _change(String text) {
    if (!_numeric) {
      widget.onChanged(text);
      return;
    }
    final input = text.trim();
    final value = input.isEmpty ? null : num.tryParse(input);
    final valid =
        (input.isEmpty || value != null) && widget.field.isValidValue(value);
    final error = valid
        ? null
        : NyxStrings.tr(context, '请输入范围内的数字', 'Enter a number within range');
    if (_error != error) setState(() => _error = error);
    if (valid) widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _controller,
    focusNode: _focus,
    keyboardType: _numeric
        ? const TextInputType.numberWithOptions(decimal: true, signed: true)
        : TextInputType.text,
    decoration: InputDecoration(
      labelText: widget.field.label,
      helperText: widget.field.description,
      helperMaxLines: 4,
      errorText: _error,
    ),
    textInputAction: TextInputAction.done,
    onSubmitted: (_) => _focus.unfocus(),
    onChanged: _change,
  );
}
