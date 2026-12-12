// 列出供应商的自定义请求头并提供添加、编辑与删除入口，值始终遮蔽不回显。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/l10n/nyx_strings.dart';
import 'package:nyx/core/widgets/nyx_motion.dart';

import '../../domain/models/model_provider.dart';
import '../view_models/model_provider_view_model.dart';
import 'model_header_dialog.dart';

class ModelRequestHeaders extends StatelessWidget {
  const ModelRequestHeaders({super.key, required this.viewModel});

  final ModelProviderViewModel viewModel;

  Future<void> _edit(BuildContext context, [String? name]) {
    FocusManager.instance.primaryFocus?.unfocus();
    return showModelHeaderEditor(context, viewModel: viewModel, name: name);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = NyxStrings.of(context);
    final headers = viewModel.headers;
    final locked = viewModel.saving;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: 8,
          overflowSpacing: 4,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 2,
              children: [
                Text(s.text('请求头', 'Headers'), style: theme.textTheme.labelLarge),
                Text(
                  '${headers.length}/${ModelProvider.maxHeaders}',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            TextButton.icon(
              key: const Key('provider-header-add'),
              onPressed: locked || headers.length >= ModelProvider.maxHeaders
                  ? null
                  : () => _edit(context),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(s.text('添加请求头', 'Add header')),
            ),
          ],
        ),
        AnimatedSize(
          duration: NyxMotion.duration(context, NyxMotion.medium),
          curve: NyxMotion.curve,
          alignment: Alignment.topCenter,
          child: headers.isEmpty
              ? const SizedBox(width: double.infinity)
              : Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (final (index, entry) in headers.entries.indexed) ...[
                        if (index > 0) const Divider(height: 1),
                        ListTile(
                          key: ValueKey('provider-header:${entry.key}'),
                          contentPadding: const EdgeInsetsDirectional.fromSTEB(
                            16,
                            2,
                            8,
                            2,
                          ),
                          title: Text(
                            entry.key,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          // A header without a value is left out of requests,
                          // which is how copied and imported providers arrive.
                          subtitle: entry.value.isEmpty
                              ? Text(
                                  s.text('未填写', 'Not set'),
                                  style: TextStyle(
                                    color: theme.colorScheme.error,
                                  ),
                                )
                              : Text(
                                  '••••••••',
                                  semanticsLabel: s.text('值已隐藏', 'Value hidden'),
                                ),
                          onTap: locked
                              ? null
                              : () => _edit(context, entry.key),
                          trailing: IconButton(
                            key: ValueKey(
                              'provider-header-remove:${entry.key}',
                            ),
                            tooltip: s.text('删除请求头', 'Remove header'),
                            onPressed: locked
                                ? null
                                : () => viewModel.removeHeader(entry.key),
                            icon: Icon(
                              Icons.remove_circle_outline,
                              color: locked ? null : theme.colorScheme.error,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}
