// 验证 MVU 导入：剥除 $meta、保留二元组说明、统一尖括号宏、拒绝按行误拆的 JSON。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/rules/domain/services/rule_import_detector.dart';

void main() {
  const detector = RuleImportDetector();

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
