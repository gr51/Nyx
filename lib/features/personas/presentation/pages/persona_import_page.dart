// 展示只读人设导入预览，确认后新增副本并保留现有默认与会话绑定。
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/widgets/nyx_page_scaffold.dart';
import '../view_models/personas_view_model.dart';

class PersonaImportPage extends StatelessWidget {
  const PersonaImportPage({super.key, required this.model});
  final PersonasViewModel model;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) => PopScope(
      canPop: !model.busy,
      child: NyxPageScaffold(
        title: '导入人设',
        actions: [TextButton(onPressed: model.busy ? null : () async {
          if (await model.confirmImport() && context.mounted) Navigator.of(context).pop();
        }, child: const Text('确认导入'))],
        body: ListView(padding: const EdgeInsets.all(20), children: [
          const Text('新增副本，不修改默认人设或会话绑定。'),
          if (model.preview?.notice case final notice?) Padding(
            padding: const EdgeInsets.symmetric(vertical: 12), child: Text(notice)),
          if (model.failure case final failure?) Text(personaIssueMessage(failure)),
          for (final persona in model.preview?.personas ?? []) ListTile(
            title: Text(persona.name), subtitle: Text(persona.description),
          ),
        ]),
      ),
    ),
  );
}
