// 提供全局与预设共用的可清空上下文令牌窗口输入，不混入回复长度参数。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';

class ContextTokenField extends StatelessWidget {
  const ContextTokenField({
    super.key,
    required this.controller,
    required this.maxTokens,
    required this.emptyHint,
    this.enabled = true,
  });

  final TextEditingController controller;
  final int maxTokens;
  final String emptyHint;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final s = NyxStrings.of(context);
    return TextFormField(
      controller: controller,
      enabled: enabled,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(7),
      ],
      decoration: InputDecoration(
        labelText: s.text('上下文窗口（token）', 'Context window (tokens)'),
        hintText: emptyHint,
        helperText: s.text(
          '本地 token 用量为估算',
          'Local token usage is an estimate',
        ),
        suffixIcon: ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, value, _) => value.text.isEmpty
              ? const SizedBox.shrink()
              : IconButton(
                  tooltip: emptyHint,
                  onPressed: enabled ? controller.clear : null,
                  icon: const Icon(Icons.close_rounded),
                ),
        ),
      ),
      validator: (value) {
        final text = (value ?? '').trim();
        if (text.isEmpty) return null;
        final tokens = int.tryParse(text);
        return tokens == null || tokens < 1 || tokens > maxTokens
            ? s.text('填写 1 到 $maxTokens', 'Enter 1 to $maxTokens')
            : null;
      },
    );
  }
}
