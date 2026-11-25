// 提供测试用的预设：标准条目，主提示换成给定文字。
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';

Preset presetWithMain(
  String id,
  String text, {
  String? name,
  int revision = 0,
}) {
  final draft = newPresetDraft(id: id, name: name ?? id);
  return draft.copyWith(
    revision: revision,
    prompts: [
      draft.prompts.first.copyWith(content: text),
      ...draft.prompts.skip(1),
    ],
  );
}
