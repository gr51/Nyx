// 验证提示词字段：整数输入的范围与可留空、发送身份选择，以及字段的展开收起。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/core/widgets/prompt_fields.dart';
import 'package:nyx/domain/models/prompt_role.dart';

Future<GlobalKey<FormState>> _pump(WidgetTester tester, Widget child) async {
  final form = GlobalKey<FormState>();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Form(key: form, child: child),
      ),
    ),
  );
  return form;
}

void main() {
  testWidgets('a number field takes whole numbers within its range', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final form = await _pump(
      tester,
      PromptNumberField(controller: controller, min: 1, max: 250, label: '权重'),
    );

    // Digits only, as many as the largest value has.
    await tester.enterText(find.byType(TextFormField), '-12a345');
    expect(controller.text, '123');
    expect(form.currentState!.validate(), isTrue);

    for (final text in ['', '0', '251']) {
      await tester.enterText(find.byType(TextFormField), text);
      expect(form.currentState!.validate(), isFalse, reason: text);
      await tester.pump();
      expect(find.text('填写 1 到 250 的整数'), findsOneWidget);
    }
    for (final text in ['1', '250']) {
      await tester.enterText(find.byType(TextFormField), text);
      expect(form.currentState!.validate(), isTrue, reason: text);
    }
  });

  testWidgets('an optional number field may be left empty', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final form = await _pump(
      tester,
      PromptNumberField(controller: controller, max: 9, optional: true),
    );

    expect(form.currentState!.validate(), isTrue);
    await tester.enterText(find.byType(TextFormField), '9');
    expect(form.currentState!.validate(), isTrue);
  });

  testWidgets('the role selector reports the role that was tapped', (
    tester,
  ) async {
    final chosen = <PromptRole>[];
    await _pump(
      tester,
      PromptRoleSelector(role: PromptRole.system, onChanged: chosen.add),
    );

    await tester.tap(find.text('角色'));
    await tester.tap(find.text('用户'));
    expect(chosen, [PromptRole.assistant, PromptRole.user]);
  });

  testWidgets('revealed fields are built only while visible', (tester) async {
    Widget build(bool visible) => MaterialApp(
      home: Scaffold(
        body: RevealedFields(visible: visible, child: const Text('深度')),
      ),
    );
    await tester.pumpWidget(build(false));
    expect(find.text('深度'), findsNothing);

    await tester.pumpWidget(build(true));
    await tester.pumpAndSettle();
    expect(find.text('深度'), findsOneWidget);

    await tester.pumpWidget(build(false));
    await tester.pumpAndSettle();
    expect(find.text('深度'), findsNothing);
  });
}
