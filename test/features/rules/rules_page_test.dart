// 验证 RulesPage 显示变量模式字段、切换规则启用状态及静态导入规则草稿的界面交互。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/mvu_plugin/domain/mvu_rule_import_interpreter.dart';
import 'package:nyx/features/rules/domain/models/rule_definition.dart';
import 'package:nyx/features/rules/domain/models/variable_schema.dart';
import 'package:nyx/features/rules/domain/services/rule_import_detector.dart';
import 'package:nyx/features/rules/presentation/pages/rules_page.dart';

void main() {
  // MVU 初始变量由插件解释；这里按插件已启用登记解释器。
  setUp(() {
    RuleImportInterpreters.instance.register(
      'test-mvu',
      const MvuUpdateVariableInterpreter(),
    );
  });
  tearDown(() => RuleImportInterpreters.instance.unregister('test-mvu'));

  testWidgets('displays schema fields, toggles rule, and imports static draft', (
    tester,
  ) async {
    const initialPack = RulePack(
      id: 'pack_1',
      name: 'Test Pack',
      variableSchema: VariableSchemaSet(
        id: 'schema_1',
        fields: [
          VariableFieldSchema(
            key: 'hp',
            label: '生命值',
            type: VariableValueType.number,
            defaultValue: 100,
            minValue: 0,
            maxValue: 100,
          ),
        ],
      ),
      rules: [
        RuleDefinition(
          id: 'rule_1',
          name: '战斗提示',
          enabled: true,
          trigger: RuleTriggerEvent.beforeSend,
        ),
      ],
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: RulesPage(sessionId: 'session_1', initialPack: initialPack),
      ),
    );
    await tester.pumpAndSettle();

    // 1. 变量模式展示。
    expect(find.text('生命值 (hp)'), findsOneWidget);
    expect(find.textContaining('范围 0 至 100'), findsOneWidget);

    // 2. 切换规则开关。
    final switchFinder = find.byKey(const Key('rule_switch_rule_1'));
    expect(tester.widget<Switch>(switchFinder).value, isTrue);
    await tester.tap(switchFinder);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(switchFinder).value, isFalse);

    // 3. 静态导入草稿（包含 [initvar]）。
    await tester.tap(find.byKey(const Key('rules_import_button')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      '[initvar]\n{"mana": 50}\n[/initvar]',
    );
    await tester.tap(find.byKey(const Key('rules_import_detect_btn')));
    await tester.pumpAndSettle();
    final applyBtn = find.text('合并草稿');
    if (applyBtn.evaluate().isNotEmpty) {
      await tester.tap(applyBtn);
      await tester.pumpAndSettle();
    }

    expect(find.text('mana (mana)'), findsOneWidget);
  });

  testWidgets('empty and dry-run states fit 320dp dark theme without overflow', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.darkStar),
        home: const RulesPage(sessionId: 'session_empty'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('暂无变量字段'), findsOneWidget);
    expect(find.text('暂无规则'), findsOneWidget);
    expect(find.byKey(const Key('rules_add_field_button')), findsOneWidget);
    expect(find.byKey(const Key('rules_add_button')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('rules_dry_run_button')));
    await tester.tap(find.byKey(const Key('rules_dry_run_button')));
    await tester.pumpAndSettle();

    expect(find.text('命中：无'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
