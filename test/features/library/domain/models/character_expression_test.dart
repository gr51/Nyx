// 验证表情标签规范化与 目标表情 → neutral → 默认立绘 的回退链。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_expression.dart';

void main() {
  test('标签规范化为 SillyTavern 集合', () {
    expect(normalizeCharacterExpression(' Joy '), 'joy');
    expect(normalizeCharacterExpression('开心'), 'joy');
    expect(normalizeCharacterExpression('害羞'), 'embarrassment');
    expect(normalizeCharacterExpression('unknown'), isNull);
    expect(normalizeCharacterExpression(''), isNull);
  });

  test('按目标表情取立绘', () {
    const sprites = {'joy': 'nyx-expressions/joy.png'};
    expect(resolveCharacterExpressionSprite(sprites, 'joy'), sprites['joy']);
  });

  test('缺少目标表情时回退到 neutral', () {
    const sprites = {
      'neutral': 'nyx-expressions/neutral.png',
      'joy': 'nyx-expressions/joy.png',
    };
    expect(
      resolveCharacterExpressionSprite(sprites, 'anger'),
      sprites['neutral'],
    );
    expect(resolveCharacterExpressionSprite(sprites, null), sprites['neutral']);
  });

  test('没有任何立绘时返回 null 交给默认立绘或头像', () {
    expect(resolveCharacterExpressionSprite(const {}, 'joy'), isNull);
    expect(
      resolveCharacterExpressionSprite({'joy': 'a.png'}, 'anger'),
      isNull,
    );
  });
}
