// 验证中英关键词情绪分类与否定、弱信号场景。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_expression.dart';
import 'package:nyx/features/library/domain/services/character_expression_classifier.dart';

void main() {
  test('中文关键词识别常用情绪', () {
    expect(classifyCharacterExpression('她开心地笑了起来。'), 'joy');
    expect(classifyCharacterExpression('他难过地流下眼泪。'), 'sadness');
    expect(classifyCharacterExpression('我生气地瞪着她。'), 'anger');
    expect(classifyCharacterExpression('震惊之下他愣住。'), 'surprise');
    expect(classifyCharacterExpression('她脸红了，害羞地低下头。'), 'embarrassment');
  });

  test('英文关键词识别常用情绪', () {
    expect(classifyCharacterExpression('She smiles and laughs happily.'), 'joy');
    expect(classifyCharacterExpression('He was afraid and trembles.'), 'fear');
    expect(classifyCharacterExpression('That is disgusting and gross.'), 'disgust');
    expect(classifyCharacterExpression('I am so proud of you.'), 'pride');
  });

  test('否定词把正面词改写为悲伤', () {
    expect(classifyCharacterExpression('我并不开心。'), 'sadness');
    expect(classifyCharacterExpression('I am not happy at all.'), 'sadness');
  });

  test('缺少线索时返回 null 交给回退链', () {
    expect(classifyCharacterExpression('今天天气晴朗。'), isNull);
    expect(classifyCharacterExpression('   '), isNull);
  });

  test('分类结果都在已知标签内', () {
    for (final sample in [
      '太高兴了！哈哈！',
      '气死我了！',
      '好累，松了口气。',
    ]) {
      final label = classifyCharacterExpression(sample);
      if (label != null) expect(characterExpressionLabels, contains(label));
    }
  });
}
