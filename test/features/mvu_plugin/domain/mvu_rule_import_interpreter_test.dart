// 验证 MVU 导入解释器：初始变量、声明式更新与 _.set 只在插件登记后参与规则导入。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/mvu_plugin/domain/mvu_rule_import_interpreter.dart';
import 'package:nyx/features/rules/domain/services/rule_import_detector.dart';

void main() {
  const detector = RuleImportDetector();
  const interpreter = MvuUpdateVariableInterpreter();

  setUpAll(() {
    RuleImportInterpreters.instance.register('test-mvu', interpreter);
  });
  tearDownAll(() {
    RuleImportInterpreters.instance.unregister('test-mvu');
  });

  test('未登记解释器时核心不识别 MVU 标签', () {
    RuleImportInterpreters.instance.unregister('test-mvu');
    addTearDown(() {
      RuleImportInterpreters.instance.register('test-mvu', interpreter);
    });
    final result = detector.detectFromText(
      '[initvar]{"好感度": 10}[/initvar]\n'
      '<UpdateVariable>{"好感度": {"\$add": 5}}</UpdateVariable>',
    );
    expect(result.draftPack.variableSchema.fields, isEmpty);
    expect(result.detectedFeatures, isNot(contains('mvu_initvar')));
    expect(result.detectedFeatures, isNot(contains('mvu_update_variable')));
  });

  test('声明式更新转成赋值与增量规则', () {
    final result = detector.detectFromText(
      '<UpdateVariable>{"好感度": {"\$add": 5}, "hp": 7, '
      '"角色": "<char>"}</UpdateVariable>',
    );
    expect(result.detectedFeatures, contains('mvu_update_variable'));
    final targets = [
      for (final rule in result.draftPack.rules)
        for (final action in rule.actions) action.target,
    ];
    expect(targets, containsAll(['好感度', 'hp', '角色']));
  });

  Map<String, Object?> defaults(String text) => {
    for (final field in detector.detectFromText(text).draftPack.variableSchema.fields)
      field.key: field.defaultValue,
  };

  test('initvar JSON 剥除 \$meta 并保留二元组', () {
    final values = defaults(
      '[initvar]{"\$meta": {"v": 1}, "好感度": [10, "0-100"], '
      '"角色": {"\$meta": 1, "名字": "<char>"}}[/initvar]',
    );
    expect(values.keys, unorderedEquals(['好感度', '角色']));
    expect(values['好感度'], [10, '0-100']);
    expect(values['角色'], {'名字': '{{char}}'});
  });

  test('以 { 开头但 JSON 无效时不退回按行解析', () {
    final result = detector.detectFromText(
      '[initvar]{\n"好感度": [10, "说明"],\n"地点": "酒馆",,\n}[/initvar]',
    );
    expect(result.draftPack.variableSchema.fields, isEmpty);
    expect(result.warnings.join(), contains('JSON'));
  });

  test('忽略旧版按行误拆的变量树', () {
    final result = detector.detectFromText(
      '{"initvar": {"\\"角色\\"": "{", "\\"好感度\\"": "10,"}}',
    );
    expect(result.draftPack.variableSchema.fields, isEmpty);
    expect(result.detectedFeatures, contains('mvu_corrupted_tree'));
  });

  test('_.set 写二元组变量时保留说明', () {
    final result = detector.detectFromText(
      "[initvar]{\"地点\": [\"酒馆\", \"当前所在地\"]}[/initvar]\n"
      "_.set('地点', '酒馆', '森林');",
    );
    final values = [
      for (final rule in result.draftPack.rules)
        for (final action in rule.actions) action.value,
    ];
    expect(values, contains(equals(['森林', '当前所在地'])));
  });
}
