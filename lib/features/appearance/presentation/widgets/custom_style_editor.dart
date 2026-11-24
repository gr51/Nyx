// 提供不执行脚本的样式草稿编辑器与内置样式示例预览。
import 'package:material_ui/material_ui.dart';

import 'appearance_page_body.dart';
import 'appearance_preview.dart';

const _sampleCss = '.msg-bubble {\n  border: 1px dashed;\n}';

class CustomStyleEditor extends StatefulWidget {
  const CustomStyleEditor({super.key});
  @override
  State<CustomStyleEditor> createState() => _CustomStyleEditorState();
}

class _CustomStyleEditorState extends State<CustomStyleEditor> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppearancePageBody(
      children: [
        Text('草稿仅在本页保留，不应用样式或运行脚本。', style: theme.textTheme.bodySmall),
        TextField(
          controller: _controller,
          minLines: 9,
          maxLines: 16,
          keyboardType: TextInputType.multiline,
          autocorrect: false,
          enableSuggestions: false,
          smartDashesType: SmartDashesType.disabled,
          smartQuotesType: SmartQuotesType.disabled,
          style: theme.textTheme.bodyMedium?.copyWith(fontFamily: 'monospace'),
          decoration: const InputDecoration(
            labelText: '样式与脚本草稿',
            alignLabelWithHint: true,
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: () => _controller.value = const TextEditingValue(
                text: _sampleCss,
                selection: TextSelection.collapsed(offset: _sampleCss.length),
              ),
              child: const Text('填入示例'),
            ),
            TextButton(onPressed: _controller.clear, child: const Text('清空样式')),
          ],
        ),
      ],
    );
  }
}

/// Opens an independent sample preview; the editor draft is never evaluated.
class CustomStylePreviewAction extends StatelessWidget {
  const CustomStylePreviewAction({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: '预览效果',
    icon: const Icon(Icons.preview_outlined),
    onPressed: () {
      FocusManager.instance.primaryFocus?.unfocus();
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('预览效果'),
          scrollable: true,
          content: const SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [Text('内置样例，未应用草稿。'), AppearancePreview()],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
    },
  );
}
