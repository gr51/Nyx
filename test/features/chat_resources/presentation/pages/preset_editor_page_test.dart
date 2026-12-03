// 验证预设编辑页：条目开关、增删改与排序、采样与格式字段、校验、保存失败与放弃确认。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';
import 'package:nyx/features/chat_resources/presentation/pages/preset_editor_page.dart';
import 'package:nyx/features/chat_resources/presentation/pages/preset_prompt_editor_page.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/editable_item_tile.dart';

import '../../../../support/preset_fixtures.dart';
import '../../../../support/pushed_page.dart';

Future<List<Preset>> _open(
  WidgetTester tester, {
  Preset? preset,
  String? failure,
  double height = 1600,
}) async {
  final saved = <Preset>[];
  await openPushedPage<void>(
    tester,
    (_) => PresetEditorPage(
      preset: preset,
      onSave: (value) async {
        saved.add(value);
        return failure;
      },
    ),
    height: height,
  );
  return saved;
}

Future<void> _save(WidgetTester tester) => pressBarButton(tester, '保存');
Future<void> _done(WidgetTester tester) => pressBarButton(tester, '完成');

Finder _switchOf(String name) => find.descendant(
  of: find.widgetWithText(EditableItemTile, name),
  matching: find.byType(Switch),
);

void main() {
  testWidgets('a new preset starts from the standard prompts', (tester) async {
    final saved = await _open(tester);

    expect(find.text('新建预设'), findsOneWidget);
    expect(find.byType(EditableItemTile), findsNWidgets(10));
    // The conversation is always sent, so it has no switch.
    expect(_switchOf('对话记录'), findsNothing);
    expect(_switchOf('主提示'), findsOneWidget);

    await _save(tester);
    expect(find.text('请填写名称'), findsOneWidget);
    expect(saved, isEmpty);

    await tester.enterText(find.byKey(const Key('preset-name')), ' 细致叙事 ');
    await tester.tap(_switchOf('角色性格'));
    await tester.pump();
    await _save(tester);

    expect(find.byType(PresetEditorPage), findsNothing);
    final preset = saved.single;
    expect(preset.name, '细致叙事');
    expect(ResourceCatalogLimits.validId(preset.id), isTrue);
    expect(preset.revision, 0);
    expect(preset.prompts.where((p) => !p.enabled).map((p) => p.slot), [
      PresetSlot.personality,
    ]);
    expect(checkPreset(preset), isNull);
  });

  testWidgets('a custom prompt is added above the conversation', (
    tester,
  ) async {
    final saved = await _open(
      tester,
      preset: presetWithMain('p', '主', name: '预设'),
    );

    expect(find.text('编辑预设'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '添加'));
    await tester.pumpAndSettle();
    expect(find.text('添加提示词'), findsOneWidget);
    // Not part of the preset yet, so there is nothing to delete.
    expect(find.byTooltip('删除'), findsNothing);
    expect(find.byKey(const Key('preset-prompt-depth')), findsNothing);

    await _done(tester);
    expect(find.text('请填写名称'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('preset-prompt-name')), '文风');
    await tester.enterText(
      find.byKey(const Key('preset-prompt-content')),
      '多写动作。',
    );
    await tester.tap(find.text('用户'));
    await tester.tap(find.text('插入对话'));
    await tester.pumpAndSettle();
    // The field takes digits only, as many as its largest value has.
    await tester.enterText(
      find.byKey(const Key('preset-prompt-depth')),
      '-12345',
    );
    expect(find.text('123'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('preset-prompt-depth')), '');
    await _done(tester);
    expect(find.textContaining('0 到 999'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('preset-prompt-depth')), '2');
    await tester.enterText(find.byKey(const Key('preset-prompt-order')), '40');
    await _done(tester);

    expect(find.byType(PresetPromptEditorPage), findsNothing);
    expect(find.text('自定义 · 插入对话，深度 2 · 以用户身份'), findsOneWidget);
    await _save(tester);

    final prompts = saved.single.prompts;
    final index = prompts.indexWhere((p) => p.slot == null);
    expect(prompts[index + 1].slot, PresetSlot.history);
    final added = prompts[index];
    expect(
      (added.name, added.content, added.role),
      ('文风', '多写动作。', PromptRole.user),
    );
    expect((added.depth, added.order, added.enabled), (2, 40, true));
    expect(ResourceCatalogLimits.validId(added.id), isTrue);
  });

  testWidgets('leaving a new prompt without finishing adds none', (
    tester,
  ) async {
    await _open(tester, preset: presetWithMain('p', '主', name: '预设'));

    await tester.tap(find.widgetWithText(TextButton, '添加'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.byType(PresetPromptEditorPage), findsNothing);
    expect(find.byType(EditableItemTile), findsNWidgets(10));
  });

  testWidgets('the main prompt edits its text and the card override', (
    tester,
  ) async {
    final saved = await _open(
      tester,
      preset: presetWithMain('p', '主', name: '预设'),
    );

    await tester.tap(find.text('主提示'));
    await tester.pumpAndSettle();
    expect(find.text('编辑提示词'), findsOneWidget);
    // A standard prompt cannot be removed, only switched off.
    expect(find.byTooltip('删除'), findsNothing);
    await tester.enterText(
      find.byKey(const Key('preset-prompt-content')),
      '扮演 {{char}}。',
    );
    await tester.tap(find.byKey(const Key('preset-prompt-card-override')));
    await _done(tester);
    await _save(tester);

    final main = saved.single.prompts.first;
    expect(
      (main.slot, main.content, main.cardOverride),
      (PresetSlot.main, '扮演 {{char}}。', false),
    );
  });

  testWidgets('a prompt filled from the conversation has no text to edit', (
    tester,
  ) async {
    await _open(tester, preset: presetWithMain('p', '主', name: '预设'));

    await tester.tap(find.text('角色描述'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('preset-prompt-content')), findsNothing);
    expect(find.text('发送时填入角色卡的描述。'), findsOneWidget);
    expect(find.text('插入对话'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('对话记录'));
    await tester.pumpAndSettle();
    // The conversation stays where it is listed.
    expect(find.text('插入对话'), findsNothing);
    expect(find.text('发送身份'), findsNothing);
  });

  testWidgets('the examples keep their place but choose who says them', (
    tester,
  ) async {
    final saved = await _open(
      tester,
      preset: presetWithMain('p', '主', name: '预设'),
    );

    await tester.tap(find.text('示例对话'));
    await tester.pumpAndSettle();
    expect(find.text('插入对话'), findsNothing);
    await tester.tap(find.text('用户'));
    await tester.pump();
    await _done(tester);
    await _save(tester);

    final examples = saved.single.prompts.singleWhere(
      (prompt) => prompt.slot == PresetSlot.examples,
    );
    expect(examples.role, PromptRole.user);
    expect(examples.depth, isNull);
  });

  testWidgets('a custom prompt is removed after confirming', (tester) async {
    final base = presetWithMain('p', '主', name: '预设');
    final saved = await _open(
      tester,
      preset: base.copyWith(
        prompts: [
          const PresetPrompt(id: 'note', name: '提醒', content: '保持简短。'),
          ...base.prompts,
        ],
      ),
    );

    await tester.tap(find.text('提醒'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    expect(find.text('删除“提醒”？'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(find.byType(PresetPromptEditorPage), findsOneWidget);

    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(find.byType(PresetPromptEditorPage), findsNothing);
    expect(find.text('提醒'), findsNothing);
    await _save(tester);

    expect(saved.single.prompts, base.prompts);
  });

  testWidgets('dragging a prompt changes where it is sent', (tester) async {
    final saved = await _open(
      tester,
      preset: presetWithMain('p', '主', name: '预设'),
    );

    final list = tester.widget<SliverReorderableList>(
      find.byType(SliverReorderableList),
    );
    // What the list reports once a drag from the top settles two rows down.
    list.onReorderItem!(0, 2);
    await tester.pump();
    await _save(tester);

    expect(saved.single.prompts.take(3).map((p) => p.slot), [
      PresetSlot.loreBefore,
      PresetSlot.persona,
      PresetSlot.main,
    ]);
    expect(checkPreset(saved.single), isNull);
  });

  testWidgets('sampling and format fields are saved, empty ones left out', (
    tester,
  ) async {
    final saved = await _open(
      tester,
      preset: presetWithMain('p', '主', name: '预设'),
    );

    await tester.enterText(find.byKey(const Key('preset-temperature')), '0.85');
    await tester.enterText(
      find.byKey(const Key('preset-presence-penalty')),
      '-1',
    );
    await tester.enterText(find.byKey(const Key('preset-max-tokens')), '800');
    final newChat = find.byKey(
      const Key('preset-new-chat'),
      skipOffstage: false,
    );
    await tester.ensureVisible(newChat);
    await tester.pumpAndSettle();
    await tester.enterText(newChat, '');
    final newExample = find.byKey(
      const Key('preset-new-example'),
      skipOffstage: false,
    );
    await tester.ensureVisible(newExample);
    await tester.pumpAndSettle();
    await tester.enterText(newExample, '[范例]');
    final squash = find.byKey(
      const Key('preset-squash'),
      skipOffstage: false,
    );
    await tester.ensureVisible(squash);
    await tester.pumpAndSettle();
    await tester.tap(squash);
    await tester.pump();
    await _save(tester);

    final preset = saved.single;
    expect(
      preset.sampling,
      const SamplingParameters(
        temperature: 0.85,
        presencePenalty: -1,
        maxTokens: 800,
      ),
    );
    expect(preset.newChatPrompt, isEmpty);
    expect(preset.newExampleChatPrompt, '[范例]');
    expect(preset.squashSystemMessages, isFalse);
  });

  testWidgets('a value out of range is shown, even when scrolled away', (
    tester,
  ) async {
    final saved = await _open(
      tester,
      preset: presetWithMain('p', '主', name: '预设'),
      height: 640,
    );

    final temperature = find.byKey(
      const Key('preset-temperature'),
      skipOffstage: false,
    );
    await tester.ensureVisible(temperature);
    await tester.pumpAndSettle();
    await tester.enterText(temperature, '2.5');
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 2000));
    await tester.pumpAndSettle();
    expect(find.text('填写 0 到 2').hitTestable(), findsNothing);

    await _save(tester);
    expect(saved, isEmpty);
    expect(find.text('填写 0 到 2').hitTestable(), findsOneWidget);

    await tester.enterText(temperature, '2');
    await _save(tester);
    expect(saved.single.sampling.temperature, 2);
  });

  testWidgets('a failed save keeps the draft next to its reason', (
    tester,
  ) async {
    final saved = await _open(
      tester,
      preset: presetWithMain('p', '主', name: '预设'),
      failure: '资源已变更，请保留草稿并重新打开。',
    );

    await tester.enterText(find.byKey(const Key('preset-name')), '新名字');
    await _save(tester);

    expect(saved.single.name, '新名字');
    expect(find.byType(PresetEditorPage), findsOneWidget);
    expect(find.text('资源已变更，请保留草稿并重新打开。'), findsOneWidget);
    expect(find.text('新名字'), findsOneWidget);
  });

  testWidgets('going back asks only when something changed', (tester) async {
    final saved = await _open(
      tester,
      preset: presetWithMain('p', '主', name: '预设'),
    );

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(PresetEditorPage), findsNothing);

    await tester.tap(find.text(pushedPageOpener));
    await tester.pumpAndSettle();
    await tester.tap(_switchOf('场景'));
    await tester.pump();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的修改？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.byType(PresetEditorPage), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃'));
    await tester.pumpAndSettle();
    expect(find.byType(PresetEditorPage), findsNothing);
    expect(saved, isEmpty);
  });

  testWidgets('reduced motion reveals the placement fields at once', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _open(tester, preset: presetWithMain('p', '主', name: '预设'));
    await tester.tap(find.text('主提示'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('插入对话'));
    await tester.pump();
    final depth = find.byKey(const Key('preset-prompt-depth'));
    final reveal = tester.widget<SizeTransition>(
      find.ancestor(of: depth, matching: find.byType(SizeTransition)).first,
    );
    expect(reveal.sizeFactor.value, 1);
  });
}
