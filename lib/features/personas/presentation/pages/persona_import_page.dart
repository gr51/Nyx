// 展示只读人设导入预览，确认后新增副本并保留现有默认与会话绑定。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import 'package:nyx/core/widgets/nyx_empty_note.dart';
import 'package:nyx/core/widgets/nyx_form_chrome.dart';

import '../view_models/personas_view_model.dart';
import '../widgets/persona_avatar.dart';

class PersonaImportPage extends StatelessWidget {
  const PersonaImportPage({super.key, required this.model});

  final PersonasViewModel model;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final theme = Theme.of(context);
      final personas = model.preview?.personas ?? const [];
      return PopScope(
        canPop: !model.busy,
        child: NyxPageScaffold(
          title: '导入人设',
          actions: [
            TextButton(
              onPressed: model.busy || personas.isEmpty
                  ? null
                  : () async {
                      if (await model.confirmImport() && context.mounted) {
                        Navigator.of(context).pop();
                      }
                    },
              child: const Text('确认导入'),
            ),
          ],
          body: Column(
            children: [
              if (model.busy) const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: AbsorbPointer(
                  absorbing: model.busy,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                    children: [
                      if (model.failure case final failure?) ...[
                        NyxNoticeBanner(message: personaIssueMessage(failure)),
                        const SizedBox(height: 12),
                      ],
                      if (model.preview?.notice case final notice?) ...[
                        NyxNoticeBanner(message: notice, informational: true),
                        const SizedBox(height: 12),
                      ],
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                        child: Text(
                          '待导入 (${personas.length}) · 作为新条目添加',
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (personas.isEmpty)
                        const Card(
                          child: NyxEmptyNote(
                            '没有可导入的人设',
                            padding: EdgeInsets.all(20),
                          ),
                        )
                      else
                        Card(
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: [
                              for (final (index, persona)
                                  in personas.indexed) ...[
                                if (index > 0) const Divider(height: 1),
                                ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 4,
                                  ),
                                  leading: PersonaAvatar(name: persona.name),
                                  title: Text(
                                    persona.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: persona.description.trim().isEmpty
                                      ? null
                                      : Text(
                                          persona.description.trim(),
                                          maxLines: 3,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                ),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
