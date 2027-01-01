// 编辑单个模型的独立高级覆盖项（上下文窗口、流式传输方式），留空/沿用时继承供应商与全局默认。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/theme/nyx_theme_tokens.dart';
import 'package:nyx/core/widgets/context_token_field.dart';
import 'package:nyx/core/widgets/nyx_segmented_control.dart';

import '../../domain/models/model_configuration.dart';

final class ModelOverrideDraft {
  const ModelOverrideDraft({
    required this.streamingOverride,
    required this.contextTokens,
  });

  /// null 表示沿用供应商默认传输方式。
  final bool? streamingOverride;

  /// null 表示沿用全局默认或自动推断。
  final int? contextTokens;
}

/// 弹出单个模型的高级配置底部面板，返回保存结果；取消返回 null。
Future<ModelOverrideDraft?> showModelOverrideSheet(
  BuildContext context, {
  required String modelId,
  required bool providerStreaming,
  required bool? currentStreamingOverride,
  required int? currentContextTokens,
  required int? globalContextTokens,
}) {
  return showModalBottomSheet<ModelOverrideDraft>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: NyxSurfaceTokens.of(Theme.of(context)).surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (sheetContext) => _ModelOverrideSheet(
      modelId: modelId,
      providerStreaming: providerStreaming,
      currentStreamingOverride: currentStreamingOverride,
      currentContextTokens: currentContextTokens,
      globalContextTokens: globalContextTokens,
    ),
  );
}

enum _StreamingChoice { inherit, streaming, nonStreaming }

class _ModelOverrideSheet extends StatefulWidget {
  const _ModelOverrideSheet({
    required this.modelId,
    required this.providerStreaming,
    required this.currentStreamingOverride,
    required this.currentContextTokens,
    required this.globalContextTokens,
  });

  final String modelId;
  final bool providerStreaming;
  final bool? currentStreamingOverride;
  final int? currentContextTokens;
  final int? globalContextTokens;

  @override
  State<_ModelOverrideSheet> createState() => _ModelOverrideSheetState();
}

class _ModelOverrideSheetState extends State<_ModelOverrideSheet> {
  final _form = GlobalKey<FormState>();
  late final _contextController = TextEditingController(
    text: '${widget.currentContextTokens ?? ''}',
  );
  late _StreamingChoice _streaming = switch (widget.currentStreamingOverride) {
    null => _StreamingChoice.inherit,
    true => _StreamingChoice.streaming,
    false => _StreamingChoice.nonStreaming,
  };

  @override
  void dispose() {
    _contextController.dispose();
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final streamingOverride = switch (_streaming) {
      _StreamingChoice.inherit => null,
      _StreamingChoice.streaming => true,
      _StreamingChoice.nonStreaming => false,
    };
    final tokens = int.tryParse(_contextController.text.trim());
    Navigator.of(context).pop(
      ModelOverrideDraft(
        streamingOverride: streamingOverride,
        contextTokens: tokens,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = NyxSurfaceTokens.of(theme);
    final s = NyxStrings.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final emptyHint = widget.globalContextTokens == null
        ? s.text('留空自动推断', 'Leave empty for auto')
        : s.text(
            '留空沿用默认（${widget.globalContextTokens}）',
            'Default (${widget.globalContextTokens})',
          );
    final inheritLabel = widget.providerStreaming
        ? s.text('沿用默认（流式）', 'Default (Stream)')
        : s.text('沿用默认（非流式）', 'Default (Non-stream)');

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 4, 20, bottomInset + 20),
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    widget.modelId,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: tokens.text,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                ContextTokenField(
                  controller: _contextController,
                  maxTokens: ModelConfiguration.maxContextTokens,
                  emptyHint: emptyHint,
                ),
                const SizedBox(height: 18),
                Text(
                  s.text('传输方式', 'Transport'),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                NyxSegmentedControl<_StreamingChoice>(
                  segments: [
                    NyxSegment(
                      value: _StreamingChoice.inherit,
                      label: inheritLabel,
                    ),
                    NyxSegment(
                      value: _StreamingChoice.streaming,
                      label: s.text('流式', 'Stream'),
                    ),
                    NyxSegment(
                      value: _StreamingChoice.nonStreaming,
                      label: s.text('非流式', 'Non-stream'),
                    ),
                  ],
                  selected: _streaming,
                  compact: true,
                  onChanged: (value) => setState(() => _streaming = value),
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(s.cancel),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const Key('model-override-save'),
                      onPressed: _save,
                      child: Text(s.save),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
