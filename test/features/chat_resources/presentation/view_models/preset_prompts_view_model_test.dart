// 验证预设搜索不改变顺序、复制仅自定义且恢复缺失槽不覆盖现有草稿。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';
import 'package:nyx/features/chat_resources/presentation/view_models/preset_prompts_view_model.dart';
void main(){test('搜索禁重排，复制新身份，恢复缺失内置项',(){var serial=0;final prompts=standardPresetPrompts().where((p)=>p.slot!=PresetSlot.main).toList()..add(const PresetPrompt(id:'custom',name:'自定义',content:'正文'));final model=PresetPromptsViewModel(prompts,newId:()=>'new-${serial++}');addTearDown(model.dispose);model.search('自定义');model.reorder(0,1);expect(model.prompts.first.id,prompts.first.id);expect(model.duplicate('custom'),isNull);expect(model.prompts.last.id,isNot('custom'));expect(model.restoreMissing(PresetSlot.main),isNull);expect(model.prompts.where((p)=>p.slot==PresetSlot.main),hasLength(1));expect(model.duplicate('history'),isNotNull);});}
